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
                let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: NSApp.keyWindow?.windowNumber ?? 0,
                    context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
                NSApp.postEvent(escape, atStart: true)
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
        record("Build: " + (env["SIDEPAD_PROBE_CONFIGURATION"] ?? "debug"))
        if env["SIDEPAD_PROBE_REOPEN"] == "1" {
            precondition(c.presentation.mode == .window && !c.panel.isVisible && c.window.isVisible)
            precondition(!c.settings.isOpen && Localization.shared.choice == .simplifiedChinese)
            precondition(!c.presentation.sidebarExpanded && store.tasks.contains { $0.title == "Draft a short test report" })
            precondition(store.documents.document(.day(store.displayedDay)).record.body == sample)
            precondition(store.documents.settings.grants.isEmpty && store.documents.jobs.isEmpty)
            await capture(c.window, "reopened")
            precondition(c.webContent.webView == nil)
            try! "Window, language, sidebar, project, task and daily notebook restored. Zero grants and jobs."
                .write(to: root.appendingPathComponent("reopen.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
            return
        }
        Localization.shared.choice = .english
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
        #if NEXT
        func checkAdd(_ owner: NSWindow) {
            let plus = views(RailActionButton.self, in: c.workspaceRoot).first!
            let rect = owner.convertToScreen(plus.convert(plus.bounds, to: nil))
            let check = MenuProbe()
            let peeking = c.presentation.sidebarPeeking
            let responder = owner.firstResponder
            check.inspect = {
                precondition(c.isActionMenuPresented && c.suspendsAutoHide)
                precondition(c.presentation.sidebarPeeking == peeking)
            }
            check.begin()
            plus.performClick(nil)
            check.end()
            record("Add \(rect), menu \(check.frame) \(check.titles), Escape \(!check.cancelledByTimeout), focus \(responder === owner.firstResponder)")
            precondition(!c.isActionMenuPresented && check.titles == ["Add Task…", "Add Website…"])
            precondition(!check.cancelledByTimeout && !check.frame.isEmpty && owner.firstResponder === responder)
            precondition(plus.leadingRail ? check.frame.minX >= rect.maxX : check.frame.maxX <= rect.minX)
        }
        checkAdd(w)
        let toggle = c.workspaceWindow.sidebar.button
        let firstFrame = toggle.convert(toggle.bounds, to: nil)
        let zoom = w.standardWindowButton(.zoomButton)!
        let green = zoom.convert(zoom.bounds, to: nil)
        record("System zoom \(green), sidebar \(firstFrame)")
        precondition(firstFrame.minX > green.maxX && abs(firstFrame.midY - green.midY) <= 2)
        func mouse(_ window: NSWindow, _ type: NSEvent.EventType, x: CGFloat, top: CGFloat, clicks: Int = 1) {
            let e = NSEvent.mouseEvent(with: type, location: .init(x: x, y: window.frame.height - top),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
            window.sendEvent(e)
        }
        func move(_ x: CGFloat, _ top: CGFloat = 140) { mouse(w, .mouseMoved, x: x, top: top) }
        func peek() async {
            move(80)
            move(6)
            await settle(260)
            record("Hover at 6 pt → \(c.presentation.sidebarPeeking), key \(w.isKeyWindow)")
            precondition(c.presentation.sidebarPeeking && !c.presentation.sidebarExpanded)
        }
        func escape() {
            w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        }
        #endif
        let shortcut = key("s", 1, modifiers: [.control, .command])
        await settle()
        record("Sidebar keyboard shortcut \(shortcut) preference \(c.presentation.sidebarExpanded)")
        precondition(shortcut && !c.presentation.sidebarExpanded)
        await capture(w, "collapsed")
        #if NEXT
        precondition(views(RailActionButton.self, in: c.workspaceRoot).isEmpty)
        let hiddenFrame = toggle.convert(toggle.bounds, to: nil)
        precondition(firstFrame == hiddenFrame)
        move(6)
        await settle(30)
        move(350)
        await settle(200)
        precondition(!c.presentation.sidebarPeeking)
        await peek()
        await capture(w, "peek", wait: 100)
        checkAdd(w)
        move(78)
        mouse(w, .leftMouseDown, x: 78, top: 143)
        mouse(w, .leftMouseUp, x: 78, top: 143)
        await settle()
        record("Clicked Threads → \(store.selection), peek \(c.presentation.sidebarPeeking)")
        precondition(store.selection == .threads && !c.presentation.sidebarPeeking && !c.presentation.sidebarExpanded)
        await capture(w, "project-hidden")
        await peek()
        let hit = w.contentView!.hitTest(w.contentView!.superview!.convert(.init(x: firstFrame.midX, y: firstFrame.midY), from: nil))
        precondition(hit === toggle)
        toggle.performClick(nil)
        move(360)
        await settle(350)
        precondition(c.presentation.sidebarExpanded && !c.presentation.sidebarPeeking)
        precondition(toggle.convert(toggle.bounds, to: nil) == firstFrame)
        store.selection = .tasks
        for width in [540, 701, 702, 703, 900, 1280] {
            resize(w, CGFloat(width), width == 540 ? 440 : 720)
            await settle(130)
            let add = views(RailActionButton.self, in: c.workspaceRoot).first!
            precondition(add.convert(add.bounds, to: nil).width == 172)
            let title = toggle.convert(toggle.bounds, to: nil)
            toggle.performClick(nil)
            await settle(130)
            precondition(toggle.convert(toggle.bounds, to: nil) == title && !c.presentation.sidebarExpanded)
            precondition(views(RailActionButton.self, in: c.workspaceRoot).isEmpty)
            toggle.performClick(nil)
            await settle(130)
            precondition(c.presentation.sidebarExpanded)
            record("\(width) pt → 192 / 0 / 192, toggle centre unchanged")
        }
        resize(w, 900, 720)
        toggle.performClick(nil)
        await peek()
        escape()
        move(6)
        await settle(230)
        precondition(!c.presentation.sidebarPeeking)
        await peek()
        move(600)
        await settle(350)
        precondition(!c.presentation.sidebarPeeking)
        record("Fast pass, Escape, re-entry lock and delayed leave passed")
        #endif
        c.presentation.sidebarExpanded = true
        resize(w, 1280, 850)
        await capture(w, "tasks-wide")
        store.selection = .today
        await capture(w, "today-wide")
        resize(w, 540, 440)
        await capture(w, "today-small")
        precondition(c.presentation.sidebarExpanded)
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
        precondition(webFrame().maxY == w.frame.height && webFrame().width == 708)
        mouse(w, .leftMouseDown, x: 240, top: 14)
        mouse(w, .leftMouseUp, x: 240, top: 14)
        await settle(200)
        let link = await javascript("document.querySelector('a').textContent")
        record("Website first-row link: \(link)")
        precondition(link.contains("Coast"))
        _ = await javascript("window.uniquePage='one';note.focus();note.value='Keep 编辑';note.setSelectionRange(1,4);scrollTo(0,80);''")
        toggle.performClick(nil)
        await settle()
        let hiddenWeb = webFrame()
        precondition(hiddenWeb.width == 900 && hiddenWeb.maxY == w.frame.height - c.presentation.titleInset)
        await capture(w, "website-hidden")
        let webScroll = await javascript("String(scrollY)")
        await peek()
        await capture(w, "website-peek", wait: 40)
        let afterScroll = await javascript("String(scrollY)")
        precondition(webScroll == afterScroll && webFrame() == hiddenWeb)
        let activeSite = views(WebsiteIconView.self, in: c.workspaceRoot).first { $0.isAccessibilitySelected() }!
        activeSite.performClick(nil)
        await settle(380)
        move(360)
        await settle(380)
        record("Website controls held the overlay: \(c.presentation.sidebarPeeking), menu \(c.isActionMenuPresented)")
        precondition(c.presentation.sidebarPeeking && c.isActionMenuPresented)
        NSApp.keyWindow?.cancelOperation(nil)
        await settle()
        precondition(!c.isActionMenuPresented)
        move(360)
        await settle(370)
        precondition(!c.presentation.sidebarPeeking)
        precondition(key("w", 13, modifiers: [.control, .command]))
        await settle()
        record("Keyboard website controls \(c.isActionMenuPresented)")
        precondition(c.isActionMenuPresented)
        NSApp.keyWindow?.cancelOperation(nil)
        await settle()
        if c.isActionMenuPresented {
            mouse(w, .leftMouseDown, x: 780, top: 250)
            mouse(w, .leftMouseUp, x: 780, top: 250)
            await settle()
        }
        precondition(!c.isActionMenuPresented)
        toggle.performClick(nil)
        await settle()
        _ = await javascript("scrollTo(0,0);''")
        c.switchMode(to: .edge, animated: false)
        await capture(c.panel, "website-edge")
        precondition(webFrame().maxY == c.panel.frame.height)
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
        precondition(c.isFloating && c.webContent.webView === session)
        await capture(c.panel, "website-floating")
        c.dock(to: side, animated: false)
        precondition(!c.isFloating && c.webContent.webView === session)
        record("Web panel detached via grip, docked on the same edge and kept the same session")
        c.switchMode(to: .window, animated: false)
        await settle()
        let input = await javascript("window.uniquePage+' / '+note.value")
        record("Web body and scroll preserved, one page across modes: \(input)")
        precondition(input == "one / Keep 编辑" && c.webContent.webView === session)
        #endif
        settings()
        await settle()
        Localization.shared.choice = .simplifiedChinese
        await settle()
        precondition(c.webContent.webView === session && session.isHidden)
        c.settings.dismiss()
        await capture(w, "website-zh")
        precondition(c.webContent.webView === session && !session.isHidden)
        #if NEXT
        let returnedInput = await javascript("window.uniquePage+' / '+note.value")
        precondition(returnedInput == "one / Keep 编辑")
        let request = session.loadHTMLString("Offline retry fixture", baseURL: nil)!
        c.webContent.webView(session, didStartProvisionalNavigation: request)
        c.webContent.webView(session, didFail: request, withError: URLError(.notConnectedToInternet))
        precondition(c.webContent.loadError != nil)
        c.webContent.retry(site)
        await settle()
        let retried = await javascript("document.querySelector('a').textContent")
        precondition(c.webContent.loadError == nil && retried == "Field Atlas")
        record("Settings and language preserved web input. Injected offline failure retried in the same WKWebView.")
        #endif
        Localization.shared.choice = .english
        c.webContent.sleep(site.id)
        await capture(w, "sleeping")
        store.selection = .today
        await settle()
        let notebook = views(MarkdownTextView.self, in: c.workspaceRoot).first!
        precondition(w.makeFirstResponder(notebook))
        let selection = (notebook.string as NSString).range(of: "今天的计划")
        notebook.setSelectedRange(selection)
        let undo = notebook.undoManager
        #if NEXT
        toggle.performClick(nil)
        await settle()
        resize(w, 800, 720)
        await settle()
        toggle.performClick(nil)
        await settle()
        precondition(w.firstResponder === notebook && notebook.selectedRange() == selection && notebook.undoManager === undo)
        toggle.performClick(nil)
        resize(w, 900, 720)
        await settle()
        record("At 800 pt, changing between single and two columns kept the focused editor and its selection")
        let editorFrame = notebook.frame
        let offset = notebook.enclosingScrollView!.contentView.bounds.origin
        await peek()
        precondition(notebook.frame == editorFrame && notebook.enclosingScrollView!.contentView.bounds.origin == offset)
        precondition(w.firstResponder === notebook && notebook.selectedRange() == selection)
        escape()
        precondition(!c.presentation.sidebarPeeking)
        await peek()
        mouse(w, .leftMouseDown, x: 497, top: 265)
        mouse(w, .leftMouseUp, x: 497, top: 265)
        await settle()
        precondition(!c.presentation.sidebarPeeking)
        toggle.performClick(nil)
        await settle()
        precondition(w.firstResponder === notebook && notebook.selectedRange() == selection && notebook.undoManager === undo)
        record("Notebook focus, frame, scroll, selection and undo retained during hover")
        #endif
        let menuKey = key(",", 43, modifiers: .command)
        await settle()
        record("Settings menu key \(menuKey) inline \(c.settings.host?.window === w)")
        precondition(menuKey && c.settings.host?.window === w)
        await capture(w, "settings-inline")
        #if NEXT
        store.autoHide = true
        store.hideUntilExternalClick = true
        await capture(w, "settings-click-away")
        store.hideUntilExternalClick = false
        await capture(w, "settings-delay")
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
            pointer(.mouseMoved, 0.625)
            await settle(120)
            precondition(c.settings.navigation.page == .general)
            pointer(.leftMouseDown, 0.625)
            pointer(.leftMouseUp, 0.625)
            await capture(w, name + "-click", wait: 240)
            precondition(c.settings.navigation.page == .ai)
            pointer(.leftMouseDown, 0.625)
            pointer(.leftMouseDragged, 0.49)
            pointer(.leftMouseDragged, 0.16)
            pointer(.leftMouseUp, 0.16)
            await settle(260)
            #if NEXT
            precondition(c.settings.navigation.page == .ai)
            record("\(name) hover and cross-item drag kept the selected category")
            #else
            precondition(c.settings.navigation.page == .general)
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
            precondition(c.settings.navigation.page == .notion && c.settings.host === host)
            precondition(choices.selectedSegment == 1)
            record("\(name) six rapid changes, final Notion, same host")
            c.settings.navigation.page = .general
            await settle()
        }
        await sequence("categories")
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
        precondition(NSApp.mainMenu?.items.first?.submenu?.items.contains { $0.title == "设置…" } == true)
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
        await sequence("categories-zh")
        ProbeOptions.shared.reduced = true
        await settle()
        await sequence("categories-reduced-zh")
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
            #if NEXT
            precondition(key("s", 1, modifiers: [.control, .command]))
            await settle(250)
            precondition(!c.presentation.sidebarExpanded && !toggle.isHiddenOrHasHiddenAncestor)
            toggle.performClick(nil)
            precondition(c.presentation.sidebarExpanded)
            record("Full screen keyboard and window toggle passed")
            #endif
            c.switchMode(to: .edge, animated: false)
            for _ in 0..<80 {
                await settle(100)
                if c.presentation.mode == .edge && c.panel.isVisible { break }
            }
            precondition(c.presentation.mode == .edge && !w.isVisible && !w.styleMask.contains(.fullScreen))
            precondition(c.workspaceRoot.subviews.first === originalHost)
            record("Native full screen entered. Edge transfer completed on exit, same workspace host")
        } else { record("Native full screen entry unavailable") }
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
                precondition(abs(rect.midX - (side == .right ? expected : 420 - expected)) < 1)
                precondition(rect.minY >= 38 && rect.maxY <= 80)
                precondition(add.leadingRail == (side == .right))
                if width == .standard { checkAdd(c.panel) }
            }
        }
        for i in 0..<14 {
            precondition(store.addWebsite(name: "Map \(i)", urlText: "https://map\(i).example.org/") == nil)
        }
        store.selection = .tasks
        await settle()
        let add = views(RailActionButton.self, in: c.workspaceRoot).first!
        let railSites = views(WebsiteIconView.self, in: c.workspaceRoot)
        precondition(railSites.count >= 16 && add.convert(add.bounds, to: nil).minY == 41)
        guard let scroll = railSites.first?.enclosingScrollView, let document = scroll.documentView else {
            fatalError("Site rail is missing its scroll area")
        }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: document.frame.height - scroll.contentView.bounds.height))
        scroll.reflectScrolledClipView(scroll.contentView)
        await capture(c.panel, "rail-many")
        precondition(scroll.contentView.bounds.minY > 0 && add.convert(add.bounds, to: nil).minY == 41)
        record("Scrolled \(railSites.count) website icons, Add remained at y=41")
        for item in store.websites where item.id != site.id { store.deleteWebsite(item.id) }
        store.tasksSize = .init(width: 420, height: 700)
        c.dock(to: .left, animated: false)
        await settle()
        #endif
        c.floatWindow(animated: false)
        await capture(c.panel, "floating")
        #if NEXT
        checkAdd(c.panel)
        #endif
        NSApp.appearance = NSAppearance(named: .aqua)
        settings()
        await settle()
        let panelSettings = separate()
        resize(panelSettings, 620, 560)
        await capture(panelSettings, "settings")
        resize(panelSettings, 480, 400)
        await capture(panelSettings, "settings-small")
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
        precondition(store.documents.settings.grants.isEmpty && store.documents.jobs.isEmpty)
        record("No grants or jobs")
        c.presentation.launch = .window
        NSApp.terminate(nil)
    }
}
