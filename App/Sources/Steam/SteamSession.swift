import Foundation
import QuartzCore

/// Live numbers for the Steam overlay. Timings are averages over the last second, in milliseconds.
struct SteamStats: Equatable {
    var fps = 0.0, videoMbps = 0.0
    var rttMs = 0.0, rttVarianceMs = 0.0
    var framesDropped = 0            // total since start: frames the renderer could not show
    var receiveMs = 0.0              // first to last packet of a frame (network)
    var queueMs = 0.0                // waiting in Moonlight's queue before we got it
    var hostMs = 0.0                 // Sunshine's capture + encode time (0 if not reported)
    var submitMs = 0.0               // our side: Annex B -> sample -> handed to the hardware decoder
    var audioBufferMs = 0.0
    var poorConnection = false
}

/// Moonlight button flags for a PlayStation-layout pad (RPPad bits from GamepadInput).
enum SteamInput {
    static func buttons(_ rp: UInt32) -> Int32 {
        let map: [(UInt32, Int32)] = [
            (1 << 0, 0x1000), (1 << 1, 0x2000), (1 << 2, 0x4000), (1 << 3, 0x8000), // cross circle square triangle -> A B X Y
            (1 << 4, 0x0004), (1 << 5, 0x0008), (1 << 6, 0x0001), (1 << 7, 0x0002), // left right up down
            (1 << 8, 0x0100), (1 << 9, 0x0200), (1 << 10, 0x0040), (1 << 11, 0x0080), // L1 R1 L3 R3
            (1 << 12, 0x0010), (1 << 13, 0x0020), (1 << 14, 0x100000), (1 << 15, 0x0400), // options share touchpad PS
        ]
        return map.reduce(0) { rp & $1.0 != 0 ? $0 | $1.1 : $0 }
    }
    /// RPPad sticks are down-positive (PlayStation); Moonlight wants up-positive.
    static func flipY(_ v: Int16) -> Int16 { v == .min ? .max : -v }
}

/// One Steam / Sunshine stream. Separate from StreamSession (PS5) and from libchiaki.
@MainActor
final class SteamSession: ObservableObject {
    enum Phase: Equatable { case idle, launching, connecting(String), streaming, ended(String) }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var stats = SteamStats()
    @Published private(set) var video: VideoRenderer?   // made once the codec is known
    @Published private(set) var overlayToggles = 0

    let host: SunshineHost
    let app: SunshineApp
    let settings: StreamSettings
    private let client: SunshineClient
    private var audio: AudioPlayer?
    private let input = GamepadInput()
    private var box: Unmanaged<SteamCallbackBox>?
    private var strings: [UnsafeMutablePointer<CChar>] = []   // C strings Moonlight reads while connected
    private var statsTimer: Timer?
    private var starting = false     // ml_start is running on a background thread
    private var native = false       // connected: ml_stop is still owed
    private var lastStageError = ""

    // Prototype defaults (first milestone): 1080p60, HEVC when the host supports it.
    static let width = 1920, height = 1080, fps = 60, bitrateKbps = 20000

    init(host: SunshineHost, app: SunshineApp, settings: StreamSettings, client: SunshineClient) {
        self.host = host
        self.app = app
        self.settings = settings
        self.client = client
    }

    func start() {
        guard phase == .idle else { return }
        phase = .launching
        Task {
            do {
                let info = try await client.serverInfo()
                let launch = try await client.launch(app: app, width: Self.width, height: Self.height, fps: Self.fps,
                                                     resume: info.currentGame == app.id)
                guard phase == .launching else { return } // closed while the host was starting the app
                connect(info, launch)
            } catch {
                end(error.localizedDescription)
            }
        }
    }

    /// Stops streaming; `quitApp` also closes the app on the PC.
    func stop(quitApp: Bool) {
        end("Stopped")
        if quitApp { let c = client; Task { try? await c.quit() } }
    }

