import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private let resolutions = [(1280, 720, "720p"), (1920, 1080, "1080p")]

    var body: some View {
        NavigationStack {
            Form {
                Section("Video") {
                    Picker("Resolution", selection: Binding(
                        get: { model.settings.height },
                        set: { h in if let r = resolutions.first(where: { $0.1 == h }) { model.settings.width = r.0; model.settings.height = r.1 } })) {
                        ForEach(resolutions, id: \.1) { Text($0.2).tag($0.1) }
                    }
                    Picker("Frame rate", selection: $model.settings.fps) {
                        Text("30 fps").tag(30); Text("60 fps").tag(60)
                    }
                    Toggle("HEVC (better quality per Mbps)", isOn: $model.settings.hevc)
                    VStack(alignment: .leading) {
                        Text("Bitrate: \(model.settings.bitrateKbps / 1000) Mbps")
                        Slider(value: Binding(get: { Double(model.settings.bitrateKbps) },
                                              set: { model.settings.bitrateKbps = Int($0) }),
                               in: 2000...50000, step: 1000)
                    }
                }
                Section {
                    Picker("Presets", selection: Binding<Int>(get: { -1 }, set: { applyPreset($0) })) {
                        Text("Choose…").tag(-1)
                        Text("Long distance (720p60, 8 Mbps)").tag(0)
                        Text("Balanced (1080p60, 15 Mbps)").tag(1)
                        Text("Best (1080p60, 30 Mbps)").tag(2)
                    }
                    VStack(alignment: .leading) {
                        Text(String(format: "Lower quality above %.0f%% packet loss", model.settings.packetLossMax * 100))
                        Slider(value: $model.settings.packetLossMax, in: 0.01...0.20, step: 0.01)
                    }
                } header: { Text("Network") } footer: {
                    Text("Over long distances (for example Canada to India) start with Long distance and raise the bitrate while loss stays low.")
                }
                Section("Debug") {
                    Toggle("Detailed log", isOn: $model.settings.debugLog)
                }
            }
            .navigationTitle("Stream settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func applyPreset(_ p: Int) {
        switch p {
        case 0: model.settings.width = 1280; model.settings.height = 720; model.settings.fps = 60; model.settings.bitrateKbps = 8000
        case 1: model.settings.width = 1920; model.settings.height = 1080; model.settings.fps = 60; model.settings.bitrateKbps = 15000
        case 2: model.settings.width = 1920; model.settings.height = 1080; model.settings.fps = 60; model.settings.bitrateKbps = 30000
        default: break
        }
    }
}
