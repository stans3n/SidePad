import AppKit
import Combine

enum InteractionMode { case passive, active, editing }
enum InteractionHold: Hashable { case menu, popover, sheet }
enum EdgePresentation { case collapsed, peek, expanded }

/// Transient input ownership. Placement, workspace selection and saved geometry stay in WorkspaceStore.
@MainActor
final class PanelInteraction: ObservableObject {
    @Published private(set) var mode: InteractionMode = .passive
    @Published private(set) var holds: Set<InteractionHold> = []
    var activationRequested: (() -> Void)?
    private var hasKeyboardFocus = false
    private var editors: Set<UUID> = []
    private var nativeEditor = false

    var preventsAutoHide: Bool { mode == .editing || !holds.isEmpty }
    func requestActivation() { activationRequested?() }

    func setKeyboardFocus(_ focused: Bool) {
        hasKeyboardFocus = focused
        if !focused { editors.removeAll(); nativeEditor = false }
        updateMode()
    }

    func beginEditing(_ id: UUID) {
        guard hasKeyboardFocus else { return }
        editors.insert(id)
        updateMode()
    }

    func endEditing(_ id: UUID) {
        editors.remove(id)
        updateMode()
    }

    func setNativeEditing(_ editing: Bool) {
        nativeEditor = hasKeyboardFocus && editing
        updateMode()
    }

    func setHold(_ hold: InteractionHold, _ held: Bool) {
        var next = holds
        if held { next.insert(hold) } else { next.remove(hold) }
        if holds != next { holds = next }
    }

    private func updateMode() {
        let next: InteractionMode = !hasKeyboardFocus ? .passive
            : (nativeEditor || !editors.isEmpty ? .editing : .active)
        if mode != next { mode = next }
    }
}

/// Click and drag share one title surface; a session can deliver only one of them.
struct TaskClickGesture {
    private var start: CGPoint?
    private var dragging = false
    mutating func mouseDown(at point: CGPoint) { start = point; dragging = false }
    mutating func mouseDragged(to point: CGPoint) -> Bool {
        guard let start, !dragging, hypot(point.x - start.x, point.y - start.y) >= 4 else { return false }
        dragging = true
        return true
    }
    mutating func mouseUp() -> Bool {
        let clicked = start != nil && !dragging
        cancel()
        return clicked
    }
    mutating func cancel() { start = nil; dragging = false }
}

struct EdgeRevealDelay {
    static let dwell: TimeInterval = 0.30
    private(set) var deadline: TimeInterval?
    mutating func shouldReveal(hovering: Bool, now: TimeInterval) -> Bool {
        guard hovering else { deadline = nil; return false }
        if deadline == nil { deadline = now + Self.dwell }
        return now >= deadline!
    }
}
