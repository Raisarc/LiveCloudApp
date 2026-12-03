import SwiftUI
import WebKit

/// Signs in through pCloud's own login page (OAuth 2.0, implicit grant).
///
/// The page is shown in an in-app web view. pCloud handles the password, the SMS code
/// and any other checks there, then redirects to `http://localhost/livecloud#access_token=...`.
/// The web view catches that redirect before anything loads, so no website is needed.
/// Only the client ID is in the app; there is no client secret to leak.
enum PCloudSignIn {
    static let clientID = "iGmYUoUAzOm"
    static let redirectURI = "http://localhost/livecloud"

    static func authorizeURL(state: String) -> URL {
        var comps = URLComponents(string: "https://my.pcloud.com/oauth2/authorize")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "token"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state),
        ]
        return comps.url!
    }

    static func isRedirect(_ url: URL) -> Bool {
        url.host == "localhost" && url.path.hasPrefix("/livecloud")
    }

    /// Reads the token and the account's API host from the redirect.
    static func parse(_ callback: URL, expectedState: String) throws -> (host: String, token: String) {
        var values: [String: String] = [:]
        for part in [callback.fragment, URLComponents(url: callback, resolvingAgainstBaseURL: false)?.query] {
            guard let part, let items = URLComponents(string: "x:?\(part)")?.queryItems else { continue }
            for item in items { if let v = item.value { values[item.name] = v } }
        }
        if let err = values["error"] {
            throw PCloudError(message: "pCloud sign-in failed: \(values["error_description"] ?? err)")
        }
        guard values["state"] == expectedState else {
            throw PCloudError(message: "pCloud sign-in failed: the reply didn't match the request.")
        }
        guard let token = values["access_token"], !token.isEmpty else {
            throw PCloudError(message: "pCloud sign-in failed: no access token returned.")
        }
        let host: String
        if let h = values["hostname"], !h.isEmpty {
            host = h
        } else {
            host = values["locationid"] == "2" ? PCloudClient.euHost : PCloudClient.usHost
        }
        return (host, token)
    }
}

/// Sheet with pCloud's login page. Calls `onRedirect` once pCloud sends the browser back.
struct PCloudSignInSheet: View {
    let state: String
    let onRedirect: (URL) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            SignInWebView(url: PCloudSignIn.authorizeURL(state: state), onRedirect: onRedirect)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("pCloud sign-in")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: onCancel)
                    }
                }
        }
    }
}

private struct SignInWebView: UIViewRepresentable {
    let url: URL
    let onRedirect: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onRedirect: onRedirect) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onRedirect: (URL) -> Void
        private var done = false

        init(onRedirect: @escaping (URL) -> Void) { self.onRedirect = onRedirect }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url, PCloudSignIn.isRedirect(url) {
                decisionHandler(.cancel)
                if !done {
                    done = true
                    onRedirect(url)
                }
                return
            }
            decisionHandler(.allow)
        }
    }
}
