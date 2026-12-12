// Compiled only into the disposable V2 apps in phase-ii-probe.sh.
import AppKit
import Foundation
import WebKit

#if ADAPTIVE
import SwiftUI

@MainActor @Observable final class ProbeOptions {
    static let shared = ProbeOptions()
    var reduced = false
}
#endif

@MainActor enum WorkspaceProbe {
    static func run(_ c: PanelController) async {
        let env = ProcessInfo.processInfo.environment
        guard Bundle.main.object(forInfoDictionaryKey: "SidePadDemoV2") as? Bool == true,
              let output = env["SIDEPAD_PROBE_OUTPUT"], let label = env["SIDEPAD_PROBE_LABEL"],
              NSScreen.main != nil else { fatalError("Requires isolated V2 demo with WindowServer") }
        let root = URL(fileURLWithPath: output)
        let store = c.store
        let project = c.threads.threads.first { $0.title == "SidePad" }!
        let sample = "# Field notes\n\nReview the **window switch** and log the result.\n今天的计划 · 先写草稿，再整理项目。\n\n- [x] Confirm the offline save\n- [ ] Review the next checkpoint\n\t- Include the test notes"
        var lines = [String]()
        func record(_ line: String) {
            lines.append(line)
            print(line)
            if env["SIDEPAD_PROBE_REOPEN"] == nil {
                try! lines.joined(separator: "\n").write(to: root.appendingPathComponent(label + ".txt"), atomically: true, encoding: .utf8)
            }
        }
        func settle(_ ms: Int = 300) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func capture(_ w: NSWindow, _ name: String, wait: Int = 370) async {
            await settle(wait)
            w.contentView?.layoutSubtreeIfNeeded()
            w.displayIfNeeded()
            precondition(w.isVisible && w.windowNumber > 0)
            let file = root.appendingPathComponent(label + "-" + name + ".png")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l", "\(w.windowNumber)", file.path]
            try! p.run()
            p.waitUntilExit()
            precondition(p.terminationStatus == 0 && FileManager.default.fileExists(atPath: file.path))
            record("\(name) frame \(w.frame.size) content \(w.contentView!.frame.size)")
        }
        func resize(_ w: NSWindow, _ x: CGFloat, _ y: CGFloat) {
            w.setFrame(NSRect(origin: w.frame.origin, size: NSSize(width: x, height: y)), display: true)
            w.center()
        }
        func settings(_ selector: String = "showSettings") {
            precondition(NSApp.sendAction(Selector((selector)), to: NSApp.delegate, from: nil))
        }
        func separate() -> NSWindow {
            NSApp.windows.first { $0.isVisible && $0 !== c.window && $0 !== c.panel && $0.styleMask.contains(.titled) }!
        }
        record(ProcessInfo.processInfo.operatingSystemVersionString)
        #if ADAPTIVE
        if env["SIDEPAD_PROBE_REOPEN"] == "1" {
            precondition(c.presentation.mode == .window && !c.panel.isVisible && c.window.isVisible)
            precondition(!c.settings.isOpen && Localization.shared.choice == .simplifiedChinese)
            precondition(!c.presentation.sidebarExpanded && store.tasks.contains { $0.title == "Draft a short test report" })
            precondition(store.documents.document(.day(store.displayedDay)).record.body == sample)
            precondition(store.documents.settings.grants.isEmpty && store.documents.jobs.isEmpty)
            await capture(c.window, "reopened")
            precondition(c.webContent.icons.images.count == 2 && c.webContent.webView == nil)
            try! "Window, language, sidebar, offline icons, project, task and daily notebook restored. Zero grants and jobs."
                .write(to: root.appendingPathComponent("reopen.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
            return
        }
        Localization.shared.choice = .english
        #endif
        NSApp.appearance = NSAppearance(named: .aqua)
        let doc = store.documents.document(.day(store.displayedDay))
        doc.edit(sample)
        precondition(doc.flush())
        if store.websites.isEmpty { precondition(store.addWebsite(name: "Field Atlas", urlText: "https://atlas.example.org/") == nil) }
        let site = store.websites[0]
        c.webContent.sleep(site.id)
        store.selection = .tasks
        c.switchMode(to: .window, animated: false)
        let w = c.window
        resize(w, 900, 720)
        await capture(w, "tasks-empty-inbox")
        store.capture("Questions for Monday’s review", kind: .idea)
        store.capture("https://example.org/reference", kind: .link)
        store.capture("Draft a short test report", kind: .task, day: store.today.adding(1))
        store.capture("Keep a copy of the annotated draft", kind: .note)
        try! store.classify(store.tasks.last!.id, as: .note, retain: true)
        await capture(w, "tasks")
        #if ADAPTIVE
        func views<T: NSView>(_ type: T.Type, in parent: NSView) -> [T] {
            if let view = parent as? T { return [view] }
            return parent.subviews.flatMap { views(type, in: $0) }
        }
        let picker = views(CaptureTypePicker.Popup.self, in: c.workspaceRoot).first!
        record("Inbox popup bounds \(picker.bounds) items \(picker.itemTitles)")
        precondition(picker.itemTitles.count == 5 && picker.bounds.width == 36 && picker.bounds.height == 36)
        let fields = views(NSTextField.self, in: c.workspaceRoot)
        for field in fields {
            let rect = field.alignmentRect(forFrame: field.frame)
            let origin = field.superview!.convert(rect, to: nil).minX
            if field.placeholderString?.isEmpty == false {
                record("Field \(field.placeholderString!) at \(field.convert(field.bounds, to: nil)), text x \(origin)")
                precondition(abs(origin - picker.convert(picker.bounds, to: nil).midX - 22) <= 1)
            }
        }
        func key(_ value: String, _ code: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                characters: value, charactersIgnoringModifiers: value, isARepeat: false, keyCode: code)!
            return NSApp.mainMenu?.performKeyEquivalent(with: e) == true || w.performKeyEquivalent(with: e)
        }
        let shortcut = key("s", 1, modifiers: [.control, .command])
        await settle()
        record("Sidebar keyboard shortcut \(shortcut) preference \(c.presentation.sidebarExpanded)")
        precondition(shortcut && !c.presentation.sidebarExpanded)
        await capture(w, "collapsed")
        c.presentation.sidebarExpanded = true
        #endif
        resize(w, 1280, 850)
        await capture(w, "tasks-wide")
        store.selection = .today
        await capture(w, "today-wide")
        resize(w, 540, 440)
        await capture(w, "today-small")
        #if ADAPTIVE
        precondition(c.presentation.sidebarExpanded)
        #endif
        resize(w, 900, 720)
        await capture(w, "today")
        store.selection = .threads
        await capture(w, "threads")
        c.threadsViewState.open(project.id, coordinator: c.threadsCoordinator)
        resize(w, 1280, 850)
        await capture(w, "project-wide")
        resize(w, 900, 720)
        await capture(w, "project")
        resize(w, 540, 440)
        await capture(w, "project-small")
        resize(w, 900, 720)
        store.selection = .web(site.id)
        await capture(w, "website")
        #if ADAPTIVE
        let session = c.webContent.webView!
        settings()
        await settle()
        Localization.shared.choice = .simplifiedChinese
        await settle()
        precondition(c.webContent.webView === session && session.isHidden)
        c.settings.dismiss()
        await capture(w, "website-zh")
        precondition(c.webContent.webView === session && !session.isHidden)
        Localization.shared.choice = .english
        #endif
        c.webContent.sleep(site.id)
        await capture(w, "sleeping")
        store.selection = .today
        await settle()
        #if ADAPTIVE
        let notebook = views(MarkdownTextView.self, in: c.workspaceRoot).first!
        precondition(w.makeFirstResponder(notebook))
        let selection = (notebook.string as NSString).range(of: "今天的计划")
        notebook.setSelectedRange(selection)
        let undo = notebook.undoManager
        let menuKey = key(",", 43, modifiers: .command)
        await settle()
        record("Settings menu key \(menuKey) inline \(c.settings.host?.window === w)")
        precondition(menuKey && c.settings.host?.window === w)
        await capture(w, "settings-inline")
        func sequence(_ name: String) async {
            let host = c.settings.host!
            let choices = views(SettingsSegments.self, in: host).first!
            let focus = w.makeFirstResponder(choices)
            let right = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                characters: "\u{f703}", charactersIgnoringModifiers: "\u{f703}", isARepeat: false, keyCode: 124)!
            NSApp.sendEvent(right)
            await settle(250)
            record("\(name) segmented control focus \(focus), right arrow selected \(choices.selectedSegment), navigation \(c.settings.navigation.page)")
            precondition(focus && choices.selectedSegment == 1 && c.settings.navigation.page == .notion)
            await capture(w, name + "-keyboard", wait: 20)
            w.makeFirstResponder(nil)
            func pointer(_ type: NSEvent.EventType, _ position: CGFloat) {
                let point = choices.convert(NSPoint(x: choices.bounds.width * position, y: choices.bounds.midY), to: nil)
                let e = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1)!
                w.sendEvent(e)
            }
            c.settings.navigation.page = .general
            await capture(w, name + "-start", wait: 270)
            // Request four independent WindowServer captures. Don't block
            // SwiftUI's main thread while the selection is in flight.
            let start = ProcessInfo.processInfo.systemUptime
            pointer(.leftMouseDown, 0.625)
            pointer(.leftMouseUp, 0.625)
            var pending = [(Process, URL)]()
            var times = [Int]()
            for ms in [15, 65, 120, 260] {
                let elapsed = Int(1000 * (ProcessInfo.processInfo.systemUptime - start))
                if elapsed < ms { await settle(ms - elapsed) }
                let url = root.appendingPathComponent("\(label)-\(name)-\(ms).png")
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = ["-x", "-o", "-l", "\(w.windowNumber)", url.path]
                times.append(Int(1000 * (ProcessInfo.processInfo.systemUptime - start)))
                try! process.run()
                pending.append((process, url))
            }
            for (p, url) in pending {
                p.waitUntilExit()
                precondition(p.terminationStatus == 0 && FileManager.default.fileExists(atPath: url.path))
            }
            record("\(name) General → AI Capture. Capture requests at \(times) ms, not display timestamps")
            precondition(c.settings.navigation.page == .ai)
            pointer(.leftMouseDown, 0.625)
            pointer(.leftMouseDragged, 0.49)
            await capture(w, name + "-drag", wait: 250)
            precondition(c.settings.navigation.page == .ai)
            pointer(.leftMouseDragged, 0.16)
            pointer(.leftMouseUp, 0.16)
            await settle(260)
            precondition(c.settings.navigation.page == .general)
            record("\(name) AppKit click → AI, drag through centre → General on release")
            let changes: [SettingsNavigation.Page] = [.notion, .attachments, .general, .ai, .attachments, .notion]
            for page in changes {
                let position = (CGFloat(SettingsNavigation.Page.allCases.firstIndex(of: page)!) + 0.5) / 4
                pointer(.leftMouseDown, position)
                pointer(.leftMouseUp, position)
                await settle(26)
            }
            await capture(w, name + "-rapid", wait: 280)
            precondition(c.settings.navigation.page == .notion && c.settings.host === host)
            precondition(choices.selectedSegment == 1)
            record("\(name) six rapid changes, final Notion, same host")
            c.settings.navigation.page = .general
            await settle()
        }
        await sequence("glass")
        resize(w, 1280, 850)
        await capture(w, "settings-inline-wide")
        resize(w, 540, 440)
        await capture(w, "settings-inline-small")
        Localization.shared.choice = .simplifiedChinese
        await capture(w, "settings-inline-zh-small")
        precondition(NSApp.mainMenu?.items.first?.submenu?.items.first?.title == "设置…")
        resize(w, 900, 720)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        await capture(w, "settings-inline-zh-dark")
        NSApp.appearance = NSAppearance(named: .accessibilityHighContrastDarkAqua)
        await settle()
        await sequence("glass-zh")
        ProbeOptions.shared.reduced = true
        await settle()
        await sequence("glass-reduced-zh")
        ProbeOptions.shared.reduced = false
        NSApp.appearance = NSAppearance(named: .darkAqua)
        settings("showAISettings")
        await capture(w, "settings-ai-zh")
        settings("showNotionSettings")
        await settle()
        precondition(c.settings.navigation.page == .notion)
        c.settings.navigation.page = .general
        let backKey = key("[", 33, modifiers: .command)
        await settle()
        record("Back shortcut \(backKey), settings still up \(c.settings.isOpen)")
        precondition(backKey && !c.settings.isOpen)
        precondition(notebook.window === w && w.firstResponder === notebook && notebook.selectedRange() == selection)
        precondition(notebook.string == sample && notebook.undoManager === undo)
        record("Language change and Settings preserved notebook, selection, undo manager and focus")
        await capture(w, "today-zh-dark")
        store.selection = .tasks
        await capture(w, "tasks-zh-dark")
        let origin = w.frame
        let point = NSPoint(x: w.frame.width * 0.6, y: w.frame.height - 20)
        if let mount = w.contentView, let hit = mount.hitTest(mount.superview!.convert(point, from: nil)) as? RegionView {
            let double = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                eventNumber: 1, clickCount: 2, pressure: 1)!
            hit.mouseDown(with: double)
            await settle(550)
            record("Title empty space hit the drag region. Double click zoom changed frame \(w.frame != origin)")
            w.setFrame(origin, display: true)
        } else { record("No title drag hit at sample point") }
        store.selection = .threads
        await capture(w, "project-zh-dark")
        store.selection = .today
        Localization.shared.choice = .english
        NSApp.appearance = NSAppearance(named: .aqua)
        await settle()
        let originalHost = c.workspaceRoot.subviews.first
        w.toggleFullScreen(nil)
        for _ in 0..<80 {
            await settle(100)
            if w.styleMask.contains(.fullScreen) && !c.workspaceWindow.changingFullScreen { break }
        }
        if w.styleMask.contains(.fullScreen) && !c.workspaceWindow.changingFullScreen {
            c.switchMode(to: .edge, animated: false)
            for _ in 0..<80 {
                await settle(100)
                if c.presentation.mode == .edge && c.panel.isVisible { break }
            }
            precondition(c.presentation.mode == .edge && !w.isVisible && !w.styleMask.contains(.fullScreen))
            precondition(c.workspaceRoot.subviews.first === originalHost)
            record("Native full screen entered. Edge transfer completed on exit, same workspace host")
        } else { record("Native full screen entry unavailable") }
        #else
        settings()
        await settle()
        let sw = separate()
        await capture(sw, "window-settings-separate")
        sw.performClose(nil)
        #endif
        c.switchMode(to: .edge, animated: false)
        store.todayWidth = 400
        c.dock(to: .right, animated: false)
        await capture(c.panel, "edge-right")
        store.todayWidth = 280
        NSApp.appearance = NSAppearance(named: .darkAqua)
        c.dock(to: .left, animated: false)
        await capture(c.panel, "edge-left")
        #if ADAPTIVE
        Localization.shared.choice = .simplifiedChinese
        await capture(c.panel, "edge-left-zh")
        NSApp.appearance = NSAppearance(named: .accessibilityHighContrastDarkAqua)
        ProbeOptions.shared.reduced = true
        await capture(c.panel, "edge-reduced-zh")
        ProbeOptions.shared.reduced = false
        NSApp.appearance = NSAppearance(named: .darkAqua)
        store.todayWidth = 390
        c.dock(to: .left, animated: false)
        await capture(c.panel, "edge-left-390")
        store.todayWidth = 280
        c.dock(to: .right, animated: false)
        await capture(c.panel, "edge-right-280")
        Localization.shared.choice = .english
        c.dock(to: .left, animated: false)
        #endif
        store.selection = .tasks
        store.tasksSize = .init(width: 420, height: 700)
        await capture(c.panel, "edge-tasks")
        c.floatWindow(animated: false)
        await capture(c.panel, "floating")
        NSApp.appearance = NSAppearance(named: .aqua)
        settings()
        await settle()
        let panelSettings = separate()
        resize(panelSettings, 620, 560)
        await capture(panelSettings, "settings")
        resize(panelSettings, 480, 400)
        await capture(panelSettings, "settings-small")
        #if ADAPTIVE
        precondition(panelSettings.frame.size == NSSize(width: 480, height: 400))
        Localization.shared.choice = .simplifiedChinese
        NSApp.appearance = NSAppearance(named: .darkAqua)
        await capture(panelSettings, "settings-small-zh")
        resize(panelSettings, 620, 560)
        await capture(panelSettings, "settings-zh")
        let host = c.settings.host!
        settings("showAISettings")
        c.switchMode(to: .window, animated: false)
        await settle()
        precondition(c.settings.host === host && host.window === w && !panelSettings.isVisible)
        precondition(c.settings.navigation.page == .ai)
        c.settings.dismiss()
        c.presentation.sidebarExpanded = false
        record("Settings transferred with same host and category")
        #else
        panelSettings.performClose(nil)
        #endif
        precondition(store.documents.settings.grants.isEmpty && store.documents.jobs.isEmpty)
        record("No grants or jobs")
        c.presentation.launch = .window
        NSApp.terminate(nil)
    }
}
