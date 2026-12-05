import Foundation
import Combine

/// One-tap quality levels. `custom` keeps whatever the user set by hand.
enum FidelityPreset: String, Codable, CaseIterable, Identifiable {
    case basic, normal, high, ultra, custom
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// (width, height, fps, kbps, hevc)
    var values: (Int, Int, Int, Int, Bool)? {
        switch self {
        case .basic: return (1280, 720, 30, 5000, true)
        case .normal: return (1280, 720, 60, 10000, true)
        case .high: return (1920, 1080, 60, 15000, true)
        case .ultra: return (1920, 1080, 60, 30000, true)
        case .custom: return nil
        }
    }
    var summary: String {
        guard let v = values else { return "Your own resolution, frame rate and bitrate" }
        return "\(v.1)p · \(v.2) fps · \(v.3 / 1000) Mbps"
    }
}

/// How much buffering to trade for delay. Lower = less delay, more sensitive to network hiccups.
enum LatencyMode: String, Codable, CaseIterable, Identifiable {
    case competition, ultraLow, low, balanced
    var id: String { rawValue }
    var title: String {
        switch self {
        case .competition: return "Competition"
        case .ultraLow: return "Ultra-low"
        case .low: return "Low"
        case .balanced: return "Balanced"
        }
    }
    /// Audio jitter buffer: start playing at `target` ms, skip ahead above `max` ms.
    var audioBuffer: (target: Double, max: Double) {
        switch self {
        case .competition: return (30, 80)
        case .ultraLow: return (45, 110)
        case .low: return (60, 160)
        case .balanced: return (100, 260)
        }
    }
    /// Packet loss at which libchiaki starts lowering quality to protect smoothness.
    var packetLossMax: Double {
        switch self {
        case .competition: return 0.03
        case .ultraLow: return 0.04
        case .low: return 0.05
        case .balanced: return 0.08
        }
    }
    var summary: String {
        switch self {
        case .competition: return "Smallest buffer. Best on a steady connection."
        case .ultraLow: return "Very small buffer, a little more tolerance."
        case .low: return "Default. Good for most connections."
        case .balanced: return "Bigger buffer for long-distance or shaky links."
        }
    }
}

/// How the picture fills the screen.
enum ViewMode: String, Codable, CaseIterable, Identifiable {
    case fit, stretch, zoom
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var summary: String {
        switch self {
        case .fit: return "Whole picture, black bars if the shape differs"
        case .stretch: return "Fill the screen, picture stretched"
        case .zoom: return "Fill the screen, edges cropped"
        }
    }
}

/// User-chosen stream settings.
struct StreamSettings: Codable, Equatable {
    var preset: FidelityPreset = .high
    var width = 1920, height = 1080, fps = 60
    var bitrateKbps = 15000
    var hevc = true
    var latency: LatencyMode = .low
    var view: ViewMode = .fit
    var debugLog = false

    var packetLossMax: Double { latency.packetLossMax }

    /// Sets resolution/fps/bitrate/codec from a preset (custom leaves them alone).
    mutating func apply(_ p: FidelityPreset) {
        preset = p
        if let v = p.values { (width, height, fps, bitrateKbps, hevc) = v }
    }

