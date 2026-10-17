import AppKit
import Combine
import QuartzCore
import SwiftUI
import WebKit

final class SidePadPanel: NSPanel {
    var onInteraction: (() -> Void)?
    var onResponderChange: ((NSResponder?) -> Void)?
    var allowsKeyboardFocus = true
    override var canBecomeKey: Bool { allowsKeyboardFocus }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
            let hit = contentView?.hitTest(event.locationInWindow)
            if !(hit is CompletionButton) && !(hit is EdgeHandleButton) { onInteraction?() }
        }
        super.sendEvent(event)
    }
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let changed = super.makeFirstResponder(responder)
        if changed { onResponderChange?(firstResponder) }
        return changed
    }
}

final class PanelSurface: NSVisualEffectView {
    var workspace: NSView?
    var handle: NSView?
    var fixedWorkspaceSize: NSSize?
    var edge: DockEdge = .right
    var expanded = true {
        didSet {
            workspace?.isHidden = !expanded
            handle?.isHidden = expanded
            layer?.cornerRadius = expanded ? 20 : 10
            needsLayout = true
        }
    }
    override func layout() {
        super.layout()
        // Preserve the mounted SwiftUI/WebKit tree and its expanded layout while collapsed.
        if expanded {
            if let size = fixedWorkspaceSize {
                workspace?.frame = NSRect(x: edge == .right ? bounds.width - size.width : 0,
                    y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
            } else { workspace?.frame = bounds }
        }
        handle?.frame = bounds
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor
    }
}

private enum DragPhase {
    case idle
    case docked(start: NSPoint, frame: NSRect, edge: DockEdge)
    case floating(start: NSPoint, frame: NSRect)
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    let panel: SidePadPanel
    let webContent: WebContent
    let store: WorkspaceStore
    let interaction = PanelInteraction()
    private let surface = PanelSurface(frame: .zero)
    private let handle = EdgeHandleButton(frame: .zero)
    private(set) var edgePresentation: EdgePresentation = .collapsed
    var onInteractionChange: (() -> Void)?
    private(set) var isShown = false
    private(set) var isAnimating = false
    private(set) var visibleFrame: NSRect = .zero
    private(set) var hiddenFrame: NSRect = .zero
    var isFloating: Bool { store.placement == .floating }
    var effectiveAutoHide: Bool { store.autoHide && !isFloating }
    var isMovingWindow: Bool {
        if case .idle = dragPhase { return false }
        return true
    }
    private var isUserResizing: Bool { panel.inLiveResize && !isAnimating && !applyingWorkspaceFrame }
    var panelInteractionActive: Bool {
        isMovingWindow || resizeStart != nil || isUserResizing || isActionMenuPresented
            || store.draggedTaskID != nil || interaction.preventsAutoHide || panel.attachedSheet != nil
    }
    private(set) var isActionMenuPresented = false
    private var activeScreen: NSScreen?
    private var revealAnchorY: CGFloat?
    private var previousApplication: NSRunningApplication?
    private var interacted = false
    private var subscriptions = Set<AnyCancellable>()
    private var dragPhase: DragPhase = .idle
    private var preview: NSWindow?
    private var previewTarget: (screen: NSScreen, edge: DockEdge, frame: NSRect)?
    private var resizeStart: (point: NSPoint, frame: NSRect)?
    private var todayPreferredHeight: CGFloat?
    private var applyingWorkspaceFrame = false
    private var transitionGeneration = 0
    private var transitionTarget: NSRect?
    private var trackedMenus: Set<ObjectIdentifier> = []
    private var needsWorkspaceLayout = false

