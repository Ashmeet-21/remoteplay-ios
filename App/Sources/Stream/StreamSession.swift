import Foundation
import Combine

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
    /// Non-nil while the console waits for the profile passcode; true = the last one was wrong.
    @Published private(set) var pinRequest: Bool?
    /// Bumped when a controller chord asks to show/hide the overlay.
    @Published private(set) var overlayToggles = 0
    /// Non-nil while a text box is open on the console: its current text.
    @Published private(set) var keyboardText: String?

    /// True when the link is close to failing (loss above what the latency mode allows, or very high delay).
    var weakConnection: Bool {
        phase == .streaming && Self.isWeak(loss: stats.packetLoss, rttMs: stats.rttMs, maxLoss: settings.packetLossMax)
    }
    nonisolated static func isWeak(loss: Double, rttMs: Double, maxLoss: Double) -> Bool { loss > maxLoss || rttMs > 300 }
    /// Saved passcode, tried once automatically.
    var savedPIN: String?
    private var triedSavedPIN = false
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

    /// Set for a PS Cloud stream (Sony's server instead of the user's console).
    let cloud: CloudServer?
    var isCloud: Bool { cloud != nil }

    init(console: RPConsoleInfo, settings: StreamSettings, cloud: CloudServer? = nil) {
        self.console = console
        self.settings = settings
        self.cloud = cloud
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
        if let cloud {
            cfg.cloud = UnsafePointer(cloud.raw)
            cfg.ps5 = cloud.pscloud
            cfg.height = UInt32(settings.cloudResolution)
            cfg.width = UInt32(settings.cloudResolution * 16 / 9)
            cfg.bitrate_kbps = UInt32(settings.cloudBitrateKbps)
        }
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
        let keepCloud = cloud // the C config points into it until rp_session_create returns
        Task.detached(priority: .userInitiated) { [weak self] in
            _ = keepCloud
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

    /// Taps the PS button: back to the console's home screen.
    func goHome() {
        guard let handle else { return }
        var p = RPPad(); p.buttons = RP_BTN_PS.rawValue; p.orient_w = 1
        rp_session_set_pad(handle, &p)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, let h = self.handle else { return }
            var up = RPPad(); up.orient_w = 1
            rp_session_set_pad(h, &up)
        }
    }

    /// Puts the console in rest mode, then ends the session.
    func restMode() {
        guard let handle else { return }
        userStopped = true
        rp_session_goto_bed(handle)
        Log.shared.write(.info, "rest mode requested")
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.end("Console is going into rest mode")
        }
    }

    fileprivate func keyboard(open: Bool, text: String?) {
        keyboardText = open ? (text ?? keyboardText ?? "") : nil
    }

    /// Sends the typed text to the console text box. nil = cancel.
    func keyboardSend(_ text: String?) {
        guard let handle else { keyboardText = nil; return }
        if let text { text.withCString { rp_session_keyboard_set_text(handle, $0) } }
        rp_session_keyboard_done(handle, text != nil)
        keyboardText = nil
    }

    fileprivate func rumble(_ left: UInt8, _ right: UInt8) { input.feedback.rumble(left: left, right: right) }
    fileprivate func light(_ r: UInt8, _ g: UInt8, _ b: UInt8) { input.feedback.light(red: r, green: g, blue: b) }

    /// The console wants the profile passcode: send the saved one once, otherwise ask the user.
    fileprivate func loginPINRequested(wrong: Bool) {
        if !wrong, !triedSavedPIN, let pin = savedPIN, !pin.isEmpty {
            triedSavedPIN = true
            Log.shared.write(.info, "console asked for the profile passcode: sending the saved one")
            sendPIN(pin)
        } else {
            Log.shared.write(.info, "console asked for the profile passcode\(wrong ? " (last one was wrong)" : "")")
            pinRequest = wrong
        }
    }

    func sendPIN(_ pin: String) {
        pinRequest = nil
        Log.shared.addSecret(pin)
        guard let handle else { return }
        pin.withCString { rp_session_set_login_pin(handle, $0) }
    }

    fileprivate func audioFormat(channels: Int, rate: Double) {
        audio?.stop()
        let buf = settings.audioBufferMs
        let a = AudioPlayer(channels: channels, rate: rate, targetMs: buf.target, maxMs: buf.max)
        a.start()
        audio = a
        box?.takeUnretainedValue().audio = a
        Log.shared.write(.info, "audio: \(channels) ch \(Int(rate)) Hz")
    }

    fileprivate func end(_ reason: String) {
        if case .ended = phase { return }
        phase = .ended(reason)
        pinRequest = nil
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
        let type = e.type, code = e.code, flag = e.flag, a = e.a, b = e.b, c = e.c
        let text = e.text.map { String(cString: $0) } ?? ""
        Task { @MainActor [weak owner] in
            guard let owner else { return }
            switch type {
            case RP_EVENT_CONNECTED: owner.connected()
            case RP_EVENT_HOLEPUNCH: Log.shared.write(.info, "data hole punch \(flag ? "done" : "started")")
            case RP_EVENT_QUIT: owner.end(code == 1 ? "Stopped" : "Disconnected: \(text)")
            case RP_EVENT_FEC_FAILURE: Log.shared.write(.warning, "video frame lost beyond repair, keyframe requested: \(flag)")
            case RP_EVENT_RUMBLE: owner.rumble(a, b)
            case RP_EVENT_LED: owner.light(a, b, c)
            case RP_EVENT_LOGIN_PIN: owner.loginPINRequested(wrong: flag)
            case RP_EVENT_KEYBOARD_OPEN: owner.keyboard(open: true, text: text)
            case RP_EVENT_KEYBOARD_TEXT: if owner.keyboardText != nil { owner.keyboard(open: true, text: text) }
            case RP_EVENT_KEYBOARD_CLOSE: owner.keyboard(open: false, text: nil)
            default: break // adaptive triggers: later
            }
        }
    }

    func audioFormat(channels: Int, rate: Double) {
        Task { @MainActor [weak owner] in owner?.audioFormat(channels: channels, rate: rate) }
    }
}
