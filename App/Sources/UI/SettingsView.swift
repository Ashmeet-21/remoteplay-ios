import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private let resolutions = [(1280, 720, "720p"), (1920, 1080, "1080p")]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Quality", selection: Binding(get: { model.settings.preset },
                                                         set: { model.settings.apply($0) })) {
                        ForEach(FidelityPreset.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: { Text("Quality preset") } footer: {
                    Text(model.settings.preset.summary + ". For long distance (Canada to India) start with Normal.")
                }

                Section("Video") {
                    Picker("Resolution", selection: custom(Binding(
                        get: { model.settings.height },
                        set: { h in if let r = resolutions.first(where: { $0.1 == h }) { model.settings.width = r.0; model.settings.height = r.1 } }))) {
                        ForEach(resolutions, id: \.1) { Text($0.2).tag($0.1) }
                    }
                    Picker("Frame rate", selection: custom($model.settings.fps)) {
                        Text("30 fps").tag(30)
                        Text("60 fps").tag(60)
                    }
                    Toggle("HEVC (better quality per Mbps)", isOn: custom($model.settings.hevc))
                    VStack(alignment: .leading) {
                        Text("Bitrate: \(model.settings.bitrateKbps / 1000) Mbps")
                        Slider(value: custom(Binding(get: { Double(model.settings.bitrateKbps) },
                                                     set: { model.settings.bitrateKbps = Int($0) })),
                               in: 2000...50000, step: 1000)
                    }
                }

                Section {
                    Picker("Latency", selection: $model.settings.latency) {
                        ForEach(LatencyMode.allCases) { Text($0.title).tag($0) }
                    }
                } header: { Text("Latency mode") } footer: {
                    let b = model.settings.latency.audioBuffer
                    Text("\(model.settings.latency.summary) Audio buffer \(Int(b.target))–\(Int(b.max)) ms; quality drops above \(Int(model.settings.packetLossMax * 100))% packet loss.")
                }

                Section {
                    Picker("View", selection: $model.settings.view) {
                        ForEach(ViewMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: { Text("View mode") } footer: { Text(model.settings.view.summary) }

                Section("Debug") {
                    Toggle("Detailed log", isOn: $model.settings.debugLog)
                }
            }
            .navigationTitle("Stream settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    /// Editing a value by hand switches the preset to Custom.
    private func custom<T>(_ b: Binding<T>) -> Binding<T> {
        Binding(get: { b.wrappedValue }, set: { b.wrappedValue = $0; model.settings.preset = .custom })
    }
}
