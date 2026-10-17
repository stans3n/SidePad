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
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var deadlineTimer: Timer?
    private var scheduledDeadline: TimeInterval?
    private var delay = HideDelay()
    private var revealDelay = EdgeRevealDelay()
    private var hoverScreenID: String?
    private var evaluationQueued = false
    private var externalClickPending = false
    private var subscriptions = Set<AnyCancellable>()
    private(set) var isMonitoring = false

    init(controller: PanelController) {
        self.controller = controller
        super.init()
        controller.onInteractionChange = { [weak self] in self?.requestEvaluation() }
        controller.store.$autoHide.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }.store(in: &subscriptions)
        controller.store.$placement.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }.store(in: &subscriptions)
        for publisher in [controller.store.$hoverDelay.map { _ in () }.eraseToAnyPublisher(),
                          controller.store.$hideUntilExternalClick.map { _ in () }.eraseToAnyPublisher(),
                          controller.store.$side.map { _ in () }.eraseToAnyPublisher()] {
            publisher.dropFirst().sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.delay = HideDelay()
                    self?.revealDelay = EdgeRevealDelay()
                    self?.requestEvaluation()
                }
            }.store(in: &subscriptions)
        }
    }

    static func isAtEdge(_ point: NSPoint, screen: NSRect, usable: NSRect, side: DockEdge = .right) -> Bool {
        let horizontal = side == .right
            ? point.x >= screen.maxX - 4 && point.x < screen.maxX
            : point.x >= screen.minX && point.x < screen.minX + 4
        return horizontal && point.y >= usable.minY && point.y < usable.maxY
    }

    func start(force: Bool = false) {
        stop()
        guard controller.effectiveAutoHide else { return }
        isMonitoring = true
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                          .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                          .leftMouseUp, .rightMouseUp, .otherMouseUp,
                                          .mouseEntered, .mouseExited]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.requestEvaluation()
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self else { return }
            if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
                self.controller.endExternalInteraction()
                self.externalClickPending = true
            }
            self.requestEvaluation()
        }
        requestEvaluation()
    }

    func stop() {
        isMonitoring = false
        cancelDeadline()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
        delay = HideDelay()
        revealDelay = EdgeRevealDelay()
        hoverScreenID = nil
        externalClickPending = false
    }

    private func refresh() {
        if controller.effectiveAutoHide { start() } else { stop() }
    }

    private func requestEvaluation() {
        guard isMonitoring, !evaluationQueued else { return }
        evaluationQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.evaluationQueued = false
            self.evaluatePointer()
        }
    }

    private func evaluatePointer() {
        guard isMonitoring, controller.effectiveAutoHide else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let point = NSEvent.mouseLocation
        let screen = WindowGeometry.screen(containing: point)
        if !controller.isShown {
            delay = HideDelay()
            externalClickPending = false
            let id = screen.flatMap(WindowGeometry.screenIdentifier)
            if id != hoverScreenID { revealDelay = EdgeRevealDelay(); hoverScreenID = id }
            let atEdge = screen.map { Self.isAtEdge(point, screen: $0.frame, usable: $0.visibleFrame,
                                                    side: controller.store.side) } ?? false
            let onHandle = controller.panel.isVisible && controller.panel.frame.contains(point)
            let hovering = (atEdge || onHandle) && NSEvent.pressedMouseButtons == 0
            controller.setHandleHover(hovering, on: screen, anchorY: point.y)
            if revealDelay.shouldReveal(hovering: hovering, now: now), let screen {
                cancelDeadline()
                revealDelay = EdgeRevealDelay()
                controller.show(on: screen, anchorY: onHandle ? controller.panel.frame.midY : point.y)
            } else { scheduleDeadline(revealDelay.deadline) }
            return
        }
        revealDelay = EdgeRevealDelay()
        if controller.interaction.mode != .passive { externalClickPending = false }
        guard !controller.isAnimating else { cancelDeadline(); return }
        if externalClickPending, delay.shouldHideForExternalClick(shown: true,
            interacting: controller.panelInteractionActive, policy: controller.store.autoHidePolicy) {
            externalClickPending = false
            cancelDeadline()
            controller.hide()
            return
        }
        let corridor = WindowGeometry.interactionCorridor(visible: controller.visibleFrame,
            hidden: controller.hiddenFrame, edge: controller.store.side)
        if delay.shouldHide(inside: corridor.contains(point), shown: true,
            interacting: controller.panelInteractionActive || NSEvent.pressedMouseButtons != 0,
            policy: controller.store.autoHidePolicy, now: now) {
            cancelDeadline()
            controller.hide()
        } else { scheduleDeadline(delay.deadline) }
    }

    private func scheduleDeadline(_ deadline: TimeInterval?) {
        guard deadline != scheduledDeadline else { return }
        cancelDeadline()
        guard let deadline else { return }
        scheduledDeadline = deadline
        let timer = Timer(timeInterval: max(0.001, deadline - ProcessInfo.processInfo.systemUptime), repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.scheduledDeadline == deadline else { return }
                self.deadlineTimer = nil
                self.scheduledDeadline = nil
                self.evaluatePointer()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        deadlineTimer = timer
    }

    private func cancelDeadline() {
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        scheduledDeadline = nil
    }
}
