import SwiftUI

@main
struct RemotePlayApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

/// Phase 1 screen: proves libchiaki is linked and starts on the device.
/// Replaced by the consoles list in phase 2.
struct ContentView: View {
    @State private var status = "Starting…"

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "gamecontroller.fill").font(.system(size: 56))
            Text("Remote Play").font(.largeTitle.bold())
            Text(status).font(.body.monospaced()).multilineTextAlignment(.center)
        }
        .padding()
        .task { status = Self.selfTest() }
    }

    static func selfTest() -> String {
        switch ChiakiCore.initialize() {
        case .failure(let error): return "libchiaki init failed: \(error)"
        case .success:
            guard ChiakiCore.secureRandom(count: 16) != nil else { return "libchiaki ok, crypto random failed" }
            return "libchiaki ready\ncrypto ok"
        }
    }
}