    static let key = "stream-settings"
    static func load() -> StreamSettings {
        guard let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(Self.self, from: d) else { return .init() }
        return s
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// Live numbers for the overlay, refreshed once a second.
struct StreamStats: Equatable {
    var fps = 0.0, videoMbps = 0.0, measuredMbps = 0.0
    var rttMs = 0.0, packetLoss = 0.0
    var framesLost = 0, audioBufferMs = 0.0, audioUnderruns = 0
}

/// One streaming session with one console. Owns the C session and the video/audio/input pieces.
@MainActor
final class StreamSession: ObservableObject {
    enum Phase: Equatable { case idle, signalling, punching, starting, streaming, ended(String) }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var stats = StreamStats()
    private(set) var everStreamed = false
    private(set) var userStopped = false

    let console: RPConsoleInfo
    let settings: StreamSettings
    let video: VideoRenderer
    private var audio: AudioPlayer?
    private let input = GamepadInput()
    private var handle: OpaquePointer?   // RPSession*
    private var box: Unmanaged<CallbackBox>?
    private var statsTimer: Timer?
    private var connectRunning = false   // the background connect step still uses the C session

    init(console: RPConsoleInfo, settings: StreamSettings) {
        self.console = console
        self.settings = settings
        self.video = VideoRenderer(hevc: settings.hevc && console.ps5)
        video.setView(settings.view)
    }

    func start(account: PSNAccount) {
        guard phase == .idle else { return }
        phase = .signalling
        let cbBox = CallbackBox(owner: self)
        let unmanaged = Unmanaged.passRetained(cbBox)
        box = unmanaged
        let ctx = unmanaged.toOpaque()

        var cfg = RPConfig()
        cfg.ps5 = console.ps5
        cfg.width = UInt32(settings.width); cfg.height = UInt32(settings.height)
        cfg.fps = UInt32(settings.fps); cfg.bitrate_kbps = UInt32(settings.bitrateKbps)
        cfg.codec = settings.hevc ? RP_CODEC_H265 : RP_CODEC_H264
        cfg.packet_loss_max = settings.packetLossMax
        cfg.log_debug = settings.debugLog
        withUnsafeMutableBytes(of: &cfg.account_id) { dst in
            for (i, b) in account.accountID.prefix(dst.count).enumerated() { dst[i] = b }
        }
        var cbs = RPCallbacks()
        cbs.user = ctx
        cbs.log = { user, level, msg in
            guard let msg else { return }
            Log.shared.write(Log.Level(chiaki: level), String(cString: msg))
        }
        cbs.event = { user, ev in
            guard let user, let ev else { return }
            Unmanaged<CallbackBox>.fromOpaque(user).takeUnretainedValue().event(ev.pointee)
        }
        cbs.video = { user, buf, size, lost, _ in
            guard let user, let buf else { return true }
            return Unmanaged<CallbackBox>.fromOpaque(user).takeUnretainedValue()
                .video.push(UnsafeRawBufferPointer(start: buf, count: size), framesLost: lost)
        }
        cbs.audio_format = { user, channels, rate in
            guard let user else { return }
            Unmanaged<CallbackBox>.fromOpaque(user).takeUnretainedValue().audioFormat(channels: Int(channels), rate: Double(rate))
        }
        cbs.audio = { user, pcm, frames in
            guard let user, let pcm else { return }
            Unmanaged<CallbackBox>.fromOpaque(user).takeUnretainedValue().audio?.push(pcm, frames: frames)
        }

        let token = account.accessToken
        let duid = console.duid
        Log.shared.write(.info, "connecting to \(console.name) over PSN: \(settings.width)x\(settings.height)@\(settings.fps) \(settings.bitrateKbps) kbps \(settings.hevc ? "HEVC" : "H.264")")
        connectRunning = true
        Task.detached(priority: .userInitiated) { [weak self] in
            var err: Int32 = 0
            let s: OpaquePointer? = token.withCString { t in
                duid.withCString { d in
                    var c = cfg
                    c.psn_token = t
                    c.duid_hex = d
                    return rp_session_create(&c, cbs, &err) // copies what it needs
                }
            }
            guard let s else {
                await self?.connectFinished(nil, error: "Could not set up the session: \(ChiakiError(err))")
                return
            }
            await self?.setHandle(s)
            await self?.setPhase(.punching)
            var failure: String?
            let connectErr = rp_session_connect(s)
            if connectErr != 0 {
                failure = "Could not reach the console over PSN: \(ChiakiError(connectErr))"
            } else if await self?.isEnded == false {
                await self?.setPhase(.starting)
                let startErr = rp_session_start(s)
                if startErr != 0 { failure = "Session start failed: \(ChiakiError(startErr))" }
            }
            if let self { await self.connectFinished(s, error: failure) } else { rp_session_destroy(s) }
        }
    }

    func stop() {
        userStopped = true
        if case .ended = phase {} else { end("Stopped") }
    }

    // MARK: - internals

    private func setHandle(_ h: OpaquePointer) { handle = h }
    private func setPhase(_ p: Phase) { if case .ended = phase { return }; phase = p }
    private var isEnded: Bool { if case .ended = phase { return true }; return false }

    /// The background connect step is done with the C session: now it may be freed.
    private func connectFinished(_ s: OpaquePointer?, error: String?) {
        connectRunning = false
        if isEnded { destroyNative() }       // closed while connecting: free it now
        else if let error { end(error) }    // end() frees it (connect no longer running)
    }

    fileprivate func connected() {
        phase = .streaming
        everStreamed = true
        input.onChange = { [weak self] pad in self?.send(pad) }
        input.onTouchpad = { [weak self] finger, down, x, y in self?.touch(finger: finger, down: down, x: x, y: y) }
        input.start()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshStats() }
        }
    }