    private func connect(_ info: SunshineServerInfo, _ launch: SunshineLaunch) {
        let hevc = settings.hevc && (info.codecSupport & 0x100) != 0 // SCM_HEVC
        let v = VideoRenderer(hevc: hevc)
        v.setView(settings.view)
        video = v
        let b = Unmanaged.passRetained(SteamCallbackBox(owner: self, video: v))
        box = b

        func c(_ s: String) -> UnsafePointer<CChar> { let p = strdup(s)!; strings.append(p); return UnsafePointer(p) }
        var cfg = MLConfig()
        cfg.address = c(host.address)
        cfg.app_version = c(info.appVersion)
        cfg.gfe_version = c(info.gfeVersion)
        cfg.rtsp_url = c(launch.rtspURL)
        cfg.codec_support = Int32(info.codecSupport)
        cfg.width = Int32(Self.width); cfg.height = Int32(Self.height)
        cfg.fps = Int32(Self.fps); cfg.bitrate_kbps = Int32(Self.bitrateKbps)
        cfg.hevc = hevc
        withUnsafeMutableBytes(of: &cfg.ri_key) { $0.copyBytes(from: launch.riKey.prefix(16)) }
        cfg.ri_key_id = launch.riKeyID
        let cbs = SteamCallbackBox.callbacks(b.toOpaque())

        phase = .connecting("Connecting to \(host.name)…")
        Log.shared.write(.info, "steam: \(app.title) on \(host.name), \(Self.width)x\(Self.height)@\(Self.fps) \(hevc ? "HEVC" : "H.264") \(Self.bitrateKbps / 1000) Mbps")
        starting = true
        Task.detached {
            var cfg = cfg
            let rc = ml_start(&cfg, cbs)
            await MainActor.run { self.startReturned(rc) }
        }
    }

    private func startReturned(_ rc: Int32) {
        starting = false
        if rc == 0 {
            native = true
            if case .ended = phase { stopNative() } // closed while connecting
            return
        }
        end(lastStageError.isEmpty ? "Could not connect (\(rc))" : lastStageError)
        releaseNative()
    }

    fileprivate func stage(_ stage: Int32, failed: Bool, error: Int32) {
        if failed {
            lastStageError = "Connection failed at step \(stage) (error \(error)). Is the PC awake and Sunshine running?"
            Log.shared.write(.warning, "steam: stage \(stage) failed: \(error)")
        } else if case .connecting = phase {
            phase = .connecting("Connecting… (step \(stage) of 11)")
        }
    }

    fileprivate func started() {
        phase = .streaming
        input.onChange = { pad in
            ml_send_pad(SteamInput.buttons(pad.buttons), pad.l2, pad.r2,
                        pad.left_x, SteamInput.flipY(pad.left_y), pad.right_x, SteamInput.flipY(pad.right_y))
        }
        input.onOverlay = { [weak self] in self?.overlayToggles += 1 }
        input.chords = [
            .init(a: RP_BTN_L3.rawValue, b: RP_BTN_OPTIONS.rawValue, action: settings.chordL3Options),
            .init(a: RP_BTN_R3.rawValue, b: RP_BTN_SHARE.rawValue, action: settings.chordR3Share),
            .init(a: RP_BTN_L3.rawValue, b: RP_BTN_SHARE.rawValue, action: settings.chordL3Share),
            .init(a: RP_BTN_R3.rawValue, b: RP_BTN_OPTIONS.rawValue, action: settings.chordR3Options),
        ]
        input.feedback.strength = settings.vibration.scale
        input.start()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshStats() }
        }
    }

    fileprivate func audioFormat(channels: Int, rate: Double) {
        audio?.stop()
        let buf = settings.audioBufferMs
        let a = AudioPlayer(channels: channels, rate: rate, targetMs: buf.target, maxMs: buf.max)
        a.start()
        audio = a
        box?.takeUnretainedValue().audio = a
    }

    fileprivate func rumble(_ low: UInt16, _ high: UInt16) {
        input.feedback.rumble(left: UInt8(low >> 8), right: UInt8(high >> 8))
    }

    fileprivate func connectionStatus(poor: Bool) { stats.poorConnection = poor }

    private func refreshStats() {
        guard let video, let box else { return }
        let v = video.takeStats()
        let t = box.takeUnretainedValue().takeTiming()
        var rtt: UInt32 = 0, variance: UInt32 = 0
        let haveRTT = ml_rtt(&rtt, &variance)
        stats = SteamStats(fps: Double(v.frames), videoMbps: Double(v.bytes) * 8 / 1_000_000,
                           rttMs: haveRTT ? Double(rtt) : 0, rttVarianceMs: haveRTT ? Double(variance) : 0,
                           framesDropped: stats.framesDropped + v.dropped + t.rejected,
                           receiveMs: t.receiveMs, queueMs: t.queueMs, hostMs: t.hostMs, submitMs: t.submitMs,
                           audioBufferMs: audio?.bufferedMs ?? 0, poorConnection: stats.poorConnection)
        Log.shared.write(.info, String(format: "steam stats fps %.0f %.1f Mbps rtt %.0f±%.0f ms dropped %d | host %.1f net %.1f queue %.1f submit %.2f ms | audio %.0f ms",
                                       stats.fps, stats.videoMbps, stats.rttMs, stats.rttVarianceMs, stats.framesDropped,
                                       stats.hostMs, stats.receiveMs, stats.queueMs, stats.submitMs, stats.audioBufferMs))
    }

    fileprivate func end(_ reason: String) {
        if case .ended = phase { return }
        phase = .ended(reason)
        Log.shared.write(.info, "steam: ended: \(reason)")
        statsTimer?.invalidate()
        input.stop()
        audio?.stop()
        if starting { ml_interrupt() }   // startReturned cleans up
        else if native { stopNative() }
        else { releaseNative() }
    }

    private func stopNative() {
        native = false
        let b = box, s = strings
        box = nil; strings = []
        // Joins Moonlight's threads: never on the main thread
        Task.detached {
            ml_stop()
            b?.release()
            s.forEach { free($0) }
        }
    }

    private func releaseNative() {
        box?.release(); box = nil
        strings.forEach { free($0) }; strings = []
    }
}

