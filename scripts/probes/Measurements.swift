// Included only in the disposable demo. The build script counts actual encoder
// invocations and WebKit loads in the copy, leaving production code untouched.
import AppKit
import WebKit

@MainActor enum Measurements {
    static var encoded = 0
    static var loads = 0

    static func measure(_ label: String, _ record: (String) -> Void, count: Int = 30, run: (Int) -> Void) {
        var times = [Double]()
        for n in 0..<3 { run(n) }
        encoded = 0
        for n in 3..<(count + 3) {
            let start = CACurrentMediaTime()
            run(n)
            times.append((CACurrentMediaTime() - start) * 1000)
        }
        times.sort()
        record(String(format: "%@ n=%d snapshots=%d median_ms=%.3f p95_ms=%.3f max_ms=%.3f",
                      label, count, encoded, (times[count/2] + times[(count-1)/2]) / 2,
                      times[Int(ceil(Double(count)*0.95))-1], times.last!))
    }

    static func actions(_ record: (String) -> Void) {
        for count in [100, 1000, 5000] {
            let suite = "local.SidePad.Measure.\(UUID())"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let store = WorkspaceStore(defaults: defaults)
            let today = store.today
            let tasks = (0..<count).map { i -> TaskItem in
                var task = TaskItem(title: "Record the next checkpoint \(i)", isCompleted: i % 2 == 0, sortOrder: i)
                task.schedule(today)
                if task.isCompleted {
                    task.progressEvents = [ProgressEvent(summary: "Task completed", source: .taskChange,
                        taskID: task.id, taskTitle: task.title, taskCompleted: true)]
                }
                return task
            }
            try! store.replaceTasks(tasks)
            store.defaultPage = .lastOpened
            measure("store \(count) navigate", record) { n in
                precondition(store.navigate(to: n % 2 == 0 ? .tasks : .today, composing: false))
            }
            measure("store \(count) delay", record) { n in store.hoverDelay = Double(n % 30) / 20 }
            measure("store \(count) resize", record) { n in
                store.setSize(CGSize(width: 420 + n, height: 560), for: .tasks)
            }
            let restored = WorkspaceStore(defaults: defaults)
            precondition(restored.hoverDelay == store.hoverDelay && restored.tasksSize == store.tasksSize &&
                         restored.selection == store.selection && restored.tasks == tasks)
        }
    }

