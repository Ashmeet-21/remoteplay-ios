import SwiftUI
import AVFoundation

struct StreamView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: StreamSession
    @State private var showStats = true
    @State private var pin = ""
    @State private var typed = ""

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoLayerView(layer: session.video.layer).ignoresSafeArea()

            switch session.phase {
            case .streaming: EmptyView()
            case .ended(let reason):
                VStack(spacing: 16) {
                    Text(reason).multilineTextAlignment(.center)
                    if let r = model.reconnectStatus {
                        ProgressView()
                        Text(r).font(.callout).foregroundStyle(.secondary)
                    }
                    Button(model.reconnectStatus == nil ? "Back" : "Cancel") { model.closeSession() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(24).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            default:
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text(statusText).font(.headline)
                    Text(session.console.name).foregroundStyle(.secondary)
                }
                .padding(24).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }

            VStack {
                HStack(alignment: .top) {
                    Menu {
                        if session.phase == .streaming {
                            Button { session.goHome() } label: { Label("Home (PS button)", systemImage: "house") }
                            Button { showStats.toggle() } label: {
                                Label(showStats ? "Hide stats" : "Show stats", systemImage: "chart.bar")
                            }
                            if !session.isCloud {
                                Button { session.restMode() } label: { Label("Put console in rest mode", systemImage: "moon") }
                            }
                        }
                        Button(role: .destructive) { model.closeSession() } label: { Label("Disconnect", systemImage: "xmark") }
                    } label: {
                        Image(systemName: "ellipsis").font(.headline).frame(width: 22, height: 22)
                            .padding(10).background(.ultraThinMaterial, in: Circle())
                    }
                    if session.weakConnection { WeakConnectionBadge() }
                    Spacer()
                    if showStats, session.phase == .streaming { StatsOverlay(stats: session.stats) }
                }
                Spacer()
            }
            .padding()
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onTapGesture(count: 3) { showStats.toggle() } // triple tap: stats on/off
        .onChange(of: session.overlayToggles) { showStats.toggle() } // controller chord
        .alert(session.pinRequest == true ? "Wrong passcode, try again" : "Console profile passcode",
               isPresented: Binding(get: { session.pinRequest != nil }, set: { _ in })) { // buttons decide
            SecureField("Passcode", text: $pin).keyboardType(.numberPad)
            Button("Send") { session.sendPIN(pin); pin = "" }
            Button("Cancel", role: .cancel) { session.stop() }
        } message: { Text("This PS5 profile has a passcode. You can save it in Settings so it fills in by itself.") }
        .alert("Type on the console", isPresented: Binding(get: { session.keyboardText != nil }, set: { _ in })) {
            TextField("Text", text: $typed)
            Button("Enter") { session.keyboardSend(typed) }
            Button("Cancel", role: .cancel) { session.keyboardSend(nil) }
        }
        .onChange(of: session.keyboardText) { typed = session.keyboardText ?? "" }
        .onAppear {
            showStats = model.settings.performanceOverlay
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var statusText: String {
        switch session.phase {
        case .idle, .signalling: session.isCloud ? "Connecting to PS Cloud…" : "Asking PSN for the console…"
        case .punching: session.isCloud ? "Connecting to PS Cloud…" : "Opening a direct connection…"
        case .starting: "Starting the stream…"
        default: ""
        }
    }
}

struct StatsOverlay: View {
    let stats: StreamStats
    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(String(format: "%.0f fps · %.1f Mbps", stats.fps, stats.videoMbps))
            Text(String(format: "RTT %.0f ms · loss %.1f%%", stats.rttMs, stats.packetLoss * 100))
            Text(String(format: "lost %d · audio %.0f ms", stats.framesLost, stats.audioBufferMs))
        }
        .font(.caption.monospacedDigit())
        .padding(8)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Shown when the connection is close to failing, like the console apps' warning icon.
struct WeakConnectionBadge: View {
    var body: some View {
        Label("Weak connection", systemImage: "wifi.exclamationmark")
            .font(.caption.weight(.semibold)).foregroundStyle(.yellow)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(.black.opacity(0.55), in: Capsule())
    }
}

/// Hosts the AVSampleBufferDisplayLayer that shows decoded frames.
struct VideoLayerView: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer

    func makeUIView(context: Context) -> LayerHost {
        let v = LayerHost()
        v.backgroundColor = .black
        v.layer.addSublayer(layer)
        return v
    }
    func updateUIView(_ uiView: LayerHost, context: Context) {}

    final class LayerHost: UIView {
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layer.sublayers?.forEach { $0.frame = bounds }
            CATransaction.commit()
        }
    }
}
