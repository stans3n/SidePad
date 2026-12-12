import AppKit
import Testing
@testable import SidePad

@MainActor
@Suite(.serialized)
struct WindowPresentationTests {
    private func fixture(_ test: (PanelController, NSScreen, UserDefaults) async throws -> Void) async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else {
            print("WindowServer unavailable, skipping window integration assertions")
            return
        }
        let key = "SidePad.WindowTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: key))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(key)
        defer {
            defaults.removePersistentDomain(forName: key)
            try? FileManager.default.removeItem(at: directory)
        }
        let settings = AISettingsStore(defaults: defaults)
        settings.provider = .offline
        let store = WorkspaceStore(defaults: defaults)
        store.selection = .tasks
        let controller = PanelController(loadPage: false, store: store, threads: ThreadStore(directory: directory),
            aiSettings: settings, attachments: AttachmentStore(defaults: defaults,
                defaultDirectory: directory.appendingPathComponent("Attachments")))
        defer {
            controller.hide(animated: false)
            controller.window.orderOut(nil)
            controller.panel.orderOut(nil)
        }
        try await test(controller, screen, defaults)
    }

    @Test func preferencesAreLocalAndExplicitLaunchOverridesLastMode() throws {
        let key = "SidePad.WindowTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let preferences = WindowPresentation(defaults: defaults)
        #expect(preferences.launchMode(existingWorkspace: false) == .window)
        #expect(preferences.launchMode(existingWorkspace: true) == .edge)
        preferences.select(.window)
        preferences.alwaysOnTop = false
        preferences.launch = .edge
        let reload = WindowPresentation(defaults: defaults)
        #expect(reload.launchMode(existingWorkspace: true) == .edge)
        #expect(!reload.alwaysOnTop)
        reload.launch = .last
        #expect(reload.launchMode(existingWorkspace: true) == .window)
        #expect(defaults.data(forKey: "SidePad.workspace.v4") == nil)
    }

    @Test func sidebarPreferenceMigratesAndStaysIndependentOfPanelWidth() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = WindowPresentation(defaults: defaults)
        let store = WorkspaceStore(defaults: defaults)
        store.railWidthPreference = .minimal
        #expect(prefs.sidebarWidth == 0)
        prefs.select(.window)
        #expect(prefs.sidebarWidth == 192)
        defaults.set(false, forKey: "SidePad.presentation.desktopSidebar")
        let restored = WindowPresentation(defaults: defaults)
        restored.select(.window)
        #expect(restored.sidebarWidth == 0)
        restored.sidebarPeeking = true
        #expect(restored.sidebarWidth == 0)
        let reopened = WindowPresentation(defaults: defaults)
        #expect(!reopened.sidebarExpanded && !reopened.sidebarPeeking)
        reopened.sidebarExpanded = true
        #expect(WindowPresentation(defaults: defaults).sidebarExpanded)
        #expect(WorkspaceStore(defaults: defaults).railWidthPreference == .minimal)
        #expect(!DesktopLayout.split(.edge, contentWidth: 980))
        #expect(!DesktopLayout.split(.window, contentWidth: 458))
        #expect(DesktopLayout.split(.window, contentWidth: 708))
    }

    @Test func addMenuClearsAdjacentActionsAndFlipsOnSecondaryScreens() {
        let screen = NSRect(x: -1440, y: -150, width: 1440, height: 860)
        for width in [32, 38, 172] {
            for x in [-1438, -730, -180] {
                for y in [-147, 250, 669] {
                    for right in [true, false] {
                        let button = NSRect(x: x, y: y, width: width, height: 36)
                        let menu = AddMenuPlacement.frame(button: button, menu: .init(width: 204, height: 86),
                                                          screen: screen, leadingRail: right)
                        #expect(screen.contains(menu))
                        #expect(!menu.intersects(button.insetBy(dx: 0, dy: -40)))
                        if x == -730 { #expect(right ? menu.minX == button.maxX + 6 : menu.maxX == button.minX - 6) }
                    }
                }
            }
        }
    }

    @Test func desktopTriggerSkipsResizeRimAndCorners() {
        let bounds = NSRect(x: 0, y: 0, width: 540, height: 440)
        for x in 0...12 {
            let inside = DesktopSidebar.triggerContains(.init(x: x, y: 200), in: bounds)
            #expect(inside == (4..<10).contains(x))
        }
        #expect(!DesktopSidebar.triggerContains(.init(x: 6, y: 1), in: bounds))
        #expect(!DesktopSidebar.triggerContains(.init(x: 6, y: 438), in: bounds))
    }

    @Test func transientSidebarNeverChangesPreferencesOrSurvivesNavigation() async throws {
        try await fixture { c, _, defaults in
            c.switchMode(to: .window, animated: false)
            let sidebar = c.workspaceWindow.sidebar
            let frame = sidebar.button.frame
            sidebar.toggle()
            #expect(!c.presentation.sidebarExpanded && sidebar.button.frame == frame)
            #expect(sidebar.button.accessibilityLabel() == tr("Show Sidebar"))
            c.presentation.sidebarPeeking = true
            c.setActionMenuPresented(true)
            #expect(!sidebar.cancelIfPossible() && c.presentation.sidebarPeeking)
            c.setActionMenuPresented(false)
            sidebar.clicked(at: .init(x: 520, y: 80))
            #expect(!c.presentation.sidebarPeeking && !c.presentation.sidebarExpanded)
            c.presentation.sidebarPeeking = true
            c.store.selection = .threads
            #expect(!c.presentation.sidebarPeeking && !WindowPresentation(defaults: defaults).sidebarExpanded)
            c.presentation.sidebarPeeking = true
            sidebar.toggle()
            #expect(c.presentation.sidebarExpanded && !c.presentation.sidebarPeeking)
            #expect(sidebar.button.frame == frame && sidebar.button.accessibilityLabel() == tr("Hide Sidebar"))
            sidebar.toggle()
            c.presentation.sidebarPeeking = true
            c.switchMode(to: .edge, animated: false)
            #expect(!c.presentation.sidebarPeeking && !c.presentation.sidebarExpanded)
            c.switchMode(to: .window, animated: false)
            #expect(!c.presentation.sidebarPeeking && !WindowPresentation(defaults: defaults).sidebarExpanded)
        }
    }

    @Test func framesRecoverOnASmallerDisplay() {
        let usable = NSRect(x: -1024, y: -80, width: 1024, height: 720)
        let old = NSRect(x: 2000, y: 200, width: 1600, height: 960)
        #expect(WorkspaceWindow.restoredFrame(old, in: usable) == usable)
        let small = NSRect(x: -800, y: 0, width: 150, height: 150)
        #expect(WorkspaceWindow.restoredFrame(small, in: usable).size == NSSize(width: 540, height: 440))
        #expect(usable.contains(WorkspaceWindow.restoredFrame(nil, in: usable)))
    }

    @Test func sharedRootSurvivesRepeatedModeChangesAndInterruptedFlight() async throws {
        try await fixture { c, screen, defaults in
            let initialHost = try #require(c.workspaceRoot.subviews.first)
            let panel = c.panel
            let window = c.window
            let coordinator = c.threadsCoordinator
            let project = try coordinator.createThread(title: "恢复 Workspace", parentID: nil)
            c.threadsViewState.search = "恢复"
            c.threadsViewState.expandedIDs.insert(project)
            let originalSize = c.store.tasksSize
            c.show(on: screen)
            #expect(c.isAnimating)
            c.switchMode(to: .window)
            #expect(!panel.isVisible && !c.isAnimating && window.isVisible)
            #expect(window.styleMask.contains([.titled, .closable, .resizable, .miniaturizable]))
            #expect(window.styleMask.contains(.fullSizeContentView) && window.titleVisibility == .hidden)
            #expect(window.titlebarAppearsTransparent && window.isOpaque && !window.title.isEmpty)
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                #expect(window.standardWindowButton(type)?.isHidden == false)
            }
            #expect(panel.styleMask.contains(.nonactivatingPanel))
            #expect(!c.effectiveAutoHide && window.level == .normal)
            #expect(panel.undoManager === window.undoManager)
            let frame = WorkspaceWindow.restoredFrame(
                NSRect(x: screen.visibleFrame.minX + 30, y: screen.visibleFrame.minY + 20, width: 650, height: 510),
                in: screen.visibleFrame)
            window.setFrame(frame, display: true)
            let actual = window.frame
            var samples = [Double]()
            for _ in 0..<8 {
                let start = ProcessInfo.processInfo.systemUptime
                c.switchMode(to: .edge)
                #expect(!window.isVisible && panel.isVisible && c.workspaceRoot.window === panel)
                c.switchMode(to: .window)
                #expect(!panel.isVisible && window.isVisible && c.workspaceRoot.window === window)
                #expect(c.workspaceRoot.subviews.first === initialHost)
                #expect(window.frame == actual)
                samples.append((ProcessInfo.processInfo.systemUptime - start) * 1_000)
            }
            print("Window→Edge→Window synchronous elapsed milliseconds, including assertions: \(samples)")
            try await Task.sleep(for: .milliseconds(260))
            #expect(!panel.isVisible && window.isVisible && !c.isAnimating)
            #expect(c.store.tasksSize == originalSize)
            #expect(WindowPresentation(defaults: defaults).windowFrame?.frame == actual)
            #expect(c.threadsCoordinator === coordinator && c.threadsCoordinator.selectedThreadID == project)
            #expect(c.threadsViewState.search == "恢复" && c.threadsViewState.expandedIDs.contains(project))
            c.hide()
            #expect(!c.isShown && c.presentation.mode == .window)
            c.show()
            #expect(c.isShown && c.workspaceRoot.window === window)
            c.dock(to: .left, animated: false)
            #expect(c.panel.frame == c.visibleFrame && c.store.side == .left)
            c.presentation.alwaysOnTop = false
            #expect(panel.level == .normal)
            c.presentation.alwaysOnTop = true
            #expect(panel.level == .floating)
        }
    }

    @Test func compositionDefersReparentingAndSelectionTravelsWithText() async throws {
        try await fixture { c, _, _ in
            c.switchMode(to: .window, animated: false)
            let editor = NSTextView(frame: NSRect(x: 50, y: 50, width: 220, height: 90))
            editor.allowsUndo = true
            c.workspaceRoot.addSubview(editor)
            #expect(c.window.makeFirstResponder(editor))
            let none = NSRange(location: NSNotFound, length: 0)
            editor.insertText("Plan ", replacementRange: none)
            editor.setMarkedText("pinyin", selectedRange: NSRange(location: 6, length: 0), replacementRange: none)
            c.switchMode(to: .edge, animated: false)
            #expect(c.presentation.mode == .window && c.presentation.waitingForInput)
            #expect(editor.hasMarkedText() && editor.window === c.window)
            c.hide()
            #expect(c.isShown)
            editor.insertText("拼音", replacementRange: none)
            let range = (editor.string as NSString).range(of: "拼音")
            editor.setSelectedRange(range)
            try await Task.sleep(for: .milliseconds(60))
            #expect(c.presentation.mode == .edge && !c.presentation.waitingForInput)
            #expect(c.panel.firstResponder === editor && editor.selectedRange() == range)
            #expect(editor.string == "Plan 拼音" && !editor.hasMarkedText())
            c.switchMode(to: .window, animated: false)
            #expect(c.window.firstResponder === editor && editor.selectedRange() == range)
            #expect(editor.undoManager?.canUndo == true)
        }
    }

    @Test func hiddenEdgeUsesEventsAndSuspendsWhileInteracting() async throws {
        try await fixture { c, screen, _ in
            let monitor = EdgeTriggerMonitor(controller: c)
            monitor.start()
            defer { monitor.stop() }
            let edge = NSPoint(x: screen.frame.maxX - 1, y: screen.visibleFrame.midY)
            #expect(monitor.isMonitoring && !monitor.hasPendingHide)
            c.setActionMenuPresented(true)
            monitor.pointerChanged(mayReveal: true, at: edge)
            #expect(!c.isShown)
            c.setActionMenuPresented(false)
            monitor.pointerChanged(mayReveal: true, at: edge)
            #expect(c.isShown)
            c.hide(animated: false)
            #expect(!c.isShown && !monitor.hasPendingHide)
            c.switchMode(to: .window, animated: false)
            #expect(!monitor.isMonitoring && !monitor.hasPendingHide)
            monitor.pointerChanged(mayReveal: true, at: edge)
            #expect(!c.panel.isVisible && c.window.isVisible)
            c.switchMode(to: .edge, animated: false)
            c.store.autoHide = false
            try await Task.sleep(for: .milliseconds(40))
            #expect(!monitor.isMonitoring)
            c.hide(animated: false)
            #expect(monitor.isMonitoring && !c.store.autoHide)
            monitor.pointerChanged(mayReveal: true, at: edge)
            #expect(c.isShown && !c.store.autoHide)
            c.hide(animated: false)
        }
    }
}