    init(loadPage: Bool = true, store: WorkspaceStore? = nil) {
        self.store = store ?? WorkspaceStore()
        webContent = WebContent(loadPage: false)
        panel = SidePadPanel(contentRect: .zero, styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.delegate = self
        panel.contentMinSize = NSSize(width: 280, height: 280)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovable = false
        panel.animationBehavior = .none
        surface.material = .underWindowBackground
        surface.blendingMode = .behindWindow
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.backgroundColor = NSColor.clear.cgColor
        surface.layer?.cornerRadius = 20
        surface.layer?.masksToBounds = true
        surface.layer?.borderWidth = 0.5
        surface.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor
        let host = NSHostingView(rootView: WorkspaceView(store: self.store, webContent: webContent,
            hide: { [weak self] in self?.hideFromRail() },
            beginMove: { [weak self] in self?.beginMove(at: $0) },
            move: { [weak self] in self?.move(to: $0) },
            endMove: { [weak self] in self?.endMove(at: $0) },
            beginResize: { [weak self] in self?.beginResize(at: $0) },
            resize: { [weak self] in self?.resize(to: $0) },
            endResize: { [weak self] in self?.endResize(at: $0) },
            preferredTodayHeight: { [weak self] in self?.setTodayPreferredHeight($0) },
            actionMenuInteraction: { [weak self] in self?.setActionMenuPresented($0) })
            .environmentObject(interaction))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.frame = surface.bounds
        surface.workspace = host
        surface.handle = handle
        surface.addSubview(host)
        surface.addSubview(handle)
        handle.isHidden = true
        handle.open = { [weak self] in self?.show() }
        handle.pointerChanged = { [weak self] in self?.onInteractionChange?() }
        panel.contentView = surface
        panel.onInteraction = { [weak self] in self?.activateWorkspace() }
        interaction.activationRequested = { [weak self] in self?.activateWorkspace() }
        panel.onResponderChange = { [weak self] responder in self?.updateNativeEditor(responder) }
        interaction.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.applyDeferredWorkspaceLayout()
                self?.onInteractionChange?()
            }
        }.store(in: &subscriptions)
        self.store.$draggedTaskID.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.applyDeferredWorkspaceLayout()
                self?.onInteractionChange?()
            }
        }.store(in: &subscriptions)
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] note in
                guard let self, let menu = note.object as? NSMenu else { return }
                if note.name == NSMenu.didBeginTrackingNotification { self.trackedMenus.insert(ObjectIdentifier(menu)) }
                else { self.trackedMenus.remove(ObjectIdentifier(menu)) }
                self.interaction.setHold(.menu, !self.trackedMenus.isEmpty)
            }.store(in: &subscriptions)
        }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                self?.endExternalInteraction()
            }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .sink { [weak self] _ in self?.endExternalInteraction() }.store(in: &subscriptions)
        for name in [NSWindow.didBecomeKeyNotification, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] _ in
                DispatchQueue.main.async { self?.reconcileOwnedInputFocus() }
            }.store(in: &subscriptions)
        }
        activeScreen = self.store.placement == .floating
            ? WindowGeometry.restorationScreen(for: self.store.floatingWindow) : NSScreen.main
        if isFloating, let legacySize = self.store.floatingWindow?.frame.size,
           self.store.size(for: self.store.selection.presentation) == nil {
            self.store.setSize(legacySize, for: self.store.selection.presentation)
        }
        if let screen = activeScreen {
            if isFloating {
                setContentMinimumSize(WindowGeometry.minimumSize(floating: true, usable: screen.visibleFrame,
                    presentation: self.store.selection.presentation))
                let initial = self.store.floatingWindow?.frame ?? WindowGeometry.dockedFrame(
                    usable: screen.visibleFrame, edge: self.store.side,
                    presentation: self.store.selection.presentation,
                    heightRatio: self.store.heightRatio(for: self.store.selection.presentation))
                panel.setFrame(WindowGeometry.clampedFloatingFrame(initial, usable: screen.visibleFrame,
                    presentation: self.store.selection.presentation), display: false)
            } else { configureDocked(on: screen) }
        }
        self.store.$side.dropFirst().sink { [weak self] edge in
            DispatchQueue.main.async {
                guard let self, !self.isFloating else { return }
                guard self.store.placement != .docked(edge: edge) else { return }
                self.store.placement = .docked(edge: edge)
                if let screen = self.activeScreen { self.configureDocked(on: screen, animated: self.isShown) }
            }
        }.store(in: &subscriptions)
        self.store.$autoHide.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, !self.effectiveAutoHide, !self.isShown else { return }
                self.show(on: self.activeScreen, animated: true)
            }
        }.store(in: &subscriptions)
        self.store.$selection.dropFirst().sink { [weak self] selection in
            // End native field editing before the outgoing workspace begins its fade.
            _ = self?.panel.makeFirstResponder(nil)
            self?.webContent.select(selection, store: self?.store)
            DispatchQueue.main.async {
                guard let self else { return }
                self.needsWorkspaceLayout = true
                self.applyDeferredWorkspaceLayout()
            }
        }.store(in: &subscriptions)
        self.store.$websites.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.store.selection.presentation == .today else { return }
                self.needsWorkspaceLayout = true
                self.applyDeferredWorkspaceLayout()
            }
        }.store(in: &subscriptions)
        self.store.$webHeightRatio.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, !self.isFloating, self.store.selection.presentation == .web else { return }
                self.needsWorkspaceLayout = true
                self.applyDeferredWorkspaceLayout()
            }
        }.store(in: &subscriptions)
        for publisher in [self.store.$tasksSize.eraseToAnyPublisher(),
                          self.store.$webSize.eraseToAnyPublisher()] {
            publisher.dropFirst().sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.needsWorkspaceLayout = true
                    self.applyDeferredWorkspaceLayout()
                }
            }.store(in: &subscriptions)
        }
        for publisher in [self.store.$todayHeightRatio.eraseToAnyPublisher(),
                          self.store.$tasksHeightRatio.eraseToAnyPublisher()] {
            publisher.dropFirst().sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, !self.isFloating else { return }
                    self.needsWorkspaceLayout = true
                    self.applyDeferredWorkspaceLayout()
                }
            }.store(in: &subscriptions)
        }
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.handleDisplayChange() } }
            .store(in: &subscriptions)
        if loadPage { webContent.select(self.store.selection, store: self.store) }
        if !effectiveAutoHide { show(on: activeScreen, animated: false) }
    }

    private func activateWorkspace() {
        guard isShown else { return }
        rememberForegroundApplication()
        interacted = true
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()
        interaction.setKeyboardFocus(panel.isKeyWindow)
        updateNativeEditor(panel.firstResponder)
    }

    private func updateNativeEditor(_ responder: NSResponder?) {
        var view = responder as? NSView
        var editing = responder is NSTextView || responder is NSTextField
        // WebKit owns DOM focus internally; conservatively protect its keyboard session.
        while let current = view {
            if current is WKWebView { editing = true; break }
            view = current.superview
        }
        interaction.setNativeEditing(editing)
    }

    private func reconcileOwnedInputFocus() {
        guard isShown, NSApp.isActive, let window = NSApp.keyWindow,
              window === panel || window.sheetParent === panel || window.parent === panel else { return }
        interaction.setKeyboardFocus(true)
        updateNativeEditor(window.firstResponder)
    }

    func endExternalInteraction() {
        interaction.setKeyboardFocus(false)
        _ = panel.makeFirstResponder(nil)
        onInteractionChange?()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard isShown else { return }
        interaction.setKeyboardFocus(true)
        updateNativeEditor(panel.firstResponder)
    }

    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.panel.isKeyWindow else { return }
            // A sheet/popover is part of this interaction, unlike the separate Settings window.
            if NSApp.isActive && (self.panel.attachedSheet != nil ||
                self.interaction.holds.contains(.popover) || self.interaction.holds.contains(.sheet)) { return }
            self.endExternalInteraction()
        }
    }

    static func frames(screen: NSRect, usable: NSRect, side: DockEdge = .right,
                       presentation: WorkspacePresentation = .web, webHeightRatio: Double? = nil,
                       anchorY: CGFloat? = nil, savedSize: CGSize? = nil,
                       todayHeight: CGFloat? = nil) -> (visible: NSRect, hidden: NSRect) {
        let visible = WindowGeometry.dockedFrame(usable: usable, edge: side,
            presentation: presentation, heightRatio: webHeightRatio, anchorY: anchorY,
            savedSize: savedSize, todayHeight: todayHeight)
        return (visible, WindowGeometry.hiddenFrame(visible, screen: screen, edge: side))
    }

    private func configureDocked(on screen: NSScreen, animated: Bool = false, targetFrame: NSRect? = nil,
                                 applyFrame: Bool = true) {
        activeScreen = screen
        if isShown {
            setContentMinimumSize(WindowGeometry.minimumSize(floating: false, usable: screen.visibleFrame,
                presentation: store.selection.presentation))
        }
        let frames = Self.frames(screen: screen.frame, usable: screen.visibleFrame, side: store.side,
            presentation: store.selection.presentation,
            webHeightRatio: store.heightRatio(for: store.selection.presentation),
            anchorY: revealAnchorY, savedSize: store.size(for: store.selection.presentation),
            todayHeight: todayPanelHeight)
        visibleFrame = targetFrame ?? frames.visible
        hiddenFrame = WindowGeometry.hiddenFrame(visibleFrame, screen: screen.frame, edge: store.side)
        guard applyFrame else { return }
        if isShown { transition(to: visibleFrame, animated: animated) {} }
        else { presentHandle(peek: edgePresentation == .peek, animated: animated) }
    }

    func toggleVisibility(on screen: NSScreen? = nil) {
        if isShown { hide(userInitiated: true) }
        else { show(on: isFloating ? activeScreen : (screen ?? activeScreen)) }
    }

    func rememberForegroundApplication() {
        if let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApplication = app }
    }

    func show(on screen: NSScreen? = nil, anchorY: CGFloat? = nil, animated: Bool = true) {
        guard !isShown else { return }
        transitionGeneration += 1
        if !isFloating, let screen = screen ?? activeScreen ?? NSScreen.main {
            revealAnchorY = anchorY ?? revealAnchorY ?? visibleFrame.midY
            configureDocked(on: screen, applyFrame: false)
        }
        rememberForegroundApplication()
        let retainsKeyboardFocus = panel.isKeyWindow
        interacted = retainsKeyboardFocus && interacted
        interaction.setKeyboardFocus(retainsKeyboardFocus)
        isShown = true
        edgePresentation = .expanded
        panel.allowsKeyboardFocus = true
        surface.edge = store.side
        surface.fixedWorkspaceSize = isFloating ? nil : visibleFrame.size
        surface.expanded = true
        panel.orderFrontRegardless()
        if !isFloating {
            // Grow the same surface from the handle. The mounted workspace keeps its full layout.
            transition(to: visibleFrame, animated: animated) {}
        }
        else { transition(to: panel.frame, animated: false) {} }
    }

    func hide(animated: Bool = true, userInitiated: Bool = false) {
        guard isShown, !isMovingWindow, resizeStart == nil, !isUserResizing,
              panel.attachedSheet == nil, userInitiated || !panelInteractionActive else { return }
        let restore = interacted && NSApp.isActive && panel.isKeyWindow
        _ = panel.makeFirstResponder(nil)
        interaction.setKeyboardFocus(false)
        isShown = false
        revealAnchorY = visibleFrame.midY
        panel.allowsKeyboardFocus = false
        surface.fixedWorkspaceSize = surface.fixedWorkspaceSize ?? panel.frame.size
        if !isFloating { setContentMinimumSize(.zero) }
        let finish: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            // AppKit owns key-window bookkeeping. Never invoke resignKey directly.
            // Ordering out at the compact endpoint releases focus before showing the handle.
            if self.panel.isKeyWindow { self.panel.orderOut(nil) }
            if self.isFloating { self.panel.orderOut(nil) }
            else { self.presentHandle(peek: false, animated: false) }
            if restore, NSApp.isActive, NSApp.keyWindow == nil,
               let app = self.previousApplication, !app.isTerminated { app.activate(options: []) }
            self.interacted = false
        }
        if isFloating { transition(to: panel.frame, animated: false, completion: finish) }
        else if let screen = activeScreen {
            let target = WindowGeometry.edgeHandleFrame(usable: screen.visibleFrame, edge: store.side,
                anchorY: revealAnchorY, peek: false)
            transition(to: target, animated: animated, completion: finish)
        } else { finish() }
    }

    private func hideFromRail() {
        if !isFloating { store.autoHide = true }
        hide(userInitiated: true)
    }

    func setHandleHover(_ hovering: Bool, on screen: NSScreen? = nil, anchorY: CGFloat? = nil) {
        guard !isShown, !isFloating, !isAnimating else { return }
        if hovering, let screen, WindowGeometry.screenIdentifier(screen) != activeScreen.flatMap(WindowGeometry.screenIdentifier) {
            activeScreen = screen
            revealAnchorY = anchorY
            configureDocked(on: screen)
        }
        let next: EdgePresentation = hovering ? .peek : .collapsed
        guard edgePresentation != next else { return }
        presentHandle(peek: hovering, animated: true)
    }

    private func presentHandle(peek: Bool, animated: Bool) {
        guard !isFloating, let screen = activeScreen else { return }
        edgePresentation = peek ? .peek : .collapsed
        panel.allowsKeyboardFocus = false
        surface.expanded = false
        surface.fixedWorkspaceSize = nil
        handle.peek = peek
        setContentMinimumSize(.zero)
        let frame = WindowGeometry.edgeHandleFrame(usable: screen.visibleFrame, edge: store.side,
            anchorY: revealAnchorY ?? visibleFrame.midY, peek: peek)
        transition(to: frame, animated: animated, duration: 0.12) {}
        panel.orderFrontRegardless()
    }

    func floatWindow(animated: Bool = true) {
        guard !isFloating else { return }
        settleAnimation()
        let screen = activeScreen ?? NSScreen.main ?? NSScreen.screens.first
        // A collapsed handle is never a workspace size.
        var frame = isShown ? panel.frame : visibleFrame
        if let usable = screen?.visibleFrame {
            frame = WindowGeometry.floatingFramePreservingSize(frame, usable: usable)
        }
        activeScreen = screen
        store.placement = .floating
        if let screen {
            let minimum = WindowGeometry.minimumSize(floating: true, usable: screen.visibleFrame,
                presentation: store.selection.presentation)
            setContentMinimumSize(NSSize(width: min(minimum.width, frame.width),
                                         height: min(minimum.height, frame.height)))
        }
        revealAnchorY = nil
        surface.expanded = true
        transition(to: frame, animated: animated && isShown) {}
        saveFloatingFrame(frame, screen: screen)
        if !isShown { show(on: screen, animated: false) }
    }

    func dock(to edge: DockEdge, on screen: NSScreen? = nil, animated: Bool = true,
              targetFrame: NSRect? = nil) {
        clearPreview()
        guard let screen = screen ?? activeScreen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let floatingCenterY = isFloating ? panel.frame.midY : nil
        if isFloating { saveFloatingFrame(panel.frame, screen: activeScreen) }
        store.side = edge
        store.placement = .docked(edge: edge)
        setContentMinimumSize(WindowGeometry.minimumSize(floating: false, usable: screen.visibleFrame,
            presentation: store.selection.presentation))
        revealAnchorY = targetFrame?.midY ?? floatingCenterY
        activeScreen = screen
        configureDocked(on: screen, animated: animated && isShown, targetFrame: targetFrame)
        if !isShown { show(on: screen, animated: animated) }
    }

    func resetWebHeight() { store.webSize = nil; store.webHeightRatio = nil }

    func beginMove(at point: NSPoint) {
        guard isShown else { return }
        settleAnimation()
        dragPhase = isFloating ? .floating(start: point, frame: panel.frame)
            : .docked(start: point, frame: panel.frame, edge: store.side)
        onInteractionChange?()
    }

    func move(to point: NSPoint) {
        switch dragPhase {
        case .idle: return
        case let .docked(start, frame, edge):
            let inward = edge == .right ? start.x - point.x : point.x - start.x
            if inward > 0 {
                panel.setFrame(frame.offsetBy(dx: point.x - start.x, dy: point.y - start.y), display: true)
            } else {
                panel.setFrame(frame, display: true)
            }
            guard WindowGeometry.shouldDetach(from: start, to: point, edge: edge) else { return }
            floatWindow(animated: false)
            let size = panel.frame.size
            let newFrame = NSRect(x: point.x - (start.x - frame.minX),
                y: point.y + (frame.maxY - start.y) - size.height,
                width: size.width, height: size.height)
            panel.setFrame(newFrame, display: true)
            dragPhase = .floating(start: point, frame: newFrame)
            updatePreview(at: point)
        case let .floating(start, frame):
            panel.setFrame(frame.offsetBy(dx: point.x - start.x, dy: point.y - start.y), display: true)
            updatePreview(at: point)
        }
    }

    func endMove(at point: NSPoint) {
        defer { dragPhase = .idle; clearPreview(); applyDeferredWorkspaceLayout(); onInteractionChange?() }
        if case .docked = dragPhase {
            transition(to: visibleFrame, animated: true) {}
            return
        }
        guard case .floating = dragPhase else { return }
        updatePreview(at: point)
        if let target = previewTarget {
            dock(to: target.edge, on: target.screen, targetFrame: target.frame)
            return
        }
        if let screen = WindowGeometry.screen(containing: point) ?? activeScreen ?? NSScreen.main {
            activeScreen = screen
            let frame = WindowGeometry.clampedFloatingFrame(panel.frame, usable: screen.visibleFrame,
                presentation: store.selection.presentation)
            panel.setFrame(frame, display: true)
            saveFloatingFrame(frame, screen: screen)
        }
    }

    private func updatePreview(at point: NSPoint) {
        guard let screen = WindowGeometry.screen(containing: point),
              let edge = WindowGeometry.dockTarget(frame: panel.frame, usable: screen.visibleFrame)
                ?? WindowGeometry.dockTarget(point: point, screen: screen.frame,
                                             usable: screen.visibleFrame) else {
            clearPreview(); return
        }
        let frame = WindowGeometry.dockedFrame(usable: screen.visibleFrame, edge: edge,
            presentation: store.selection.presentation,
            heightRatio: store.heightRatio(for: store.selection.presentation),
            anchorY: panel.frame.midY,
            savedSize: store.size(for: store.selection.presentation), todayHeight: todayPanelHeight)
        if preview == nil {
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.ignoresMouseEvents = true
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let surface = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
            surface.material = .hudWindow
            surface.blendingMode = .behindWindow
            surface.wantsLayer = true
            surface.layer?.cornerRadius = 20
            surface.layer?.borderWidth = 1.5
            surface.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.65).cgColor
            surface.autoresizingMask = [.width, .height]
            window.contentView = surface
            preview = window
        }
        preview?.setFrame(frame, display: true)
        preview?.orderFrontRegardless()
        panel.orderFrontRegardless()
        previewTarget = (screen, edge, frame)
    }

    private func clearPreview() { preview?.orderOut(nil); previewTarget = nil }

    private func preferredSize(for presentation: WorkspacePresentation, usable: NSRect?) -> CGSize {
        let available = usable ?? activeScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        if presentation == .today {
            return CGSize(width: store.todayWidth ?? WindowGeometry.todayWidth,
                          height: WindowGeometry.fittedTodayHeight(todayPreferredHeight ?? 280,
                              railHeight: RailMetrics.requiredHeight(websiteCount: store.webItems.count), usable: available))
        }
        if let size = store.size(for: presentation) { return size }
        return WindowGeometry.dockedFrame(usable: available, edge: store.side,
            presentation: presentation, heightRatio: store.heightRatio(for: presentation)).size
    }

    private func configureFloatingWorkspace(on screen: NSScreen, animated: Bool = false) {
        let presentation = store.selection.presentation
        setContentMinimumSize(WindowGeometry.minimumSize(floating: true, usable: screen.visibleFrame,
            presentation: presentation))
        var frame = panel.frame
        frame.size = preferredSize(for: presentation, usable: screen.visibleFrame)
        frame.origin.y = panel.frame.maxY - frame.height
        frame = WindowGeometry.clampedFloatingFrame(frame, usable: screen.visibleFrame,
            presentation: presentation)
        guard abs(frame.width - panel.frame.width) > 1 || abs(frame.height - panel.frame.height) > 1 else { return }
        transition(to: frame, animated: animated) {}
        saveFloatingFrame(frame, screen: screen)
    }

    private func setTodayPreferredHeight(_ contentHeight: CGFloat) {
        guard contentHeight.isFinite, contentHeight > 0 else { return }
        let preferred = contentHeight + HeaderMetrics.todayHeight
        guard abs((todayPreferredHeight ?? 0) - preferred) > 1 else { return }
        todayPreferredHeight = preferred
        guard store.selection.presentation == .today else { return }
        needsWorkspaceLayout = true
        applyDeferredWorkspaceLayout()
    }

    private func applyDeferredWorkspaceLayout() {
        guard needsWorkspaceLayout, !panelInteractionActive, !isAnimating, let screen = activeScreen else { return }
        needsWorkspaceLayout = false
        if isFloating { configureFloatingWorkspace(on: screen, animated: isShown) }
        else { configureDocked(on: screen, animated: isShown) }
    }

    private var todayPanelHeight: CGFloat {
        max(todayPreferredHeight ?? 280, RailMetrics.requiredHeight(websiteCount: store.webItems.count))
    }

    func setActionMenuPresented(_ presented: Bool) {
        isActionMenuPresented = presented
        if !presented { applyDeferredWorkspaceLayout() }
        onInteractionChange?()
    }

    func beginResize(at point: NSPoint) {
        guard isShown else { return }
        settleAnimation()
        resizeStart = (point, panel.frame)
        onInteractionChange?()
    }

    func resize(to point: NSPoint) {
        guard let start = resizeStart,
              let screen = WindowGeometry.screen(containing: start.point) ?? activeScreen else { return }
        var frame = start.frame
        let minimumHeight = isFloating ? WindowGeometry.minimumFloatingSize.height
            : screen.visibleFrame.height * (store.selection.presentation == .web
                ? WindowGeometry.minimumWebHeightRatio : 0.25)
        let maximumHeight = isFloating ? screen.visibleFrame.height
            : screen.visibleFrame.height * WindowGeometry.maximumWebHeightRatio
        let height = min(maximumHeight, start.frame.maxY - screen.visibleFrame.minY,
            max(minimumHeight, start.frame.height + start.point.y - point.y))
        if store.selection.presentation != .today {
            frame.origin.y = start.frame.maxY - height
            frame.size.height = height
        }
        if isFloating {
            frame.size.width = min(screen.visibleFrame.width,
                max(WindowGeometry.minimumFloatingSize.width, start.frame.width + point.x - start.point.x))
        } else {
            let delta = store.side == .right ? start.point.x - point.x : point.x - start.point.x
            frame.size.width = min(screen.visibleFrame.width, max(280, start.frame.width + delta))
            frame.origin.x = store.side == .right ? screen.visibleFrame.maxX - frame.width : screen.visibleFrame.minX
        }
        panel.setFrame(frame, display: true)
    }

    func endResize(at point: NSPoint) {
        guard resizeStart != nil else { return }
        defer { applyDeferredWorkspaceLayout(); onInteractionChange?() }
        resize(to: point)
        resizeStart = nil
        if store.selection.presentation == .today { store.todayWidth = panel.frame.width }
        if isFloating {
            if let screen = WindowGeometry.screen(containing: point) ?? activeScreen {
                activeScreen = screen
                panel.setFrame(WindowGeometry.clampedFloatingFrame(panel.frame, usable: screen.visibleFrame,
                    presentation: store.selection.presentation), display: true)
                saveFloatingFrame(panel.frame, screen: screen)
                store.setSize(panel.frame.size, for: store.selection.presentation)
            }
        } else if let screen = activeScreen {
            revealAnchorY = panel.frame.midY
            store.setSize(panel.frame.size, for: store.selection.presentation)
            if store.selection.presentation != .today {
                store.setHeightRatio(Double(panel.frame.height / screen.visibleFrame.height),
                                     for: store.selection.presentation)
            }
            configureDocked(on: screen)
        }
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard isShown else { return panel.frame.size }
        guard store.selection.presentation == .today, !applyingWorkspaceFrame, !isAnimating else { return frameSize }
        return NSSize(width: frameSize.width, height: panel.frame.height)
    }

    private func saveFloatingFrame(_ frame: NSRect, screen: NSScreen?) {
        let state = FloatingWindowState(frame: frame, screenIdentifier: screen.flatMap(WindowGeometry.screenIdentifier))
        if store.floatingWindow != state { store.floatingWindow = state }
    }

    private func setContentMinimumSize(_ size: NSSize) {
        let wasApplying = applyingWorkspaceFrame
        applyingWorkspaceFrame = true
        panel.contentMinSize = size
        applyingWorkspaceFrame = wasApplying
    }

    func windowDidResize(_ notification: Notification) {
        guard isShown, resizeStart == nil, !panel.inLiveResize, !isMovingWindow,
              !isAnimating, !applyingWorkspaceFrame else { return }
        if !isFloating {
            store.setSize(panel.frame.size, for: store.selection.presentation)
            return
        }
        saveFloatingFrame(panel.frame, screen: panel.screen ?? activeScreen)
        if store.selection.presentation == .today { store.todayWidth = panel.frame.width; return }
        store.setSize(panel.frame.size, for: store.selection.presentation)
    }

    func windowDidMove(_ notification: Notification) {
        guard isShown, isFloating, !isMovingWindow, !isAnimating, !applyingWorkspaceFrame else { return }
        saveFloatingFrame(panel.frame, screen: panel.screen ?? activeScreen)
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        guard !applyingWorkspaceFrame else { return }
        settleAnimation()
        onInteractionChange?()
    }
    func windowDidEndLiveResize(_ notification: Notification) {
        guard !applyingWorkspaceFrame, !isAnimating else { return }
        windowDidResize(notification)
        if !isFloating, let screen = activeScreen {
            revealAnchorY = panel.frame.midY
            configureDocked(on: screen)
        }
        applyDeferredWorkspaceLayout()
        onInteractionChange?()
    }

    private func handleDisplayChange() {
        if isFloating {
            guard let screen = WindowGeometry.restorationScreen(for: store.floatingWindow) else { return }
            activeScreen = screen
            setContentMinimumSize(WindowGeometry.minimumSize(floating: true, usable: screen.visibleFrame,
                presentation: store.selection.presentation))
            let frame = WindowGeometry.clampedFloatingFrame(panel.frame, usable: screen.visibleFrame,
                presentation: store.selection.presentation)
            transition(to: frame, animated: false) {}
            saveFloatingFrame(frame, screen: screen)
        } else if let screen = activeScreen.flatMap({ current in NSScreen.screens.first(where: {
            WindowGeometry.screenIdentifier($0) == WindowGeometry.screenIdentifier(current) }) })
            ?? NSScreen.main ?? NSScreen.screens.first {
            configureDocked(on: screen)
        }
    }

    private func transition(to frame: NSRect, animated: Bool, duration: TimeInterval = 0.20,
                            completion: @escaping @MainActor @Sendable () -> Void) {
        transitionGeneration += 1
        let generation = transitionGeneration
        transitionTarget = frame
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            let wasAnimating = isAnimating
            isAnimating = false
            applyingWorkspaceFrame = true
            if wasAnimating {
                // Supersede the animator only when one is running. Ordinary frame updates
                // must not begin an artificial AppKit live-resize session.
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0
                    panel.animator().setFrame(frame, display: true)
                    surface.workspace?.animator().alphaValue = isShown ? 1 : 0
                }
            }
            panel.setFrame(frame, display: true)
            reconcileSurface()
            applyingWorkspaceFrame = false
            transitionTarget = nil
            completion()
            onInteractionChange?()
            return
        }
        isAnimating = true
        applyingWorkspaceFrame = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
            surface.workspace?.animator().alphaValue = isShown ? 1 : 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.transitionGeneration == generation else { return }
                self.isAnimating = false
                self.transitionTarget = nil
                self.reconcileSurface()
                completion()
                self.applyDeferredWorkspaceLayout()
                self.onInteractionChange?()
            }
        })
        applyingWorkspaceFrame = false
    }

    private func settleAnimation() {
        guard isAnimating, let target = transitionTarget else { return }
        transition(to: target, animated: false) {}
    }

    private func reconcileSurface() {
        surface.fixedWorkspaceSize = nil
        surface.expanded = isShown
        surface.workspace?.alphaValue = isShown ? 1 : 0
        surface.needsLayout = true
        if isShown { edgePresentation = .expanded }
        if let screen = activeScreen, isShown || isFloating {
            setContentMinimumSize(WindowGeometry.minimumSize(floating: isFloating, usable: screen.visibleFrame,
                presentation: store.selection.presentation))
        } else { setContentMinimumSize(.zero) }
    }
}
