import Foundation

/// One-tap quality levels. `advanced` = the user's own resolution and bitrate.
enum FidelityPreset: String, Codable, CaseIterable, Identifiable {
    case longDistance, basic, normal, high, ultra, advanced
    var id: String { rawValue }
    var title: String {
        switch self {
        case .longDistance: return "Best for Long Distance"
        case .advanced: return "Advanced"
        default: return rawValue.capitalized + " Quality"
        }
    }
    /// Resolution and bitrate (kbps) for each level. Tuned lower than LAN apps: our main use is Canada to India.
    var values: (Resolution, Int)? {
        switch self {
        case .longDistance: return (.p1080, 15000)
        case .basic: return (.p540, 6000)
        case .normal: return (.p720, 10000)
        case .high: return (.p1080, 15000)
        case .ultra: return (.p1080, 30000)
        case .advanced: return nil
        }
    }
    var summary: String {
        guard let v = values else { return "Manual control" }
        if self == .longDistance { return "1080p60 · 15 Mbps · HEVC · Low latency · 100 ms audio buffer" }
        return "\(v.0.title) · ~\(v.1 / 1000) Mbps"
    }
}

enum Resolution: Int, Codable, CaseIterable, Identifiable {
    case p360 = 360, p540 = 540, p720 = 720, p1080 = 1080
    var id: Int { rawValue }
    var title: String { "\(rawValue)p" }
    var height: Int { rawValue }
    var width: Int { rawValue * 16 / 9 }
    /// The console's own suggested bitrate for this size (same numbers libchiaki uses by default).
    var recommendedKbps: Int {
        switch self {
        case .p360: return 2000
        case .p540: return 6000
        case .p720: return 10000
        case .p1080: return 15000
        }
    }
}

/// How much buffering to trade for delay. Lower = less delay, more sensitive to network hiccups.
enum LatencyMode: String, Codable, CaseIterable, Identifiable {
    case competition, ultraLow, low, normal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .competition: return "Competition"
        case .ultraLow: return "Ultra Low"
        case .low: return "Low"
        case .normal: return "Normal"
        }
    }
    /// Audio jitter buffer: start playing at `target` ms, skip ahead above `max` ms.
    var audioBuffer: (target: Double, max: Double) {
        switch self {
        case .competition: return (30, 80)
        case .ultraLow: return (45, 110)
        case .low: return (60, 160)
        case .normal: return (100, 260)
        }
    }
    /// Packet loss at which libchiaki starts lowering quality to protect smoothness.
    var packetLossMax: Double {
        switch self {
        case .competition: return 0.03
        case .ultraLow: return 0.04
        case .low: return 0.05
        case .normal: return 0.08
        }
    }
    var summary: String {
        switch self {
        case .competition: return "Smallest buffers. Needs a steady connection."
        case .ultraLow: return "Very small buffers, a little more tolerance."
        case .low: return "Low latency. Good for most connections."
        case .normal: return "Bigger buffers for long-distance or shaky links."
        }
    }
}

enum BitrateMode: String, Codable, CaseIterable, Identifiable {
    case auto, manual
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var summary: String {
        self == .auto ? "Recommended bitrate for the resolution and frame rate." : "Uses exact bitrate, no adaptation."
    }
}

/// Audio jitter buffer size. `auto` follows the latency mode.
enum AudioBufferSize: Int, Codable, CaseIterable, Identifiable {
    case auto = 0, ms50 = 50, ms100 = 100, ms200 = 200, ms400 = 400, ms800 = 800, ms1200 = 1200, ms1600 = 1600
    var id: Int { rawValue }
    var title: String { self == .auto ? "Auto (from latency mode)" : "\(rawValue * 48) samples (\(rawValue) ms)" }
}

/// How the picture fills the screen.
enum ViewMode: String, Codable, CaseIterable, Identifiable {
    case normal, zoom, stretch
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var summary: String {
        switch self {
        case .normal: return "Letterbox. Keeps the shape with black bars."
        case .zoom: return "Fills the screen, edges cropped."
        case .stretch: return "Fills the screen, picture stretched."
        }
    }
}

