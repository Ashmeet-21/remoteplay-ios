import Foundation
import UIKit

/// State for the Steam tab: Sunshine hosts on the home network, pairing, app lists, the current stream.
@MainActor
final class SteamModel: ObservableObject {
    @Published var hosts: [SunshineHost] = SteamModel.loadHosts() { didSet { saveHosts() } }
    @Published private(set) var apps: [String: [SunshineApp]] = [:]   // by host address
    @Published private(set) var session: SteamSession?
    @Published private(set) var pairingPIN: String?                    // shown while waiting for Sunshine
    @Published var status: String?
    @Published private(set) var busy = false
    private var pairTask: Task<Void, Never>?
    private lazy var identity = SunshineIdentity.loadOrCreate()

    func add(address raw: String) {
        let address = raw.trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty, !hosts.contains(where: { $0.address == address }) else { return }
        hosts.append(SunshineHost(address: address, name: address))
    }

    func remove(_ host: SunshineHost) {
        hosts.removeAll { $0.address == host.address }
        apps[host.address] = nil
    }

    private func client(_ host: SunshineHost) -> SunshineClient? {
        guard let identity else { status = "Could not create this iPad's certificate"; return nil }
        return SunshineClient(host: host, identity: identity)
    }

    func pair(_ host: SunshineHost) {
        guard let c = client(host), pairTask == nil else { return }
        let pin = SunshineClient.newPIN()
        pairingPIN = pin
        pairTask = Task {
            defer { pairingPIN = nil; pairTask = nil }
            do {
                let cert = try await c.pair(pin: pin, deviceName: UIDevice.current.name)
                guard let i = hosts.firstIndex(of: host) else { return }
                hosts[i].serverCertPEM = cert
                if let info = try? await SunshineClient(host: hosts[i], identity: identity!).serverInfo(), !info.name.isEmpty {
                    hosts[i].name = info.name
                }
                Log.shared.write(.info, "steam: paired with \(hosts[i].name)")
                await loadApps(hosts[i])
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { status = error.localizedDescription }
            }
        }
    }

    func cancelPairing() { pairTask?.cancel() }

    func unpair(_ host: SunshineHost) {
        guard let i = hosts.firstIndex(of: host) else { return }
        hosts[i].serverCertPEM = nil
        apps[host.address] = nil
    }

    func loadApps(_ host: SunshineHost) async {
        guard host.paired, let c = client(host) else { return }
        busy = true
        defer { busy = false }
        do { apps[host.address] = try await c.apps() } catch { status = error.localizedDescription }
    }

    func play(_ app: SunshineApp, on host: SunshineHost, settings: StreamSettings) {
        guard session == nil, let c = client(host) else { return }
        let s = SteamSession(host: host, app: app, settings: settings, client: c)
        session = s
        s.start()
    }

    func close(quitApp: Bool) {
        session?.stop(quitApp: quitApp)
        session = nil
    }

    // Hosts hold no secrets (address, name, the host's public certificate): UserDefaults is fine.
    private static let hostsKey = "steam-hosts"
    private static func loadHosts() -> [SunshineHost] {
        UserDefaults.standard.data(forKey: hostsKey).flatMap { try? JSONDecoder().decode([SunshineHost].self, from: $0) } ?? []
    }
    private func saveHosts() { UserDefaults.standard.set(try? JSONEncoder().encode(hosts), forKey: Self.hostsKey) }
}
