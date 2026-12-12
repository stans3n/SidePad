import AppKit
import Testing
import WebKit
@testable import SidePad

@MainActor @Suite(.serialized)
struct AdaptiveWorkspaceTests {
    private func views<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        if let root = root as? T { return [root] }
        return root.subviews.flatMap { views(type, in: $0) }
    }
    private func settle(_ controller: PanelController) async throws {
        controller.workspaceRoot.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(110))
        controller.workspaceRoot.layoutSubtreeIfNeeded()
    }

    private func fixture(_ exercise: (PanelController, () -> Int) async throws -> Void) async throws {
        _ = NSApplication.shared
        try #require(NSScreen.main != nil, "A WindowServer session is required")
        let name = "SidePad.Adaptive." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(name)
        let store = WorkspaceStore(defaults: defaults)
        store.documents = DocumentLibrary(directory: root.appendingPathComponent("Notes"), allowConnection: false)
        let ai = AISettingsStore(defaults: defaults)
        ai.provider = .offline
        var requests = 0
        let icons = FaviconStore(directory: root.appendingPathComponent("Icons")) { _ in
            requests += 1
            throw URLError(.notConnectedToInternet)
        }
        let web = WebContent(loadPage: false, icons: icons, fixtureHTML: "<body>Local page</body>")
        let controller = PanelController(loadPage: false, store: store,
            threads: ThreadStore(directory: root.appendingPathComponent("Threads")), aiSettings: ai,
            attachments: AttachmentStore(defaults: defaults, defaultDirectory: root.appendingPathComponent("Files")),
            webSession: web, reduceMotion: { true })
        defer {
            controller.settings.dismiss()
            controller.panel.orderOut(nil)
            controller.window.orderOut(nil)
            store.documents.stop()
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        controller.switchMode(to: .window, animated: false)
        try await exercise(controller, { requests })
        #expect(store.documents.settings.grants.isEmpty && store.documents.jobs.isEmpty)
    }

    @Test func inlineReturnKeepsTheDateAndAnUndoableEditor() async throws {
        try await fixture { c, count in
            let day = c.store.today.adding(-3)
            c.store.selectedDay = day
            try await settle(c)
            let editor = try #require(views(MarkdownTextView.self, in: c.workspaceRoot).first)
            let w = c.window
            try #require(w.makeFirstResponder(editor))
            let text = (1...120).map { "Line \($0) 计划" }.joined(separator: "\n")
            editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            let undo = editor.undoManager
            let selection = NSRange(location: 540, length: 2)
            editor.setSelectedRange(selection)
            editor.scrollRangeToVisible(selection)
            for width in [540, 1280, 900] {
                w.setFrame(.init(origin: w.frame.origin, size: CGSize(width: width, height: 650)), display: true)
                try await settle(c)
                #expect(views(MarkdownTextView.self, in: c.workspaceRoot) == [editor])
                #expect(w.firstResponder === editor && editor.selectedRange() == selection)
            }
            let clip = try #require(editor.enclosingScrollView?.contentView)
            clip.scroll(to: NSPoint(x: 0, y: 470))
            let origin = clip.bounds.origin
            c.settings.show(.notion)
            c.settings.show()
            try await settle(c)
            #expect(c.settings.host?.window === w && c.settings.window == nil)
            #expect(editor.isHiddenOrHasHiddenAncestor && w.firstResponder !== editor)
            #expect(c.settings.navigation.page == .notion && c.store.selectedDay == day)
            #expect(c.settings.dismiss())
            try await settle(c)
            #expect(c.store.selectedDay == day && c.store.selection == .today)
            #expect(w.firstResponder === editor && !editor.isHiddenOrHasHiddenAncestor)
            #expect(editor.selectedRange() == selection && editor.undoManager === undo)
            #expect(clip.bounds.origin == origin && origin.y > 0)
            #expect(undo?.canUndo == true && editor.string == text)
            #expect(count() == 0)
        }
    }

    @Test func oneSettingsHostTransfersAndTheProjectDraftSurvives() async throws {
        try await fixture { c, count in
            let id = try c.threadsCoordinator.createThread(title: "Project", parentID: nil)
            c.store.selection = .threads
            c.threadsViewState.open(id, coordinator: c.threadsCoordinator)
            let base = try #require(c.threads.threads.first { $0.id == id })
            var draft = base
            draft.nextAction = "Unsaved 下一步"
            c.threadsViewState.update(draft, base: base)
            try await settle(c)
            c.settings.show(.ai)
            try await settle(c)
            let host = try #require(c.settings.host)
            var standalone: NSWindow?
            for _ in 0..<3 {
                c.toggleMode()
                c.settings.show()
                try await settle(c)
                if standalone == nil { standalone = c.settings.window }
                #expect(c.settings.window === standalone && standalone?.isVisible == true && host.window === standalone)
                #expect(!c.window.isVisible && c.panel.isVisible)
                c.toggleMode()
                try await settle(c)
                #expect(standalone?.isVisible == false && host.window === c.window && c.settings.host === host)
                #expect(c.settings.navigation.page == .ai && !c.panel.isVisible)
            }
            c.settings.dismiss()
            #expect(c.threadsViewState.value(for: base) == draft && c.threadsCoordinator.selectedThreadID == id)
            #expect(c.store.selection == .threads && count() == 0)
        }
    }

    @Test func paintResizeSettingsAndSleepDoNotStartRequests() async throws {
        try await fixture { c, count in
            let web = c.webContent
            // URL fetches suspend even for an injected transport. Wait for both
            // the document and fallback attempt before testing idle behavior.
            @MainActor func waitForRequests(_ expected: Int) async throws {
                let deadline = ContinuousClock.now + .seconds(5)
                while count() < expected && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
                try #require(count() == expected)
            }
            try #require(c.store.addWebsite(name: "Atlas", urlText: "https://atlas.example.org") == nil)
            let site = try #require(c.store.websites.first)
            c.store.setAutoSleep(site.id, enabled: true)
            try await settle(c)
            try await waitForRequests(2)
            let initial = count()
            let view = try #require(web.webView)
            c.settings.show()
            try await settle(c)
            #expect(view.isHidden && web.activeID == site.id)
            c.settings.dismiss()
            try await settle(c)
            #expect(web.webView === view && !view.isHidden)
            c.presentation.sidebarExpanded = false
            c.toggleMode()
            c.toggleMode()
            try await settle(c)
            #expect(count() == initial && web.webView === view)
            c.store.selection = .today
            try await settle(c)
            #expect(web.webView == nil && !web.isActive(site.id))
            c.presentation.sidebarExpanded = true
            c.window.setContentSize(.init(width: 540, height: 440))
            c.toggleMode()
            c.dock(to: .left, animated: false)
            try await settle(c)
            #expect(count() == initial && web.activeID == nil)
            c.store.selection = .web(site.id)
            try await settle(c)
            try await waitForRequests(initial + 2)
            #expect(web.webView !== view)
            web.reload()
            try await settle(c)
            try await waitForRequests(initial + 4)
            web.sleep(site.id)
            try #require(c.store.updateWebsite(site.id, name: "Maps", urlText: "https://maps.example.net") == nil)
            web.updateSite(c.store.websites[0], selected: true)
            #expect(!web.isActive(site.id) && web.webView == nil && count() == initial + 4)
            #expect(web.lastURL(for: site).host == "maps.example.net")
        }
    }

    @Test func captureColumnsAndNativePopupHitArea() async throws {
        try await fixture { c, _ in
            c.store.selection = .tasks
            let root = c.workspaceRoot
            for width in [900, 540, 1280] {
                c.window.setFrame(.init(x: 0, y: 0, width: width, height: 720), display: true)
                if width == 540 {
                    #expect(c.store.capture("Today", kind: .task, day: c.store.today))
                    #expect(c.store.capture("Inbox", kind: .idea))
                    #expect(c.store.capture("Other day", kind: .task, day: c.store.today.adding(1)))
                    #expect(c.store.capture("Note", kind: .note))
                    try c.store.classify(try #require(c.store.tasks.last?.id), as: .note, retain: true)
                }
                try await settle(c)
                let fields = views(NSTextField.self, in: root).filter {
                    [tr("Add to Today"), tr("Add to Inbox")].contains($0.placeholderString ?? "")
                }
                try #require(fields.count == 2)
                let popup = try #require(views(CaptureTypePicker.Popup.self, in: root).first)
                #expect(popup.bounds.size == NSSize(width: 36, height: 36))
                for corner in [NSPoint(x: 1, y: 1), NSPoint(x: 35, y: 35)] {
                    let hit = popup.hitTest(popup.convert(corner, to: popup.superview))
                    #expect(hit === popup || hit?.isDescendant(of: popup) == true)
                }
                let center = popup.convert(popup.bounds, to: nil).midX
                for field in fields {
                    // NSTextField includes its native alignment insets in its frame.
                    let rect = field.alignmentRect(forFrame: field.frame)
                    let origin = try #require(field.superview?.convert(rect, to: nil).minX)
                    #expect(abs(origin - center - 22) <= 1)
                }
                let rows = views(TaskDragView.self, in: root)
                #expect(rows.count == (width == 900 ? 0 : 4))
                for row in rows {
                    #expect(abs(row.convert(row.bounds, to: nil).minX - center - 22) <= 1)
                }
            }
        }
    }

    @Test func keyboardEntryKeepsShiftReturnAndSubmitsTheChosenKind() async throws {
        try await fixture { c, _ in
            c.store.selection = .tasks
            try await settle(c)
            let popup = try #require(views(CaptureTypePicker.Popup.self, in: c.workspaceRoot).first)
            let field = try #require(views(NSTextField.self, in: c.workspaceRoot).first {
                $0.placeholderString == tr("Add to Inbox")
            })
            let w = c.window
            try #require(w.makeFirstResponder(popup))
            #expect(popup.itemTitles == CaptureKind.allCases.map { tr($0.rawValue) })
            popup.selectItem(at: try #require(CaptureKind.allCases.firstIndex(of: .idea)))
            try #require(popup.sendAction(popup.action, to: popup.target))
            try await settle(c)
            try #require(w.makeFirstResponder(field))
            let input = try #require(w.firstResponder as? NSTextView)
            @MainActor func pressReturn(_ flags: NSEvent.ModifierFlags) throws {
                let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                    characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
                // Deliver only to this fixture, even when another suite owns the key window.
                w.sendEvent(event)
            }
            input.insertText("First", replacementRange: input.selectedRange())
            try pressReturn(.shift)
            #expect(c.store.tasks.isEmpty && input.string == "First\n")
            input.insertText("第二行", replacementRange: input.selectedRange())
            try pressReturn([])
            try await settle(c)
            let item = try #require(c.store.tasks.first)
            #expect(item.title == "First\n第二行" && item.kind == .idea)
            #expect(c.store.tasks.count == 1 && field.stringValue.isEmpty)
        }
    }

    @Test func settingsCategoriesIgnoreCrossItemDragsAndRetainKeyboardFocus() async throws {
        try await fixture { c, count in
            c.settings.show(.general)
            try await settle(c)
            let host = try #require(c.settings.host)
            let categories = try #require(views(SettingsSegments.self, in: host).first)
            let window = c.window
            #expect(categories.acceptsFirstMouse(for: nil) && categories.segmentCount == 4)
            #expect(categories.trackingMode == .selectOne && categories.segmentDistribution == .fill)
            #expect(categories.bounds.height == 36)
            for (i, page) in SettingsNavigation.Page.allCases.enumerated() {
                #expect(categories.label(forSegment: i) == tr(page.rawValue))
            }
            @MainActor func pointer(_ type: NSEvent.EventType, _ fraction: CGFloat) throws {
                let point = categories.convert(NSPoint(x: categories.bounds.width * fraction, y: categories.bounds.midY), to: nil)
                let mouse = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1))
                window.sendEvent(mouse)
            }
            try pointer(.leftMouseDown, 0.125)
            try pointer(.leftMouseDragged, 0.625)
            #expect(c.settings.navigation.page == .general)
            try pointer(.leftMouseUp, 0.625)
            #expect(c.settings.navigation.page == .general)
            try pointer(.leftMouseDown, 0.875)
            try pointer(.leftMouseUp, 1.1)
            #expect(c.settings.navigation.page == .general)
            for position in [0.125, 0.875, 0.625, 0.125, 0.375] {
                try pointer(.leftMouseDown, position)
                try pointer(.leftMouseUp, position)
            }
            try await settle(c)
            #expect(c.settings.navigation.page == .notion && categories.selectedSegment == 1)
            try #require(window.makeFirstResponder(categories))
            let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: "\u{f703}", charactersIgnoringModifiers: "\u{f703}", isARepeat: false, keyCode: 124))
            window.sendEvent(key)
            try await settle(c)
            #expect(c.settings.navigation.page == .ai && categories.selectedSegment == 2)
            for code: UInt16 in [123, 49] {
                let press = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: code == 49 ? " " : "\u{f702}", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
                window.sendEvent(press)
            }
            try await settle(c)
            #expect(c.settings.navigation.page == .notion && categories.selectedSegment == 1)
            #expect(window.firstResponder === categories && c.settings.host === host && count() == 0)
        }
    }

    @Test func categoryWidthsAndSiteMenuUseTheirContent() async throws {
        let labels = ["General", "Notion", "AI Capture", "Attachments"]
        for width in [CGFloat(316), 380, 416] {
            let widths = CategoryLayout.widths(labels, in: width)
            #expect(widths[3] > widths[0] && widths[2] > widths[1])
            #expect(abs(widths.reduce(0, +) - width) < 0.01)
        }
        try await fixture { c, _ in
            let store = c.store
            #expect(store.addWebsite(name: "B", urlText: "b.example") == nil)
            #expect(store.addWebsite(name: "A", urlText: "a.example") == nil)
            let menu = SidePadApp().websiteMenu(for: store)
            #expect(menu.items.map(\.title) == ["ChatGPT", "B", "A"])
            #expect(menu.items.map(\.state) == [.off, .off, .on])
            #expect(menu.items.compactMap { $0.representedObject as? UUID } == store.webItems.map(\.id))
            for kind in CreationKind.allCases {
                #expect(kind.symbol?.size == CGSize(width: 16, height: 16))
            }
        }
    }

    @Test func projectAndInboxActionsPersistTheirActualTargets() async throws {
        try await fixture { c, _ in
            c.store.selection = .threads
            try await settle(c)
            let coordinator = c.threadsCoordinator
            #expect(coordinator.selectedThreadID == nil && c.threads.threads.isEmpty)
            let inbox = try coordinator.addTask(title: "Inbox", threadID: coordinator.selectedThreadID)
            let project = try coordinator.createThread(title: "Field notes", parentID: nil)
            c.threadsViewState.open(project, coordinator: coordinator)
            let linked = try coordinator.addTask(title: "Linked", threadID: coordinator.selectedThreadID)
            let child = try coordinator.createThread(title: "Child", parentID: project)
            try await settle(c)
            let copy = WorkspaceStore(defaults: c.store.defaults)
            #expect(copy.tasks.first(where: { $0.id == inbox })?.threadID == nil)
            #expect(copy.inboxTasks.contains { $0.id == inbox })
            #expect(copy.tasks.first(where: { $0.id == linked })?.threadID == project)
            #expect(c.threads.threads.first(where: { $0.id == child })?.parentID == project)
        }
    }
}
