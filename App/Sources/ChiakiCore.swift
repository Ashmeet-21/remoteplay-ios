import CChiaki

/// One-time setup of libchiaki and small helpers around its C API.
enum ChiakiCore {
    /// Must run once before any other libchiaki call. Safe to call again.
    static func initialize() -> Result<Void, ChiakiError> {
        let code = chiaki_lib_init()
        return code == CHIAKI_ERR_SUCCESS ? .success(()) : .failure(ChiakiError(code))
    }

    /// Fills `count` bytes from libchiaki's crypto random source (OpenSSL).
    static func secureRandom(count: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count)
        let code = chiaki_random_bytes_crypt(&bytes, count)
        return code == CHIAKI_ERR_SUCCESS ? bytes : nil
    }
}

/// A libchiaki error code with its readable text.
struct ChiakiError: Error, CustomStringConvertible {
    let code: ChiakiErrorCode
    init(_ code: ChiakiErrorCode) { self.code = code }
    var description: String { String(cString: chiaki_error_string(code)) }
}
