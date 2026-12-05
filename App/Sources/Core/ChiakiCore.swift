import Foundation

/// One-time setup of libchiaki and small helpers around its C API.
enum ChiakiCore {
    /// Must run once before any other libchiaki call. Safe to call again.
    static func initialize() -> Result<Void, ChiakiError> {
        pointOpenSSLAtBundledCAs()
        let code = rp_lib_init()
        return code == 0 ? .success(()) : .failure(ChiakiError(code))
    }

    /// Fills `count` bytes from libchiaki's crypto random source (OpenSSL).
    static func secureRandom(count: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count)
        return rp_random_bytes(&bytes, count) == 0 ? bytes : nil
    }

    static func base64(_ bytes: [UInt8]) -> String? {
        var out = [CChar](repeating: 0, count: bytes.count * 2 + 8)
        guard rp_base64_encode(bytes, bytes.count, &out, out.count) == 0 else { return nil }
        return String(cString: out)
    }

    /// A new random client id for the PSN login (libchiaki's format).
    static func newClientDUID() -> String? {
        var out = [CChar](repeating: 0, count: 64)
        guard rp_generate_client_duid(&out, out.count) == 0 else { return nil }
        return String(cString: out)
    }

    /// iOS gives OpenSSL no system certificate store. libchiaki talks HTTPS to PSN through curl+OpenSSL,
    /// so point OpenSSL at the Mozilla CA list shipped in the app (curl is built with CA fallback).
    private static func pointOpenSSLAtBundledCAs() {
        if let path = Bundle.main.path(forResource: "cacert", ofType: "pem") {
            setenv("SSL_CERT_FILE", path, 1)
        } else {
            Log.shared.write(.warning, "cacert.pem missing from the app: PSN HTTPS will fail")
        }
    }
}

/// A libchiaki error code with its readable text.
struct ChiakiError: Error, CustomStringConvertible {
    let code: Int32
    init(_ code: Int32) { self.code = code }
    var description: String { String(cString: rp_error_string(code)) }
}
