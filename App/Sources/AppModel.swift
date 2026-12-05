import Foundation
import Combine

/// A console on the PSN account.
struct RPConsoleInfo: Identifiable, Codable, Equatable, Hashable {
    var name: String
    var duid: String
    var ps5: Bool
    var remotePlayEnabled: Bool
    var id: String { duid }
}

/// App-wide state: PSN account, consoles, settings, the running session.
@MainActor
final class AppModel: ObservableObject {
    @Published var account: PSNAccount? = Keychain.load(PSNAccount.self, key: PSNAuth.keychainKey) {
        didSet { Self.protectInLogs(account) }
    }
    @Published var consoles: [RPConsoleInfo] = AppModel.cachedConsoles()
    @Published var settings = StreamSettings.load() { didSet { settings.save() } }
    /// PS5 profile passcode, auto-filled when the console asks. Kept in the Keychain, masked in logs.
    @Published var loginPIN: String = Keychain.load(String.self, key: "console-login-pin") ?? "" {
        didSet {
            if loginPIN.isEmpty { Keychain.delete(key: "console-login-pin") } else { Keychain.save(loginPIN, key: "console-login-pin") }
            Log.shared.addSecret(loginPIN)
        }
    }

    // MARK: - PS Cloud

    /// Sony's sign-in cookie (NPSSO), needed for PS Cloud. Keychain only, masked in logs.
    @Published var npsso: String = Keychain.load(String.self, key: PSCloud.npssoKey) ?? "" {
        didSet {
            if npsso.isEmpty { Keychain.delete(key: PSCloud.npssoKey) } else { Keychain.save(npsso, key: PSCloud.npssoKey) }
            Log.shared.addSecret(npsso)
        }
    }
    @Published private(set) var cloudCatalog: CloudCatalog?
    @Published private(set) var cloudBusy = false
    @Published private(set) var cloudStatus: String?
    private var cloudCancel: CancelFlag?

    func loadCloudCatalog(refresh: Bool = false) async {
        guard !npsso.isEmpty, !cloudBusy else { return }
        cloudBusy = true; cloudStatus = "Loading PS Plus games…"
        defer { cloudBusy = false; cloudStatus = nil }
        do {
            cloudCatalog = try await PSCloud.catalog(npsso: npsso, refresh: refresh)
            Log.shared.write(.info, "PS Cloud catalog: \(cloudCatalog?.games.count ?? 0) games")
            if let w = cloudCatalog?.warning, !w.isEmpty { message = w }
        } catch {
            message = error.localizedDescription
            Log.shared.write(.error, "PS Cloud catalog: \(error.localizedDescription)")
        }
    }

    func playCloud(_ game: CloudGame) async {
        guard session == nil, !cloudBusy, let catalog = cloudCatalog, let a = await freshAccount() else { return }
        let cancel = CancelFlag()
        cloudCancel = cancel
        cloudBusy = true; cloudStatus = "Getting a PS Cloud server for \(game.title)…"
        defer { cloudBusy = false; cloudStatus = nil; cloudCancel = nil }
        do {
            let server = try await PSCloud.provision(game, catalog: catalog, npsso: npsso,
                                                     resolution: settings.cloudResolution,
                                                     bitrateKbps: settings.cloudBitrateKbps, cancel: cancel)
            let target = RPConsoleInfo(name: game.title, duid: "", ps5: server.pscloud, remotePlayEnabled: true)
            let s = StreamSession(console: target, settings: settings, cloud: server)
            session = s
            s.start(account: a)
        } catch {
            if !cancel.pointer.pointee { message = error.localizedDescription }
            Log.shared.write(.error, "PS Cloud: \(error.localizedDescription)")
        }
    }

    func cancelCloud() { cloudCancel?.cancel() }

    func resetSettings() {
        StreamSettings.reset()
        settings = StreamSettings()
    }
    @Published var session: StreamSession?
    @Published var busy = false
    @Published var message: String?
    let libStatus: String

    init() {
        switch ChiakiCore.initialize() {
        case .success: libStatus = "ready"
        case .failure(let e): libStatus = "libchiaki failed: \(e)"
        }
        Self.protectInLogs(account)
        Log.shared.addSecret(npsso)
        Log.shared.write(.info, "app start, libchiaki \(libStatus), build \(Bundle.main.object(forInfoDictionaryKey: "BuildCommit") as? String ?? "dev")")
    }

    // MARK: - PSN

    private static func protectInLogs(_ a: PSNAccount?) {
        guard let a else { return }
        Log.shared.addSecret(a.accessToken)
        Log.shared.addSecret(a.refreshToken)
    }

