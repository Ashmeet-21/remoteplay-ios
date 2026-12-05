import Foundation

/// A Sunshine host on the home network. No secrets here: the server certificate is public.
struct SunshineHost: Codable, Identifiable, Equatable {
    var id: String { address }
    var address: String
    var name: String
    var serverCertPEM: String?          // pinned during pairing
    var paired: Bool { serverCertPEM != nil }
}

struct SunshineApp: Identifiable, Equatable {
    let id: Int
    let title: String
}

struct SunshineServerInfo {
    var name = ""
    var appVersion = ""
    var gfeVersion = ""
    var codecSupport = 0
    var currentGame = 0
    var paired = false
}

struct SunshineLaunch {
    let rtspURL: String
    let riKey: Data
    let riKeyID: Int32
}

enum SunshineError: LocalizedError {
    case http(Int, String)
    case badReply(String)
    case pairing(String)

    var errorDescription: String? {
        switch self {
        case .http(let code, let msg): return "Host error \(code): \(msg)"
        case .badReply(let what): return "Unexpected reply from host (\(what))"
        case .pairing(let why): return why
        }
    }
}

/// Talks to Sunshine's GameStream HTTP API: pairing on port 47989, everything else over HTTPS 47984
/// with mutual TLS (our client certificate, Sunshine's certificate pinned from pairing).
/// Pairing is meant for the trusted home network only; Sunshine's ports are never opened to the internet.
final class SunshineClient: NSObject, URLSessionDelegate {
    let host: SunshineHost
    private let identity: SunshineIdentity
    private lazy var session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)

    init(host: SunshineHost, identity: SunshineIdentity) {
        self.host = host
        self.identity = identity
    }

    // MARK: requests

    private func url(https: Bool, _ path: String, _ query: [(String, String)]) -> URL {
        var c = URLComponents()
        c.scheme = https ? "https" : "http"
        c.host = host.address
        c.port = https ? 47984 : 47989
        c.path = "/" + path
        c.queryItems = [URLQueryItem(name: "uniqueid", value: identity.uniqueID),
                        URLQueryItem(name: "uuid", value: UUID().uuidString)] + query.map { URLQueryItem(name: $0.0, value: $0.1) }
        return c.url!
    }

    /// GET and parse the XML reply. Never logs the URL: pairing URLs carry key material.
    private func get(https: Bool, _ path: String, _ query: [(String, String)] = [], timeout: TimeInterval = 10) async throws -> GameStreamXML {
        var req = URLRequest(url: url(https: https, path, query))
        req.timeoutInterval = timeout
        let (data, _) = try await session.data(for: req)
        let xml = GameStreamXML(data)
        guard xml.status == 200 else { throw SunshineError.http(xml.status, xml.statusMessage) }
        return xml
    }

    // MARK: pairing

    /// A 4-digit PIN for the user to type into Sunshine's web page (on the same network).
    static func newPIN() -> String {
        let n = SunshineCrypto.random(2).withUnsafeBytes { $0.load(as: UInt16.self) }
        return String(format: "%04d", Int(n) % 10000)
    }

    /// Runs the GameStream pairing handshake. Returns the host's certificate (PEM) to pin.
    /// The first request waits until the PIN is entered in Sunshine, so its timeout is long.
    func pair(pin: String, deviceName: String) async throws -> String {
        Log.shared.addSecret(pin)
        do {
            return try await runPairing(pin: pin, deviceName: deviceName)
        } catch {
            _ = try? await get(https: false, "unpair")
            throw error
        }
    }

    private func runPairing(pin: String, deviceName: String) async throws -> String {
        typealias C = SunshineCrypto
        let dev = ("devicename", deviceName), upd = ("updateState", "1")

        // 1. Send our certificate + salt; Sunshine answers with its own certificate once the PIN is entered.
        let salt = C.random(16)
        let r1 = try await get(https: false, "pair", [dev, upd, ("phrase", "getservercert"), ("salt", C.hex(salt)),
                                                      ("clientcert", C.hex(Data(identity.certPEM.utf8)))], timeout: 180)
        guard r1["paired"] == "1", let hexCert = r1["plaincert"], let certData = C.unhex(hexCert),
              let serverCert = String(data: certData, encoding: .utf8) else {
            throw SunshineError.pairing("Pairing was declined, or another pairing is in progress.")
        }
        let key = C.pairingKey(salt: salt, pin: pin)

        // 2. Our random challenge, encrypted with the PIN-derived key.
        let challenge = C.random(16)
        let r2 = try await get(https: false, "pair", [dev, upd, ("clientchallenge", C.hex(C.aes(challenge, key: key, encrypt: true)!))])
        guard let enc2 = r2["challengeresponse"].flatMap(C.unhex), let dec2 = C.aes(enc2, key: key, encrypt: false),
              dec2.count >= 48 else { throw SunshineError.badReply("challengeresponse") }
        let serverResponse = dec2.prefix(32)
        let serverChallenge = dec2.subdata(in: 32..<48)

        // 3. Prove we hold our certificate: hash(serverChallenge + our cert signature + our secret).
        guard let ourSig = C.certSignature(identity.certPEM) else { throw SunshineError.pairing("Client certificate unreadable") }
        let clientSecret = C.random(16)
        let hash3 = C.sha256(serverChallenge + ourSig + clientSecret)
        let r3 = try await get(https: false, "pair", [dev, upd, ("serverchallengeresp", C.hex(C.aes(hash3, key: key, encrypt: true)!))])
        guard let secret = r3["pairingsecret"].flatMap(C.unhex), secret.count > 16 else { throw SunshineError.badReply("pairingsecret") }
        let serverSecret = secret.prefix(16)
        let serverSignature = secret.dropFirst(16)

        // 4. Check the host: its signature, and that it knew the same PIN.
        guard C.verify(Data(serverSecret), signature: Data(serverSignature), certPEM: serverCert) else {
            throw SunshineError.pairing("Host certificate is not valid")
        }
        guard let theirSig = C.certSignature(serverCert),
              C.sha256(challenge + theirSig + serverSecret) == serverResponse else {
            throw SunshineError.pairing("Incorrect PIN")
        }

        // 5. Send our signed secret.
        guard let signed = C.sign(clientSecret, keyPEM: identity.keyPEM) else { throw SunshineError.pairing("Signing failed") }
        let r5 = try await get(https: false, "pair", [dev, upd, ("clientpairingsecret", C.hex(clientSecret + signed))])
        guard r5["paired"] == "1" else { throw SunshineError.pairing("Host refused the pairing") }

        // 6. Final check over HTTPS with the certificate we just pinned.
        pinnedDER = C.certDER(serverCert)
        let r6 = try await get(https: true, "pair", [dev, upd, ("phrase", "pairchallenge")])
        guard r6["paired"] == "1" else { throw SunshineError.pairing("Host refused the pairing") }
        return serverCert
    }

    // MARK: after pairing (HTTPS)

    func serverInfo() async throws -> SunshineServerInfo {
        let x = try await get(https: host.paired, "serverinfo")
        return SunshineServerInfo(name: x["hostname"] ?? host.address, appVersion: x["appversion"] ?? "",
                                  gfeVersion: x["GfeVersion"] ?? "", codecSupport: Int(x["ServerCodecModeSupport"] ?? "") ?? 0,
                                  currentGame: Int(x["currentgame"] ?? "") ?? 0, paired: x["PairStatus"] == "1")
    }

    func apps() async throws -> [SunshineApp] {
        let x = try await get(https: true, "applist")
        var out: [SunshineApp] = []
        var title: String?
        for (tag, text) in x.items {
            if tag == "AppTitle" { title = text }
            if tag == "ID", let t = title, let id = Int(text) { out.append(SunshineApp(id: id, title: t)); title = nil }
        }
        return out
    }

    /// Starts (or resumes) an app. Blocks while the host starts it, so the timeout is long.
    func launch(app: SunshineApp, width: Int, height: Int, fps: Int, resume: Bool) async throws -> SunshineLaunch {
        let riKey = SunshineCrypto.random(16)
        let riKeyID = Int32(bitPattern: SunshineCrypto.random(4).withUnsafeBytes { $0.load(as: UInt32.self) }) & 0x7fffffff
        var q: [(String, String)] = [("appid", String(app.id)), ("mode", "\(width)x\(height)x\(fps)"),
                                     ("additionalStates", "1"), ("sops", "0"),
                                     ("rikey", SunshineCrypto.hex(riKey)), ("rikeyid", String(riKeyID)),
                                     ("localAudioPlayMode", "0"), ("surroundAudioInfo", String((0x3 << 16) | 2)),
                                     ("remoteControllersBitmap", "1"), ("gcmap", "1"), ("gcpersist", "0")]
        // Extra parameters Moonlight's core wants on the launch URL (starts with "&")
        for pair in String(cString: ml_launch_query()).split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            q.append((kv[0], kv.count > 1 ? kv[1] : ""))
        }
        let x = try await get(https: true, resume ? "resume" : "launch", q, timeout: 120)
        guard x["gamesession"] != "0", x["resume"] != "0" else { throw SunshineError.badReply("launch refused") }
        return SunshineLaunch(rtspURL: x["sessionUrl0"] ?? "", riKey: riKey, riKeyID: riKeyID)
    }

    func quit() async throws { _ = try await get(https: true, "cancel", timeout: 30) }

    // MARK: TLS

    private var pinnedDER: Data?

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            // Sunshine's certificate is self-signed: trust exactly the one pinned at pairing, nothing else.
            let pinned = pinnedDER ?? host.serverCertPEM.flatMap(SunshineCrypto.certDER)
            guard let trust = challenge.protectionSpace.serverTrust,
                  let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
                  let pinned, SecCertificateCopyData(leaf) as Data == pinned else {
                return completionHandler(.cancelAuthenticationChallenge, nil)
            }
            completionHandler(.useCredential, URLCredential(trust: trust))
        case NSURLAuthenticationMethodClientCertificate:
            guard let id = identity.secIdentity() else { return completionHandler(.cancelAuthenticationChallenge, nil) }
            completionHandler(.useCredential, URLCredential(identity: id, certificates: nil, persistence: .forSession))
        default:
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

/// Flat reader for GameStream's small XML replies: the root's status plus every (tag, text) in order.
struct GameStreamXML {
    private(set) var status = 0
    private(set) var statusMessage = ""
    private(set) var items: [(String, String)] = []

    init(_ data: Data) {
        let d = Delegate()
        let p = XMLParser(data: data)
        p.delegate = d
        p.parse()
        status = d.status
        statusMessage = d.statusMessage
        items = d.items
    }

    subscript(tag: String) -> String? { items.first { $0.0 == tag }?.1 }

    private final class Delegate: NSObject, XMLParserDelegate {
        var status = 0, statusMessage = "", items: [(String, String)] = [], text = ""
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if name == "root" {
                status = Int(attributes["status_code"] ?? "") ?? 0
                statusMessage = attributes["status_message"] ?? ""
            }
            text = ""
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name != "root" { items.append((name, text.trimmingCharacters(in: .whitespacesAndNewlines))) }
            text = ""
        }
    }
}