enum VibrationStrength: String, Codable, CaseIterable, Identifiable {
    case off, low, medium, high
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var scale: Float {
        switch self {
        case .off: return 0
        case .low: return 0.4
        case .medium: return 0.7
        case .high: return 1
        }
    }
}

/// What a button chord does. Handy on controllers without a PS or touchpad button.
enum ChordAction: String, Codable, CaseIterable, Identifiable {
    case none, psButton, overlay, touchpadLeft, touchpadRight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "Nothing"
        case .psButton: return "PS Button"
        case .overlay: return "Stream Overlay"
        case .touchpadLeft: return "Touchpad (Left)"
        case .touchpadRight: return "Touchpad (Right)"
        }
    }
}

/// User-chosen stream settings. Decoding fills in defaults for anything missing,
/// so an app update never wipes what the user set.
struct StreamSettings: Codable, Equatable {
    // video
    var preset: FidelityPreset = .longDistance
    var resolution: Resolution = .p1080
    var fps = 60
    var bitrateMode: BitrateMode = .manual
    var manualKbps = 15000
    var hevc = true
    var view: ViewMode = .normal
    // latency + audio
    var latency: LatencyMode = .low
    var audioBuffer: AudioBufferSize = .ms100
    // controller
    var vibration: VibrationStrength = .medium
    var chordL3Options: ChordAction = .psButton
    var chordR3Share: ChordAction = .overlay
    var chordL3Share: ChordAction = .touchpadLeft
    var chordR3Options: ChordAction = .touchpadRight
    // PS Cloud (Sony's servers, so no long-distance limits from India)
    var cloudResolution = 1080        // 720 or 1080
    var cloudBitrateKbps = 20000
    // tools
    var performanceOverlay = true   // on while we tune the first streams
    var debugLog = false

    init() {}

    var width: Int { resolution.width }
    var height: Int { resolution.height }
    var bitrateKbps: Int { bitrateMode == .auto ? resolution.recommendedKbps : manualKbps }
    var packetLossMax: Double { latency.packetLossMax }
    var audioBufferMs: (target: Double, max: Double) {
        audioBuffer == .auto ? latency.audioBuffer : (Double(audioBuffer.rawValue), Double(audioBuffer.rawValue) * 2.5)
    }

    /// Picks a preset. Advanced keeps the current values and shows the manual controls.
    mutating func apply(_ p: FidelityPreset) {
        preset = p
        guard let (res, kbps) = p.values else { return }
        resolution = res
        fps = 60
        bitrateMode = .manual
        manualKbps = kbps
        if p == .longDistance {
            // Tuned for Canada <-> India: full 1080p60 at a bitrate the route can carry,
            // HEVC for quality per Mbps, Low latency, and a 100 ms audio buffer so ~250 ms RTT jitter doesn't crackle.
            hevc = true
            latency = .low
            audioBuffer = .ms100
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = StreamSettings()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        preset = v(.preset, d.preset); resolution = v(.resolution, d.resolution); fps = v(.fps, d.fps)
        bitrateMode = v(.bitrateMode, d.bitrateMode); manualKbps = v(.manualKbps, d.manualKbps)
        hevc = v(.hevc, d.hevc); view = v(.view, d.view)
        latency = v(.latency, d.latency); audioBuffer = v(.audioBuffer, d.audioBuffer)
        vibration = v(.vibration, d.vibration)
        chordL3Options = v(.chordL3Options, d.chordL3Options); chordR3Share = v(.chordR3Share, d.chordR3Share)
        chordL3Share = v(.chordL3Share, d.chordL3Share); chordR3Options = v(.chordR3Options, d.chordR3Options)
        cloudResolution = v(.cloudResolution, d.cloudResolution); cloudBitrateKbps = v(.cloudBitrateKbps, d.cloudBitrateKbps)
        performanceOverlay = v(.performanceOverlay, d.performanceOverlay); debugLog = v(.debugLog, d.debugLog)
    }

    static let key = "stream-settings"
    static func load() -> StreamSettings {
        guard let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(Self.self, from: d) else { return .init() }
        return s
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
    static func reset() { UserDefaults.standard.removeObject(forKey: key) }
}
