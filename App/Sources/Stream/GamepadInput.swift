import GameController

/// Physical controllers (DualSense, DualShock 4, Xbox, MFi/Backbone) -> RPPad for the console.
/// Every change on the controller sends a new state right away (no polling delay).
final class GamepadInput {
    var onChange: ((RPPad) -> Void)?
    var onTouchpad: ((_ finger: Int, _ down: Bool, _ x: Float, _ y: Float) -> Void)?
    var onOverlay: (() -> Void)?

    /// Two buttons held together do something else (set in Settings).
    struct Chord { let a: UInt32; let b: UInt32; let action: ChordAction }
    var chords: [Chord] = []
    private var activeChords: Set<ChordAction> = []
    private(set) var controller: GCController?
    let feedback = ControllerFeedback()
    private var observers: [NSObjectProtocol] = []

    func start() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] n in
            self?.attach(n.object as? GCController)
        })
        observers.append(nc.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] n in
            if (n.object as? GCController) === self?.controller {
                self?.controller = nil; self?.feedback.detach(); self?.attach(GCController.controllers().first)
            }
        })
        attach(GCController.controllers().first)
    }

    func stop() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers.removeAll()
        controller?.extendedGamepad?.valueChangedHandler = nil
        feedback.detach()
    }

    var name: String? { controller?.vendorName }

    private func attach(_ c: GCController?) {
        guard let c, let pad = c.extendedGamepad else { return }
        controller = c
        feedback.attach(c)
        Log.shared.write(.info, "controller: \(c.vendorName ?? "unknown") (\(c.productCategory))")
        // Keep the PS / Options / Create buttons for the game, not iOS's overlays
        for b in [pad.buttonHome, pad.buttonMenu, pad.buttonOptions].compactMap({ $0 }) {
            b.preferredSystemGestureState = .disabled
        }
        pad.valueChangedHandler = { [weak self] gp, element in
            guard let self else { return }
            var p = Self.state(of: gp)
            let (buttons, fired) = Self.applyChords(p.buttons, self.chords)
            p.buttons = buttons
            self.chordsChanged(Set(fired))
            self.onChange?(p)
            if let ds = gp as? GCDualSenseGamepad,
               element === ds.touchpadPrimary || element === ds.touchpadSecondary || element === ds.touchpadButton {
                self.sendTouches(ds)
            }
        }
    }

    private var touchDown = [false, false]

    /// Removes the chord's buttons and adds what the chord stands for.
    static func applyChords(_ buttons: UInt32, _ chords: [Chord]) -> (UInt32, [ChordAction]) {
        var out = buttons
        var fired: [ChordAction] = []
        for c in chords where c.action != .none && buttons & c.a != 0 && buttons & c.b != 0 {
            out &= ~(c.a | c.b)
            fired.append(c.action)
        }
        if fired.contains(.psButton) { out |= RP_BTN_PS.rawValue }
        if fired.contains(.touchpadLeft) || fired.contains(.touchpadRight) { out |= RP_BTN_TOUCHPAD.rawValue }
        return (out, fired)
    }

    /// Edge actions: overlay toggles once per press; touchpad chords touch the left/right half.
    private func chordsChanged(_ now: Set<ChordAction>) {
        for a in now.subtracting(activeChords) {
            switch a {
            case .overlay: onOverlay?()
            case .touchpadLeft: onTouchpad?(0, true, -0.5, 0)
            case .touchpadRight: onTouchpad?(0, true, 0.5, 0)
            default: break
            }
        }
        for a in activeChords.subtracting(now) where a == .touchpadLeft || a == .touchpadRight {
            onTouchpad?(0, false, a == .touchpadLeft ? -0.5 : 0.5, 0)
        }
        activeChords = now
    }

    private func sendTouches(_ ds: GCDualSenseGamepad) {
        for (i, pad) in [ds.touchpadPrimary, ds.touchpadSecondary].enumerated() {
            let x = pad.xAxis.value, y = pad.yAxis.value
            let down = x != 0 || y != 0
            if down || touchDown[i] { onTouchpad?(i, down, x, y) }
            touchDown[i] = down
        }
    }

    /// Apple's layout -> PlayStation layout. Apple's stick Y is up-positive; the console's is down-positive.
    static func state(of gp: GCExtendedGamepad) -> RPPad {
        var p = RPPad()
        var b: UInt32 = 0
        func set(_ on: Bool, _ bit: RPButton) { if on { b |= bit.rawValue } }
        set(gp.buttonA.isPressed, RP_BTN_CROSS)
        set(gp.buttonB.isPressed, RP_BTN_CIRCLE)
        set(gp.buttonX.isPressed, RP_BTN_SQUARE)
        set(gp.buttonY.isPressed, RP_BTN_TRIANGLE)
        set(gp.dpad.left.isPressed, RP_BTN_LEFT)
        set(gp.dpad.right.isPressed, RP_BTN_RIGHT)
        set(gp.dpad.up.isPressed, RP_BTN_UP)
        set(gp.dpad.down.isPressed, RP_BTN_DOWN)
        set(gp.leftShoulder.isPressed, RP_BTN_L1)
        set(gp.rightShoulder.isPressed, RP_BTN_R1)
        set(gp.leftThumbstickButton?.isPressed ?? false, RP_BTN_L3)
        set(gp.rightThumbstickButton?.isPressed ?? false, RP_BTN_R3)
        set(gp.buttonMenu.isPressed, RP_BTN_OPTIONS)
        set(gp.buttonOptions?.isPressed ?? false, RP_BTN_SHARE)
        set(gp.buttonHome?.isPressed ?? false, RP_BTN_PS)
        if let ds = gp as? GCDualSenseGamepad { set(ds.touchpadButton.isPressed, RP_BTN_TOUCHPAD) }
        if let ds4 = gp as? GCDualShockGamepad { set(ds4.touchpadButton.isPressed, RP_BTN_TOUCHPAD) }
        p.buttons = b
        p.l2 = UInt8(clamping: Int(gp.leftTrigger.value * 255))
        p.r2 = UInt8(clamping: Int(gp.rightTrigger.value * 255))
        p.left_x = axis(gp.leftThumbstick.xAxis.value)
        p.left_y = axis(-gp.leftThumbstick.yAxis.value)
        p.right_x = axis(gp.rightThumbstick.xAxis.value)
        p.right_y = axis(-gp.rightThumbstick.yAxis.value)
        p.orient_w = 1 // identity orientation until motion is wired (phase 6)
        return p
    }

    static func axis(_ v: Float) -> Int16 { Int16(clamping: Int((max(-1, min(1, v)) * 32767).rounded())) }
}
