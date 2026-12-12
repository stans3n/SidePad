import AppKit
import SwiftUI
import Testing
@testable import SidePad

@MainActor
@Suite(.serialized)
struct MarkdownEditorTests {
    private let noRange = NSRange(location: NSNotFound, length: 0)

    private func view(_ content: String = "", onChange: @escaping (String) -> Void = { _ in }) -> MarkdownTextView {
        _ = NSApplication.shared
        let editor = MarkdownTextView.make()
        editor.update(documentID: "day-a", text: content, source: false, onChange: onChange)
        return editor
    }

    @Test func nativeMixedInputAndMarkedComposition() throws {
        var changes = [String]()
        let editor = view("Plan ") { changes.append($0) }
        editor.setSelectedRange(NSRange(location: 5, length: 0))
        editor.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: noRange)
        #expect(editor.hasMarkedText())
        editor.update(documentID: "day-a", text: "Plan ", source: false, onChange: { changes.append($0) })
        editor.setMarkedText("pinyin", selectedRange: NSRange(location: 6, length: 0), replacementRange: noRange)
        editor.apply(.bold)
        #expect(changes.isEmpty)
        #expect(editor.string == "Plan pinyin")
        editor.insertText("拼音", replacementRange: noRange)
        #expect(!editor.hasMarkedText())
        #expect(changes == ["Plan 拼音"])
        editor.insertText(" 👩🏽‍💻 English", replacementRange: noRange)
        #expect(changes.last == "Plan 拼音 👩🏽‍💻 English")
        #expect(editor.selectedRange().location == editor.string.utf16.count)
    }

    @Test func sameDocumentKeepsSelectionAndHistoryAcrossContainers() throws {
        var body = "☀️ 今天 的计划"
        let editor = view(body) { body = $0 }
        let first = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 220), styleMask: .titled, backing: .buffered, defer: false)
        let second = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 205, height: 120), styleMask: .borderless, backing: .buffered, defer: false)
        first.contentView = editor
        let selection = (body as NSString).range(of: "今天")
        editor.setSelectedRange(selection)
        editor.apply(.bold)
        #expect(body == "☀️ **今天** 的计划")
        let after = editor.selectedRange()
        #expect(after == NSRange(location: selection.location + 2, length: selection.length))
        for _ in 0..<8 {
            first.contentView = nil
            second.contentView = editor
            editor.update(documentID: "day-a", text: body, source: true, onChange: { body = $0 })
            second.contentView = nil
            first.contentView = editor
            editor.update(documentID: "day-a", text: body, source: false, onChange: { body = $0 })
        }
        #expect(editor.selectedRange() == after)
        let undo = try #require(editor.undoManager)
        #expect(undo.canUndo)
        undo.undo()
        #expect(body == "☀️ 今天 的计划")
        undo.redo()
        #expect(body == "☀️ **今天** 的计划")
        editor.update(documentID: "day-b", text: body, source: false, onChange: { _ in })
        #expect(!undo.canUndo)
        #expect(editor.selectedRange().location == 0)
    }

    @Test func realClipboardRoundTripUsesOnlyAnIsolatedPasteboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let body = "# Plan\n\n- [ ] 买菜\n    - [x] 茶叶\n[Link](https://example.invalid)\n```\n中 English\n```"
        let source = view(body)
        source.selectAll(nil)
        // NSTextView can advertise NSStringPboardType even on modern macOS.
        // Use the AppKit-advertised type and independently check the public UTI.
        #expect(source.writeSelection(to: board, types: source.writablePasteboardTypes))
        #expect(board.string(forType: .string) == body)
        var saved = ""
        let target = view { saved = $0 }
        #expect(target.readSelection(from: board))
        #expect(saved == body)
        #expect(target.string == body)
        #expect(!target.readablePasteboardTypes.contains(.html))
        #expect(!target.readablePasteboardTypes.contains(.rtfd))
    }

    @Test func documentSwitchFinishesMarkedTextWithOriginalBinding() {
        var changes = [String]()
        var other = [String]()
        let editor = view("Draft ") { changes.append($0) }
        editor.setSelectedRange(NSRange(location: 6, length: 0))
        editor.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0), replacementRange: noRange)
        editor.update(documentID: "day-b", text: "New", source: false, onChange: { other.append($0) })
        #expect(changes == ["Draft 拼音"])
        #expect(other.isEmpty)
        #expect(editor.string == "New")
        #expect(!editor.hasMarkedText())
    }

    @Test func compactViewHitTestingAndKeyboardFocus() throws {
        _ = NSApplication.shared
        var body = "# Plan 今日\n- [ ] Read\n- [x] Walk"
        var focus: [Bool] = []
        let binding = Binding<String>(get: { body }, set: { body = $0 })
        let host = NSHostingView(rootView: MarkdownDocumentEditor(text: binding, documentID: "test", label: "Notebook",
                                                                 handle: MarkdownEditorHandle(), compactTools: true,
                                                                 onEditingChanged: { focus.append($0) }))
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 205, height: 175), styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func locate(_ view: NSView) -> MarkdownTextView? {
            if let editor = view as? MarkdownTextView { return editor }
            for child in view.subviews {
                if let editor = locate(child) { return editor }
            }
            return nil
        }
        let editor = try #require(locate(host))
        let scroll = try #require(editor.enclosingScrollView)
        #expect(scroll.frame.width <= 205)
        #expect(scroll.frame.width > 160)
        #expect(editor.frame.height >= scroll.contentSize.height)
        let layout = try #require(editor.layoutManager)
        let container = try #require(editor.textContainer)
        let box = (body as NSString).range(of: "[ ]")
        let glyphs = layout.glyphRange(forCharacterRange: box, actualCharacterRange: nil)
        let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        let point = editor.convert(NSPoint(x: rect.midX + editor.textContainerOrigin.x, y: rect.midY + editor.textContainerOrigin.y), to: nil)
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                                                   timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                   eventNumber: 0, clickCount: 1, pressure: 1))
        editor.mouseDown(with: click)
        #expect(body == "# Plan 今日\n- [x] Read\n- [x] Walk")
        #expect(window.makeFirstResponder(editor))
        #expect(focus.last == true)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
                                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                               characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
        editor.setSelectedRange((body as NSString).range(of: "今日"))
        #expect(editor.performKeyEquivalent(with: key))
        #expect(body.hasPrefix("# Plan **今日**"))
        #expect(window.makeFirstResponder(nil))
        #expect(focus.last == false)
        editor.update(documentID: "test", text: body, source: false, readOnly: true, onChange: { _ in })
        #expect(editor.undoManager?.canUndo == false)
        window.contentView = nil
    }

    @Test func markdownStylesDoNotActivateRemoteContentOrLoseUnknownMarkup() throws {
        let body = "# Title\n**Bold** *Italic*\n[URL](javascript:alert) ![image](file:///tmp/private)\n<unknown />"
        let editor = view(body)
        let storage = try #require(editor.textStorage)
        func attribute(_ name: NSAttributedString.Key, _ token: String) -> Any? {
            storage.attribute(name, at: (body as NSString).range(of: token).location, effectiveRange: nil)
        }
        let title = try #require(attribute(.font, "Title") as? NSFont)
        let normal = try #require(attribute(.font, "unknown") as? NSFont)
        #expect(title.pointSize > normal.pointSize)
        #expect(normal.pointSize == NSFont.preferredFont(forTextStyle: .body).pointSize + 1)
        #expect((attribute(.paragraphStyle, "unknown") as? NSParagraphStyle)?.lineSpacing == 3)
        let bold = try #require(attribute(.font, "Bold") as? NSFont)
        #expect(NSFontManager.shared.traits(of: bold).contains(.boldFontMask))
        #expect(attribute(.obliqueness, "Italic") != nil)
        #expect(attribute(.underlineStyle, "URL") != nil)
        #expect(attribute(.link, "URL") == nil)
        #expect(attribute(.attachment, "image") == nil)
        #expect(!editor.importsGraphics && !editor.isAutomaticLinkDetectionEnabled)
        editor.update(documentID: "day-a", text: body, source: true, readOnly: true, onChange: { _ in })
        editor.apply(.bullet)
        #expect(!editor.isEditable && editor.isSelectable)
        #expect((attribute(.font, "unknown") as? NSFont)?.isFixedPitch == true)
        #expect(attribute(.underlineStyle, "URL") == nil)
        #expect(editor.string == body)
    }

    @Test func checklistsAndFenceEditsAreLocal() throws {
        let body = "- [ ] Lunch\n```md\n- [ ] example\n```\n- [x] 结束"
        let editor = view(body)
        let storage = try #require(editor.textStorage)
        let first = (body as NSString).range(of: "[ ]")
        let code = (body as NSString).range(of: "[ ] example")
        let last = (body as NSString).range(of: "[x]")
        #expect(storage.attribute(.sidePadCheckbox, at: first.location, effectiveRange: nil) as? Bool == false)
        #expect(storage.attribute(.sidePadCheckbox, at: code.location, effectiveRange: nil) == nil)
        #expect(storage.attribute(.sidePadCheckbox, at: last.location, effectiveRange: nil) as? Bool == true)
        editor.setSelectedRange(NSRange(location: code.location + 1, length: 0))
        editor.apply(.toggleTask)
        #expect(editor.string == body)
        editor.setSelectedRange(NSRange(location: first.location + 1, length: 0))
        editor.apply(.toggleTask)
        #expect(editor.string.hasPrefix("- [x] Lunch"))
        #expect(editor.styledRange.length < code.location)
        editor.insertText("~~~", replacementRange: (body as NSString).range(of: "```"))
        #expect(storage.attribute(.sidePadCheckbox, at: last.location, effectiveRange: nil) == nil)
        editor.insertText("```", replacementRange: (body as NSString).range(of: "```"))
        #expect(storage.attribute(.sidePadCheckbox, at: last.location, effectiveRange: nil) as? Bool == true)
    }

    @Test func nestedEditingAndNativeReturn() {
        let editor = view("    - [x] 买茶")
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.insertNewline(nil)
        #expect(editor.string == "    - [x] 买茶\n    - [ ] ")
        editor.insertNewline(nil)
        #expect(editor.string == "    - [x] 买茶\n")
        editor.update(documentID: "numbers", text: "9. Plan", source: false, onChange: { _ in })
        editor.setSelectedRange(NSRange(location: 7, length: 0))
        editor.insertNewline(nil)
        #expect(editor.string == "9. Plan\n10. ")
        editor.insertText("Later", replacementRange: noRange)
        editor.selectAll(nil)
        editor.apply(.bullet)
        #expect(editor.string == "- Plan\n- Later")
        editor.apply(.indent)
        #expect(editor.string == "    - Plan\n    - Later")
        editor.apply(.outdent)
        #expect(editor.string == "- Plan\n- Later")
    }

    @Test func headingConstraintAndFencedCodePreserveCRLF() {
        let editor = view()
        editor.update(documentID: "project", text: "Notes\r\n后续", source: false, minimumHeading: 3, onChange: { _ in })
        editor.apply(.heading(2))
        #expect(editor.string == "Notes\r\n后续")
        editor.apply(.heading(3))
        #expect(editor.string == "### Notes\r\n后续")
        editor.apply(.codeBlock)
        #expect(editor.string == "```\r\n### Notes\r\n```\r\n后续")
    }

    @Test func longDocumentAndRapidEditing() throws {
        let body = String(repeating: "Today 本日 **计划**\n- [ ] 一项任务\n", count: 2_500)
        let clock = ProcessInfo.processInfo
        let start = clock.systemUptime
        var changes = 0
        let editor = view(body) { _ in changes += 1 }
        let ready = clock.systemUptime
        let middle = body.utf16.count / 2
        editor.setSelectedRange(NSRange(location: middle, length: 0))
        for i in 0..<100 {
            editor.insertText(i % 2 == 0 ? "中" : "a", replacementRange: noRange)
        }
        let finished = clock.systemUptime
        #expect(changes == 100)
        #expect(editor.string.utf16.count == body.utf16.count + 100)
        #expect(editor.styledRange.length < 200)
        #expect(editor.styledRange.location == middle)
        print("Markdown editor \(body.utf16.count) UTF16 units, 5000 lines. Initial ms \((ready - start) * 1000), 100 inserts ms \((finished - ready) * 1000), last styled UTF16 units \(editor.styledRange.length)")
    }
}
