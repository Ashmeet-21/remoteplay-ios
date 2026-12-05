import SwiftUI
import WebKit

struct SignInView: View {
    @EnvironmentObject var model: AppModel
    @State private var showLogin = false
    @State private var duid = ChiakiCore.newClientDUID() ?? ""

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "gamecontroller.fill").font(.system(size: 64))
            Text("Remote Play").font(.largeTitle.bold())
            Text("Sign in with the PlayStation Network account that owns your console. Your password goes only to Sony's sign-in page.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 460)
            Button { showLogin = true } label: {
                Label("Sign in to PSN", systemImage: "person.crop.circle").frame(minWidth: 220)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).disabled(model.busy || duid.isEmpty)
            if model.busy { ProgressView("Signing in…") }
            Text("libchiaki \(model.libStatus)").font(.caption.monospaced()).foregroundStyle(.tertiary)
        }
        .padding()
        .sheet(isPresented: $showLogin) {
            NavigationStack {
                PSNLoginWebView(url: PSNAuth.loginURL(duid: duid)) { code, npsso in
                    showLogin = false
                    Task { await model.finishSignIn(code: code, duid: duid, npsso: npsso) }
                }
                .navigationTitle("PlayStation Network").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showLogin = false } } }
            }
        }
    }
}

/// Sony's login page in a web view; catches the redirect that carries the one-time code,
/// and Sony's sign-in cookie (NPSSO) that PS Cloud needs, so one sign-in covers both.
struct PSNLoginWebView: UIViewRepresentable {
    let url: URL
    let onCode: (_ code: String, _ npsso: String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent() // fresh login every time, nothing left behind
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onCode: (String, String?) -> Void
        private var done = false
        init(onCode: @escaping (String, String?) -> Void) { self.onCode = onCode }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = action.request.url, let code = PSNAuth.code(fromRedirect: url) {
                decisionHandler(.cancel)
                guard !done else { return }
                done = true
                webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [onCode] cookies in
                    let npsso = cookies.first { $0.name == "npsso" && $0.domain.hasSuffix("sony.com") }?.value
                    onCode(code, npsso)
                }
                return
            }
            decisionHandler(.allow)
        }
    }
}
