import AppKit
import Combine

// Time-based state is independent of timer cadence and can be checked without moving the mouse.
struct HideDelay {
    private(set) var deadline: TimeInterval?
    mutating func shouldHide(inside: Bool, shown: Bool, docked: Bool = true, interacting: Bool = false,
                             policy: AutoHidePolicy = .delayed(0.35), now: TimeInterval) -> Bool {
        guard docked, shown, !inside, !interacting else { deadline = nil; return false }
        guard case let .delayed(duration) = policy else { deadline = nil; return false }
        if deadline == nil { deadline = now + duration }
        return now >= deadline!
    }
    func shouldHideForExternalClick(shown: Bool, docked: Bool = true,
                                    interacting: Bool, policy: AutoHidePolicy) -> Bool {
        docked && shown && !interacting && policy == .untilExternalClick
    }
}

@MainActor
final class EdgeTriggerMonitor: NSObject {
    private let controller: PanelController
    private var timer: Timer?
    private var localEvents: Any?
    private var otherAppEvents: Any?
    private var running = false
    private var delay = HideDelay()
    private var subscriptions = Set<AnyCancellable>()
    var isMonitoring: Bool { localEvents != nil || otherAppEvents != nil }
    var hasPendingHide: Bool { timer != nil }

    init(controller: PanelController) {
        self.controller = controller
        super.init()
        let store = controller.store
        Publishers.MergeMany([
            store.$autoHide.map { _ in () }.eraseToAnyPublisher(),
            store.$placement.map { _ in () }.eraseToAnyPublisher(),
            store.$hoverDelay.map { _ in () }.eraseToAnyPublisher(),
            store.$hideUntilExternalClick.map { _ in () }.eraseToAnyPublisher(),
            store.$draggedTaskID.map { _ in () }.eraseToAnyPublisher()
        ]).receive(on: DispatchQueue.main).sink { [weak self] in
            // @Published fires before the property changes. Recompute next turn.
            self?.clearDeadline()
            self?.refresh()
        }.store(in: &subscriptions)
        controller.interactionChanged.sink { [weak self] in self?.refresh() }.store(in: &subscriptions)
    }

    static func isAtEdge(_ point: NSPoint, screen: NSRect, usable: NSRect, side: DockEdge = .right) -> Bool {
        let horizontal = side == .right
            ? point.x >= screen.maxX - 4 && point.x < screen.maxX
            : point.x >= screen.minX && point.x < screen.minX + 4
        return horizontal && point.y >= usable.minY && point.y < usable.maxY
    }

    func start() {
        running = true
        refresh()
    }

    func stop() {
        running = false
        removeEvents()
    }

    private func clearDeadline() {
        timer?.invalidate()
        timer = nil
        delay = HideDelay()
    }

    private func removeEvents() {
        clearDeadline()
        if let localEvents { NSEvent.removeMonitor(localEvents) }
        if let otherAppEvents { NSEvent.removeMonitor(otherAppEvents) }
        localEvents = nil
        otherAppEvents = nil
    }

    private func refresh() {
        guard running, controller.needsEdgeMonitor else { removeEvents(); return }
        if !isMonitoring {
            // macOS delivers local and global mouse events on the main thread.
            // No keyboard monitor, input event tap or permanent polling timer.
            localEvents = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseExited, .leftMouseUp]) { [weak self] event in
                self?.pointerChanged(mayReveal: event.type == .mouseMoved)
                return event
            }
            otherAppEvents = NSEvent.addGlobalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] event in
                if event.type == .mouseMoved { self?.pointerChanged(mayReveal: true) }
                else { self?.handleExternalClick() }
            }
        }
        pointerChanged(mayReveal: false)
    }

    private func handleExternalClick() {
        guard controller.effectiveAutoHide,
              delay.shouldHideForExternalClick(shown: controller.isShown,
                  docked: !controller.isFloating,
                  interacting: controller.suspendsAutoHide, policy: controller.store.autoHidePolicy) else { return }
        controller.hide()
    }

    func pointerChanged(mayReveal: Bool, at point: NSPoint = NSEvent.mouseLocation) {
        guard running, controller.needsEdgeMonitor else { return }
        guard !controller.suspendsAutoHide else { clearDeadline(); return }
        guard controller.isShown else {
            clearDeadline()
            guard mayReveal, let screen = WindowGeometry.screen(containing: point),
                  Self.isAtEdge(point, screen: screen.frame, usable: screen.visibleFrame,
                                side: controller.store.side) else { return }
            controller.show(on: screen, anchorY: point.y)
            return
        }
        // Re-entry may reverse a dismissal. Only suppress the leave deadline
        // during the incoming flight, not the pointer event that opens it.
        guard !controller.isAnimating else { clearDeadline(); return }
        let corridor = WindowGeometry.interactionCorridor(visible: controller.visibleFrame,
            hidden: controller.hiddenFrame, edge: controller.store.side)
        let now = ProcessInfo.processInfo.systemUptime
        if delay.shouldHide(inside: corridor.contains(point), shown: true,
                            policy: controller.store.autoHidePolicy, now: now) {
            clearDeadline()
            controller.hide()
            return
        }
        guard let deadline = delay.deadline else { clearDeadline(); return }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: deadline - now, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.timer = nil
                self?.pointerChanged(mayReveal: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
