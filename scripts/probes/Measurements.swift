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

    static func roundTrip(_ c: PanelController, _ site: WebItem, _ record: (String) -> Void) async {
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
        web.sleep(WebItem.chatGPTID)
    }
}
