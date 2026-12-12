import AppKit
import Combine
import WebKit

/// The desktop never listens for global pointer events. Tracking the mount's
/// exit also cancels a dwell when the pointer goes straight off the window.
final class DesktopWindow: NSWindow {
    weak var sidebar: DesktopSidebar?

    override func sendEvent(_ event: NSEvent) {
        if let sidebar, event.window === self {
            switch event.type {
            case .mouseMoved:
                sidebar.pointer(at: event.locationInWindow)
            case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                if sidebar.clicked(at: event.locationInWindow) { return }
            case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
                sidebar.suspend()
            case .keyDown where event.keyCode == 53:
                // Let the web responder, a menu, sheet or input method consume
                // Escape first. Unhandled cancellations use cancelOperation.
                if !webResponder && sidebar.cancelIfPossible() { return }
            default: break
            }
        }
        super.sendEvent(event)
    }

    private var webResponder: Bool {
        var view = firstResponder as? NSView
        while let current = view {
            if current is WKWebView { return true }
            view = current.superview
        }
        return false
    }

    override func cancelOperation(_ sender: Any?) {
        if sidebar?.cancelIfPossible() != true { super.cancelOperation(sender) }
    }
}

@MainActor
final class DesktopSidebar: NSObject {
    private let window: DesktopWindow
    private let presentation: WindowPresentation
    let button = NSButton()
    var interactionActive: () -> Bool = { false }
    private var observation: AnyCancellable?
    private var timer: Timer?
    private var inTrigger = false
    private var requiresExit = false
    private enum Intent { case reveal, retract }
    private var pending: Intent?

    init(window: DesktopWindow, presentation: WindowPresentation) {
        self.window = window
        self.presentation = presentation
        super.init()
        window.sidebar = self
        NotificationCenter.default.addObserver(self, selector: #selector(deactivated),
            name: NSApplication.didResignActiveNotification, object: nil)
        window.acceptsMouseMovedEvents = true
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        window.contentView?.addTrackingArea(area)
        button.title = ""
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.target = self
        button.action = #selector(toggle)
        button.setAccessibilityIdentifier("SidePad.sidebar")
        window.contentView?.addSubview(button)
        observation = presentation.$sidebarExpanded.sink { [weak self] expanded in
            self?.dismiss()
            self?.updateLabel(expanded: expanded)
        }
    }

    func layout() {
        guard let mount = window.contentView else { return }
        let trafficLights = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window.standardWindowButton($0) }
            .filter { $0.window === window && !$0.isHiddenOrHasHiddenAncestor }
            .map { mount.convert($0.bounds, from: $0) }
            .reduce(NSRect.null) { $0.union($1) }
        let available = !trafficLights.isNull && mount.bounds.intersects(trafficLights)
        let x = available ? trafficLights.maxX + 9 : 12
        let y = available ? trafficLights.midY : mount.bounds.maxY - 18
        button.frame = NSRect(x: x, y: min(mount.bounds.maxY - 32, y - 16), width: 34, height: 32)
        let inset = max(32, ceil(mount.bounds.maxY - button.frame.minY + 2))
        if presentation.titleInset != inset { presentation.titleInset = inset }
    }

    func updateLabel(expanded: Bool) {
        let label = expanded ? tr("Hide Sidebar") : tr("Show Sidebar")
        button.toolTip = label + "  ⌃⌘S" + (expanded ? "" : "\n" + tr("Hover at the left edge to peek."))
        button.setAccessibilityLabel(label)
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            NSColor.labelColor.setStroke()
            let path = NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 18, height: 14),
                                    xRadius: 3, yRadius: 3)
            path.lineWidth = 1.45
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            path.move(to: NSPoint(x: 7, y: 1))
            path.line(to: NSPoint(x: 7, y: 15))
            let tail: CGFloat = expanded ? 14.5 : 11.5
            path.move(to: NSPoint(x: tail, y: 11))
            path.line(to: NSPoint(x: 26 - tail, y: 8))
            path.line(to: NSPoint(x: tail, y: 5))
            path.stroke()
            return true
        }
        image.isTemplate = true
        button.image = image
    }

    @objc func toggle() {
        guard presentation.mode == .window, !window.hasMarkedInput, window.attachedSheet == nil,
              NSApp.modalWindow == nil else { return }
        presentation.sidebarExpanded.toggle()
    }

    static func triggerContains(_ point: NSPoint, in bounds: NSRect) -> Bool {
        // Leave the outer rim and the rounded corners to AppKit resizing.
        point.x >= bounds.minX + 4 && point.x < bounds.minX + 10 &&
        point.y >= bounds.minY + 12 && point.y < bounds.maxY - 12
    }

    private var blocked: Bool {
        interactionActive() || window.hasMarkedInput || window.inLiveResize ||
            window.attachedSheet != nil || NSApp.modalWindow != nil ||
            window.childWindows?.contains(where: { $0.isVisible && $0.canBecomeKey }) == true
    }

    func pointer(at point: NSPoint) {
        guard presentation.mode == .window, !presentation.sidebarExpanded, window.isKeyWindow,
              let bounds = window.contentView?.bounds else { suspend(); return }
        inTrigger = Self.triggerContains(point, in: bounds)
        if !inTrigger { requiresExit = false }
        guard !blocked, NSEvent.pressedMouseButtons == 0 else { suspend(); return }
        if presentation.sidebarPeeking {
            if bounds.contains(point), point.x < DesktopLayout.expanded { suspend() }
            else { schedule(.retract) }
        } else if inTrigger && !requiresExit {
            schedule(.reveal)
        } else { suspend() }
    }

    @objc func mouseExited(with event: NSEvent) {
        pointer(at: NSPoint(x: -1, y: -1))
    }

    @discardableResult
    func clicked(at point: NSPoint) -> Bool {
        suspend()
        inTrigger = Self.triggerContains(point, in: window.contentView?.bounds ?? .zero)
        if inTrigger { requiresExit = true }
        // A dismissal must not also follow a link or activate an editor action.
        return point.x >= DesktopLayout.expanded && cancelIfPossible()
    }

    func cancelIfPossible() -> Bool {
        guard presentation.sidebarPeeking, !blocked else { return false }
        dismiss()
        return true
    }

    @objc private func deactivated() { dismiss() }

    func suspend() {
        timer?.invalidate()
        timer = nil
        pending = nil
    }

    func dismiss() {
        suspend()
        requiresExit = inTrigger
        if presentation.sidebarPeeking { presentation.sidebarPeeking = false }
    }

    func resumeAfterInteraction() {
        guard presentation.sidebarPeeking, !blocked else { return }
        if window.isKeyWindow { pointer(at: window.mouseLocationOutsideOfEventStream) }
        else { dismiss() }
    }

    private func schedule(_ intent: Intent) {
        guard pending != intent else { return }
        suspend()
        pending = intent
        let timer = Timer(timeInterval: intent == .reveal ? 0.16 : 0.28, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.pending == intent else { return }
                self.suspend()
                guard self.presentation.mode == .window, !self.presentation.sidebarExpanded,
                      self.window.isKeyWindow, !self.blocked, NSEvent.pressedMouseButtons == 0 else { return }
                switch intent {
                case .reveal: self.presentation.sidebarPeeking = true
                case .retract: self.dismiss()
                }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
