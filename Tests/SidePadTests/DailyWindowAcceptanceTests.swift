import AppKit
import Testing
@testable import SidePad

@MainActor
private final class OfflineNotebookRemote: NotionDocumentRemote {
    private(set) var calls = 0
    func testConnection() async throws -> UUID { calls += 1; throw NotionDocumentError.offline }
    func fetch(pageID: UUID) async throws -> NotionDocumentPage { calls += 1; throw NotionDocumentError.offline }
    func update(expected: NotionDocumentPage, markdown: String,
                beforeSend: () throws -> Void) async throws -> NotionDocumentPage {
        calls += 1
        throw NotionDocumentError.offline
    }
}

/// Drive the actual Today view through its AppKit containers. Keep process activation,
/// network availability and accessibility preferences on the test Mac unchanged.
@MainActor
@Suite(.serialized)
struct DailyWindowAcceptanceTests {
    private let currentSelection = NSRange(location: NSNotFound, length: 0)

    private func editors(in view: NSView) -> [MarkdownTextView] {
        if let editor = view as? MarkdownTextView { return [editor] }
        return view.subviews.flatMap { editors(in: $0) }
    }

    private func waitUntil(at location: SourceLocation = #_sourceLocation, _ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        try #require(ready(), sourceLocation: location)
    }