/// What Moonlight's callbacks point at. Video, audio and timing are used on Moonlight's threads.
private final class SteamCallbackBox: @unchecked Sendable {
    weak var owner: SteamSession?
    let video: VideoRenderer
    private let lock = NSLock()
    private var _audio: AudioPlayer?
    private var sums = (receive: 0.0, queue: 0.0, host: 0.0, submit: 0.0, count: 0, hostCount: 0, rejected: 0)

    var audio: AudioPlayer? {
        get { lock.lock(); defer { lock.unlock() }; return _audio }
        set { lock.lock(); _audio = newValue; lock.unlock() }
    }

    init(owner: SteamSession, video: VideoRenderer) {
        self.owner = owner
        self.video = video
    }

    private func onMain(_ f: @escaping @MainActor (SteamSession) -> Void) {
        Task { @MainActor [weak owner] in if let owner { f(owner) } }
    }

    func frame(_ buf: UnsafeRawBufferPointer) -> Bool {
        let t0 = CACurrentMediaTime()
        let ok = video.push(buf, framesLost: 0)
        let ms = (CACurrentMediaTime() - t0) * 1000
        lock.lock(); sums.submit += ms; if !ok { sums.rejected += 1 }; lock.unlock()
        return ok
    }

    func timing(receive: UInt32, queue: UInt32, host: UInt32) {
        lock.lock()
        sums.receive += Double(receive) / 1000; sums.queue += Double(queue) / 1000; sums.count += 1
        if host > 0 { sums.host += Double(host) / 1000; sums.hostCount += 1 }
        lock.unlock()
    }

    /// Averages since the last call, then reset.
    func takeTiming() -> (receiveMs: Double, queueMs: Double, hostMs: Double, submitMs: Double, rejected: Int) {
        lock.lock(); defer { sums = (0, 0, 0, 0, 0, 0, 0); lock.unlock() }
        let n = Double(max(sums.count, 1)), h = Double(max(sums.hostCount, 1))
        return (sums.receive / n, sums.queue / n, sums.host / h, sums.submit / n, sums.rejected)
    }

    static func callbacks(_ user: UnsafeMutableRawPointer) -> MLCallbacks {
        func me(_ u: UnsafeMutableRawPointer?) -> SteamCallbackBox { Unmanaged<SteamCallbackBox>.fromOpaque(u!).takeUnretainedValue() }
        var cb = MLCallbacks()
        cb.user = user
        cb.log = { _, msg in if let msg { Log.shared.write(.info, "moonlight: " + String(cString: msg)) } }
        cb.stage = { u, stage, failed, err in me(u).onMain { $0.stage(stage, failed: failed, error: err) } }
        cb.started = { u in me(u).onMain { $0.started() } }
        cb.terminated = { u, err in
            me(u).onMain { $0.end(err == 0 ? "The PC ended the stream" : "Disconnected (error \(err))") }
        }
        cb.video = { u, buf, len, _ in
            guard let buf else { return true }
            return me(u).frame(UnsafeRawBufferPointer(start: buf, count: len))
        }
        cb.frame_timing = { u, receive, queue, host in me(u).timing(receive: receive, queue: queue, host: host) }
        cb.audio_format = { u, ch, rate in me(u).onMain { $0.audioFormat(channels: Int(ch), rate: Double(rate)) } }
        cb.audio = { u, pcm, frames in
            guard let pcm else { return }
            me(u).audio?.push(pcm, frames: Int(frames))
        }
        cb.rumble = { u, low, high in me(u).onMain { $0.rumble(low, high) } }
        cb.status = { u, poor in me(u).onMain { $0.connectionStatus(poor: poor) } }
        return cb
    }
}
