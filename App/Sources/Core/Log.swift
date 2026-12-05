import Foundation

/// App + libchiaki log. Kept in memory for the in-app log screen and written to
/// Documents/Logs/<date>.log, which the Windows "Apple Devices" app can copy off the iPad
/// (UIFileSharingEnabled), so a remote test can be debugged on the laptop.
/// Every line goes through `redact` first: PSN tokens and keys never reach memory or disk.
final class Log: @unchecked Sendable {
    enum Level: Int {
        case error = 1, warning = 2, info = 4, verbose = 8, debug = 16

        var letter: String {
            switch self {
            case .error: return "E"
            case .warning: return "W"
            case .info: return "I"
            case .verbose: return "V"
            case .debug: return "D"
            }
        }

        init(chiaki: Int32) { self = Level(rawValue: Int(chiaki)) ?? .info }
    }

    static let shared = Log()

    private let queue = DispatchQueue(label: "log")
    private var lines: [String] = []
    private let maxLines = 2000
    private var handle: FileHandle?
    private let start = Date()
    let fileURL: URL?

    private init() {
        let fm = FileManager.default
        let dir = fm.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent("Logs")
        if let dir {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            Self.keepNewest(10, in: dir)
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let url = dir.appendingPathComponent("\(f.string(from: Date())).log")
            fm.createFile(atPath: url.path, contents: nil)
            handle = try? FileHandle(forWritingTo: url)
            fileURL = url
        } else {
            fileURL = nil
        }
    }

    func write(_ level: Level, _ message: String) {
        let t = String(format: "%8.3f", Date().timeIntervalSince(start))
        queue.async {
            let line = "\(t) [\(level.letter)] \(Self.redact(message, secrets: self.secrets))"
            self.lines.append(line)
            if self.lines.count > self.maxLines { self.lines.removeFirst(self.lines.count - self.maxLines) }
            self.handle?.write(Data((line + "\n").utf8))
        }
    }

    func snapshot() -> [String] { queue.sync { lines } }

    // MARK: - keeping secrets out of logs

    private var secrets: [String] = []

    /// Exact strings (PSN tokens) that must never appear in the log.
    func addSecret(_ s: String) {
        guard s.count >= 8 else { return }
        queue.async { if !self.secrets.contains(s) { self.secrets.append(s) } }
    }

    private static let patterns: [(NSRegularExpression, String)] = [
        // Authorization headers
        (#"(?i)(bearer|basic)\s+[A-Za-z0-9._~+/=-]{8,}"#, "$1 <redacted>"),
        // key=value / key: value secrets
        (#"(?i)(rp-registkey|rp-auth|access_token|refresh_token|npsso|code|token|password|secret)(["']?\s*[:=]\s*["']?)[A-Za-z0-9._~+/=-]{6,}"#, "$1$2<redacted>"),
        // long hex: registration keys, console ids
        (#"[0-9a-fA-F]{32,}"#, "<hex>"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    static func redact(_ message: String, secrets: [String]) -> String {
        var out = message
        for s in secrets where out.contains(s) { out = out.replacingOccurrences(of: s, with: "<redacted>") }
        for (re, template) in patterns {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: template)
        }
        return out
    }

    private static func keepNewest(_ n: Int, in dir: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        let logs = files.filter { $0.pathExtension == "log" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in logs.dropFirst(n - 1) { try? fm.removeItem(at: old) }
    }
}
