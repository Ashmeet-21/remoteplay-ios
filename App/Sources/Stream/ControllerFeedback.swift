import CoreHaptics
import GameController

/// Console -> controller: rumble motors and the light bar.
/// Rumble uses one looping haptic pattern whose strength we turn up and down, so each update is instant.
final class ControllerFeedback {
    private var engine: CHHapticEngine?
    private var player: CHHapticAdvancedPatternPlayer?
    private weak var controller: GCController?
    /// Vibration strength from settings, 0 (off) ... 1.
    var strength: Float = 0.7

    func attach(_ c: GCController?) {
        detach()
        guard let c else { return }
        controller = c
        guard let e = c.haptics?.createEngine(withLocality: .default) else {
            Log.shared.write(.info, "controller has no rumble motors")
            return
        }
        engine = e
        e.resetHandler = { [weak self] in self?.startPlayer() }   // iOS restarted the haptic server
        startPlayer()
    }

    func detach() {
        try? player?.stop(atTime: CHHapticTimeImmediate)
        engine?.stop()
        player = nil; engine = nil
    }

    /// left = low-frequency (heavy) motor, right = high-frequency (light) motor, 0...255 each.
    func rumble(left: UInt8, right: UInt8) {
        guard let player else { return }
        let (intensity, sharpness) = Self.mix(left: left, right: right)
        try? player.sendParameters([
            CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: intensity * strength, relativeTime: 0),
            CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: sharpness, relativeTime: 0),
        ], atTime: CHHapticTimeImmediate)
    }

    func light(red: UInt8, green: UInt8, blue: UInt8) {
        controller?.light?.color = GCColor(red: Float(red) / 255, green: Float(green) / 255, blue: Float(blue) / 255)
    }

    /// Two motor strengths -> one strength (0...1) and a sharpness shift (-0.5...0.5):
    /// more heavy motor = duller, more light motor = sharper.
    static func mix(left: UInt8, right: UInt8) -> (Float, Float) {
        let l = Float(left), r = Float(right)
        let intensity = max(l, r) / 255
        let sharpness = l + r == 0 ? 0 : (r / (l + r)) - 0.5
        return (intensity, sharpness)
    }

    private func startPlayer() {
        guard let engine else { return }
        do {
            try engine.start()
            let ev = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5),
            ], relativeTime: 0, duration: 30)
            let p = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [ev], parameters: []))
            p.loopEnabled = true
            try p.start(atTime: CHHapticTimeImmediate)
            player = p
            rumble(left: 0, right: 0)
        } catch {
            Log.shared.write(.warning, "rumble unavailable: \(error.localizedDescription)")
            player = nil
        }
    }
}