    private func navigateDay(in window: NSWindow, forward: Bool) throws {
        let key = forward ? "\u{f703}" : "\u{f702}" // Right or left arrow
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [.command, .option, .numericPad, .function], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: forward ? 124 : 123))
        try #require(window.performKeyEquivalent(with: event))
    }

    private func session(_ root: URL, remote: OfflineNotebookRemote,
                         use: (PanelController, MarkdownTextView) async throws -> Void) async throws {
        let defaults = try #require(UserDefaults(suiteName: root.lastPathComponent))
        let store = WorkspaceStore(defaults: defaults)
        let library = DocumentLibrary(directory: root.appendingPathComponent("Notebooks"), remote: remote)
        store.documents = library
        let ai = AISettingsStore(defaults: defaults)
        ai.provider = .offline
        let controller = PanelController(loadPage: false, store: store,
            threads: ThreadStore(directory: root.appendingPathComponent("Threads")), aiSettings: ai,
            attachments: AttachmentStore(defaults: defaults, defaultDirectory: root.appendingPathComponent("Attachments")),
            reduceMotion: { true })
        defer {
            controller.panel.orderOut(nil)
            controller.window.orderOut(nil)
            library.stop()
        }
        let existing = defaults.object(forKey: "SidePad.workspace.v4") != nil
        controller.switchMode(to: controller.presentation.launchMode(existingWorkspace: existing))
        library.start()
        try #require(controller.window.isVisible && !controller.panel.isVisible)
        try #require(store.selection == .today)
        controller.workspaceRoot.layoutSubtreeIfNeeded()
        try await waitUntil { self.editors(in: controller.workspaceRoot).count == 1 }
        let editor = try #require(editors(in: controller.workspaceRoot).first)
        try #require(editor.window === controller.window && editor.isEditable)
        try await use(controller, editor)
        #expect(library.jobs.isEmpty && library.settings.grants.isEmpty && remote.calls == 0)
    }

    @Test func todaySurvivesCompositionDockingCompletionAndOfflineReopen() async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main, "Requires a macOS WindowServer session")
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("SidePad.DailyWindow.\(UUID().uuidString)")
        defer {
            UserDefaults(suiteName: root.lastPathComponent)?.removePersistentDomain(forName: root.lastPathComponent)
            try? FileManager.default.removeItem(at: root)
        }
        let offline = OfflineNotebookRemote()
        let day = PlanDay()
        let draft = "# Today\n- [ ] Review 计划"
        let done = "# Today\n- [x] Review 计划"
        let tomorrow = "Tomorrow 明天"
        var taskID: UUID?
        try await session(root, remote: offline) { c, editor in
            let store = c.store
            let library = store.documents
            let doc = library.document(.day(day))
            try #require(store.displayedDay == day && editor.string.isEmpty)
            // Exercise local-only enforcement even in a library with a configured (fake) account.
            try library.authorize(bot: UUID())
            try library.detach(doc, choice: .local)
            #expect(library.connected && library.effective(doc) == .local)
            try #require(store.capture("Schedule review", kind: .task, day: day))
            let task = try #require(store.todayPageTasks.first)
            taskID = task.id
            let window = c.window
            let panel = c.panel
            let initialFrame = window.frame
            try #require(window.makeFirstResponder(editor))
            editor.insertText("# Today\n- [ ] Read ", replacementRange: currentSelection)
            editor.insertText("Review ", replacementRange: (editor.string as NSString).range(of: "Read "))
            editor.setMarkedText("jihua", selectedRange: NSRange(location: 5, length: 0), replacementRange: currentSelection)
            c.toggleMode()
            c.hide()
            #expect(c.presentation.waitingForInput && window.isVisible && !panel.isVisible)
            #expect(editor.hasMarkedText() && !doc.record.body.contains("jihua"))
            editor.insertText("计划", replacementRange: currentSelection)
            editor.moveToEndOfDocument(nil)
            editor.moveBackwardAndModifySelection(nil)
            let selected = (draft as NSString).range(of: "划")
            try #require(editor.selectedRange() == selected)
            try await waitUntil { c.presentation.mode == .edge }
            #expect(!c.presentation.waitingForInput && !c.isAnimating)
            #expect(!window.isVisible && panel.isVisible && panel.frame == c.visibleFrame)
            #expect(editor.window === panel && panel.firstResponder === editor)
            #expect(editor.selectedRange() == selected && !editor.hasMarkedText())
            #expect(doc.record.body == draft && editor.string == draft)
            #expect(store.displayedDay == day && library.document(.day(day)) === doc)

            let toggle = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [.command, .shift], timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, characters: "X", charactersIgnoringModifiers: "X", isARepeat: false, keyCode: 7))
            try #require(panel.performKeyEquivalent(with: toggle))
            store.toggleCompleted(task.id)
            #expect(store.tasks.first?.isCompleted == true)
            #expect(editor.string == done && doc.record.body == done)
            try await waitUntil { !doc.dirty }
            #expect(doc.saveError == nil && library.jobs.isEmpty)
            let undo = try #require(editor.undoManager)
            for _ in 0..<6 {
                c.hide()
                #expect(!c.isAnimating && !panel.isVisible && !window.isVisible)
                c.toggleVisibility(on: screen)
                c.show(on: screen)
                #expect(!c.isAnimating && panel.isVisible && panel.frame == c.visibleFrame)
                #expect(editor.window === panel && editor.selectedRange() == selected)
                c.toggleMode()
                #expect(window.isVisible && !panel.isVisible && window.frame == initialFrame)
                #expect(window.firstResponder === editor && editor.selectedRange() == selected)
                c.toggleMode()
                #expect(c.window === window && c.panel === panel && !window.isVisible && panel.isVisible)
            }
            c.toggleMode()
            try #require(editors(in: c.workspaceRoot).count == 1 && editor.window === window)
            #expect(editor.string == done && doc.record.body == done)
            try #require(editor.undoManager === undo && undo.canUndo)
            undo.undo()
            #expect(editor.string == draft && doc.record.body == draft)
            undo.redo()
            #expect(editor.string == done && doc.record.body == done)
            try await waitUntil { !doc.dirty }
            try doc.verify()
            #expect(store.tasks.first?.isCompleted == true)

            try navigateDay(in: window, forward: true)
            try await waitUntil { store.displayedDay == day.adding(1) }
            // Other suites can occlude this window. Give the hosting view
            // the layout pass it would receive on the next visible frame.
            try await waitUntil {
                c.workspaceRoot.layoutSubtreeIfNeeded()
                let visible = self.editors(in: c.workspaceRoot)
                return visible.count == 1 && visible.first?.string == ""
            }
            #expect(store.displayedDay == day.adding(1))
            let nextEditor = try #require(editors(in: c.workspaceRoot).first)
            try #require(window.makeFirstResponder(nextEditor))
            #expect(nextEditor.undoManager?.canUndo == false)
            nextEditor.insertText(tomorrow, replacementRange: currentSelection)
            let next = library.document(.day(day.adding(1)))
            #expect(next.record.body == tomorrow && doc.record.body == done)
            try navigateDay(in: window, forward: false)
            try await waitUntil { store.displayedDay == day }
            try await waitUntil {
                c.workspaceRoot.layoutSubtreeIfNeeded()
                let visible = self.editors(in: c.workspaceRoot)
                return visible.count == 1 && visible.first?.string == done && !next.dirty
            }
            #expect(store.displayedDay == day)
            try next.verify()
        }
        // Reconstruct the stores, both windows and the SwiftUI tree from the same isolated files.
        try await session(root, remote: offline) { c, editor in
            let library = c.store.documents
            let restored = library.document(.day(day))
            #expect(restored.record.choice == .local && restored.record.mirror == nil)
            #expect(c.store.displayedDay == day && editor.string == done && restored.record.body == done)
            #expect(library.document(.day(day.adding(1))).record.body == tomorrow)
            #expect(c.store.tasks.count == 1 && c.store.tasks.first?.id == taskID)
            #expect(c.store.tasks.first?.isCompleted == true)
            #expect(editor.undoManager?.canUndo == false)
            library.resume()
            await library.reconcile(restored)
            #expect(library.connected && library.effective(restored) == .local)
        }
    }
}
