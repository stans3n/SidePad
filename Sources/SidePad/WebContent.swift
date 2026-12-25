import AppKit
import Combine
import QuartzCore
import WebKit

final class ClickableWebView: WKWebView {
    // The outgoing representable may remain mounted until the next layout.
    // A late SwiftUI update must not uncover a page that lost selection.
    fileprivate(set) var siteSelected = true { didSet { updateVisibility() } }
    var workspaceCovered = false { didSet { updateVisibility() } }

    private func updateVisibility() {
        let hidden = !siteSelected || workspaceCovered
        guard isHidden != hidden else { return }
        isHidden = hidden
        // Commit the departing site's layer before creating the next page
        // or ordering out the panel can leave the old backing surface in use.
        if !siteSelected, window?.isVisible == true { CATransaction.flush() }
    }

    // Hidden views are excluded from hit testing, but AppKit can still try
    // to restore one directly without consulting acceptsFirstResponder.
    override var acceptsFirstResponder: Bool {
        !isHiddenOrHasHiddenAncestor && super.acceptsFirstResponder
    }
    override func becomeFirstResponder() -> Bool {
        !isHiddenOrHasHiddenAncestor && super.becomeFirstResponder()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { !isHiddenOrHasHiddenAncestor }
}

/// Progress updates invalidate just the two-point overlay, never the workspace.
@MainActor
final class WebLoadProgress: ObservableObject {
    @Published var fraction = 0.0
    @Published var generation = 0
}

@MainActor
final class WebContent: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    static let initialURL = URL(string: "https://chatgpt.com/")!

    @MainActor private final class Page {
        enum FirstDocument { case empty, presenting, ready }
        let id: UUID
        let siteURL: URL
        let view: ClickableWebView
        var navigation: WKNavigation?
        var firstDocument = FirstDocument.empty
        var failedURL: URL?
        var error: String?
        var loading = false
        var observations = [NSKeyValueObservation]()

        init(id: UUID, url: URL, isolated: Bool) {
            self.id = id
            siteURL = url
            view = ClickableWebView(frame: .zero, configuration: WebContent.configuration(isolated: isolated))
            view.autoresizingMask = [.width, .height]
        }

        func finishPresentation() {
            if firstDocument == .presenting { firstDocument = .ready }
        }

        func discard() {
            finishPresentation()
            view.siteSelected = false
            observations.removeAll()
            view.navigationDelegate = nil
            view.uiDelegate = nil
            view.stopLoading()
        }
    }

    @Published private var current: Page?
    private var recent: Page?
    private var siteSelected: Bool { current?.view.siteSelected == true }
    private var showingWebsite: Bool { siteSelected && current?.view.isHiddenOrHasHiddenAncestor == false }
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    var webView: ClickableWebView? { current?.view }
    var activeID: UUID? { current?.id }
    var retainedIDs: Set<UUID> { Set([current?.id, recent?.id].compactMap { $0 }) }
    @Published private(set) var sleepingIDs: Set<UUID> = []
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var loadError: String?
    @Published private(set) var isLoading = false
    @Published private(set) var isAwaitingFirstCommit = false
    private(set) var restorationURLs: [UUID: URL] = [:]
    let progress = WebLoadProgress()
    let icons: FaviconStore
    private let fixtureHTML: String?

    init(loadPage: Bool = true, icons: FaviconStore? = nil, fixtureHTML: String? = nil) {
        self.icons = icons ?? .forApplication(isolated: fixtureHTML != nil)
        self.fixtureHTML = fixtureHTML
        super.init()
        pressure.setEventHandler { [weak self] in self?.releaseInactivePages() }
        pressure.resume()
        if loadPage { wake(WebItem.chatGPTID, url: Self.initialURL) }
    }

    deinit { pressure.cancel() }

    func isActive(_ id: UUID) -> Bool { !sleepingIDs.contains(id) }
    func lastURL(for item: WebItem) -> URL { restorationURLs[item.id] ?? item.url }

    func select(_ selection: WorkspaceSelection, store: WorkspaceStore?) {
        if let previous = activeID, selection != .web(previous) {
            if let url = webView?.url { rememberURL(url, for: previous) }
            if store?.webItem(id: previous)?.autoSleepWhenInactive == true { sleep(previous) }
        }
        guard case let .web(id) = selection, let item = store?.webItem(id: id) else {
            webView?.siteSelected = false
            return
        }
        wake(id, url: item.url)
    }

