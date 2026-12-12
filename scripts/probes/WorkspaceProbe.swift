// Compiled only in the private, disposable copies prepared by phase-ii-probe.sh.
import AppKit
import Foundation

@MainActor
enum WorkspaceProbe {
    static func run(_ c: PanelController) async {
        let env = ProcessInfo.processInfo.environment
        guard Bundle.main.object(forInfoDictionaryKey: "SidePadDemoV2") as? Bool == true,
              let output = env["SIDEPAD_PROBE_OUTPUT"], let label = env["SIDEPAD_PROBE_LABEL"],
              let started = Double(env["SIDEPAD_PROBE_START"] ?? "") else { fatalError("Missing isolated demo") }
        let root = URL(fileURLWithPath: output)
        precondition(c.threads.threads.contains { $0.title == "SidePad" })
        #if PHASE_TWO
        let sampleText = "# Field notes\n\nReview the **window switch** and log the result.\n今天的计划 · 先写草稿，再整理项目。\n\n- [x] Confirm the offline save\n- [ ] Review the next checkpoint\n\t- Include the test notes"
        if env["SIDEPAD_PROBE_REOPEN"] == "1" {
            precondition(c.presentation.mode == .window && c.window.isVisible && !c.panel.isVisible)
            let restored = c.store.documents.document(.day(c.store.displayedDay))
            precondition(restored.record.body == sampleText && restored.record.mirror == nil)
            precondition(c.store.tasks.contains { $0.title == "Draft a short test report" })
            precondition(c.store.tasks.contains { $0.title == "Check the first click in an inactive window" && $0.isCompleted })
            precondition(c.store.documents.settings.grants.isEmpty && c.store.documents.jobs.isEmpty)
            let status = "Window launch restored the daily notebook, task, completion and project with zero grants and jobs."
            try! status.write(to: root.appendingPathComponent("reopen.txt"), atomically: true, encoding: .utf8)
            print(status)
            NSApp.terminate(nil)
            return
        }
        #endif
        var lines = [String]()
        func record(_ line: String) { lines.append(line); print(line) }
        func now() -> Double { ProcessInfo.processInfo.systemUptime }
        func settle(_ ms: Int = 400) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func capture(_ window: NSWindow, _ name: String) async {
            await settle()
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            precondition(window.isVisible && window.windowNumber > 0)
            let file = root.appendingPathComponent(label + "-" + name + ".png")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", file.path]
            try? p.run()
            p.waitUntilExit()
            if p.terminationStatus == 0 && FileManager.default.fileExists(atPath: file.path) {
                record("captured \(name) frame \(window.frame.size)")
            } else {
                guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: file)
                record("content-only \(name) frame \(window.frame.size)")
            }
        }
        func sample(_ mode: String) async {
            await settle(650)
            let start = now(), initial = clock()
            try? await Task.sleep(for: .seconds(3))
            let cpu = Double(clock() - initial) / Double(CLOCKS_PER_SEC)
            let wall = now() - start
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/ps")
            p.arguments = ["-o", "rss=", "-p", String(ProcessInfo.processInfo.processIdentifier)]
            p.standardOutput = pipe
            try? p.run()
            p.waitUntilExit()
            let rss = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            record("\(mode) seconds \(wall) CPU percent \(cpu / wall * 100) RSS KiB \(rss)")
        }
        c.panel.displayIfNeeded()
        record("spawn_to_demo_display_ms \((Date().timeIntervalSince1970 - started) * 1000)")
        NSApp.appearance = NSAppearance(named: .aqua)
        await sample("threads")
        c.hide(animated: false)
        await sample("hidden")
        var warm = [Double]()
        for _ in 0..<7 {
            let mark = now()
            c.show(animated: false)
            c.panel.displayIfNeeded()
            warm.append((now() - mark) * 1000)
            await settle(100)
            c.hide(animated: false)
            await settle(100)
        }
        record("warm_nonanimated_show_ms \(warm)")
        c.show(animated: false)
        if let item = c.threads.threads.first(where: { $0.title == "SidePad" }) {
            c.threadsViewState.open(item.id, coordinator: c.threadsCoordinator)
        }
        await capture(c.panel, "project")
        c.store.selection = .today
        c.store.todayWidth = 400
        await settle()
        #if PHASE_TWO
        let doc = c.store.documents.document(.day(c.store.displayedDay))
        doc.edit(sampleText)
        precondition(doc.flush())
        #endif
        await capture(c.panel, "today")
        NSApp.appearance = NSAppearance(named: .darkAqua)
        await capture(c.panel, "today-dark")
        #if PHASE_TWO
        c.store.todayWidth = 280
        c.hide(animated: false)
        c.show(animated: false)
        await capture(c.panel, "narrow")
        c.store.todayWidth = 400
        c.switchMode(to: .window, animated: false)
        c.window.setContentSize(NSSize(width: 840, height: 660))
        c.window.center()
        await capture(c.window, "window-dark")
        NSApp.appearance = NSAppearance(named: .aqua)
        await capture(c.window, "window-light")
        await sample("window")
        c.window.setContentSize(NSSize(width: 540, height: 440))
        await capture(c.window, "window-small")
        c.store.capture("Questions for Monday’s review", kind: .idea)
        c.store.capture("https://example.org/reference", kind: .link)
        c.store.capture("Draft a short test report", kind: .task, day: c.store.today.adding(1))
        c.store.selection = .tasks
        await capture(c.window, "inbox")
        c.store.selection = .threads
        await capture(c.window, "project-window")
        c.store.selection = .today
        NSApp.sendAction(Selector(("showNotionSettings")), to: NSApp.delegate, from: nil)
        await settle()
        if let window = NSApp.windows.first(where: { $0.title == "SidePad Settings" }) {
            await capture(window, "settings")
            window.orderOut(nil)
        }
        c.switchMode(to: .edge, animated: false)
        let start = now()
        for n in 1...20 {
            doc.edit(sampleText + "\n\(n)")
            precondition(doc.flush())
        }
        record("20_local_saves_ms \((now() - start) * 1000)")
        doc.edit(sampleText)
        precondition(doc.flush())
        c.store.toggleCompleted(c.store.tasks.first { $0.title == "Check the first click in an inactive window" }!.id)
        c.presentation.launch = .window
        #endif
        let projects = (0..<200).map { ThreadRecord(title: "Synthetic project \($0)") }
        var tasks = [TaskItem]()
        for n in 0..<4000 {
            let project = projects[n % projects.count]
            tasks.append(TaskItem(title: "Sample task \(n)", sortOrder: n, threadID: project.id))
        }
        let projectionStart = now()
        let stations = projects.reduce(0) { count, project in
            count + ThreadOverviewProjection.journey(thread: project, tasks: tasks).count
        }
        precondition(stations == 400)
        record("200_project_journeys_4000_tasks_ms \((now() - projectionStart) * 1000)")
        let results = root.appendingPathComponent(label + ".txt")
        try? lines.joined(separator: "\n").write(to: results, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
