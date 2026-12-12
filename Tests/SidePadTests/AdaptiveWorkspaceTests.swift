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
            try #require(c.store.addWebsite(name: "Atlas", urlText: "https://atlas.example.org") == nil)
            let site = try #require(c.store.websites.first)
            c.store.setAutoSleep(site.id, enabled: true)
            try await settle(c)
            let initial = count()
            try #require(initial == 2)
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
            #expect(web.webView !== view && count() == initial + 2)
            web.reload()
            try await settle(c)
            #expect(count() == initial + 4)
            web.sleep(site.id)
            try #require(c.store.updateWebsite(site.id, name: "Maps", urlText: "https://maps.example.net") == nil)
            web.updateSite(c.store.websites[0], selected: true)
            #expect(!web.isActive(site.id) && web.webView == nil && count() == initial + 4)
            #expect(web.lastURL(for: site).host == "maps.example.net")
        }
    }
}