    func releaseInactivePages() {
        if let id = recent?.id { sleep(id) }
        if !siteSelected, let id = activeID { sleep(id) }
    }

    func sleep(_ id: UUID) {
        sleepingIDs.insert(id)
        if recent?.id == id {
            discard(recent)
            recent = nil
        }
        if current?.id == id {
            discard(current)
            current = nil
            syncControls()
        }
    }

    private func discard(_ page: Page?) {
        guard let page else { return }
        if let url = page.view.url { rememberURL(url, for: page.id) }
        page.discard()
    }

    func reconcile(_ items: [WebItem], selection: WorkspaceSelection) {
        let ids = Set(items.map(\.id))
        for id in retainedIDs.subtracting(ids) { sleep(id) }
        restorationURLs = restorationURLs.filter { ids.contains($0.key) }
        sleepingIDs.formIntersection(ids)
        for item in items where item.autoSleepWhenInactive && selection != .web(item.id) && retainedIDs.contains(item.id) {
            sleep(item.id)
        }
    }

    func wake(_ id: UUID, url: URL) {
        if sleepingIDs.contains(id) { sleepingIDs.remove(id) }
        if activeID == id && current?.siteURL == url {
            webView?.siteSelected = true
            return
        }
        webView?.siteSelected = false
        if let old = [current, recent].compactMap({ $0 }).first(where: { $0.id == id && $0.siteURL != url }) {
            discard(old)
            if old === current { current = nil } else { recent = nil }
            restorationURLs[id] = nil
        }
        // Detaching a WKWebView preserves the page's form fields, scroll and
        // history in WebKit. No DOM state is extracted or persisted.
        if let returning = recent, returning.id == id {
            recent = current
            current = returning
            returning.view.siteSelected = true
            syncControls()
            return
        }
        if let current {
            discard(recent)
            recent = current
        }
        let page = Page(id: id, url: url, isolated: fixtureHTML != nil)
        page.view.navigationDelegate = self
        page.view.uiDelegate = self
        page.observations = [page.view.observe(\.estimatedProgress) { [weak self] view, _ in
            Task { @MainActor [weak self, weak view] in
                guard let self, let view, view === self.webView, self.isLoading else { return }
                self.progress.fraction = view.estimatedProgress
            }
        }]
        observeNavigation(\.canGoBack, on: page)
        observeNavigation(\.canGoForward, on: page)
        observeNavigation(\.url, on: page)
        current = page
        load(restorationURLs[id] ?? url)
    }

