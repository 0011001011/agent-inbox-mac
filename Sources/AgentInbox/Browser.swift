import SwiftUI
import WebKit

/// Only the local Inbox is a WebKit origin. Plannotator routes remote reads and replies.
@MainActor
final class Browser: NSObject, WKNavigationDelegate, WKUIDelegate {
    let web: WKWebView
    let endpoint: Endpoint
    var onError: ((String?) -> Void)?

    init(endpoint: Endpoint) {
        self.endpoint = endpoint
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // This window has one notification provider: macOS. Leave all browser and
        // server preferences alone, including those of a separately open Chrome tab.
        let nativeNotices = WKUserScript(
            source: """
                Object.defineProperty(window, 'Notification', { value: undefined, configurable: true });
                for (const k of ['setAppBadge', 'clearAppBadge']) {
                    Object.defineProperty(navigator, k, { value: undefined, configurable: true });
                }
                """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        config.userContentController.addUserScript(nativeNotices)
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
    }

    var currentThread: String? {
        guard let url = web.url, endpoint.allows(url), let fragment = url.fragment,
            let thread = URLComponents(string: "?" + fragment)?.queryItems?.first(where: { $0.name == "thread" })?.value
        else { return nil }
        return thread
    }

    func show(_ target: Destination?, restoring thread: String? = nil) {
        // Only restore the thread, never the old origin or any untrusted URL parameters.
        var components = URLComponents(url: endpoint.base, resolvingAgainstBaseURL: false)!
        components.fragment = thread.flatMap { Destination.validID($0) ? "thread=\($0)" : nil } ?? ""
        let url = target?.url(at: endpoint) ?? components.url!
        guard url != web.url else { return }
        web.load(URLRequest(url: url))
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        if action.targetFrame?.isMainFrame == false {
            return decisionHandler(
                endpoint.allows(url) || ["about", "blob", "data"].contains(url.scheme) ? .allow : .cancel)
        }
        let same = endpoint.allows(url)
        if same && action.targetFrame != nil { return decisionHandler(.allow) }
        decisionHandler(.cancel)
        guard action.navigationType == .linkActivated else { return }
        if same { web.load(action.request) } else if url.scheme == "https" { NSWorkspace.shared.open(url) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onError?(nil) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { onError?("Could not open this page.") }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { onError?("Page load interrupted.") }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onError?("WebKit stopped unexpectedly.") }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void
    ) {
        guard frame.isMainFrame, let window = web.window else { return completionHandler(nil) }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.beginSheetModal(for: window) { answer in completionHandler(answer == .OK ? panel.urls : nil) }
    }
}

struct WebPane: NSViewRepresentable {
    let page: Browser
    func makeNSView(context: Context) -> WKWebView { page.web }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
