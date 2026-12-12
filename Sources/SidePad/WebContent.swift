import AppKit
import Combine
import WebKit

final class ClickableWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class WebContent: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    static let initialURL = URL(string: "https://chatgpt.com/")!
    @Published private(set) var webView: WKWebView?
    @Published private(set) var sleepingIDs: Set<UUID> = []
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var loadError: String?
    @Published private(set) var isLoading = false
    private var failedURL: URL?
    private var navigation: WKNavigation?
    private(set) var restorationURLs: [UUID: URL] = [:]
    private(set) var activeID: UUID?

    let icons: FaviconStore
    private let fixtureHTML: String?
    private var siteURL: URL?

    init(loadPage: Bool = true, icons: FaviconStore? = nil, fixtureHTML: String? = nil) {
        self.icons = icons ?? .forApplication(isolated: fixtureHTML != nil)
        self.fixtureHTML = fixtureHTML
        super.init()
        if loadPage { open(WebItem.chatGPTID, url: Self.initialURL) }
    }

    func isActive(_ id: UUID) -> Bool { !sleepingIDs.contains(id) }
    func lastURL(for item: WebItem) -> URL { restorationURLs[item.id] ?? item.url }

    func select(_ selection: WorkspaceSelection, store: WorkspaceStore?) {
        if let previous = activeID, selection != .web(previous) {
            if let url = webView?.url { rememberURL(url, for: previous) }
            if store?.webItem(id: previous)?.autoSleepWhenInactive == true { sleep(previous) }
        }
        guard case let .web(id) = selection, let item = store?.webItem(id: id) else { return }
        if activeID != id || webView == nil { wake(id, url: item.url) }
    }

    func sleep(_ id: UUID) {
        sleepingIDs.insert(id)
        guard activeID == id else { return }
        if let url = webView?.url { rememberURL(url, for: id) }
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView = nil // The SwiftUI container detaches this view; WebKit may retain its process/cache separately.
        activeID = nil
        navigation = nil
        resetLoadState()
        canGoBack = false
        canGoForward = false
    }

    func wake(_ id: UUID, url: URL) {
        sleepingIDs.remove(id)
        if activeID == id, webView != nil { return }
        open(id, url: url)
    }

    static func configuration(isolated: Bool) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isolated ? .nonPersistent() : .default()
        return configuration
    }

    private func open(_ id: UUID, url: URL) {
        activeID = id
        siteURL = url
        if webView == nil {
            let configuration = Self.configuration(isolated: fixtureHTML != nil)
            let view = ClickableWebView(frame: .zero, configuration: configuration)
            view.navigationDelegate = self
            view.uiDelegate = self
            view.autoresizingMask = [.width, .height]
            webView = view
        }
        load(restorationURLs[id] ?? url)
    }

    func load(_ url: URL) {
        resetLoadState()
        guard let webView else { return }
        if let fixtureHTML {
            navigation = webView.loadHTMLString(fixtureHTML, baseURL: nil)
        } else {
            navigation = webView.load(URLRequest(url: url))
        }
        if let siteURL { icons.refresh(siteURL) }
    }

    func updateSite(_ item: WebItem, selected: Bool) {
        rememberURL(item.url, for: item.id)
        guard activeID == item.id, siteURL != item.url else { return }
        if selected {
            siteURL = item.url
            load(item.url)
        } else {
            // A background editor must never navigate the currently displayed site.
            sleep(item.id)
            rememberURL(item.url, for: item.id)
        }
    }
    func retry(_ item: WebItem) { load(failedURL ?? lastURL(for: item)) }
    private func resetLoadState() {
        failedURL = nil
        loadError = nil
        isLoading = false
    }
    func rememberURL(_ url: URL, for id: UUID) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        restorationURLs[id] = url
    }
    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() {
        guard let webView else { return }
        if let siteURL { icons.refresh(siteURL) }
        webView.reload()
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        self.navigation = navigation
        loadError = nil
        failedURL = nil
        isLoading = true
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView, navigation === self.navigation else { return }
        resetLoadState()
        updateNavigation(webView)
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard navigation === self.navigation else { return }
        updateNavigation(webView)
    }
    private func updateNavigation(_ view: WKWebView) {
        guard view === webView else { return }
        canGoBack = view.canGoBack
        canGoForward = view.canGoForward
        if let id = activeID, let url = view.url { rememberURL(url, for: id) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        let scheme = url.scheme?.lowercased() ?? ""
        if ["http", "https", "about", "blob"].contains(scheme) {
            decisionHandler(.allow)
        } else {
            if navigationAction.navigationType == .linkActivated,
               !["javascript", "data", "file", ""].contains(scheme) { NSWorkspace.shared.open(url) }
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil,
           let scheme = navigationAction.request.url?.scheme?.lowercased(),
           ["http", "https"].contains(scheme) { webView.load(navigationAction.request) }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleFailure(webView, navigation, error as NSError)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleFailure(webView, navigation, error as NSError)
    }

    private func handleFailure(_ view: WKWebView, _ request: WKNavigation?, _ error: NSError) {
        guard view === webView, request === navigation else { return }
        isLoading = false
        guard !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled),
              !(error.domain == "WebKitErrorDomain" && error.code == 102) else { return }
        if let url = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL,
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") { failedURL = url }
        if error.domain == NSURLErrorDomain {
            switch error.code {
            case NSURLErrorNotConnectedToInternet:
                loadError = "You’re offline. Check your internet connection and try again."
            case NSURLErrorTimedOut:
                loadError = "The website took too long to respond. Try again in a moment."
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost:
                loadError = "The website couldn’t be reached. Check the address and your connection."
            default: loadError = error.localizedDescription
            }
        } else { loadError = error.localizedDescription }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        NSLog("Side Pad web content process terminated")
        webView.reload()
    }
}
