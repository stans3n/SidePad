// Compiled only into the disposable V2 apps in phase-ii-probe.sh.
import AppKit
import Foundation
import WebKit

import SwiftUI

@MainActor @Observable final class ProbeOptions {
    static let shared = ProbeOptions()
    var reduced = false
}

#if NEXT
@MainActor private final class MenuProbe: NSObject {
    private(set) var frame = NSRect.zero
    private(set) var titles = [String]()
    private(set) var cancelledByTimeout = false
    private weak var tracking: NSMenu?
    var inspect: (() -> Void)?
    var chooseFirst = false

    func begin() {
        NotificationCenter.default.addObserver(self, selector: #selector(opened),
            name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(closed),
            name: NSMenu.didEndTrackingNotification, object: nil)
    }
    func end() { NotificationCenter.default.removeObserver(self) }

    @objc private func closed(_ event: Notification) {
        if event.object as? NSMenu === tracking { tracking = nil }
    }
    @objc private func opened(_ event: Notification) {
        guard let menu = event.object as? NSMenu, tracking == nil else { return }
        tracking = menu
        let sample = Timer(timeInterval: 0.36, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let menu = self.tracking else { return }
                self.frame = menu.accessibilityFrame()
                self.titles = menu.items.map(\.title)
                self.inspect?()
                let keys: [(String, UInt16)] = self.chooseFirst ? [("\u{f701}", 125), ("\r", 36)] : [("\u{1b}", 53)]
                for (characters, code) in keys.reversed() {
                    let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                        modifierFlags: code == 125 ? [.numericPad, .function] : [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: NSApp.keyWindow?.windowNumber ?? 0,
                        context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
                    NSApp.postEvent(event, atStart: true)
                }
            }
        }
        RunLoop.main.add(sample, forMode: .common)
        let fallback = Timer(timeInterval: 1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                if let menu = self?.tracking { self?.cancelledByTimeout = true; menu.cancelTracking() }
            }
        }
        RunLoop.main.add(fallback, forMode: .common)
    }
}
#endif

