import SwiftUI

/// PS Plus Premium cloud games: sign in once, pick a game, play it from Sony's servers.
struct CloudView: View {
    @EnvironmentObject var model: AppModel
    @State private var search = ""
    @State private var filter = Filter.all
    @State private var showLogin = false
    @State private var duid = ChiakiCore.newClientDUID() ?? ""
    @State private var pasted = ""

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", owned = "Owned", plus = "PS Plus"
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if model.npsso.isEmpty { signIn } else { games }
        }
        .overlay {
            if model.cloudBusy, let status = model.cloudStatus {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text(status).multilineTextAlignment(.center)
                    Button("Cancel") { model.cancelCloud() }
                }
                .padding(24).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .task { if !model.npsso.isEmpty && model.cloudCatalog == nil { await model.loadCloudCatalog() } }
        .sheet(isPresented: $showLogin) {
            NavigationStack {
                PSNLoginWebView(url: PSNAuth.loginURL(duid: duid)) { code, npsso in
                    showLogin = false
                    Task {
                        await model.finishSignIn(code: code, duid: duid, npsso: npsso)
                        if npsso == nil { model.message = "Signed in, but Sony did not hand out the PS Cloud cookie. Paste it below instead." }
                        await model.loadCloudCatalog()
                    }
                }
                .navigationTitle("PlayStation Network").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showLogin = false } } }
            }
        }
    }

    private var signIn: some View {
        Form {
            Section {
                Text("Stream PS5 and PS4 games from Sony's cloud, no console needed. Needs an active PS Plus Premium subscription.")
                Button { showLogin = true } label: { Label("Sign in to PS Cloud", systemImage: "icloud") }
                    .disabled(duid.isEmpty)
            } header: { Text("PS Cloud") }

            Section {
                SecureField("NPSSO", text: $pasted)
                Button("Save") { model.npsso = pasted.trimmingCharacters(in: .whitespacesAndNewlines); pasted = ""
                    Task { await model.loadCloudCatalog() } }
                    .disabled(pasted.count < 20)
            } header: { Text("Or paste your sign-in cookie") } footer: {
                Text("In Safari, sign in at playstation.com, then open ca.account.sony.com/api/v1/ssocookie and copy the npsso value. It stays in this iPad's Keychain.")
            }
        }
    }

    private var shown: [CloudGame] {
        let all = model.cloudCatalog?.games ?? []
        return all.filter { g in
            (search.isEmpty || g.title.localizedCaseInsensitiveContains(search)) &&
            (filter == .all || (filter == .owned && g.isOwned == true) || (filter == .plus && g.plusCatalog == true))
        }
    }

    private var games: some View {
        ScrollView {
            Picker("Show", selection: $filter) { ForEach(Filter.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).padding(.horizontal)
            if model.cloudCatalog == nil && !model.cloudBusy {
                ContentUnavailableView("No games loaded", systemImage: "icloud.slash",
                                       description: Text("Pull down to load the PS Plus catalog."))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 16) {
                ForEach(shown) { game in
                    Button { Task { await model.playCloud(game) } } label: { GameCard(game: game) }
                        .buttonStyle(.plain)
                        .disabled(!game.canStream || model.cloudBusy)
                }
            }
            .padding()
        }
        .searchable(text: $search, prompt: "Search games")
        .refreshable { await model.loadCloudCatalog(refresh: true) }
    }
}

private struct GameCard: View {
    let game: CloudGame
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AsyncImage(url: game.cover) { img in img.resizable().scaledToFill() } placeholder: {
                Rectangle().fill(.quaternary).overlay(Image(systemName: "gamecontroller").font(.title))
            }
            .frame(height: 150).frame(maxWidth: .infinity).clipped()
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .topLeading) {
                Text(game.platformLabel).font(.caption2.bold()).padding(4)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4)).padding(6)
            }
            Text(game.title).font(.subheadline).lineLimit(2)
            Text(game.canStream ? (game.isOwned == true ? "Owned" : "PS Plus") : "Not streamable")
                .font(.caption).foregroundStyle(.secondary)
        }
        .opacity(game.canStream ? 1 : 0.45)
    }
}
