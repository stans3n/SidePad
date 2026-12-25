import AppKit

/// AppKit owns selection, composition, clipboard and undo. Document identity,
/// not the containing window, determines when an editing session ends.
@MainActor
final class MarkdownTextView: NSTextView, @preconcurrency NSTextStorageDelegate {
    private(set) var documentID: String?
    private var committed = ""
    private var sourceMode = false
    private var minimumHeading = 1
    private var onChange: ((String) -> Void)?
    private var onFocus: ((Bool) -> Void)?
    private var focused = false
    private var changingInput = false
    private var loading = false
    private var pending: NSRange?
    private(set) var styledRange = NSRange()
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }

    // In an inactive panel a click that only makes the window key can
    // leave the first keystroke in Add Task. Let AppKit deliver that same
    // click to the editable note without changing passive reveal or Tab.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if event?.type == .leftMouseDown, isEditable,
           let panel = window as? SidePadPanel, !panel.hasMarkedInput { return true }
        return super.acceptsFirstMouse(for: event)
    }

    // Even a plain NSTextView normally accepts HTML, RTFD and files. Only
    // accept the native plain string type that this editor itself can write.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        super.readablePasteboardTypes.filter { $0 == .string || $0.rawValue == "NSStringPboardType" }
    }
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { readablePasteboardTypes }

    static func make() -> MarkdownTextView {
        // Deliberately choose the glyph APIs for exact hit testing and painting
        // without inserting NSTextAttachments or changing source offsets.
        let view = MarkdownTextView(usingTextLayoutManager: false)
        view.frame = NSRect(x: 0, y: 0, width: 205, height: 40)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.containerSize = view.maxSize
        view.textContainer?.widthTracksTextView = true
        view.textContainerInset = NSSize(width: 4, height: 5)
        view.layoutManager?.allowsNonContiguousLayout = true
        view.drawsBackground = false
        view.isRichText = false
        view.importsGraphics = false
        view.usesFontPanel = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.allowsUndo = true
        view.history.levelsOfUndo = 100
        view.textStorage?.delegate = view
        view.typingAttributes = MarkdownStyler.plain
        return view
    }

    func update(documentID id: String, text: String, source: Bool, minimumHeading: Int = 1,
                readOnly: Bool = false, onChange: @escaping (String) -> Void,
                onFocus: @escaping (Bool) -> Void = { _ in }) {
        let switching = documentID != id
        if switching {
            if hasMarkedText() { unmarkText() }
            if focused { self.onFocus?(false) }
            documentID = id
        }
        self.onChange = onChange
        self.onFocus = onFocus
        if switching && focused { onFocus(true) }
        self.minimumHeading = minimumHeading
        guard !hasMarkedText(), !changingInput, let storage = textStorage else { return }
        if isEditable == readOnly {
            if readOnly { breakUndoCoalescing(); history.removeAllActions() }
            isEditable = !readOnly
        }
        if !isSelectable { isSelectable = true }
        let replace = switching || !committed.utf8.elementsEqual(text.utf8)
        let reformat = sourceMode != source
        guard replace || reformat else { return }

        loading = true
        defer { loading = false }
        sourceMode = source
        let previous = selectedRange()
        if replace {
            breakUndoCoalescing()
            string = text
            committed = text
            history.removeAllActions()
            let anchor = switching ? 0 : min(previous.location, storage.length)
            let length = switching ? 0 : min(previous.length, storage.length - anchor)
            setSelectedRange(NSRange(location: anchor, length: length))
        }
        pending = NSRange(location: 0, length: storage.length)
        formatChanges()
        if switching { scroll(.zero) }
    }

    func detach() {
        // The hosting graph can already be in invalidate(). Publishing focus
        // here re-enters that graph. NotebookPane.onDisappear closes the
        // document's editing session, including its flush and review checks.
        if hasMarkedText() { unmarkText() }
        focused = false
        onFocus = nil
        onChange = nil
        history.removeAllActions()
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        if !focused { focused = true; onFocus?(true) }
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        if focused { focused = false; onFocus?(false) }
        return true
    }

    // Some input methods call didChangeText before the marked range has been
    // updated, or unmark while replacing a candidate. Publish only the final edit.
    override func setMarkedText(_ value: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let prior = changingInput
        changingInput = true
        super.setMarkedText(value, selectedRange: selectedRange, replacementRange: replacementRange)
        changingInput = prior
        publish()
    }

    override func insertText(_ value: Any, replacementRange: NSRange) {
        let prior = changingInput
        changingInput = true
        super.insertText(value, replacementRange: replacementRange)
        changingInput = prior
        publish()
    }

    override func unmarkText() {
        super.unmarkText()
        publish()
    }

    override func didChangeText() {
        super.didChangeText()
        publish()
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard !loading, editedMask.contains(.editedCharacters), editedRange.location != NSNotFound else { return }
        if let old = pending {
            let start = min(old.location, editedRange.location)
            let end = max(NSMaxRange(editedRange), NSMaxRange(old) + max(0, delta))
            pending = NSRange(location: start, length: min(textStorage.length, end) - start)
        } else {
            pending = editedRange
        }
    }

    private func publish() {
        guard !loading, !changingInput, !hasMarkedText(), pending != nil else { return }
        formatChanges()
        let value = string
        if committed.utf16.count != value.utf16.count || !committed.utf8.elementsEqual(value.utf8) {
            committed = value
            onChange?(value)
        }
    }

    private func formatChanges() {
        guard let storage = textStorage, let range = pending else { return }
        pending = nil
        styledRange = MarkdownStyler.style(storage, affected: range, sourceMode: sourceMode)
        typingAttributes = sourceMode ? MarkdownStyler.source : MarkdownStyler.plain
    }

    func apply(_ command: MarkdownCommand) {
        guard isEditable, !hasMarkedText(), selectedRanges.count == 1 else { return }
        if command == .toggleTask && inCodeBlock { return }
        if let edit = MarkdownEdit.command(command, in: string as NSString, selection: selectedRange(),
                                           minimumHeading: minimumHeading) { replace(edit) }
    }

    private func replace(_ edit: MarkdownEdit) {
        breakUndoCoalescing()
        guard performValidatedReplacement(in: edit.range, with: NSAttributedString(string: edit.replacement)) else { return }
        setSelectedRange(edit.selection)
        breakUndoCoalescing()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if !hasMarkedText(), isEditable, window?.firstResponder === self,
           let key = event.charactersIgnoringModifiers?.lowercased() {
            if flags == .command, let action = ["b": MarkdownCommand.bold, "i": .italic, "k": .link][key] {
                apply(action)
                return true
            }
            if flags == [.command, .shift], key == "x" {
                apply(.toggleTask)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    private var inCodeBlock: Bool {
        guard let storage = textStorage, storage.length > 0 else { return false }
        let location = min(selectedRange().location, storage.length - 1)
        return storage.attribute(.sidePadCode, at: location, effectiveRange: nil) != nil
    }

    override func insertNewline(_ sender: Any?) {
        if isEditable && !sourceMode && !inCodeBlock && !hasMarkedText() && selectedRanges.count == 1,
           let edit = MarkdownEdit.continueList(in: string as NSString, selection: selectedRange()) {
            replace(edit)
        } else {
            super.insertNewline(sender)
        }
    }

    /// Use the same boxes for painting and hit testing. Enumerate only glyphs
    /// intersecting the dirty rect, even in a long notebook.
    private func checkboxes(in rect: NSRect, visit: (NSRange, NSRect, Bool) -> Void) {
        guard !sourceMode, let storage = textStorage, let layout = layoutManager,
              let container = textContainer, storage.length > 0 else { return }
        let origin = textContainerOrigin
        let nearby = rect.insetBy(dx: -24, dy: -4).offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: nearby, in: container)
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        storage.enumerateAttribute(.sidePadCheckbox, in: characters) { value, range, _ in
            guard let checked = value as? Bool, range.length == 3 else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let box = layout.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y)
            if rect.intersects(box) { visit(range, box, checked) }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        checkboxes(in: dirtyRect) { _, rect, checked in
            let side = min(14, rect.height, rect.width)
            let box = NSRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
            let path = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
            if checked {
                NSColor.controlAccentColor.setFill()
                path.fill()
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: box.minX + 3, y: box.midY))
                tick.line(to: NSPoint(x: box.midX - 1, y: box.maxY - 4))
                tick.line(to: NSPoint(x: box.maxX - 3, y: box.minY + 4))
                tick.lineWidth = 1.6
                NSColor.white.setStroke()
                tick.stroke()
            } else {
                NSColor.secondaryLabelColor.setStroke()
                path.stroke()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if isEditable, event.clickCount == 1, !hasMarkedText(), !event.modifierFlags.contains(.shift) {
            let point = convert(event.locationInWindow, from: nil)
            var hit: NSRange?
            checkboxes(in: NSRect(origin: point, size: NSSize(width: 1, height: 1))) { range, _, _ in hit = range }
            if let hit {
                replace(MarkdownEdit.toggle(in: string as NSString, checkbox: hit, selection: selectedRange()))
                return
            }
        }
        super.mouseDown(with: event)
    }
}
