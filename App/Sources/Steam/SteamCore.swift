import Foundation

/// Entry point to the Moonlight-based Steam / Sunshine streaming code (App/Native/ml_*.c).
enum SteamCore {
    /// 0 when Moonlight, Opus and OpenSSL are all linked and callable.
    static func probe() -> Int32 { ml_probe() }
}
