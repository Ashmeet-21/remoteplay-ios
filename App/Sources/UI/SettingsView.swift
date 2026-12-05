import SwiftUI

/// Stream settings, grouped the way players look for them: account, controller, latency, video,
/// quality preset, audio, tools. Every option says what it does in one line.
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Login PIN", text: $model.loginPIN).keyboardType(.numberPad)
                } header: { Text("Account protection") } footer: {
                    Text("Your PS5 profile passcode, if it has one. Filled in for you when the console asks.")
                }

                Section {
                    ForEach(FidelityPreset.allCases) { p in
                        Button { model.settings.apply(p) } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(p.title).foregroundStyle(.primary)
                                    Text(p.summary).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if model.settings.preset == p { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                    }
                } header: { Text("Preset") } footer: {
                    Text("Best for Long Distance is tuned for playing a PS5 in India from Canada.")
                }

                if model.settings.preset == .advanced {
                    Section {
                        Picker("Resolution", selection: $model.settings.resolution) {
                            ForEach(Resolution.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Picker("Bitrate mode", selection: $model.settings.bitrateMode) {
                            ForEach(BitrateMode.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if model.settings.bitrateMode == .manual {
                            VStack(alignment: .leading) {
                                Text("Target bitrate: \(model.settings.manualKbps / 1000) Mbps")
                                Slider(value: Binding(get: { Double(model.settings.manualKbps) },
                                                      set: { model.settings.manualKbps = Int($0) }),
                                       in: 2000...50000, step: 1000)
                            }
                        }
                    } header: { Text("Advanced video") } footer: {
                        Text(model.settings.bitrateMode.summary + " Now: \(model.settings.bitrateKbps / 1000) Mbps.")
                    }
                }

                Section("Video") {
                    Picker("Frame rate", selection: advanced($model.settings.fps)) {
                        Text("30 FPS").tag(30)
                        Text("60 FPS").tag(60)
                    }
                    Toggle("HEVC (better picture per Mbps)", isOn: advanced($model.settings.hevc))
                }

                Section {
                    Picker("Mode", selection: $model.settings.latency) {
                        ForEach(LatencyMode.allCases) { Text($0.title).tag($0) }
                    }
                } header: { Text("Latency") } footer: {
                    Text("\(model.settings.latency.summary) Quality steps down above \(Int(model.settings.packetLossMax * 100))% packet loss.")
                }

                Section {
                    Picker("View mode", selection: $model.settings.view) {
                        ForEach(ViewMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: { Text("Render") } footer: { Text(model.settings.view.summary) }

                Section {
                    Picker("Buffer size", selection: $model.settings.audioBuffer) {
                        ForEach(AudioBufferSize.allCases) { Text($0.title).tag($0) }
                    }
                } header: { Text("Audio") } footer: {
                    Text("Smaller = lower latency, may crackle on a shaky connection.")
                }

                Section {
                    Picker("Vibration strength", selection: $model.settings.vibration) {
                        ForEach(VibrationStrength.allCases) { Text($0.title).tag($0) }
                    }
                    chord("L3 + Options", $model.settings.chordL3Options)
                    chord("R3 + Share", $model.settings.chordR3Share)
                    chord("L3 + Share", $model.settings.chordL3Share)
                    chord("R3 + Options", $model.settings.chordR3Options)
                } header: { Text("Controller") } footer: {
                    Text("Rumble and light bar follow the game. Chords: hold both buttons together.")
                }

                Section {
                    Picker("Resolution", selection: $model.settings.cloudResolution) {
                        Text("720p").tag(720)
                        Text("1080p").tag(1080)
                    }
                    .pickerStyle(.segmented)
                    VStack(alignment: .leading) {
                        Text("Bitrate: \(model.settings.cloudBitrateKbps / 1000) Mbps")
                        Slider(value: Binding(get: { Double(model.settings.cloudBitrateKbps) },
                                              set: { model.settings.cloudBitrateKbps = Int($0) }),
                               in: 5000...40000, step: 1000)
                    }
                    if !model.npsso.isEmpty {
                        Button("Sign out of PS Cloud", role: .destructive) { model.npsso = "" }
                    }
                } header: { Text("PS Cloud") } footer: {
                    Text("Games stream from Sony's servers near you. Needs PS Plus Premium.")
                }

                Section {
                    Toggle("Performance overlay", isOn: $model.settings.performanceOverlay)
                    Toggle("Detailed log", isOn: $model.settings.debugLog)
                } header: { Text("Tools") } footer: {
                    Text("Triple-tap the stream, or use a chord, to show or hide the overlay.")
                }

                Section {
                    Button("Reset settings to defaults", role: .destructive) { confirmReset = true }
                }

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")
                    LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "BuildCommit") as? String ?? "dev")
                    LabeledContent("Device", value: UIDevice.current.model + " · iPadOS " + UIDevice.current.systemVersion)
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Reset all stream settings?", isPresented: $confirmReset) {
                Button("Reset", role: .destructive) { model.resetSettings() }
            }
        }
    }

    private func chord(_ name: String, _ b: Binding<ChordAction>) -> some View {
        Picker(name, selection: b) { ForEach(ChordAction.allCases) { Text($0.title).tag($0) } }
    }

    /// Changing a video value by hand switches to the Advanced preset.
    private func advanced<T>(_ b: Binding<T>) -> Binding<T> {
        Binding(get: { b.wrappedValue }, set: { b.wrappedValue = $0; model.settings.preset = .advanced })
    }
}
