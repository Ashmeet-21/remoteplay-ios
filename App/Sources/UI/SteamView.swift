import SwiftUI

/// Steam tab: stream Steam Big Picture (or any app) from your own PC running Sunshine, on the home network.
struct SteamView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var steam: SteamModel
    @State private var newAddress = ""

    var body: some View {
        List {
            ForEach(steam.hosts) { host in
                Section {
                    if host.paired {
                        let apps = steam.apps[host.address] ?? []
                        if apps.isEmpty {
                            Text(steam.busy ? "Loading apps…" : "No apps yet. Pull to refresh.").foregroundStyle(.secondary)
                        }
                        ForEach(apps) { app in
                            Button { steam.play(app, on: host, settings: model.settings) } label: {
                                HStack {
                                    Image(systemName: app.title.localizedCaseInsensitiveContains("steam") ? "gamecontroller.fill" : "display")
                                        .frame(width: 30)
                                    Text(app.title)
                                    Spacer()
                                    Image(systemName: "play.circle.fill").font(.title2)
                                }
                            }
                        }
                    } else {
                        Button("Pair with this PC") { steam.pair(host) }
                    }
                } header: {
                    HStack {
                        Text(host.name)
                        Spacer()
                        Menu {
                            if host.paired {
                                Button("Refresh apps") { Task { await steam.loadApps(host) } }
                                Button("Forget pairing") { steam.unpair(host) }
                            }
                            Button("Remove PC", role: .destructive) { steam.remove(host) }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                } footer: {
                    Text(host.paired ? "Paired · \(host.address) · 1080p · 60 fps · \(SteamSession.bitrateKbps / 1000) Mbps" : host.address)
                }
                .task { if host.paired && steam.apps[host.address] == nil { await steam.loadApps(host) } }
            }

            Section {
                HStack {
                    TextField("PC address, e.g. 192.168.1.20", text: $newAddress)
                        .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit(add)
                    Button("Add", action: add).disabled(newAddress.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Add a PC running Sunshine")
            } footer: {
                Text("Pair only on your home Wi-Fi. Never open Sunshine's ports or its web page to the internet.")
            }
        }
        .refreshable { for h in steam.hosts where h.paired { await steam.loadApps(h) } }
        .alert("Pair with Sunshine", isPresented: Binding(get: { steam.pairingPIN != nil }, set: { _ in })) {
            Button("Cancel", role: .cancel) { steam.cancelPairing() }
        } message: {
            Text("On the PC, open Sunshine's web page (https://localhost:47990), go to PIN, and enter:\n\n\(steam.pairingPIN ?? "")\n\nThis closes by itself when pairing is done.")
        }
        .alert("Steam", isPresented: Binding(get: { steam.status != nil }, set: { if !$0 { steam.status = nil } })) {
            Button("OK") { steam.status = nil }
        } message: { Text(steam.status ?? "") }
    }

    private func add() {
        steam.add(address: newAddress)
        newAddress = ""
    }
}

struct SteamStreamView: View {
    @EnvironmentObject var steam: SteamModel
    @ObservedObject var session: SteamSession
    @State private var showStats = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let video = session.video { VideoLayerView(layer: video.layer).ignoresSafeArea() }

            switch session.phase {
            case .streaming: EmptyView()
            case .ended(let reason):
                VStack(spacing: 16) {
                    Text(reason).multilineTextAlignment(.center)
                    Button("Back") { steam.close(quitApp: false) }.buttonStyle(.borderedProminent)
                }
                .padding(24).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            case .launching, .connecting, .idle:
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text(statusText).font(.headline)
                    Text("\(session.app.title) · \(session.host.name)").foregroundStyle(.secondary)
                }
                .padding(24).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }

            VStack {
                HStack(alignment: .top) {
                    Menu {
                        Button { showStats.toggle() } label: { Label(showStats ? "Hide stats" : "Show stats", systemImage: "chart.bar") }
                        Button { steam.close(quitApp: false) } label: { Label("Disconnect (app keeps running)", systemImage: "xmark") }
                        Button(role: .destructive) { steam.close(quitApp: true) } label: { Label("Quit app on PC", systemImage: "power") }
                    } label: {
                        Image(systemName: "ellipsis").font(.headline).frame(width: 22, height: 22)
                            .padding(10).background(.ultraThinMaterial, in: Circle())
                    }
                    if session.phase == .streaming && (session.stats.poorConnection || session.stats.rttMs > 300) {
                        WeakConnectionBadge()
                    }
                    Spacer()
                    if showStats, session.phase == .streaming { SteamStatsOverlay(stats: session.stats) }
                }
                Spacer()
            }
            .padding()
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onTapGesture(count: 3) { showStats.toggle() }
        .onChange(of: session.overlayToggles) { showStats.toggle() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var statusText: String {
        switch session.phase {
        case .launching: "Starting the app on the PC…"
        case .connecting(let s): s
        default: "Connecting…"
        }
    }
}

struct SteamStatsOverlay: View {
    let stats: SteamStats
    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(String(format: "%.0f fps · %.1f Mbps", stats.fps, stats.videoMbps))
            Text(String(format: "RTT %.0f ± %.0f ms · dropped %d", stats.rttMs, stats.rttVarianceMs, stats.framesDropped))
            Text(String(format: "host %.1f · net %.1f · queue %.1f ms", stats.hostMs, stats.receiveMs, stats.queueMs))
            Text(String(format: "submit %.2f ms · audio %.0f ms", stats.submitMs, stats.audioBufferMs))
            if stats.poorConnection { Text("Poor connection").foregroundStyle(.yellow) }
        }
        .font(.caption.monospacedDigit())
        .padding(8)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }
}
