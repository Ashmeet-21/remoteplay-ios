import SwiftUI

@main
struct RemotePlayApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var steam = SteamModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(steam)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var steam: SteamModel

    var body: some View {
        Group {
            if let s = steam.session {
                SteamStreamView(session: s)
            } else if let session = model.session {
                StreamView(session: session)
            } else if model.account == nil {
                SignInView()
            } else {
                ConsolesView()
            }
        }
        .alert("Remote Play", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
    }
}
