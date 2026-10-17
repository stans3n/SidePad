import AppKit
import SwiftUI

struct InteractionRegion: NSViewRepresentable {
    enum Kind { case move, resize, resizeWidth }
    let kind: Kind
    let began: (NSPoint) -> Void
    let changed: (NSPoint) -> Void
    let ended: (NSPoint) -> Void

    func makeNSView(context: Context) -> RegionView {
        let view = RegionView()
        view.kind = kind
        view.began = began
        view.changed = changed
        view.ended = ended
        return view
    }

    func updateNSView(_ view: RegionView, context: Context) {
        view.kind = kind
        view.began = began
        view.changed = changed
        view.ended = ended
        view.window?.invalidateCursorRects(for: view)
    }
}

final class RegionView: NSView {
    var kind: InteractionRegion.Kind = .move
    var began: ((NSPoint) -> Void)?
    var changed: ((NSPoint) -> Void)?
    var ended: ((NSPoint) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        let cursor: NSCursor
        switch kind {
        case .move: cursor = .openHand
        case .resize: cursor = .resizeUpDown
        case .resizeWidth: cursor = .resizeLeftRight
        }
        addCursorRect(bounds, cursor: cursor)
    }
    override func mouseDown(with event: NSEvent) {
        if kind == .move { NSCursor.closedHand.push() }
        began?(screenPoint(for: event))
    }
    override func mouseDragged(with event: NSEvent) { changed?(screenPoint(for: event)) }
    override func mouseUp(with event: NSEvent) {
        ended?(screenPoint(for: event))
        if kind == .move { NSCursor.pop() }
    }
    private func screenPoint(for event: NSEvent) -> NSPoint {
        window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
    }
}

struct TaskDragSurface: NSViewRepresentable {
    let id: UUID
    let title: String
    var allowsDragging = true
    let clicked: () -> Void
    let dragBegan: () -> Void
    let dragEnded: () -> Void

    func makeNSView(context: Context) -> TaskDragView { TaskDragView() }
    func updateNSView(_ view: TaskDragView, context: Context) {
        view.id = id
        view.title = title
        view.allowsDragging = allowsDragging
        view.clicked = clicked
        view.dragBegan = dragBegan
        view.dragEnded = dragEnded
    }
}

final class TaskDragView: NSView, NSDraggingSource {
    var id = UUID()
    var title = ""
    var clicked: (() -> Void)?
    var dragBegan: (() -> Void)?
    var dragEnded: (() -> Void)?
    var allowsDragging = true
    private var gesture = TaskClickGesture()

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        gesture.mouseDown(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard gesture.mouseDragged(to: point), allowsDragging else { return }
        dragBegan?()
        let item = NSDraggingItem(pasteboardWriter: id.uuidString as NSString)
        let image = NSImage(size: bounds.size)
        image.lockFocus()
        (title as NSString).draw(in: bounds, withAttributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor
        ])
        image.unlockFocus()
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }
    override func mouseUp(with event: NSEvent) {
        if gesture.mouseUp() { clicked?() }
    }
    override func rightMouseDown(with event: NSEvent) { super.rightMouseDown(with: event) }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move]
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        gesture.cancel()
        dragEnded?()
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

/// Completion is deliberately the only task control that does not take keyboard focus.
final class CompletionButton: NSButton {
    var toggle: (() -> Void)?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        imagePosition = .imageOnly
        target = self
        action = #selector(completeTask)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
    @objc private func completeTask() { toggle?() }
}

struct TaskCompletionControl: NSViewRepresentable {
    let completed: Bool
    let title: String
    let toggle: () -> Void
    func makeNSView(context: Context) -> CompletionButton { CompletionButton() }
    func updateNSView(_ button: CompletionButton, context: Context) {
        button.image = NSImage(systemSymbolName: completed ? "checkmark.circle.fill" : "circle",
            accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 17, weight: .regular))
        button.contentTintColor = completed ? .secondaryLabelColor : .controlAccentColor
        button.setAccessibilityLabel(completed ? "Mark incomplete: \(title)" : "Complete \(title)")
        button.setAccessibilityValue(completed ? 1 : 0)
        button.toggle = toggle
    }
}

/// A small native target in the existing panel; it never acquires key status on hover or click.
final class EdgeHandleButton: NSButton {
    var open: (() -> Void)?
    var pointerChanged: (() -> Void)?
    var peek = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        target = self
        action = #selector(reveal)
        setAccessibilityLabel("Show Side Pad")
        toolTip = "Show Side Pad"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    @objc private func reveal() { open?() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                 owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { pointerChanged?() }
    override func mouseExited(with event: NSEvent) { pointerChanged?() }
    override func draw(_ dirtyRect: NSRect) {
        let size = NSSize(width: peek ? 10 : 6, height: peek ? 56 : 44)
        let rect = NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                          width: size.width, height: size.height)
        NSColor.secondaryLabelColor.withAlphaComponent(isHighlighted ? 0.8 : 0.55).setFill()
        NSBezierPath(roundedRect: rect, xRadius: size.width / 2, yRadius: size.width / 2).fill()
    }
}