    static func rss(_ label: String, _ record: (String) -> Void) {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid,rss,comm"]
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return }
        let listing = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        var own = 0
        var web = [Int32: Int]()
        for row in listing.split(separator: "\n") {
            let fields = row.split(separator: " ", maxSplits: 2)
            guard fields.count == 3, let pid = Int32(fields[0]), let rss = Int(fields[1]) else { continue }
            if pid == getpid() { own = rss }
            if fields[2].contains("com.apple.WebKit.WebContent") { web[pid] = rss }
        }
        if label == "initial" { oldWeb = Set(web.keys) }
        let fresh = web.filter { !oldWeb.contains($0.key) }
        record("\(label) RSS_KiB app=\(own) new_WebContent=\(fresh.values.reduce(0,+)) processes=\(fresh.count)")
    }
    private static var oldWeb = Set<Int32>()

    static func faviconCache(_ record: (String) -> Void) throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let sample = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("Threads V2 Demo Data/Icons/favicon-atlas.example.org")
        let urls = (1...16).map { URL(string: "https://sample\($0).example.org")! }
        for url in urls { try files.copyItem(at: sample, to: root.appendingPathComponent("favicon-" + url.host!)) }
        var icons = FaviconStore(directory: root)
        measure("16 SVGs fresh store disk+decode", record, count: 16) { _ in
            icons = FaviconStore(directory: root)
            for url in urls { icons.readCache(for: url) }
        }
        guard icons.images.count == 16 else { record("FAILED cache"); exit(1) }
        measure("16 SVGs in-memory", record) { _ in
            for url in urls { icons.readCache(for: url) }
        }
    }

    static func roundTrip(_ c: PanelController, _ site: WebItem, _ record: (String) -> Void) async -> Bool {
        let store = c.store
        let web = c.webContent
        let first = web.webView!
        func wait() async { try? await Task.sleep(for: .milliseconds(420)) }
        func state(_ view: WKWebView) async -> String {
            (try? await view.evaluateJavaScript("JSON.stringify([note.value,scrollY,location.hash,history.length])")) as? String ?? "unavailable"
        }
        _ = try? await first.evaluateJavaScript("history.pushState(null,'','#first');note.value='Offline A';scrollTo(0,140);''")
        await wait()
        let before = await state(first)
        rss("A", record)
        let start = loads
        store.selection = .web(WebItem.chatGPTID)
        await wait()
        let second = web.webView!
        let b = await state(second)
        rss("B", record)
        store.selection = .web(site.id)
        await wait()
        let after = await state(web.webView!)
        record("ABA \(before) -> \(b) -> \(after) distinct=\(first !== second) loads_B_and_return=\(loads - start)")
        rss("return", record)
        guard first !== second, first === web.webView, before == after, before.contains("Offline A"),
              before.contains("140"), !b.contains("Offline A"), loads == start + 1 else { return false }
        // WebKit can replace same-document about:blank history. Navigate
        // two actual, distinct local documents for Back and Forward.
        for path in ["one", "two"] {
            first.load(URLRequest(url: URL(string: "offline-asset://history/" + path)!))
            await wait()
        }
        store.selection = .web(WebItem.chatGPTID)
        await wait()
        store.selection = .web(site.id)
        await wait()
        let canBack = web.canGoBack
        web.goBack()
        await wait()
        let back = first.title
        let canForward = web.canGoForward
        web.goForward()
        await wait()
        let forward = first.title
        record("History back=\(canBack) \(back ?? "-"), forward=\(canForward) \(forward ?? "-")")
        guard canBack, canForward, back == "one", forward == "two", first === web.webView else { return false }
        _ = try? await first.evaluateJavaScript("window.reloaded='no';''")
        web.reload()
        await wait()
        let reloaded = (try? await first.evaluateJavaScript("typeof window.reloaded")) as? String
        web.sleep(WebItem.chatGPTID)
        guard web.retainedIDs == [site.id], second.navigationDelegate == nil else { return false }
        web.load(site.url)
        await wait()
        let home = await state(first)
        record("Home \(home), reload cleared script=\(reloaded == "undefined"), external target=\(web.lastURL(for: site))")
        return !home.contains("Offline A") && reloaded == "undefined" && web.lastURL(for: site) == site.url
    }
}

// Deterministic local delay for observing real estimatedProgress without connecting to a server.
@MainActor final class ProbeScheme: NSObject, WKURLSchemeHandler {
    private var pending = [ObjectIdentifier: Task<Void, Never>]()
    func webView(_ view: WKWebView, start task: WKURLSchemeTask) {
        if let url = task.request.url, url.host == "history" {
            let bytes = Data("<html><title>\(url.lastPathComponent)</title><body>Offline</body></html>".utf8)
            task.didReceive(URLResponse(url: url, mimeType: "text/html",
                                        expectedContentLength: bytes.count, textEncodingName: "utf-8"))
            task.didReceive(bytes)
            task.didFinish()
            return
        }
        let key = ObjectIdentifier(task)
        pending[key] = Task { @MainActor in
            defer { pending[key] = nil }
            do { try await Task.sleep(for: .milliseconds(1050)) } catch { return }
            let bytes = Data("<svg xmlns='http://www.w3.org/2000/svg' width='1' height='1'/>".utf8)
            task.didReceive(URLResponse(url: task.request.url!, mimeType: "image/svg+xml",
                                        expectedContentLength: bytes.count, textEncodingName: nil))
            task.didReceive(bytes)
            task.didFinish()
        }
    }
    func webView(_ view: WKWebView, stop task: WKURLSchemeTask) {
        pending[ObjectIdentifier(task)]?.cancel()
    }
}
