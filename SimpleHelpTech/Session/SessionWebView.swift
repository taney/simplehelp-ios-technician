import Combine
import SwiftUI
import WebKit

final class SessionWebController: NSObject, ObservableObject {
    let webView: WKWebView
    @Published var isSessionPage = false
    @Published var isLoading = true
    @Published var pageTitle = "WebTech"

    private var pendingTerminal = false

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        self.webView = webView
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    func load(_ url: URL, preferTerminal: Bool) {
        pendingTerminal = preferTerminal
        webView.load(URLRequest(url: url))
    }

    func reload() {
        webView.reload()
    }

    func evaluate(_ script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    func injectBridge() {
        webView.evaluateJavaScript(SessionBridge.bootstrap) { [weak self] _, _ in
            Task { @MainActor in
                await self?.refreshSessionState()
            }
        }
    }

    @MainActor
    func refreshSessionState() async {
        for _ in 0..<12 {
            let value = try? await webView.evaluateJavaScript(SessionBridge.isSessionPage)
            let detected = (value as? Bool) ?? (webView.url?.absoluteString.contains("/session") == true)
            isSessionPage = detected
            if detected {
                if pendingTerminal {
                    pendingTerminal = false
                    try? await Task.sleep(for: .milliseconds(1200))
                    evaluate(SessionBridge.terminal)
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }
}

extension SessionWebController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        pageTitle = webView.title ?? "WebTech"
        injectBridge()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }
}

extension SessionWebController: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}

struct SessionWebView: UIViewRepresentable {
    @ObservedObject var controller: SessionWebController

    func makeUIView(context: Context) -> WKWebView {
        controller.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
