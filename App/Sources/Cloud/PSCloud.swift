import Foundation

/// One game in the PS Plus cloud catalog (fields as libchiaki's cloud catalog returns them).
struct CloudGame: Decodable, Identifiable, Hashable {
    var productId: String?
    var name: String?
    var imageUrl: String?
    var landscapeImageUrl: String?
    var conceptId: String?
    var platform: String?
    var serviceType: String?
    var streamServiceType: String?
    var streamIdentifier: String?
    var entitlementId: String?
    var isOwned: Bool?
    var streamingSupported: Bool?
    var isPlayable: Bool?
    var plusCatalog: Bool?

    var id: String { streamIdentifier ?? productId ?? name ?? UUID().uuidString }
    var title: String { name ?? "Untitled" }
    var service: String { (streamServiceType ?? serviceType ?? "").lowercased() }
    var cover: URL? { URL(string: imageUrl ?? landscapeImageUrl ?? "") }
    var canStream: Bool { (streamingSupported ?? true) && (isPlayable ?? true) && !service.isEmpty }
    var platformLabel: String { (platform ?? (service == "pscloud" ? "PS5" : "PS4")).uppercased() }
}

struct CloudCatalog: Decodable {
    var games: [CloudGame]
    var nativeMode: Bool?
    var settledLocale: String?
    var fallbackRegion: String?
    var resolvedStoreLang: String?
    var warning: String?
}

struct CloudError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// A cloud server from Sony. Owns the C struct and frees its strings when done.
final class CloudServer: @unchecked Sendable {
    /// Heap memory so the address stays the same while C reads it.
    let raw: UnsafeMutablePointer<RPCloudServer> = {
        let p = UnsafeMutablePointer<RPCloudServer>.allocate(capacity: 1)
        p.initialize(to: RPCloudServer())
        return p
    }()
    deinit { rp_cloud_server_free(raw); raw.deallocate() }
    var pscloud: Bool { raw.pointee.pscloud }
}

/// Lets a running provision request be cancelled from another thread.
final class CancelFlag: @unchecked Sendable {
    let pointer = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
    init() { pointer.initialize(to: false) }
    func cancel() { pointer.pointee = true }
    deinit { pointer.deallocate() }
}

/// PS Plus Premium cloud streaming: game list and server allocation. Both block, so they run detached.
enum PSCloud {
    static let npssoKey = "psn-npsso"

    private static let logFn: RPLogFn = { level, msg in
        guard let msg else { return }
        Log.shared.write(Log.Level(chiaki: level), "cloud: " + String(cString: msg))
    }

    private static var cacheDir: String {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("pscloud")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.path
    }

    static func catalog(npsso: String, refresh: Bool) async throws -> CloudCatalog {
        let locale = Locale.current.identifier(.bcp47)
        let cache = cacheDir
        return try await Task.detached(priority: .userInitiated) {
            var json: UnsafeMutablePointer<CChar>?
            var err: UnsafeMutablePointer<CChar>?
            let code = rp_cloud_catalog(npsso, locale, cache, refresh, logFn, &json, &err)
            defer { free(json); free(err) }
            guard code == 0, let json else {
                throw CloudError(message: err.map { String(cString: $0) } ?? "Could not load the PS Plus catalog (\(ChiakiError(code))).")
            }
            return try JSONDecoder().decode(CloudCatalog.self, from: Data(String(cString: json).utf8))
        }.value
    }

    /// Asks Sony for a server for `game`. Throws Sony's reason (for example: PS Plus Premium required).
    static func provision(_ game: CloudGame, catalog: CloudCatalog, npsso: String,
                          resolution: Int, bitrateKbps: Int, cancel: CancelFlag) async throws -> CloudServer {
        let locale = catalog.settledLocale ?? Locale.current.identifier(.bcp47)
        let parts = locale.split(separator: "-")
        let country = catalog.fallbackRegion ?? (parts.count > 1 ? String(parts[1]).uppercased() : "US")
        let lang = catalog.resolvedStoreLang ?? String(parts.first ?? "en").lowercased()
        let owned = game.isOwned == true
        let fields = [game.service, game.streamIdentifier ?? game.productId ?? "", game.title, game.conceptId ?? "",
                      npsso, country, lang, locale,
                      owned ? (game.entitlementId ?? "") : "", owned ? (game.platform ?? "") : ""]
        let foreign = !(catalog.nativeMode ?? true)
        let plus = game.plusCatalog ?? false

        return try await Task.detached(priority: .userInitiated) {
            // C strings must stay alive for the whole blocking call
            let c = fields.map { strdup($0) }
            defer { c.forEach { free($0) } }
            var req = RPCloudRequest()
            req.service_type = UnsafePointer(c[0]); req.identifier = UnsafePointer(c[1])
            req.name = UnsafePointer(c[2]); req.concept_id = UnsafePointer(c[3])
            req.npsso = UnsafePointer(c[4]); req.store_country = UnsafePointer(c[5])
            req.store_lang = UnsafePointer(c[6]); req.game_language = UnsafePointer(c[7])
            req.owned_entitlement_id = UnsafePointer(c[8]); req.owned_platform = UnsafePointer(c[9])
            req.plus_catalog = plus
            req.catalog_is_foreign = foreign
            req.resolution = Int32(resolution)
            req.bitrate_kbps = Int32(bitrateKbps)
            req.cancel = UnsafePointer(cancel.pointer)

            let server = CloudServer()
            var err: UnsafeMutablePointer<CChar>?
            let code = rp_cloud_provision(&req, logFn, server.raw, &err)
            defer { free(err) }
            guard code == 0 else {
                let reason = err.map { String(cString: $0) } ?? ""
                throw CloudError(message: friendly(reason, code: code))
            }
            return server
        }.value
    }

    static func friendly(_ reason: String, code: Int32) -> String {
        if reason.contains("PS_PLUS_SUBSCRIPTION_REQUIRED") { return "PS Cloud needs an active PS Plus Premium subscription." }
        if reason.contains("NOT_AUTHORIZED") { return "Sony did not allow this game for your account or region." }
        return reason.isEmpty ? "Could not get a cloud server (\(ChiakiError(code)))." : reason
    }
}