    func send(_ pad: RPPad) {
        guard let handle else { return }
        var p = pad
        rp_session_set_pad(handle, &p)
    }

    /// x, y in -1...1 (Apple's touchpad axes) -> console touchpad pixels.
    func touch(finger: Int, down: Bool, x: Float, y: Float) {
        guard let handle else { return }
        let px = UInt16(clamping: Int((x + 1) / 2 * 1919))
        let py = UInt16(clamping: Int((1 - (y + 1) / 2) * 1079))
        rp_session_touch(handle, Int32(finger), down, px, py)
    }

    private func refreshStats() {
        guard let handle else { return }
        let c = rp_session_stats(handle)
        let v = video.takeStats()
        stats = StreamStats(fps: Double(v.frames), videoMbps: Double(v.bytes) * 8 / 1_000_000,
                            measuredMbps: c.measured_mbps, rttMs: c.rtt_ms, packetLoss: c.packet_loss,
                            framesLost: stats.framesLost + v.dropped,
                            audioBufferMs: audio?.bufferedMs ?? 0, audioUnderruns: audio?.underruns ?? 0)
        Log.shared.write(.info, String(format: "stats fps %.0f video %.1f Mbps rtt %.0f ms loss %.1f%% lost %d audio %.0f ms",
                                       stats.fps, stats.videoMbps, stats.rttMs, stats.packetLoss * 100, stats.framesLost, stats.audioBufferMs))
    }

    fileprivate func audioFormat(channels: Int, rate: Double) {
        audio?.stop()
        let buf = settings.latency.audioBuffer
        let a = AudioPlayer(channels: channels, rate: rate, targetMs: buf.target, maxMs: buf.max)
        a.start()
        audio = a
        box?.takeUnretainedValue().audio = a
        Log.shared.write(.info, "audio: \(channels) ch \(Int(rate)) Hz")
    }

    fileprivate func end(_ reason: String) {
        if case .ended = phase { return }
        phase = .ended(reason)
        Log.shared.write(.info, "session ended: \(reason)")
        statsTimer?.invalidate()
        input.stop()
        audio?.stop()
        if connectRunning {
            // Still connecting on another thread: make it give up; it frees the session when it returns
            if let h = handle { rp_session_cancel_connect(h) }
        } else {
            destroyNative()
        }
    }

    private func destroyNative() {
        let h = handle
        handle = nil
        let b = box
        box = nil
        // Joining libchiaki's threads can block: never on the main thread
        Task.detached {
            if let h { rp_session_destroy(h) }
            b?.release()
        }
    }
}

/// What libchiaki's C callbacks point at. Video and audio are touched from libchiaki's threads,
/// so they are plain references here rather than @MainActor state.
private final class CallbackBox: @unchecked Sendable {
    weak var owner: StreamSession?
    let video: VideoRenderer
    private let audioLock = NSLock()
    private var _audio: AudioPlayer?
    /// Swapped on the main thread, used on libchiaki's audio thread: guarded by a lock.
    var audio: AudioPlayer? {
        get { audioLock.lock(); defer { audioLock.unlock() }; return _audio }
        set { audioLock.lock(); _audio = newValue; audioLock.unlock() }
    }

    @MainActor init(owner: StreamSession) {
        self.owner = owner
        self.video = owner.video
    }

    func event(_ e: RPEvent) {
        let type = e.type, code = e.code, flag = e.flag
        let text = e.text.map { String(cString: $0) } ?? ""
        Task { @MainActor [weak owner] in
            guard let owner else { return }
            switch type {
            case RP_EVENT_CONNECTED: owner.connected()
            case RP_EVENT_HOLEPUNCH: Log.shared.write(.info, "data hole punch \(flag ? "done" : "started")")
            case RP_EVENT_QUIT: owner.end(code == 1 ? "Stopped" : "Disconnected: \(text)")
            case RP_EVENT_FEC_FAILURE: Log.shared.write(.warning, "video frame lost beyond repair, keyframe requested: \(flag)")
            default: break // rumble, LED, triggers: phase 6
            }
        }
    }

    func audioFormat(channels: Int, rate: Double) {
        Task { @MainActor [weak owner] in owner?.audioFormat(channels: channels, rate: rate) }
    }
}
