import Foundation

/// When to retry after a stream drops. Pure logic so it can be unit tested.
enum ReconnectPolicy {
    static let delays: [Double] = [2, 5, 10]
    static var maxAttempts: Int { delays.count }

    /// Seconds to wait before retry number `attempt` (0-based), or nil to give up.
    /// A session that never streamed (bad settings, console off) is not retried in a loop.
    static func delay(attempt: Int, everStreamed: Bool) -> Double? {
        guard everStreamed, attempt >= 0, attempt < delays.count else { return nil }
        return delays[attempt]
    }
}
