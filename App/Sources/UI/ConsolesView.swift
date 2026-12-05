import SwiftUI

struct ConsolesView: View {
    @EnvironmentObject var model: AppModel
    @State private var showSettings = false
    @State private var showLog = false
    @State private var tab = Tab.remotePlay

    enum Tab: String, CaseIterable { case remotePlay = "Remote Play", cloud = "PS Cloud", steam = "Steam" }

    var body: some View {
        NavigationStack {
            Group {
                switch tab {
                case .remotePlay: consoles
                case .cloud: CloudView()
                case .steam: SteamView()
                }
            }
            .navigationTitle(tab.rawValue)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Mode", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).frame(width: 360)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showLog = true } label: { Image(systemName: "doc.text.magnifyingglass") }
                    Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                    Menu {
                        Button("Refresh consoles") { Task { await model.refreshConsoles() } }
                        Button("Sign out", role: .destructive) { model.signOut() }
                    } label: { Image(systemName: "person.crop.circle") }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showLog) { LogView() }
        }
    }

    private var consoles: some View {
            List {
                Section {
                    if model.consoles.isEmpty {
                        Text(model.busy ? "Looking for consoles…" : "No consoles yet. Pull to refresh.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.consoles) { c in
                        Button { Task { await model.play(c) } } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "gamecontroller.fill").font(.title2).frame(width: 36)
                                VStack(alignment: .leading) {
                                    Text(c.name).font(.headline)
                                    Text("\(c.ps5 ? "PS5" : "PS4") · \(c.remotePlayEnabled ? "Remote Play on" : "Remote Play off")")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "play.circle.fill").font(.title)
                            }
                        }
                        .disabled(!c.remotePlayEnabled)
                    }
                } header: {
                    Text("Your consoles (over the internet via PSN)")
                } footer: {
                    Text("\(model.settings.preset.title): \(model.settings.height)p · \(model.settings.fps) fps · \(model.settings.bitrateKbps / 1000) Mbps · \(model.settings.hevc ? "HEVC" : "H.264") · \(model.settings.latency.title) latency · \(model.settings.view.title)")
                }
            }
            .refreshable { await model.refreshConsoles() }
            .task { if model.consoles.isEmpty { await model.refreshConsoles() } }
    }
}