    func finishSignIn(code: String, duid: String, npsso: String? = nil) async {
        busy = true; defer { busy = false }
        if let npsso, !npsso.isEmpty { self.npsso = npsso; Log.shared.write(.info, "PS Cloud sign-in cookie saved") }
        do {
            let a = try await PSNAuth.signIn(code: code, duid: duid)
            account = a
            Keychain.save(a, key: PSNAuth.keychainKey)
            Log.shared.write(.info, "PSN sign-in ok")
            await refreshConsoles()
        } catch {
            message = "Sign-in failed: \(error.localizedDescription)"
            Log.shared.write(.error, message!)
        }
    }

    func signOut() {
        account = nil
        consoles = []
        Keychain.delete(key: PSNAuth.keychainKey)
        UserDefaults.standard.removeObject(forKey: "consoles")
        npsso = ""
        cloudCatalog = nil
    }

    /// A valid access token, refreshing it first when it is about to expire.
    func freshAccount() async -> PSNAccount? {
        guard var a = account else { return nil }
        if a.needsRefresh {
            do {
                a = try await PSNAuth.refreshed(a)
                account = a
                Keychain.save(a, key: PSNAuth.keychainKey)
                Log.shared.write(.info, "PSN token refreshed")
            } catch {
                if (error as? PSNAuthError)?.isRejected == true {
                    message = "Your PSN sign-in expired. Please sign in again."
                    Log.shared.write(.warning, "PSN refresh rejected: signing out")
                    signOut()
                } else {
                    message = "Could not reach PSN to refresh the sign-in: \(error.localizedDescription)"
                    Log.shared.write(.warning, message!)
                }
                return nil
            }
        }
        return a
    }

    func refreshConsoles() async {
        guard let a = await freshAccount() else { return }
        busy = true; defer { busy = false }
        let token = a.accessToken
        let found: [RPConsoleInfo] = await Task.detached {
            var all: [RPConsoleInfo] = []
            for ps5 in [true, false] {
                var buf = [RPConsole](repeating: RPConsole(), count: 16)
                var n: Int32 = 0
                let err = rp_list_consoles(token, ps5, &buf, Int32(buf.count), &n)
                if err != 0 { Log.shared.write(.warning, "console list (\(ps5 ? "PS5" : "PS4")) failed: \(ChiakiError(err))"); continue }
                for c in buf.prefix(Int(n)) {
                    all.append(RPConsoleInfo(name: Self.string(c.name), duid: Self.string(c.duid_hex),
                                             ps5: c.ps5, remotePlayEnabled: c.remoteplay_enabled))
                }
            }
            return all
        }.value
        consoles = found
        UserDefaults.standard.set(try? JSONEncoder().encode(found), forKey: "consoles")
        Log.shared.write(.info, "consoles on account: \(found.map(\.name))")
        if found.isEmpty { message = "No consoles found on this PSN account. Enable Remote Play on the console and keep it in rest mode." }
    }

    nonisolated static func string<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    private static func cachedConsoles() -> [RPConsoleInfo] {
        guard let d = UserDefaults.standard.data(forKey: "consoles") else { return [] }
        return (try? JSONDecoder().decode([RPConsoleInfo].self, from: d)) ?? []
    }

    // MARK: - streaming

    @Published private(set) var reconnectStatus: String?
    private var reconnectAttempt = 0
    private var phaseWatch: AnyCancellable?

    func play(_ console: RPConsoleInfo) async {
        reconnectAttempt = 0
        await startSession(console)
    }

    private func startSession(_ console: RPConsoleInfo) async {
        guard session == nil, let a = await freshAccount() else { return }
        let s = StreamSession(console: console, settings: settings)
        s.savedPIN = loginPIN
        session = s
        phaseWatch = s.$phase.sink { [weak self, weak s] phase in
            guard let self, let s else { return }
            if phase == .streaming { self.reconnectAttempt = 0; self.reconnectStatus = nil }
            if case .ended = phase { Task { @MainActor in await self.maybeReconnect(after: s) } }
        }
        s.start(account: a)
    }

    /// After a dropped stream (not one the user closed), try again a few times with growing waits.
    private func maybeReconnect(after old: StreamSession) async {
        guard session === old, !old.userStopped, !old.isCloud, // a cloud server is one-time: start again from the list
              let delay = ReconnectPolicy.delay(attempt: reconnectAttempt, everStreamed: old.everStreamed || reconnectAttempt > 0)
        else { reconnectStatus = nil; return }
        reconnectAttempt += 1
        reconnectStatus = "Reconnecting (\(reconnectAttempt)/\(ReconnectPolicy.maxAttempts)) in \(Int(delay)) s…"
        Log.shared.write(.info, "auto-reconnect \(reconnectAttempt)/\(ReconnectPolicy.maxAttempts) in \(delay) s")
        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        guard session === old else { return } // user closed it meanwhile
        session = nil
        reconnectStatus = "Reconnecting (\(reconnectAttempt)/\(ReconnectPolicy.maxAttempts))…"
        await startSession(old.console)
    }

    func closeSession() {
        reconnectStatus = nil
        phaseWatch = nil
        session?.stop()
        session = nil
    }
}
