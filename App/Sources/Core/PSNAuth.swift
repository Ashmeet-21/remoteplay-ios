import Foundation

/// PSN sign-in, the same OAuth flow chiaki-ng uses (Remote Play client id, your own account):
/// 1. web login page -> redirect URL carrying `code`
/// 2. code -> access + refresh token
/// 3. access token -> numeric user id -> 8-byte little-endian account id (what the console checks)
struct PSNAccount: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiry: Date
    var accountID: [UInt8]   // 8 bytes
    var clientDUID: String

    var needsRefresh: Bool { expiry.timeIntervalSinceNow < 120 }
}

enum PSNAuthError: LocalizedError {
    case badResponse(String)
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .badResponse(let s): return s
        case .http(let code): return "PSN request failed (HTTP \(code))"
        }
    }

    /// PSN refused the credentials (expired or revoked): signing in again is the only fix.
    var isRejected: Bool { if case .http(let c) = self { return c == 400 || c == 401 || c == 403 }; return false }
}

enum PSNAuth {
    static let clientID = "ba495a24-818c-472b-b12d-ff231c1b5745"
    static let clientSecret = "mvaiZkRsAsI1IBkY"
    static let redirectURI = "https://remoteplay.dl.playstation.net/remoteplay/redirect"
    static let tokenURL = URL(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/token")!
    static let scope = "psn:clientapp referenceDataService:countryConfig.read pushNotification:webSocket.desktop.connect sessionManager:remotePlaySession.system.update"
    static let keychainKey = "psn-account"

    static func loginURL(duid: String) -> URL {
        var c = URLComponents(string: "https://auth.api.sonyentertainmentnetwork.com/2.0/oauth/authorize")!
        c.queryItems = [
            .init(name: "service_entity", value: "urn:service-entity:psn"),
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: clientID),
            .init(name: "redirect_uri", value: redirectURI),
            .init(name: "scope", value: scope),
            .init(name: "request_locale", value: "en_US"),
            .init(name: "ui", value: "pr"),
            .init(name: "service_logo", value: "ps"),
            .init(name: "layout_type", value: "popup"),
            .init(name: "smcid", value: "remoteplay"),
            .init(name: "prompt", value: "always"),
            .init(name: "PlatformPrivacyWs1", value: "minimal"),
            .init(name: "duid", value: duid),
        ]
        return c.url!
    }

    /// The `code` from the redirect URL, or nil if this URL is not the redirect.
    static func code(fromRedirect url: URL) -> String? {
        guard url.absoluteString.hasPrefix(redirectURI) else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "code" }?.value
    }

    static func signIn(code: String, duid: String) async throws -> PSNAccount {
        let token = try await tokenRequest(["grant_type": "authorization_code", "code": code])
        let id = try await accountID(accessToken: token.access)
        return PSNAccount(accessToken: token.access, refreshToken: token.refresh,
                          expiry: Date().addingTimeInterval(token.expiresIn), accountID: id, clientDUID: duid)
    }

    static func refreshed(_ account: PSNAccount) async throws -> PSNAccount {
        let token = try await tokenRequest(["grant_type": "refresh_token", "refresh_token": account.refreshToken])
        var a = account
        a.accessToken = token.access
        if !token.refresh.isEmpty { a.refreshToken = token.refresh }
        a.expiry = Date().addingTimeInterval(token.expiresIn)
        return a
    }

    /// PSN's numeric user id as the 8 little-endian bytes the console expects.
    static func accountIDBytes(userID: String) -> [UInt8]? {
        guard let v = UInt64(userID) else { return nil }
        return (0..<8).map { UInt8((v >> (8 * UInt64($0))) & 0xff) }
    }

    // MARK: - requests

    private static var basicAuth: String {
        "Basic " + Data("\(clientID):\(clientSecret)".utf8).base64EncodedString()
    }

    private static func tokenRequest(_ fields: [String: String]) async throws -> (access: String, refresh: String, expiresIn: TimeInterval) {
        var all = fields
        all["scope"] = scope
        all["redirect_uri"] = redirectURI
        var req = URLRequest(url: tokenURL)
        req.httpMethod = "POST"
        req.setValue(basicAuth, forHTTPHeaderField: "Authorization")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = formEncode(all).data(using: .utf8)
        let json = try await jsonObject(for: req)
        guard let access = json["access_token"] as? String else { throw PSNAuthError.badResponse("PSN gave no access token") }
        let expires = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return (access, json["refresh_token"] as? String ?? "", expires)
    }

    private static func accountID(accessToken: String) async throws -> [UInt8] {
        var req = URLRequest(url: tokenURL.appendingPathComponent(accessToken))
        req.setValue(basicAuth, forHTTPHeaderField: "Authorization")
        let json = try await jsonObject(for: req)
        guard let userID = json["user_id"] as? String, let bytes = accountIDBytes(userID: userID) else {
            throw PSNAuthError.badResponse("PSN gave no user id")
        }
        return bytes
    }

    private static func jsonObject(for req: URLRequest) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw PSNAuthError.http(status) }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PSNAuthError.badResponse("PSN sent an unreadable reply")
        }
        return obj
    }

    static func formEncode(_ fields: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }
}
