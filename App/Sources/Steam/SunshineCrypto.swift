import Foundation

/// Swift wrappers over App/Native/ml_crypto.c (OpenSSL). Used only for Sunshine pairing.
enum SunshineCrypto {
    static func random(_ n: Int) -> Data {
        var d = Data(count: n)
        _ = d.withUnsafeMutableBytes { ml_random($0.baseAddress!.assumingMemoryBound(to: UInt8.self), n) }
        return d
    }

    static func sha256(_ data: Data) -> Data {
        var out = Data(count: 32)
        data.withUnsafeBytes { inp in
            out.withUnsafeMutableBytes { ml_sha256(inp.baseAddress?.assumingMemoryBound(to: UInt8.self), data.count,
                                                    $0.baseAddress!.assumingMemoryBound(to: UInt8.self)) }
        }
        return out
    }

    /// Pairing key: first 16 bytes of SHA-256(salt || PIN).
    static func pairingKey(salt: Data, pin: String) -> Data {
        sha256(salt + Data(pin.utf8)).prefix(16)
    }

    /// AES-128-ECB, no padding (input is always a multiple of 16 in the pairing protocol).
    static func aes(_ data: Data, key: Data, encrypt: Bool) -> Data? {
        guard key.count == 16, data.count % 16 == 0 else { return nil }
        var out = Data(count: data.count)
        let rc = key.withUnsafeBytes { k in
            data.withUnsafeBytes { i in
                out.withUnsafeMutableBytes { o in
                    ml_aes128_ecb(k.baseAddress!.assumingMemoryBound(to: UInt8.self),
                                  i.baseAddress!.assumingMemoryBound(to: UInt8.self), data.count,
                                  o.baseAddress!.assumingMemoryBound(to: UInt8.self), encrypt)
                }
            }
        }
        return rc == 0 ? out : nil
    }

    static func sign(_ data: Data, keyPEM: String) -> Data? {
        var sig = Data(count: 1024)
        var len = sig.count
        let rc = data.withUnsafeBytes { d in
            sig.withUnsafeMutableBytes { s in
                ml_sign_sha256(keyPEM, d.baseAddress!.assumingMemoryBound(to: UInt8.self), data.count,
                               s.baseAddress!.assumingMemoryBound(to: UInt8.self), &len)
            }
        }
        return rc == 0 ? sig.prefix(len) : nil
    }

    static func verify(_ data: Data, signature: Data, certPEM: String) -> Bool {
        data.withUnsafeBytes { d in
            signature.withUnsafeBytes { s in
                ml_verify_sha256(certPEM, d.baseAddress!.assumingMemoryBound(to: UInt8.self), data.count,
                                 s.baseAddress!.assumingMemoryBound(to: UInt8.self), signature.count) == 0
            }
        }
    }

    /// The signature bytes stored inside a certificate (part of the pairing hashes).
    static func certSignature(_ certPEM: String) -> Data? {
        var out = Data(count: 1024)
        var len = out.count
        let rc = out.withUnsafeMutableBytes { ml_cert_signature(certPEM, $0.baseAddress!.assumingMemoryBound(to: UInt8.self), &len) }
        return rc == 0 ? out.prefix(len) : nil
    }

    static func certDER(_ certPEM: String) -> Data? {
        var der: UnsafeMutablePointer<UInt8>?
        var len = 0
        guard ml_cert_der(certPEM, &der, &len) == 0, let der else { return nil }
        defer { free(der) }
        return Data(bytes: der, count: len)
    }

    static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

    static func unhex(_ s: String) -> Data? {
        var out = Data(capacity: s.count / 2)
        var i = s.startIndex
        while i < s.endIndex {
            guard let j = s.index(i, offsetBy: 2, limitedBy: s.endIndex), let b = UInt8(s[i..<j], radix: 16) else { return nil }
            out.append(b)
            i = j
        }
        return out
    }
}

/// This iPad's client certificate for Sunshine. Kept only in the Keychain, never logged.
struct SunshineIdentity: Codable {
    let uniqueID: String
    let certPEM: String
    let keyPEM: String
    let p12: Data

    private static let key = "sunshine-identity"

    static func loadOrCreate() -> SunshineIdentity? {
        if let id = Keychain.load(SunshineIdentity.self, key: key) { return id }
        guard let id = make() else { return nil }
        Keychain.save(id, key: key)
        return id
    }

    /// A fresh RSA-2048 key and self-signed certificate (not saved).
    static func make() -> SunshineIdentity? {
        var cert: UnsafeMutablePointer<CChar>?, pkey: UnsafeMutablePointer<CChar>?
        var p12: UnsafeMutablePointer<UInt8>?
        var p12Len = 0
        guard ml_make_identity(&cert, &pkey, &p12, &p12Len) == 0, let cert, let pkey, let p12 else { return nil }
        defer { free(cert); free(pkey); free(p12) }
        return SunshineIdentity(uniqueID: SunshineCrypto.hex(SunshineCrypto.random(8)),
                                certPEM: String(cString: cert), keyPEM: String(cString: pkey),
                                p12: Data(bytes: p12, count: p12Len))
    }

    /// The identity iOS presents when Sunshine asks for our client certificate (mutual TLS).
    func secIdentity() -> SecIdentity? {
        var items: CFArray?
        let opts = [kSecImportExportPassphrase as String: ML_P12_PASSWORD]
        guard SecPKCS12Import(p12 as CFData, opts as CFDictionary, &items) == errSecSuccess,
              let first = (items as? [[String: Any]])?.first,
              let ref = first[kSecImportItemIdentity as String] else { return nil }
        return (ref as! SecIdentity)
    }
}