    static func configuration(isolated: Bool) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isolated ? .nonPersistent() : .default()
        return configuration
    }

    private func observeNavigation<T>(_ path: KeyPath<ClickableWebView, T>, on page: Page) {
        page.observations.append(page.view.observe(path) { [weak self] view, _ in
            Task { @MainActor [weak self, weak view] in
                guard let self, let view, view === self.webView else { return }
                self.updateNavigation(view)
            }
        })
    }

    func load(_ url: URL) {
        guard let page = current else { return }
        page.finishPresentation()
        page.error = nil
        page.failedURL = nil
        page.loading = false
        if let fixtureHTML {
            page.navigation = page.view.loadHTMLString(fixtureHTML, baseURL: nil)
        } else {
            page.navigation = page.view.load(URLRequest(url: url))
        }
        syncControls()
        icons.refresh(page.siteURL)
    }

    func updateSite(_ item: WebItem, selected: Bool) {
        let retained = activeID == item.id ? current : (recent?.id == item.id ? recent : nil)
        guard retained?.siteURL != item.url else { return }
        if retained != nil { sleep(item.id) }
        rememberURL(item.url, for: item.id)
        // A changed origin must not inherit history or fields from the old URL.
        if retained != nil && selected { wake(item.id, url: item.url) }
    }
    // SwiftUI can deliver an action from the outgoing overlay after a selection
    // change. Never apply it to the new site's form or browsing history.
    func controls(_ item: WebItem) -> Bool {
        showingWebsite && current?.id == item.id && current?.siteURL == item.url
    }

    func retry(_ item: WebItem) {
        guard controls(item), current?.error != nil else { return }
        load(current?.failedURL ?? lastURL(for: item))
    }
    func rememberURL(_ url: URL, for id: UUID) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        restorationURLs[id] = url
    }
    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() {
        guard let page = current else { return }
        icons.refresh(page.siteURL)
        page.view.reload()
    }
    func stop() {
        current?.finishPresentation()
        current?.navigation = nil
        current?.loading = false
        webView?.stopLoading()
        syncControls()
    }

    private func page(for view: WKWebView) -> Page? {
        if view === current?.view { return current }
        if view === recent?.view { return recent }
        return nil
    }

    private func syncFirstDocument() {
        // load() returns a navigation before didStart arrives.
        let waiting = current?.firstDocument == .presenting ||
            (current?.firstDocument == .empty && current?.navigation != nil)
        if isAwaitingFirstCommit != waiting { isAwaitingFirstCommit = waiting }
    }

    private func syncControls() {
        syncFirstDocument()
        let loading = current?.loading == true
        if loading { progress.generation &+= 1 }
        progress.fraction = loading ? (webView?.estimatedProgress ?? 0) : 0
        if isLoading != loading { isLoading = loading }
        if loadError != current?.error { loadError = current?.error }
        updateNavigation(webView)
    }

    private func updateNavigation(_ view: WKWebView?) {
        let back = view?.canGoBack == true, forward = view?.canGoForward == true
        if canGoBack != back { canGoBack = back }
        if canGoForward != forward { canGoForward = forward }
        if let id = activeID, let url = view?.url { rememberURL(url, for: id) }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard let page = page(for: webView) else { return }
        page.finishPresentation()
        page.navigation = navigation
        page.error = nil
        page.failedURL = nil
        page.loading = true
        if page === current { syncControls() }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let page = page(for: webView), navigation === page.navigation else { return }
        if page.firstDocument == .empty { page.firstDocument = .ready }
        page.loading = false
        page.navigation = nil
        if page === current { syncControls() }
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let page = page(for: webView), let navigation, navigation === page.navigation else { return }
        if page.firstDocument == .empty {
            // WebKit can commit and finish before the first layer reaches
            // the screen. Keep the indicator for a few frames on cold opens
            // only. Each Page can enter .presenting once, never on return.
            page.firstDocument = page === current && showingWebsite ? .presenting : .ready
            if page.firstDocument == .presenting {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) { [weak self, weak page] in
                    guard let self, let page, page.firstDocument == .presenting else { return }
                    page.finishPresentation()
                    if page === self.current { self.syncFirstDocument() }
                }
            }
        }
        guard page === current else { return }
        syncFirstDocument()
        updateNavigation(webView)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        let scheme = url.scheme?.lowercased() ?? ""
        if ["http", "https", "about", "blob"].contains(scheme) {
            decisionHandler(.allow)
        } else {
            if webView === self.webView, showingWebsite, fixtureHTML == nil, navigationAction.navigationType == .linkActivated,
               !["javascript", "data", "file", ""].contains(scheme) { NSWorkspace.shared.open(url) }
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if webView === self.webView, showingWebsite, fixtureHTML == nil, navigationAction.targetFrame == nil,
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
        guard let page = page(for: view), request === page.navigation else { return }
        page.finishPresentation()
        page.loading = false
        page.navigation = nil
        defer { if page === current { syncControls() } }
        guard !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled),
              !(error.domain == "WebKitErrorDomain" && error.code == 102) else { return }
        if let url = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL,
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") { page.failedURL = url }
        if error.domain == NSURLErrorDomain {
            switch error.code {
            case NSURLErrorNotConnectedToInternet:
                page.error = "You’re offline. Check your internet connection and try again."
            case NSURLErrorTimedOut:
                page.error = "The website took too long to respond. Try again in a moment."
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost:
                page.error = "The website couldn’t be reached. Check the address and your connection."
            default: page.error = error.localizedDescription
            }
        } else { page.error = error.localizedDescription }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let page = page(for: webView) else { return }
        if page !== current || !siteSelected { sleep(page.id); return }
        webView.reload()
    }
}