@MainActor enum WorkspaceProbe {
    static let html = #"""
    <!doctype html><meta charset="utf-8"><style>
    *{box-sizing:border-box}body{margin:0;color:#173d43;background:#fbf9f1;font:16px system-ui}
    header{background:#184e57;color:white;display:flex;align-items:center;justify-content:space-between;padding:0 20px;height:46px}
    a{color:white;text-decoration:none;font-weight:600}small{letter-spacing:2px}article{margin:30px auto;padding:0 28px;max-width:620px;min-height:1000px}
    input{font:inherit;background:white;border:1px solid #9fbeba;padding:10px;border-radius:8px;width:100%}p{line-height:1.8}
    </style><header><a href="#shore" onclick="this.textContent='Field Atlas · Coast';return false">Field Atlas</a><small>COASTAL NOTES</small></header>
    <svg viewBox="0 0 660 205" style="width:100%;display:block" xmlns="http://www.w3.org/2000/svg">
    <rect width="660" height="205" fill="#a6d1d9"/><circle cx="468" cy="55" r="30" fill="#fce8b6"/>
    <path d="M0 88H660V205H0" fill="#498fa1"/><path d="M0 15L60 36L82 29L245 91H0M660 24L474 106H660" fill="#3b716e"/>
    <path d="M0 40L190 112L0 141" fill="#164553"/><path d="M0 175Q218 126 670 180V205H0" fill="#edd5b0"/>
    <path d="M442 102h53m-35 7h25m-48 9h58m-32 9h18" stroke="#fff3cf" stroke-width="3"/></svg>
    <article><small>FIELD JOURNAL　 /　 04</small><h1 id="shore">The bay at low tide</h1>
    <p>At the water’s edge, the sandstone shelves form a chain of small pools. Each holds a different piece of the sky.</p>
    <input id="note" placeholder="Add a field note" autocomplete="off"></article>
    """#

    static func run(_ c: PanelController) async {
        let env = ProcessInfo.processInfo.environment
        guard Bundle.main.object(forInfoDictionaryKey: "SidePadDemoV2") as? Bool == true,
              let output = env["SIDEPAD_PROBE_OUTPUT"], let label = env["SIDEPAD_PROBE_LABEL"],
              NSScreen.main != nil else { fatalError("Requires isolated V2 demo with WindowServer") }
        let root = URL(fileURLWithPath: output)
        let store = c.store
        let project = c.threads.threads.first { $0.title == "SidePad" }!
        let sample = "# Field notes\n\nReview the **window switch** and log the result.\n今天的计划 · 先写草稿，再整理项目。\n\n- [x] Confirm the offline save\n- [ ] Review the next checkpoint\n\t- Include the test notes\n\n[Field guide](https://example.org) · `Code`\n\n```swift\nlet day = 14\n```"
        var lines = [String]()
        func record(_ line: String) {
            lines.append(line)
            print(line)
            if env["SIDEPAD_PROBE_REOPEN"] == nil {
                try! lines.joined(separator: "\n").write(to: root.appendingPathComponent(label + ".txt"), atomically: true, encoding: .utf8)
            }
        }
        // A failed assertion is a QA result, never a crash dialog obscuring the next run.
        func check(_ condition: @autoclosure () -> Bool, line: Int = #line) {
            guard condition() else {
                record("FAILED WorkspaceProbe.swift line \(line) key=\(NSApp.keyWindow?.title ?? "none") active=\(NSApp.isActive)")
                exit(1)
            }
        }
        func settle(_ ms: Int = 300) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func capture(_ w: NSWindow, _ name: String, wait: Int = 370) async {
            await settle(wait)
            w.contentView?.layoutSubtreeIfNeeded()
            w.displayIfNeeded()
            check(w.isVisible && w.windowNumber > 0)
            let file = root.appendingPathComponent(label + "-" + name + ".png")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l", "\(w.windowNumber)", file.path]
            try! p.run()
            p.waitUntilExit()
            if p.terminationStatus != 0 || !FileManager.default.fileExists(atPath: file.path) {
                // A background WindowServer session may lack a composited image.
                let view = w.contentView!
                let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: image)
                try! image.representation(using: .png, properties: [:])!.write(to: file)
                record("\(name): native contentView cache, window furniture unavailable")
            }
            record("\(name) frame \(w.frame.size) content \(w.contentView!.frame.size)")
        }
        func resize(_ w: NSWindow, _ x: CGFloat, _ y: CGFloat) {
            w.setFrame(NSRect(origin: w.frame.origin, size: NSSize(width: x, height: y)), display: true)
            w.center()
        }
        func settings(_ selector: String = "showSettings") {
            check(NSApp.sendAction(Selector((selector)), to: NSApp.delegate, from: nil))
        }
        func separate() -> NSWindow {
            NSApp.windows.first { $0.isVisible && $0 !== c.window && $0 !== c.panel && $0.styleMask.contains(.titled) }!
        }
        record(ProcessInfo.processInfo.operatingSystemVersionString)
        record("Build: " + (env["SIDEPAD_PROBE_CONFIGURATION"] ?? "debug"))
        if env["SIDEPAD_PROBE_REOPEN"] == "1" {
            check(c.presentation.mode == .window && !c.panel.isVisible && c.window.isVisible)
            check(!c.settings.isOpen && Localization.shared.choice == .simplifiedChinese)
            check(!c.presentation.sidebarExpanded && store.tasks.contains { $0.title == "Draft a short test report" })
            check(store.documents.document(.day(store.displayedDay)).record.body == sample)
            check(store.documents.settings.grants.isEmpty && store.documents.jobs.isEmpty)
            await capture(c.window, "reopened")
            check(c.webContent.webView == nil)
            try! "Window, language, sidebar, project, task and daily notebook restored. Zero grants and jobs."
                .write(to: root.appendingPathComponent("reopen.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
            return
        }
        #if NEXT
        Measurements.rss("initial", record)
        Measurements.actions(record)
        try! Measurements.faviconCache(record)
        #endif
        Localization.shared.choice = .english
        NSApp.appearance = NSAppearance(named: .aqua)
        let doc = store.documents.document(.day(store.displayedDay))
        doc.edit(sample)
        check(doc.flush())
        if store.websites.isEmpty { check(store.addWebsite(name: "Field Atlas", urlText: "https://atlas.example.org/") == nil) }
        let site = store.websites[0]
        c.webContent.sleep(site.id)
        store.selection = .tasks
        c.switchMode(to: .window, animated: false)
        let w = c.window
        resize(w, 900, 720)
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
        await settle()
        for _ in 0..<12 {
            if w.isKeyWindow && NSApp.isActive { break }
            await settle(250)
        }
        record("Desktop fixture key=\(w.isKeyWindow) active=\(NSApp.isActive)")
        let interactive = w.isKeyWindow && NSApp.isActive
        if !interactive {
            check(env["SIDEPAD_PROBE_ALLOW_BACKGROUND"] == "1")
            record("INCOMPLETE foreground unavailable. Skip desktop shortcuts, menu tracking, hover, key-window focus and full screen.")
        }
        await capture(w, "tasks-empty-inbox")
        store.capture("Questions for Monday’s review", kind: .idea)
        store.capture("https://example.org/reference", kind: .link)
        store.capture("Draft a short test report", kind: .task, day: store.today.adding(1))
        store.capture("Keep a copy of the annotated draft", kind: .note)
        try! store.classify(store.tasks.last!.id, as: .note, retain: true)
        await capture(w, "tasks")
        func views<T: NSView>(_ type: T.Type, in parent: NSView) -> [T] {
            if let view = parent as? T { return [view] }
            return parent.subviews.flatMap { views(type, in: $0) }
        }
        let picker = views(CaptureTypePicker.Popup.self, in: c.workspaceRoot).first!
        record("Inbox popup bounds \(picker.bounds) items \(picker.itemTitles)")
        check(picker.itemTitles.count == 5 && picker.bounds.width == 36 && picker.bounds.height == 36)
        let fields = views(NSTextField.self, in: c.workspaceRoot)
        for field in fields {
            let rect = field.alignmentRect(forFrame: field.frame)
            let origin = field.superview!.convert(rect, to: nil).minX
            if field.placeholderString?.isEmpty == false {
                record("Field \(field.placeholderString!) at \(field.convert(field.bounds, to: nil)), text x \(origin)")
                check(abs(origin - picker.convert(picker.bounds, to: nil).midX - 22) <= 1)
            }
        }
        func key(_ value: String, _ code: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                characters: value, charactersIgnoringModifiers: value, isARepeat: false, keyCode: code)!
            return NSApp.mainMenu?.performKeyEquivalent(with: e) == true || w.performKeyEquivalent(with: e)
        }
        #if NEXT
        func checkAdd(_ owner: NSWindow) {
            let plus = views(RailActionButton.self, in: c.workspaceRoot).first!
            let rect = owner.convertToScreen(plus.convert(plus.bounds, to: nil))
            let observer = MenuProbe()
            let peeking = c.presentation.sidebarPeeking
            let responder = owner.firstResponder
            observer.inspect = {
                check(c.isActionMenuPresented && c.suspendsAutoHide)
                check(c.presentation.sidebarPeeking == peeking)
            }
            observer.begin()
            plus.performClick(nil)
            observer.end()
            record("Add \(rect), menu \(observer.frame) \(observer.titles), Escape \(!observer.cancelledByTimeout), focus \(responder === owner.firstResponder)")
            check(!c.isActionMenuPresented && observer.titles == ["Add Task…", "Add Website…"])
            check(!observer.cancelledByTimeout && !observer.frame.isEmpty && owner.firstResponder === responder)
            check(plus.leadingRail ? observer.frame.minX >= rect.maxX : observer.frame.maxX <= rect.minX)
        }
        if interactive { checkAdd(w) }
        let toggle = c.workspaceWindow.sidebar.button
        let firstFrame = toggle.convert(toggle.bounds, to: nil)
        let zoom = w.standardWindowButton(.zoomButton)!
        let green = zoom.convert(zoom.bounds, to: nil)
        record("System zoom \(green), sidebar \(firstFrame)")
        check(firstFrame.minX > green.maxX && abs(firstFrame.midY - green.midY) <= 2)
        func mouse(_ window: NSWindow, _ type: NSEvent.EventType, x: CGFloat, top: CGFloat, clicks: Int = 1) {
            let e = NSEvent.mouseEvent(with: type, location: .init(x: x, y: window.frame.height - top),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
            window.sendEvent(e)
        }
        func clickCancel(_ sheet: NSWindow, task: Bool) {
            if let button = views(NSButton.self, in: sheet.contentView!).first(where: { $0.title == tr("Cancel") }) {
                button.performClick(nil)
                return
            }
            // SwiftUI can draw the standard cancel button without an NSButton subview.
            // Use its measured centre within the 360 pt English sheet.
            let point = NSPoint(x: sheet.frame.width - (task ? 141 : 163), y: 32)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                NSApp.postEvent(event, atStart: false)
            }
        }
        func move(_ x: CGFloat, _ top: CGFloat = 140) { mouse(w, .mouseMoved, x: x, top: top) }
        func peek() async {
            for _ in 0..<3 {
                if !w.isKeyWindow { NSApp.activate(); w.makeKeyAndOrderFront(nil); await settle() }
                // Escape deliberately disarms the edge until the pointer exits.
                // Let the dismissal and tracking areas settle before re-entry.
                move(80)
                await settle(90)
                move(6)
                await settle(90)
                check(!c.presentation.sidebarPeeking)
                move(7)
                await settle(170)
                if c.presentation.sidebarPeeking { break }
                record("Dwell interrupted, key=\(w.isKeyWindow), active=\(NSApp.isActive), busy=\(c.panelInteractionActive), marked=\(w.hasMarkedInput), buttons=\(NSEvent.pressedMouseButtons), child=\(w.childWindows?.contains { $0.isVisible && $0.canBecomeKey } == true), resize=\(w.inLiveResize)")
            }
            record("Hover at 6 pt → \(c.presentation.sidebarPeeking), key \(w.isKeyWindow)")
            check(c.presentation.sidebarPeeking && !c.presentation.sidebarExpanded)
        }
        func escape() {
            w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        }
        #endif
        if interactive {
            if !w.isKeyWindow {
                NSApp.activate()
                w.makeKeyAndOrderFront(nil)
                await settle()
            }
            let shortcut = key("s", 1, modifiers: [.control, .command])
            await settle()
            record("Sidebar keyboard shortcut \(shortcut) preference \(c.presentation.sidebarExpanded)")
            check(shortcut && !c.presentation.sidebarExpanded)
            await capture(w, "collapsed")
        #if NEXT
            check(views(RailActionButton.self, in: c.workspaceRoot).isEmpty)
            let hiddenFrame = toggle.convert(toggle.bounds, to: nil)
            check(firstFrame == hiddenFrame)
            move(6)
            await settle(30)
            move(350)
            await settle(200)
            check(!c.presentation.sidebarPeeking)
            await peek()
            await capture(w, "peek", wait: 100)
            checkAdd(w)
            move(78)
            mouse(w, .leftMouseDown, x: 78, top: 143)
            mouse(w, .leftMouseUp, x: 78, top: 143)
            await settle()
            record("Clicked Projects → \(store.selection), peek \(c.presentation.sidebarPeeking)")
            check(store.selection == .threads && !c.presentation.sidebarPeeking && !c.presentation.sidebarExpanded)
            await capture(w, "project-hidden")
            await peek()
            let hit = w.contentView!.hitTest(w.contentView!.superview!.convert(.init(x: firstFrame.midX, y: firstFrame.midY), from: nil))
            check(hit === toggle)
            toggle.performClick(nil)
            move(360)
            await settle(350)
            check(c.presentation.sidebarExpanded && !c.presentation.sidebarPeeking)
            check(toggle.convert(toggle.bounds, to: nil) == firstFrame)
            store.selection = .tasks
            for width in [540, 701, 702, 703, 900, 1280] {
                resize(w, CGFloat(width), width == 540 ? 440 : 720)
                await settle(130)
                let add = views(RailActionButton.self, in: c.workspaceRoot).first!
                check(add.convert(add.bounds, to: nil).width == 172)
                let title = toggle.convert(toggle.bounds, to: nil)
                toggle.performClick(nil)
                await settle(130)
                check(toggle.convert(toggle.bounds, to: nil) == title && !c.presentation.sidebarExpanded)
                check(views(RailActionButton.self, in: c.workspaceRoot).isEmpty)
                toggle.performClick(nil)
                await settle(130)
                check(c.presentation.sidebarExpanded)
                record("\(width) pt → 192 / 0 / 192, toggle centre unchanged")
            }
            resize(w, 900, 720)
            toggle.performClick(nil)
            await peek()
            escape()
            move(6)
            await settle(230)
            check(!c.presentation.sidebarPeeking)
            await peek()
            move(600)
            await settle(350)
            check(!c.presentation.sidebarPeeking)
            record("Fast pass, Escape, re-entry lock and delayed leave passed")
        #endif
        } else {
            c.presentation.sidebarExpanded = false
            await capture(w, "collapsed")
        }
        c.presentation.sidebarExpanded = true
        resize(w, 1280, 850)
        await capture(w, "tasks-wide")
        store.selection = .today
        await capture(w, "today-wide")
        resize(w, 540, 440)
        await capture(w, "today-small")
        check(c.presentation.sidebarExpanded)
        resize(w, 900, 720)
        await capture(w, "today")
        #if NEXT
        Measurements.measure("window resize+display", record, count: 16) { n in
            w.setFrame(NSRect(origin: w.frame.origin, size: NSSize(width: 895 + (n % 2) * 5, height: 720)), display: true)
            w.contentView?.layoutSubtreeIfNeeded()
            w.displayIfNeeded()
        }
        resize(w, 900, 720)
        store.selectedDay = store.today.adding(2)
        await capture(w, "no-tasks")
        store.selectedDay = store.today.adding(1)
        await settle()
        let entry = views(NSTextField.self, in: c.workspaceRoot).first { $0.placeholderString == "Add to this day" }
        let plusButton = views(RailActionButton.self, in: c.workspaceRoot).first!
        check(w.title == "SidePad — Tomorrow")
        let originalTasks = store.tasks
        let originalSites = store.websites
        for task in [true, false] {
            if let entry { w.makeFirstResponder(entry) }
            await settle(120)
            let before = w.firstResponder
            if task { plusButton.addTask?() } else { plusButton.addWebsite?() }
            await settle(420)
            guard let sheet = w.attachedSheet else { record("Missing creation sheet"); exit(1) }
            do {
                await capture(sheet, task ? "add-task" : "add-website")
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil,
                    characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
                if interactive { NSApp.sendEvent(event) } else { _ = sheet.performKeyEquivalent(with: event) }
                await settle(500)
                record("Tomorrow: \(w.title), task=\(task), entry=\(entry != nil), restored=\(w.firstResponder === before), closed=\(w.attachedSheet == nil)")
                record("Restored original task field: \(entry?.currentEditor() === w.firstResponder)")
                check(w.attachedSheet == nil)
                if interactive { check(w.firstResponder === before && entry?.currentEditor() === before) }
                check(store.tasks == originalTasks && store.websites == originalSites)
            }
        }
        if interactive, let entry {
            for task in [true, false] {
                check(w.makeFirstResponder(entry))
                let editor = w.firstResponder
                if task {
                    let observer = MenuProbe()
                    observer.chooseFirst = true
                    observer.begin()
                    plusButton.performClick(nil)
                    observer.end()
                    check(!observer.cancelledByTimeout)
                } else { plusButton.addWebsite?() }
                await settle(460)
                guard let sheet = w.attachedSheet else { record("Missing sheet on Cancel path"); exit(1) }
                let count = views(NSTextField.self, in: sheet.contentView!).filter { $0.isEditable }.count
                check(count == (task ? 1 : 2))
                clickCancel(sheet, task: task)
                await settle(620)
                record("Task field, Cancel task=\(task), closed=\(w.attachedSheet == nil), focus=\(w.firstResponder === editor)")
                check(w.attachedSheet == nil && w.firstResponder === editor && store.tasks == originalTasks && store.websites == originalSites)
            }
            record("Menu Down + Return opened one task sheet")
        }
        plusButton.addTask?()
        await settle(450)
        let creationSheet = w.attachedSheet!
        if !(creationSheet.firstResponder is NSTextView),
           let field = views(NSTextField.self, in: creationSheet.contentView!).first(where: { $0.isEditable }) {
            creationSheet.makeFirstResponder(field)
        }
        guard let titleEditor = creationSheet.firstResponder as? NSTextView else { record("Missing field editor"); exit(1) }
        titleEditor.insertText("Next tide", replacementRange: titleEditor.selectedRange())
        await settle(100)
        let submitEvent = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: creationSheet.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        if interactive { NSApp.sendEvent(submitEvent) } else { _ = creationSheet.performKeyEquivalent(with: submitEvent) }
        await settle(550)
        record("Return in sheet: added \(store.tasks.count - originalTasks.count), day=\(store.tasks.last?.scheduled?.id ?? "missing")")
        check(w.attachedSheet == nil && store.tasks.count == originalTasks.count + 1 &&
                     store.tasks.last?.scheduled == store.today.adding(1))
        store.deleteTask(store.tasks.last!.id)
        if interactive {
            toggle.performClick(nil)
            await settle(210)
            for website in [false, true] {
                check(key("n", 45, modifiers: website ? [.option, .command] : .command))
                await settle(420)
                guard let sheet = w.attachedSheet else { record("File menu failed"); exit(1) }
                let fields = views(NSTextField.self, in: sheet.contentView!).filter { $0.isEditable }
                check(fields.count == (website ? 2 : 1))
                if website {
                    guard let field = fields.first(where: { $0.placeholderString == "example.com" }),
                          let name = fields.first(where: { $0 !== field }),
                          let input = field.currentEditor() as? NSTextView else { record("URL not focused"); exit(1) }
                    let atStart = sheet.frame.size
                    let loads = Measurements.loads
                    input.insertText("example", replacementRange: input.selectedRange())
                    sheet.makeFirstResponder(name)
                    await capture(sheet, "invalid-url")
                    check(sheet.frame.size == atStart)
                    check(sheet.makeFirstResponder(field))
                    let address = field.currentEditor() as! NSTextView
                    address.insertText("example.com", replacementRange: .init(location: 0, length: address.string.utf16.count))
                    await capture(sheet, "valid-url")
                    check(sheet.frame.size == atStart && Measurements.loads == loads)
                    check(originalSites == store.websites)
                    NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil,
                        characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
                    await settle(600)
                    check(store.websites.count == originalSites.count + 1 && store.websites.last?.name == "example.com")
                    let newID = store.websites.last!.id
                    check(store.selection == .web(newID))
                    check(store.deleteWebsite(newID))
                    check(!c.webContent.retainedIDs.contains(newID) && c.webContent.restorationURLs[newID] == nil)
                } else {
                    await capture(sheet, "file-add-task")
                    NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil,
                        characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
                    await settle(480)
                    check(originalTasks == store.tasks)
                }
                check(w.attachedSheet == nil && !c.presentation.sidebarExpanded)
            }
            toggle.performClick(nil)
            record("File menu while hidden: both commands, URL-first focus, fixed validation area, zero preview loads, one website on Return")
        }
        store.selectedDay = store.today.adding(1)
        let tomorrowID = originalTasks.first { $0.scheduled == store.displayedDay }!.id
        store.showCompletedToday = false
        store.toggleCompleted(tomorrowID)
        await capture(w, "all-done")
        check(store.todayPageTasks.isEmpty && store.dayPlan.scope.completed == 1)
        store.toggleCompleted(tomorrowID)
        check(store.dayPlan.scope.remaining == 1)
        store.selectedDay = nil
        #endif
        store.selection = .threads
        await capture(w, "threads")
        #if NEXT
        do {
            let empty = ThreadStore(directory: root.deletingLastPathComponent().appendingPathComponent("Empty projects"))
            let coordinator = ThreadsCoordinator(workspace: store, threads: empty, settings: c.aiSettings)
            let host = NSHostingView(rootView: ThreadsView(workspace: store, threads: empty, settings: c.aiSettings,
                attachments: c.attachments, coordinator: coordinator, viewState: ThreadsViewState(),
                moveRegion: InteractionRegion(kind: .move, began: { _ in }, changed: { _ in }, ended: { _ in })))
            host.sizingOptions = []
            let preview = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
                                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
            preview.isReleasedWhenClosed = false
            preview.contentView = host
            preview.center()
            preview.makeKeyAndOrderFront(nil)
            await capture(preview, "projects-empty")
            preview.close()
            w.makeKeyAndOrderFront(nil)
        }
        #endif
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
        #if !NEXT
        c.switchMode(to: .edge, animated: false)
        await capture(c.panel, "website-edge")
        c.switchMode(to: .window, animated: false)
        await settle()
        #endif
        let session = c.webContent.webView!
        #if NEXT
        func webFrame() -> NSRect { session.convert(session.bounds, to: nil) }
        func javascript(_ code: String) async -> String {
            (try! await session.evaluateJavaScript(code)) as? String ?? ""
        }
        record("Website \(webFrame())")
        check(webFrame().maxY == w.frame.height && webFrame().width == 708)
        mouse(w, .leftMouseDown, x: 240, top: 14)
        mouse(w, .leftMouseUp, x: 240, top: 14)
        await settle(200)
        let link = await javascript("document.querySelector('a').textContent")
        record("Website first-row link: \(link)")
        check(link.contains("Coast"))
        _ = await javascript("window.uniquePage='one';note.focus();note.value='Keep 编辑';note.setSelectionRange(1,4);scrollTo(0,80);''")
        toggle.performClick(nil)
        await settle()
        let hiddenWeb = webFrame()
        check(hiddenWeb.width == 900 && hiddenWeb.maxY == w.frame.height - c.presentation.titleInset)
        await capture(w, "website-hidden")
        if interactive {
        let webScroll = await javascript("String(scrollY)")
        await peek()
        await capture(w, "website-peek", wait: 40)
        let afterScroll = await javascript("String(scrollY)")
        check(webScroll == afterScroll && webFrame() == hiddenWeb)
        let activeSite = views(WebsiteIconView.self, in: c.workspaceRoot).first { $0.isAccessibilitySelected() }!
        activeSite.performClick(nil)
        await settle(380)
        move(360)
        await settle(380)
        record("Website controls held the overlay: \(c.presentation.sidebarPeeking), menu \(c.isActionMenuPresented)")
        check(c.presentation.sidebarPeeking && c.isActionMenuPresented)
        NSApp.keyWindow?.cancelOperation(nil)
        await settle()
        check(!c.isActionMenuPresented)
        move(360)
        await settle(370)
        check(!c.presentation.sidebarPeeking)
        check(key("w", 13, modifiers: [.control, .command]))
        await settle()
        record("Keyboard website controls \(c.isActionMenuPresented)")
        check(c.isActionMenuPresented)
        NSApp.keyWindow?.cancelOperation(nil)
        await settle()
        if c.isActionMenuPresented {
            mouse(w, .leftMouseDown, x: 780, top: 250)
            mouse(w, .leftMouseUp, x: 780, top: 250)
            await settle()
        }
        check(!c.isActionMenuPresented)
        }
        toggle.performClick(nil)
        await settle()
        _ = await javascript("scrollTo(0,0);''")
        c.switchMode(to: .edge, animated: false)
        await capture(c.panel, "website-edge")
        check(webFrame().maxY == c.panel.frame.height)
        let grip = views(RegionView.self, in: c.workspaceRoot).first { $0.kind == .move && $0.bounds.height == RailMetrics.gripHeight }!
        let gripOrigin = grip.convert(grip.bounds, to: nil)
        let gripPoint = NSPoint(x: gripOrigin.midX, y: gripOrigin.midY)
        func dragEvent(_ type: NSEvent.EventType, dx: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: .init(x: gripPoint.x + dx, y: gripPoint.y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: c.panel.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let side = store.side
        grip.mouseDown(with: dragEvent(.leftMouseDown, dx: 0))
        grip.mouseDragged(with: dragEvent(.leftMouseDragged, dx: side == .right ? -160 : 160))
        grip.mouseUp(with: dragEvent(.leftMouseUp, dx: 0))
        check(c.isFloating && c.webContent.webView === session)
        await capture(c.panel, "website-floating")
        c.dock(to: side, animated: false)
        check(!c.isFloating && c.webContent.webView === session)
        record("Web panel detached via grip, docked on the same edge and kept the same session")
        c.switchMode(to: .window, animated: false)
        await settle()
        let input = await javascript("window.uniquePage+' / '+note.value")
        record("Web body and scroll preserved, one page across modes: \(input)")
        check(input == "one / Keep 编辑" && c.webContent.webView === session)
        #endif
        settings()
        await settle()
        Localization.shared.choice = .simplifiedChinese
        await settle()
        check(c.webContent.webView === session && session.isHidden)
        c.settings.dismiss()
        await capture(w, "website-zh")
        check(c.webContent.webView === session && !session.isHidden)
        #if NEXT
        let returnedInput = await javascript("window.uniquePage+' / '+note.value")
        check(returnedInput == "one / Keep 编辑")
        let request = session.loadHTMLString("Offline retry fixture", baseURL: nil)!
        c.webContent.webView(session, didStartProvisionalNavigation: request)
        c.webContent.webView(session, didFail: request, withError: URLError(.notConnectedToInternet))
        check(c.webContent.loadError != nil)
        c.webContent.retry(site)
        await settle()
        let retried = await javascript("document.querySelector('a').textContent")
        check(c.webContent.loadError == nil && retried == "Field Atlas")
        let roundTrip = await Measurements.roundTrip(c, site, record)
        check(roundTrip)
        let steadyFrame = webFrame()
        session.loadHTMLString(html + "<img src='offline-asset://probe/slow.svg'>", baseURL: nil)
        await settle(320)
        record("Slow offline resource, loading=\(c.webContent.isLoading), progress=\(c.webContent.progress.fraction)")
        check(c.webContent.isLoading && webFrame() == steadyFrame)
        await capture(w, "web-progress", wait: 50)
        c.webContent.stop()
        await settle()
        check(!c.webContent.isLoading && c.webContent.loadError == nil && webFrame() == steadyFrame)
        record("Settings and language preserved web input. Injected offline failure retried in the same WKWebView.")
        #endif
        Localization.shared.choice = .english
        c.webContent.sleep(site.id)
        await capture(w, "sleeping")
        store.selection = .today
        await settle()
        let notebook = views(MarkdownTextView.self, in: c.workspaceRoot).first!
        check(w.makeFirstResponder(notebook))
        let selection = (notebook.string as NSString).range(of: "今天的计划")
        notebook.setSelectedRange(selection)
        let undo = notebook.undoManager
        #if NEXT
        if interactive {
        for task in [true, false] {
            let plus = views(RailActionButton.self, in: c.workspaceRoot).first!
            let initialOffset = notebook.enclosingScrollView!.contentView.bounds.origin
            if task { plus.addTask?() } else { plus.addWebsite?() }
            await settle(450)
            let sheet = w.attachedSheet!
            NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil,
                characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
            await settle(550)
            record("Notebook sheet task=\(task), returned=\(w.firstResponder === notebook), selection=\(notebook.selectedRange())")
            check(w.firstResponder === notebook && notebook.selectedRange() == selection &&
                         notebook.undoManager === undo && notebook.enclosingScrollView!.contentView.bounds.origin == initialOffset)
        }
        for task in [true, false] {
            let plus = views(RailActionButton.self, in: c.workspaceRoot).first!
            let originalScroll = notebook.enclosingScrollView?.contentView.bounds.origin
            if task { plus.addTask?() } else { plus.addWebsite?() }
            await settle(480)
            guard let sheet = w.attachedSheet else { record("Missing notebook sheet"); exit(1) }
            clickCancel(sheet, task: task)
            await settle(620)
            record("Note, Cancel task=\(task), closed=\(w.attachedSheet == nil), focus=\(w.firstResponder === notebook)")
            check(w.attachedSheet == nil && w.firstResponder === notebook && notebook.selectedRange() == selection &&
                  notebook.undoManager === undo && notebook.enclosingScrollView?.contentView.bounds.origin == originalScroll)
        }
        }
        toggle.performClick(nil)
        await settle()
        resize(w, 800, 720)
        await settle()
        toggle.performClick(nil)
        await settle()
        check(w.firstResponder === notebook && notebook.selectedRange() == selection && notebook.undoManager === undo)
        toggle.performClick(nil)
        resize(w, 900, 720)
        await settle()
        record("At 800 pt, changing between single and two columns kept the focused editor and its selection")
        if interactive {
        let editorFrame = notebook.frame
        let offset = notebook.enclosingScrollView!.contentView.bounds.origin
        await peek()
        check(notebook.frame == editorFrame && notebook.enclosingScrollView!.contentView.bounds.origin == offset)
        check(w.firstResponder === notebook && notebook.selectedRange() == selection)
        escape()
        check(!c.presentation.sidebarPeeking)
        await peek()
        mouse(w, .leftMouseDown, x: 497, top: 265)
        mouse(w, .leftMouseUp, x: 497, top: 265)
        await settle()
        check(!c.presentation.sidebarPeeking)
        toggle.performClick(nil)
        await settle()
        check(w.firstResponder === notebook && notebook.selectedRange() == selection && notebook.undoManager === undo)
        record("Notebook focus, frame, scroll, selection and undo retained during hover")
        } else { toggle.performClick(nil) }
        #endif
        #if NEXT
        for expanded in [true, false] {
            if c.presentation.sidebarExpanded != expanded { toggle.performClick(nil); await settle() }
            for delta in [-1, 0, 1, 0, -1, 1] {
                let width = CGFloat((expanded ? 872 : 680) + delta)
                resize(w, width, 720)
                await settle(120)
                check(w.firstResponder === notebook && notebook.selectedRange() == selection &&
                      notebook.undoManager === undo && notebook.string == sample)
                record("Editor width=\(notebook.bounds.width), window=\(width), sidebar=\(expanded), range=\(notebook.selectedRange())")
                if delta == 0 && expanded { await capture(w, "split-boundary", wait: 30) }
            }
        }
        if !c.presentation.sidebarExpanded { toggle.performClick(nil) }
        resize(w, 900, 720)
        await settle()
        notebook.insertText("Review", replacementRange: selection)
        check(notebook.string != sample && undo?.canUndo == true)
        undo?.undo()
        await settle()
        check(notebook.string == sample)
        notebook.setSelectedRange(selection)
        record("Across both split thresholds the same editor kept focus and selection, replacement undone")
        let longText = String(repeating: sample + "\n\n", count: 80)
        doc.edit(longText)
        await settle(420)
        check(notebook.string == longText)
        notebook.setSelectedRange(NSRange(location: 0, length: 0))
        Measurements.measure("long note insert+layout", record, count: 16) { _ in
            notebook.insertText("a", replacementRange: notebook.selectedRange())
            w.contentView?.layoutSubtreeIfNeeded()
            w.displayIfNeeded()
        }
        doc.edit(sample)
        await settle(400)
        notebook.setSelectedRange(selection)
        #endif
        let menuKey = interactive ? key(",", 43, modifiers: .command) : false
        if !interactive { settings() }
        await settle()
        record("Settings menu key \(menuKey) inline \(c.settings.host?.window === w)")
        check((!interactive || menuKey) && c.settings.host?.window === w)
        await capture(w, "settings-inline")
        #if NEXT
        store.autoHide = true
        store.hideUntilExternalClick = true
        await capture(w, "settings-click-away")
        store.hideUntilExternalClick = false
        await capture(w, "settings-delay")
        let sliders = views(NSSlider.self, in: c.settings.host!)
        record("Native hide-delay sliders: \(sliders.count)")
        store.autoHide = false
        await settle()
        #endif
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
            check(focus && choices.selectedSegment == 1 && c.settings.navigation.page == .notion)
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
            pointer(.mouseMoved, 0.625)
            await settle(120)
            check(c.settings.navigation.page == .general)
            pointer(.leftMouseDown, 0.625)
            pointer(.leftMouseUp, 0.625)
            await capture(w, name + "-click", wait: 240)
            check(c.settings.navigation.page == .ai)
            pointer(.leftMouseDown, 0.625)
            pointer(.leftMouseDragged, 0.49)
            pointer(.leftMouseDragged, 0.16)
            pointer(.leftMouseUp, 0.16)
            await settle(260)
            #if NEXT
            check(c.settings.navigation.page == .ai)
            record("\(name) hover and cross-item drag kept the selected category")
            #else
            check(c.settings.navigation.page == .general)
            record("\(name) original slider selected General on release")
            #endif
            let changes: [SettingsNavigation.Page] = [.notion, .attachments, .general, .ai, .attachments, .notion]
            for page in changes {
                let position = (CGFloat(SettingsNavigation.Page.allCases.firstIndex(of: page)!) + 0.5) / 4
                pointer(.leftMouseDown, position)
                pointer(.leftMouseUp, position)
                await settle(26)
            }
            await capture(w, name + "-rapid", wait: 280)
            check(c.settings.navigation.page == .notion && c.settings.host === host)
            check(choices.selectedSegment == 1)
            record("\(name) six rapid changes, final Notion, same host")
            c.settings.navigation.page = .general
            await settle()
        }
        if interactive { await sequence("categories") }
        resize(w, 1280, 850)
        await capture(w, "settings-inline-wide")
        resize(w, 540, 440)
        await capture(w, "settings-inline-small")
        #if NEXT
        Localization.shared.choice = .system
        await capture(w, "settings-system-small")
        Localization.shared.choice = .english
        c.settings.navigation.page = .attachments
        await capture(w, "attachments-small")
        c.settings.navigation.page = .general
        #endif
        Localization.shared.choice = .simplifiedChinese
        await capture(w, "settings-inline-zh-small")
        check(NSApp.mainMenu?.items.first?.submenu?.items.contains { $0.title == "设置…" } == true)
        resize(w, 900, 720)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        await capture(w, "settings-inline-zh-dark")
        #if NEXT
        store.autoHide = true
        store.hideUntilExternalClick = false
        await capture(w, "settings-zh-delay")
        store.autoHide = false
        #endif
        NSApp.appearance = NSAppearance(named: .accessibilityHighContrastDarkAqua)
        await settle()
        if interactive { await sequence("categories-zh") }
        ProbeOptions.shared.reduced = true
        await settle()
        if interactive { await sequence("categories-reduced-zh") }
        ProbeOptions.shared.reduced = false
        NSApp.appearance = NSAppearance(named: .darkAqua)
        settings("showAISettings")
        await capture(w, "settings-ai-zh")
        settings("showNotionSettings")
        await settle()
        check(c.settings.navigation.page == .notion)
        c.settings.navigation.page = .general
        let backKey = interactive ? key("[", 33, modifiers: .command) : false
        if !interactive { c.settings.dismiss() }
        await settle()
        record("Back shortcut \(backKey), settings still up \(c.settings.isOpen)")
        check((!interactive || backKey) && !c.settings.isOpen)
        check(notebook.window === w && w.firstResponder === notebook && notebook.selectedRange() == selection)
        check(notebook.string == sample && notebook.undoManager === undo)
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
        if interactive {
        #if NEXT
        let nextDay = store.displayedDay.adding(1)
        check(w.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [.command, .option, .numericPad, .function], timestamp: 0, windowNumber: w.windowNumber,
            context: nil, characters: "\u{f703}", charactersIgnoringModifiers: "\u{f703}", isARepeat: false, keyCode: 124)!))
        await settle()
        check(store.displayedDay == nextDay && views(MarkdownTextView.self, in: c.workspaceRoot).first?.string == "")
        check(w.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [.command, .option, .numericPad, .function], timestamp: 0, windowNumber: w.windowNumber,
            context: nil, characters: "\u{f702}", charactersIgnoringModifiers: "\u{f702}", isARepeat: false, keyCode: 123)!))
        await settle()
        check(store.displayedDay == store.today && views(MarkdownTextView.self, in: c.workspaceRoot).first?.string == sample)
        record("Window shortcuts opened tomorrow's empty document and restored today's bilingual text")
        #endif
        let originalHost = c.workspaceRoot.subviews.first
        w.toggleFullScreen(nil)
        for _ in 0..<80 {
            await settle(100)
            if w.styleMask.contains(.fullScreen) && !c.workspaceWindow.changingFullScreen { break }
        }
        if w.styleMask.contains(.fullScreen) && !c.workspaceWindow.changingFullScreen {
            #if NEXT
            check(key("s", 1, modifiers: [.control, .command]))
            await settle(250)
            check(!c.presentation.sidebarExpanded && !toggle.isHiddenOrHasHiddenAncestor)
            toggle.performClick(nil)
            check(c.presentation.sidebarExpanded)
            record("Full screen keyboard and window toggle passed")
            #endif
            c.switchMode(to: .edge, animated: false)
            for _ in 0..<80 {
                await settle(100)
                if c.presentation.mode == .edge && c.panel.isVisible { break }
            }
            check(c.presentation.mode == .edge && !w.isVisible && !w.styleMask.contains(.fullScreen))
            check(c.workspaceRoot.subviews.first === originalHost)
            record("Native full screen entered. Edge transfer completed on exit, same workspace host")
        } else { record("Native full screen entry unavailable") }
        }
        c.switchMode(to: .edge, animated: false)
        store.todayWidth = 400
        c.dock(to: .right, animated: false)
        await capture(c.panel, "edge-right")
        store.todayWidth = 280
        NSApp.appearance = NSAppearance(named: .darkAqua)
        c.dock(to: .left, animated: false)
        await capture(c.panel, "edge-left")
        Localization.shared.choice = .simplifiedChinese
        await capture(c.panel, "edge-left-zh")
        #if NEXT
        store.selectedDay = store.today.adding(1)
        await capture(c.panel, "edge-tomorrow")
        store.selectedDay = store.today.adding(365)
        await capture(c.panel, "edge-next-year")
        store.selectedDay = nil
        #endif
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
        store.selection = .tasks
        store.tasksSize = .init(width: 420, height: 700)
        await capture(c.panel, "edge-tasks")
        #if NEXT
        for side in [DockEdge.left, .right] {
            c.dock(to: side, animated: false)
            for width in RailWidthPreference.allCases {
                store.railWidthPreference = width
                store.tasksSize = .init(width: 420, height: 280)
                await capture(c.panel, "rail-\(side)-\(width)", wait: 180)
                let add = views(RailActionButton.self, in: c.workspaceRoot).first!
                let rect = add.convert(add.bounds, to: nil)
                let expected = RailMetrics.width(width) / 2
                record("Add frame \(rect)")
                check(abs(rect.midX - (side == .right ? expected : 420 - expected)) < 1)
                check(rect.minY >= 38 && rect.maxY <= 80)
                check(add.leadingRail == (side == .right))
                if interactive && width == .standard { checkAdd(c.panel) }
            }
        }
        if interactive {
            for task in [true, false] {
                let plus = views(RailActionButton.self, in: c.workspaceRoot).first!
                if task { plus.addTask?() } else { plus.addWebsite?() }
                await settle(480)
                guard let sheet = c.panel.attachedSheet else { record("Missing edge sheet"); exit(1) }
                await capture(sheet, task ? "edge-add-task" : "edge-add-website")
                check(c.panel.screen?.visibleFrame.contains(sheet.frame) == true)
                clickCancel(sheet, task: task)
                await settle(580)
                check(c.panel.attachedSheet == nil)
            }
        }
        for i in 0..<14 {
            check(store.addWebsite(name: "Map \(i)", urlText: "https://map\(i).example.org/") == nil)
        }
        store.selection = .tasks
        await settle()
        let add = views(RailActionButton.self, in: c.workspaceRoot).first!
        let railSites = views(WebsiteIconView.self, in: c.workspaceRoot)
        let menu = (NSApp.delegate as! SidePadApp).websiteMenu(for: store)
        check(menu.items.map(\.title) == store.webItems.map(\.name))
        record("Status submenu has all \(menu.items.count) sites in rail order")
        check(railSites.count >= 16 && add.convert(add.bounds, to: nil).minY == 41)
        guard let scroll = railSites.first?.enclosingScrollView, let document = scroll.documentView else {
            fatalError("Site rail is missing its scroll area")
        }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: document.frame.height - scroll.contentView.bounds.height))
        scroll.reflectScrolledClipView(scroll.contentView)
        await capture(c.panel, "rail-many")
        check(scroll.contentView.bounds.minY > 0 && add.convert(add.bounds, to: nil).minY == 41)
        record("Scrolled \(railSites.count) website icons, Add remained at y=41")
        for item in store.websites where item.id != site.id { store.deleteWebsite(item.id) }
        store.tasksSize = .init(width: 420, height: 700)
        c.dock(to: .left, animated: false)
        await settle()
        #endif
        c.floatWindow(animated: false)
        await capture(c.panel, "floating")
        #if NEXT
        if interactive { checkAdd(c.panel) }
        #endif
        NSApp.appearance = NSAppearance(named: .aqua)
        settings()
        await settle()
        let panelSettings = separate()
        resize(panelSettings, 620, 560)
        await capture(panelSettings, "settings")
        resize(panelSettings, 480, 400)
        await capture(panelSettings, "settings-small")
        check(panelSettings.frame.size == NSSize(width: 480, height: 400))
        Localization.shared.choice = .simplifiedChinese
        NSApp.appearance = NSAppearance(named: .darkAqua)
        await capture(panelSettings, "settings-small-zh")
        resize(panelSettings, 620, 560)
        await capture(panelSettings, "settings-zh")
        let host = c.settings.host!
        settings("showAISettings")
        c.switchMode(to: .window, animated: false)
        await settle()
        check(c.settings.host === host && host.window === w && !panelSettings.isVisible)
        check(c.settings.navigation.page == .ai)
        c.settings.dismiss()
        c.presentation.sidebarExpanded = false
        record("Settings transferred with same host and category")
        check(store.documents.settings.grants.isEmpty && store.documents.jobs.isEmpty)
        record("No grants or jobs")
        #if NEXT
        if interactive {
            NSApp.appearance = NSAppearance(named: .aqua)
            if let item = (NSApp.delegate as? SidePadApp)?.statusItem?.button,
               let icon = item.image, let bar = item.window {
                check(icon.isTemplate && Set(icon.representations.map(\.pixelsWide)) == [18,36])
                record("Status item actual appearance \(item.effectiveAppearance.name.rawValue), \(bar.frame.size), template=true. Window mode policy regular=\(NSApp.activationPolicy() == .regular), Dock tile \(NSApp.dockTile.size)")
                if bar.isVisible && bar.frame.width <= 60 && bar.frame.height <= 60 {
                    await capture(bar, "status-item")
                    let previousAppearance = item.appearance
                    for (variant, name) in [(NSAppearance.Name.vibrantLight, "light"), (.vibrantDark, "dark")] {
                        item.appearance = NSAppearance(named: variant)
                        item.needsDisplay = true
                        await capture(bar, "status-" + name, wait: 220)
                        record("Template appearance \(name) \(item.effectiveAppearance.name.rawValue)")
                    }
                    item.appearance = previousAppearance
                }
            }
            NSApp.orderFrontStandardAboutPanel(nil)
            await settle(420)
            if let about = NSApp.keyWindow, about !== w && about !== c.panel {
                await capture(about, "about")
                about.close()
            } else { record("About window unavailable") }
            let preview = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 464, height: 278),
                                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
            preview.isReleasedWhenClosed = false
            preview.title = "SidePad  ·  NSWorkspace"
            let fileIcon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
            let runningIcon = NSRunningApplication.current.icon
            record("NSWorkspace icon \(fileIcon.size), running app icon \(runningIcon?.size ?? .zero)")
            check(fileIcon.isValid && runningIcon?.isValid == true)
            for (x, y, size) in [(14, 14, 250), (309, 169, 64), (386, 185, 32), (424, 193, 16)] {
                let image = NSImageView(frame: NSRect(x: x, y: y, width: size, height: size))
                image.image = fileIcon
                image.imageScaling = .scaleProportionallyUpOrDown
                preview.contentView?.addSubview(image)
            }
            for (i, style) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
                let button = NSButton(image: SidePadApp.statusIcon()!, target: nil, action: nil)
                button.appearance = NSAppearance(named: style)
                button.isBordered = false
                button.frame = NSRect(x: 289 + 78 * i, y: 79, width: 78, height: 42)
                button.wantsLayer = true
                button.layer?.backgroundColor = (i == 0 ? NSColor.white : .darkGray).cgColor
                preview.contentView?.addSubview(button)
            }
            preview.center()
            preview.makeKeyAndOrderFront(nil)
            await capture(preview, "icons")
            preview.close()
        }
        #endif
        c.presentation.launch = .window
        NSApp.terminate(nil)
    }
}
