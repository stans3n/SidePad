import AppKit
import Combine
import QuartzCore
import SwiftUI

final class SidePadPanel: NSPanel {
    var shouldHandleMouseDown: ((NSPoint) -> Bool)?
    var onDismiss: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) {
        guard !hasMarkedInput else { return }
        if firstResponder is NSTextView { makeFirstResponder(nil) }
        else { onDismiss?() }
    }
    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
           shouldHandleMouseDown?(event.locationInWindow) == false { return }
        super.sendEvent(event)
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
    let presentation: WindowPresentation
    let workspaceWindow: WorkspaceWindow
    let settings = SettingsPresenter()
    let workspaceRoot = NSView()
    private let panelMount = NSView()
    var window: NSWindow { workspaceWindow.window }
    private var isEdge: Bool { presentation.mode == .edge }
    var activeWindow: NSWindow { isEdge ? panel : window }
    private var pendingSwitch: (mode: WorkspaceMode, edge: DockEdge?, animated: Bool)?
    private var switching = false
    var activateMode: ((WorkspaceMode) -> Void)?
    let interactionChanged = PassthroughSubject<Void, Never>()
    let webContent: WebContent
    let store: WorkspaceStore
    let threads: ThreadStore
    let aiSettings: AISettingsStore
    let attachments: AttachmentStore
    let threadsCoordinator: ThreadsCoordinator
    let threadsViewState: ThreadsViewState
    private var panelShown = false
    var isShown: Bool { isEdge ? panelShown : window.isVisible && !window.isMiniaturized }
    var isAnimating: Bool { flight != nil }
    private var flight: PanelFlight?
    private var displayLink: CADisplayLink?
    private var firstPageTick = false
    private let reduceMotion: () -> Bool
    private var trackingMenus = Set<ObjectIdentifier>()
    private(set) var visibleFrame: NSRect = .zero
    private(set) var hiddenFrame: NSRect = .zero
    var isFloating: Bool {
        if case .floating = dragPhase { return true }
        return store.placement == .floating
    }
    private var dockedEdge: DockEdge {
        if case .docked(let edge) = store.placement { return edge }
        return store.side
    }
    var effectiveAutoHide: Bool { isEdge && store.autoHide && !isFloating }
    var needsEdgeMonitor: Bool { isEdge && !isFloating && (!panelShown || store.autoHide) }
    var isMovingWindow: Bool {
        if case .idle = dragPhase { return false }
        return true
    }
    var panelInteractionActive: Bool {
        isMovingWindow || workspaceWindow.isDragging || resizing ||
            activeWindow.inLiveResize || isActionMenuPresented ||
            activeWindow.attachedSheet != nil || store.draggedTaskID != nil
    }
    var suspendsAutoHide: Bool {
        panelInteractionActive || !trackingMenus.isEmpty || NSApp.modalWindow != nil ||
            isEditing || panel.hasMarkedInput || switching || presentation.waitingForInput
    }
    var isEditing: Bool {
        guard activeWindow.isKeyWindow, let editor = activeWindow.firstResponder as? NSTextView else { return false }
        return editor.isEditable
    }
    private(set) var isActionMenuPresented = false
    private var activeScreen: NSScreen?
    private var revealAnchorY: CGFloat?
    private var dockAnchor: WindowGeometry.DockAnchor?
    private var previousApplication: NSRunningApplication?
    private var interacted = false
    private var subscriptions = Set<AnyCancellable>()
    private var dragPhase: DragPhase = .idle
    private var preview: NSWindow?
    private var previewTarget: (screen: NSScreen, edge: DockEdge, frame: NSRect)?
    private struct Resize {
        let point: NSPoint
        let frame: NSRect
        let page: WorkspacePresentation
        let widthOnly: Bool
        let rightEdge: Bool
    }
    private var resizeStart: Resize?
    private var liveResize: Resize?
    private var applyingWorkspaceFrame = false
    private var resizing: Bool { resizeStart != nil || liveResize != nil }
    private var restoreWebsiteWhenShown = false

    init(loadPage: Bool = true, store: WorkspaceStore? = nil, threads: ThreadStore? = nil, aiSettings: AISettingsStore? = nil, attachments: AttachmentStore? = nil,
         launchApplication: Bool = false, webSession: WebContent? = nil,
         reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.reduceMotion = reduceMotion
        self.store = store ?? WorkspaceStore()
        presentation = WindowPresentation(defaults: self.store.defaults)
        workspaceWindow = WorkspaceWindow(preferences: presentation)
        self.threads = threads ?? ThreadStore()
        self.aiSettings = aiSettings ?? AISettingsStore(defaults: self.store.defaults)
        self.attachments = attachments ?? AttachmentStore()
        threadsCoordinator = ThreadsCoordinator(workspace: self.store, threads: self.threads, settings: self.aiSettings)
        threadsViewState = ThreadsViewState()
        let isolated = self.store.defaults !== UserDefaults.standard ||
            Bundle.main.object(forInfoDictionaryKey: "SidePadDemo") as? Bool == true
        webContent = webSession ?? WebContent(loadPage: false, icons: .forApplication(isolated: isolated),
                                                fixtureHTML: isolated ? "<p>Offline website fixture</p>" : nil)
        panel = SidePadPanel(contentRect: .zero, styleMask: [.borderless, .resizable, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        super.init()
        if launchApplication {
            activateMode = { mode in
                NSApp.setActivationPolicy(mode == .window ? .regular : .accessory)
                if mode == .window { NSApp.activate() }
            }
        }
        self.store.taskUndo = workspaceWindow.undo
        panel.delegate = self
        panel.contentMinSize = NSSize(width: 280, height: 280)
        presentation.$alwaysOnTop.sink { [weak self] above in
            self?.panel.level = above ? .floating : .normal
        }.store(in: &subscriptions)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovable = false
        panel.animationBehavior = .none
        settings.owner = self
        // @Published delivers the incoming selection before the store changes.
        // Use that value now, so the first layout and its title agree.
        Publishers.CombineLatest4(self.store.$selection, self.store.$websites, settings.$isOpen, presentation.$mode)
            .sink { [weak self] selection, sites, settingsOpen, mode in
                self?.updateTitles(selection, websites: sites, showSettings: settingsOpen && mode == .window)
            }
            .store(in: &subscriptions)
        Publishers.CombineLatest(self.store.$today, self.store.$selectedDay)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateTitles() }
            .store(in: &subscriptions)
        updateTitles()
        let host = FirstMouseHostingView(rootView: WorkspaceView(presentation: presentation, settingsPresenter: settings,
            store: self.store, webContent: webContent,
            threads: self.threads, aiSettings: self.aiSettings, threadsCoordinator: threadsCoordinator,
            threadsViewState: threadsViewState, attachments: self.attachments,
            changeMode: { [weak self] in self?.toggleMode() },
            hide: { [weak self] in self?.hideFromRail() },
            beginMove: { [weak self] in self?.beginMove(at: $0) },
            move: { [weak self] in self?.move(to: $0) },
            endMove: { [weak self] in self?.endMove(at: $0) },
            beginResize: { [weak self] in self?.beginResize(at: $0, widthOnly: $1) },
            resize: { [weak self] in self?.resize(to: $0) },
            endResize: { [weak self] in self?.endResize(at: $0) },
            actionMenuInteraction: { [weak self] in self?.setActionMenuPresented($0) },
            dismissSidebar: { [weak self] in self?.workspaceWindow.sidebar.dismiss() })
            .environment(\.workspaceComposing, { [weak self] in self?.activeWindow.hasMarkedInput == true })
            .environment(\.workspaceFieldEditor, { [weak self] in self?.activeWindow.firstResponder as? NSTextView }))
        host.sizingOptions = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.autoresizingMask = [.width, .height]
        workspaceRoot.autoresizingMask = [.width, .height]
        workspaceRoot.addSubview(host)
        panel.contentView = PanelMaterial.make(content: panelMount)
        panelMount.addSubview(workspaceRoot)
        workspaceRoot.frame = panelMount.bounds
        host.frame = workspaceRoot.bounds
        panel.initialFirstResponder = host
        workspaceWindow.sidebar.interactionActive = { [weak self] in
            guard let self else { return true }
            return self.panelInteractionActive || self.switching || !self.trackingMenus.isEmpty ||
                self.workspaceWindow.changingFullScreen
        }
        workspaceWindow.shouldClose = { [weak self] in self?.settings.dismiss() ?? true }
        workspaceWindow.didChangeFullScreen = { [weak self] in self?.resumeSwitch() }
        panel.shouldHandleMouseDown = { [weak self] point in
            guard let self else { return true }
            // SwiftUI buttons can resign the field editor before their action
            // runs. Leave the marked range with the input method until commit.
            if self.panel.hasMarkedInput {
                let width = RailMetrics.width(self.store.railWidthPreference)
                let onRail = self.store.side == .right ? point.x < width : point.x >= self.panel.frame.width - width
                if onRail { return false }
            }
            if !self.isShown && self.isAnimating { self.show() }
            self.rememberForegroundApplication()
            self.interacted = true
            return true
        }
        panel.onDismiss = { [weak self] in self?.hide() }
        activeScreen = self.store.placement == .floating
            ? WindowGeometry.restorationScreen(for: self.store.floatingWindow) : NSScreen.main
        if let screen = activeScreen {
            if isFloating {
                configureFloatingWorkspace(on: screen, restoring: true)
            } else { configureDocked(on: screen) }
        }
        self.store.$side.dropFirst().sink { [weak self] edge in
            DispatchQueue.main.async {
                guard let self, self.store.side == edge, !self.isFloating,
                      !self.resizing, !self.isMovingWindow else { return }
                guard self.store.placement != .docked(edge: edge) else { return }
                self.store.placement = .docked(edge: edge)
                if let screen = self.activeScreen { self.configureDocked(on: screen, animated: self.isShown) }
            }
        }.store(in: &subscriptions)
        self.store.$autoHide.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isEdge, !self.effectiveAutoHide, !self.isShown else { return }
                self.show(on: self.activeScreen, animated: true)
            }
        }.store(in: &subscriptions)
        // Run after assignment, in the same turn as the click. No queued
        // selection callback can supersede a drag or a subsequent navigation.
        self.store.didSelect.sink { [weak self] selection in
            guard let self else { return }
            self.workspaceWindow.sidebar.dismiss()
            self.restoreWebsiteWhenShown = false
            // Hiding a WKWebView can synchronously flush the layer tree.
            // Stage the incoming viewport first, including its scroll limits.
            self.layoutSelection(animate: true)
            self.webContent.select(selection, store: self.store)
        }.store(in: &subscriptions)
        self.store.$chatGPTAutoSleep.dropFirst().sink { [weak self] enabled in
            guard let self, enabled, self.store.selection != .web(WebItem.chatGPTID),
                  self.webContent.retainedIDs.contains(WebItem.chatGPTID) else { return }
            self.webContent.sleep(WebItem.chatGPTID)
        }.store(in: &subscriptions)
        self.store.$websites.dropFirst().sink { [weak self] sites in
            if let self {
                let store = self.store
                // @Published emits before assignment, so compare against the previous URLs here.
                let previousURLs = Dictionary(store.websites.map { ($0.id, $0.url) }, uniquingKeysWith: { first, _ in first })
                for site in sites {
                    if let previous = previousURLs[site.id], previous != site.url {
                        self.webContent.updateSite(site, selected: store.selection == .web(site.id))
                    }
                }
                var builtIn = WebItem.chatGPT
                builtIn.autoSleepWhenInactive = store.chatGPTAutoSleep
                self.webContent.reconcile([builtIn] + sites, selection: store.selection)
            }
        }.store(in: &subscriptions)
        // Preference changes (including Restore Defaults) only relayout the
        // selected page. Programmatic frame updates never write preferences.
        for publisher in [self.store.$tasksSize.map { _ in WorkspacePresentation.tasks }.eraseToAnyPublisher(),
                          self.store.$threadsSize.map { _ in .threads }.eraseToAnyPublisher(),
                          self.store.$webSize.map { _ in .web }.eraseToAnyPublisher(),
                          self.store.$webHeightRatio.map { _ in .web }.eraseToAnyPublisher(),
                          self.store.$threadsHeightRatio.map { _ in .threads }.eraseToAnyPublisher(),
                          self.store.$tasksHeightRatio.map { _ in .tasks }.eraseToAnyPublisher(),
                          self.store.$todayWidth.map { _ in .today }.eraseToAnyPublisher(),
                          self.store.$todayHeight.map { _ in .today }.eraseToAnyPublisher()] {
            publisher.dropFirst().sink { [weak self] page in
                guard let self, !self.resizing else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.store.selection.presentation == page else { return }
                    self.layoutSelection(animate: false)
                }
            }.store(in: &subscriptions)
        }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                guard let self, self.reduceMotion() else { return }
                self.completeFlight()
            }.store(in: &subscriptions)
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            NotificationCenter.default.publisher(for: name)
                .sink { [weak self] notification in
                    guard let menu = notification.object as? NSMenu else { return }
                    let id = ObjectIdentifier(menu)
                    if name == NSMenu.didBeginTrackingNotification {
                        self?.trackingMenus.insert(id)
                        self?.workspaceWindow.sidebar.suspend()
                    } else {
                        self?.trackingMenus.remove(id)
                        DispatchQueue.main.async { [weak self] in self?.workspaceWindow.sidebar.resumeAfterInteraction() }
                    }
                    self?.interactionChanged.send()
                }.store(in: &subscriptions)
        }
        for name in [NSText.didChangeNotification, NSTextView.didChangeSelectionNotification,
                     NSText.didEndEditingNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] event in
                guard let self else { return }
                let ended = name == NSText.didEndEditingNotification || name == NSWindow.didResignKeyNotification
                guard self.pendingSwitch != nil || ended else { return }
                DispatchQueue.main.async { [weak self] in
                    self?.resumeSwitch()
                    if ended { self?.interactionChanged.send() }
                }
            }.store(in: &subscriptions)
        }
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in Task { @MainActor in self?.handleDisplayChange() } }
            .store(in: &subscriptions)
        restoreWebsiteWhenShown = loadPage
        let existing = self.store.defaults.object(forKey: "SidePad.workspace.v4") != nil
        if launchApplication, presentation.launchMode(existingWorkspace: existing) == .window {
            switchMode(to: .window, animated: false)
        } else {
            if launchApplication { presentation.select(.edge) }
            if !effectiveAutoHide { show(on: activeScreen, animated: false) }
        }
    }

    func updateTitles() {
        updateTitles(store.selection, websites: store.websites, showSettings: !isEdge && settings.isOpen)
    }

    private func updateTitles(_ selection: WorkspaceSelection, websites: [WebItem], showSettings: Bool) {
        let name: String
        switch selection {
        case .today: name = store.displayedDay.relativeTitle(today: store.today) ?? tr("Daily plan")
        case .tasks: name = tr("Tasks")
        case .threads: name = tr("Projects")
        case .web: name = WorkspaceStore.websiteTitle(selection, websites: websites)
        }
        panel.title = tr("SidePad — {0}", name)
        window.title = showSettings ? tr("SidePad — Settings") : panel.title
        settings.window?.title = tr("SidePad Settings")
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { workspaceWindow.undo }

    func windowDidBecomeKey(_ notification: Notification) {
        if (notification.object as? NSWindow) === panel { store.documents.resume() }
    }

    func toggleMode() {
        // A second request cancels a deferred switch, including during full-screen exit.
        if pendingSwitch != nil { cancelSwitch(); return }
        switchMode(to: isEdge ? .window : .edge)
    }

    private func cancelSwitch() {
        pendingSwitch = nil
        if presentation.waitingForInput { presentation.waitingForInput = false }
    }

    private func resumeSwitch() {
        guard let next = pendingSwitch, !activeWindow.hasMarkedInput, !settings.composing else { return }
        switchMode(to: next.mode, edge: next.edge, animated: next.animated)
    }

    /// Both containers live for the session. Move the native subtree in one
    /// main-thread turn so SwiftUI identity, field bindings and TextKit survive.
    func switchMode(to mode: WorkspaceMode, edge: DockEdge? = nil, animated: Bool = true) {
        guard !switching else { return }
        if mode == presentation.mode {
            cancelSwitch()
            if mode == .edge, let edge { dock(to: edge, animated: animated) }
            else { show(animated: animated) }
            return
        }
        let source = activeWindow
        if source.hasMarkedInput || settings.composing || workspaceWindow.changingFullScreen || source.styleMask.contains(.fullScreen) {
            pendingSwitch = (mode, edge, animated)
            if source.hasMarkedInput || settings.composing {
                presentation.waitingForInput = true
            } else if !workspaceWindow.changingFullScreen {
                source.toggleFullScreen(nil)
            }
            return
        }
        cancelSwitch()
        guard !panelInteractionActive, !settings.busy, NSApp.modalWindow == nil else { NSSound.beep(); return }
        workspaceWindow.sidebar.dismiss()
        switching = true
        defer { switching = false; interactionChanged.send() }
        let focus = WorkspaceFocus(source)
        settings.willTransfer(to: mode)
        let screen = source.screen ?? activeScreen ?? NSScreen.main
        stopFlight()
        clearPreview()
        if mode == .window {
            panelShown = false
            interacted = false
            // Use the user's last normal-window display, or the panel's on first expansion.
            workspaceWindow.fitToScreen(preferred: presentation.windowFrame == nil ? screen : nil)
        } else {
            workspaceWindow.rememberFrame()
            let side = edge ?? store.side
            if store.side != side { store.side = side }
            if store.placement != .docked(edge: side) { store.placement = .docked(edge: side) }
            activeScreen = screen
            dockAnchor = nil
            revealAnchorY = source.frame.midY
        }
        presentation.select(mode)
        let mount = isEdge ? panelMount : workspaceWindow.mount
        if isEdge, let screen { configureDocked(on: screen) }
        mount.addSubview(workspaceRoot, positioned: .below, relativeTo: nil)
        workspaceRoot.frame = mount.bounds
        workspaceRoot.layoutSubtreeIfNeeded()
        source.orderOut(nil)
        activateMode?(mode)
        if isEdge {
            // No full-screen slide across the user's work. The brief attachment
            // motion only moves the panel origin, leaving the editor layout stable.
            show(on: screen, anchorY: revealAnchorY, animated: false)
            if animated && !reduceMotion() && !isFloating {
                apply(visibleFrame.offsetBy(dx: store.side == .right ? -16 : 16, dy: 0))
                transition(to: visibleFrame, animated: true, motion: .attachment)
            }
            panel.makeKey()
        } else {
            show(animated: false)
        }
        if settings.isOpen { settings.didTransfer() }
        else { focus.restore(in: activeWindow) }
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

    private func layoutSelection(animate: Bool) {
        guard isEdge, !resizing, !isMovingWindow, let screen = activeScreen else { return }
        if isFloating { configureFloatingWorkspace(on: screen) }
        else { configureDocked(on: screen, navigate: animate && isShown) }
    }

    private func dockedFrame(on screen: NSScreen, edge: DockEdge, anchorY: CGFloat?) -> NSRect {
        let page = store.selection.presentation
        var frame = WindowGeometry.dockedFrame(usable: screen.visibleFrame, edge: edge, presentation: page,
            heightRatio: store.heightRatio(for: page), anchorY: anchorY, savedSize: store.size(for: page))
        if page == .tasks, store.tasksSize == nil, let width = store.todayWidth {
            frame.size.width = min(screen.visibleFrame.width, max(280, width))
            if edge == .right { frame.origin.x = screen.visibleFrame.maxX - frame.width }
        }
        return frame
    }

    private func configureDocked(on screen: NSScreen, animated: Bool = false,
                                 targetFrame: NSRect? = nil, navigate: Bool = false) {
        guard isEdge else { return }
        activeScreen = screen
        if store.placement != .docked(edge: store.side) { store.placement = .docked(edge: store.side) }
        let usable = screen.visibleFrame
        let page = store.selection.presentation
        let proposed = targetFrame ?? dockedFrame(on: screen, edge: store.side, anchorY: revealAnchorY)
        if dockAnchor == nil { dockAnchor = .init(frame: proposed, usable: usable) }
        visibleFrame = dockAnchor?.position(proposed, in: usable) ?? proposed
        hiddenFrame = WindowGeometry.hiddenFrame(visibleFrame, screen: screen.frame, edge: store.side)
        let target = isShown ? visibleFrame : hiddenFrame
        if presentation.edgeTarget != target.size { presentation.edgeTarget = target.size }
        if page == .web, presentation.webTarget != target.size { presentation.webTarget = target.size }
        if flight?.target == target { return }
        let minimum = WindowGeometry.minimumSize(floating: false, usable: usable, presentation: page)
        // Raising the minimum above the current height would resize first.
        setContentMinimumSize(NSSize(width: min(panel.frame.width, minimum.width),
                                     height: min(panel.frame.height, minimum.height)))
        let expanding = target.width > panel.frame.width || (target.width == panel.frame.width && target.height > panel.frame.height)
        let duration: TimeInterval = expanding ? (page == .web ? 0.26 : 0.22) : 0.18
        transition(to: target, animated: animated || isAnimating || navigate,
                   motion: animated ? .attachment : .panel, pageDuration: navigate ? duration : nil)
    }

    func toggleVisibility(on screen: NSScreen? = nil) {
        if isShown { hide() }
        else { show(on: isFloating ? activeScreen : (screen ?? activeScreen)) }
    }

    func rememberForegroundApplication() {
        if let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApplication = app }
    }

    func show(on screen: NSScreen? = nil, anchorY: CGFloat? = nil, animated: Bool = true) {
        if restoreWebsiteWhenShown {
            restoreWebsiteWhenShown = false
            webContent.select(store.selection, store: store)
        }
        if !isEdge {
            workspaceWindow.show()
            store.documents.resume()
            return
        }
        guard !isShown else { return }
        // A new display has a different hidden origin and display link.
        // Only reverse in place when the pointer returns to the same screen.
        if isAnimating, let screen, screen != activeScreen { stopFlight() }
        let reversing = isAnimating
        if !isFloating, !reversing, let screen = screen ?? activeScreen ?? NSScreen.main {
            dockAnchor = nil
            revealAnchorY = anchorY
            configureDocked(on: screen)
        }
        if !reversing {
            rememberForegroundApplication()
            interacted = false
        }
        panelShown = true
        // With no responder, ordering a non-key panel can tab into the first
        // HTML field and scroll it into view. Keep passive reveals on the host.
        if case .web = store.selection, !panel.isVisible, panel.firstResponder === panel,
           let host = panel.initialFirstResponder, host.window === panel {
            panel.makeFirstResponder(host)
        }
        panel.orderFrontRegardless()
        store.documents.resume()
        if !isFloating { transition(to: visibleFrame, animated: animated) }
        interactionChanged.send()
    }

    func hide(animated: Bool = true) {
        guard isShown, !panelInteractionActive, !activeWindow.hasMarkedInput else { return }
        if !isEdge {
            window.performClose(nil)
            return
        }
        panelShown = false
        transition(to: isFloating ? panel.frame : hiddenFrame, animated: animated && !isFloating)
        interactionChanged.send()
    }

    private func finishHide() {
        guard !isShown, panel.isVisible else { return }
        revealAnchorY = nil
        let restore = interacted && NSApp.isActive && panel.isKeyWindow
        panel.orderOut(nil)
        if restore, let app = previousApplication, !app.isTerminated { app.activate(options: []) }
        interacted = false
    }

    private func hideFromRail() {
        hide()
    }

    func floatWindow(animated: Bool = true) {
        guard isEdge, !isFloating else { return }
        let screen = activeScreen ?? NSScreen.main ?? NSScreen.screens.first
        var frame = isShown && !isAnimating ? panel.frame : visibleFrame
        stopFlight()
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
        transition(to: frame, animated: animated && isShown, motion: .attachment)
        saveFloatingFrame(frame, screen: screen)
        if !isShown { show(on: screen, animated: false) }
    }

    func dock(to edge: DockEdge, on screen: NSScreen? = nil, animated: Bool = true,
              targetFrame: NSRect? = nil) {
        guard isEdge else { switchMode(to: .edge, edge: edge, animated: animated); return }
        clearPreview()
        guard let screen = screen ?? activeScreen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let floatingCenterY = isFloating ? panel.frame.midY : nil
        stopFlight()
        store.side = edge
        store.placement = .docked(edge: edge)
        setContentMinimumSize(WindowGeometry.minimumSize(floating: false, usable: screen.visibleFrame,
            presentation: store.selection.presentation))
        dockAnchor = nil
        revealAnchorY = targetFrame?.midY ?? floatingCenterY
        activeScreen = screen
        configureDocked(on: screen, animated: animated && isShown, targetFrame: targetFrame)
        if !isShown { show(on: screen, animated: animated) }
    }

    func resetWebHeight() { store.webSize = nil; store.webHeightRatio = nil }

    func beginMove(at point: NSPoint) {
        guard isEdge else { workspaceWindow.beginDrag(at: point); return }
        guard !resizing, !isMovingWindow else { return }
        // Anchor a drag under the pointer even if the panel is still sliding.
        if isAnimating {
            stopFlight()
            panelShown = true
        }
        dragPhase = isFloating ? .floating(start: point, frame: panel.frame)
            : .docked(start: point, frame: panel.frame, edge: dockedEdge)
    }

    func move(to point: NSPoint) {
        guard isEdge else { workspaceWindow.drag(to: point); return }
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
            // Keep the grab region mounted and preferences unchanged until
            // mouse-up, even when detaching halfway through a page transition.
            dragPhase = .floating(start: point, frame: panel.frame)
            updatePreview(at: point)
        case let .floating(start, frame):
            panel.setFrame(frame.offsetBy(dx: point.x - start.x, dy: point.y - start.y), display: true)
            updatePreview(at: point)
        }
    }

    func endMove(at point: NSPoint) {
        guard isEdge else { workspaceWindow.endDrag(); return }
        let phase = dragPhase
        dragPhase = .idle
        defer { clearPreview(); interactionChanged.send() }
        if case .docked = phase {
            if let screen = activeScreen { configureDocked(on: screen, animated: true) }
            return
        }
        guard case .floating = phase else { return }
        updatePreview(at: point)
        if let target = previewTarget {
            dock(to: target.edge, on: target.screen, targetFrame: target.frame)
            return
        }
        if let screen = WindowGeometry.screen(containing: point) ?? activeScreen ?? NSScreen.main {
            activeScreen = screen
            revealAnchorY = nil
            store.placement = .floating
            configureFloatingWorkspace(on: screen)
            saveFloatingFrame(panel.frame, screen: screen)
        }
    }

    private func updatePreview(at point: NSPoint) {
        guard let screen = WindowGeometry.screen(containing: point),
              let edge = WindowGeometry.dockTarget(frame: panel.frame, usable: screen.visibleFrame)
                ?? WindowGeometry.dockTarget(point: point, screen: screen.frame,
                                             usable: screen.visibleFrame) else {
            clearPreview(); return
        }
        let frame = dockedFrame(on: screen, edge: edge, anchorY: panel.frame.midY)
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
            surface.layer?.cornerRadius = PadStyle.panelRadius
            surface.layer?.masksToBounds = true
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

    private func configureFloatingWorkspace(on screen: NSScreen, restoring: Bool = false) {
        guard isEdge else { return }
        let page = store.selection.presentation
        let target = dockedFrame(on: screen, edge: store.side, anchorY: nil)
        let saved = restoring ? store.floatingWindow : nil
        var frame = saved?.frame ?? (restoring ? target : panel.frame)
        // Restore location from the floating rectangle, but resolve the size
        // from the selected page. Preserve legacy, unsized floating windows.
        if saved == nil || saved?.page != nil || store.size(for: page) != nil {
            let top = frame.maxY
            frame.size = target.size
            frame.origin.y = top - frame.height
        }
        stopFlight()
        setContentMinimumSize(WindowGeometry.minimumSize(floating: true, usable: screen.visibleFrame,
            presentation: page))
        apply(WindowGeometry.clampedFloatingFrame(frame, usable: screen.visibleFrame, presentation: page))
    }

    func setActionMenuPresented(_ presented: Bool) {
        isActionMenuPresented = presented
        if presented { workspaceWindow.sidebar.suspend() }
        else {
            DispatchQueue.main.async { [weak self] in self?.workspaceWindow.sidebar.resumeAfterInteraction() }
        }
        interactionChanged.send()
    }

    func windowDidEndSheet(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.interactionChanged.send()
        }
    }

    private func startResize(at point: NSPoint, widthOnly: Bool) -> Resize {
        if isAnimating {
            stopFlight()
            panelShown = true
            // A reveal may still be partly offscreen. Only correct its origin;
            // the pointer takes over the actual displayed size.
            if !isFloating, let screen = activeScreen {
                var frame = panel.frame
                let usable = screen.visibleFrame
                frame.origin.x = min(max(usable.minX, frame.minX), usable.maxX - frame.width)
                apply(frame)
            }
        }
        presentation.edgeTarget = nil
        if store.selection.presentation == .web { presentation.webTarget = nil }
        return Resize(point: point, frame: panel.frame, page: store.selection.presentation,
                      widthOnly: widthOnly, rightEdge: !isFloating && dockedEdge == .right)
    }

    func beginResize(at point: NSPoint, widthOnly: Bool = false) {
        guard isEdge, !resizing, !isMovingWindow else { return }
        resizeStart = startResize(at: point, widthOnly: widthOnly)
    }

    func resize(to point: NSPoint) {
        guard let start = resizeStart, let screen = activeScreen else { return }
        let usable = screen.visibleFrame
        let minimum = WindowGeometry.minimumSize(floating: isFloating, usable: usable, presentation: start.page)
        var frame = start.frame
        if !start.widthOnly, point.y != start.point.y {
            frame.size.height = min(start.frame.maxY - usable.minY, max(minimum.height,
                start.frame.height + start.point.y - point.y))
            frame.origin.y = start.frame.maxY - frame.height
        }
        let right = start.rightEdge
        let delta = (right ? -1 : 1) * (point.x - start.point.x)
        let available = right ? start.frame.maxX - usable.minX : usable.maxX - start.frame.minX
        frame.size.width = min(available, max(minimum.width, start.frame.width + delta))
        if right { frame.origin.x = start.frame.maxX - frame.width }
        apply(frame)
    }

    func endResize(at point: NSPoint) {
        guard let start = resizeStart else { return }
        resize(to: point)
        finishResize(start)
    }

    private func finishResize(_ start: Resize) {
        let frame = panel.frame
        let widthChanged = frame.width != start.frame.width
        let heightChanged = frame.height != start.frame.height
        if let screen = activeScreen, widthChanged || heightChanged {
            // Never turn the other axis of an interrupted flight or a
            // temporary screen clamp into the user's preferred dimension.
            store.rememberResize(width: widthChanged ? frame.width : nil,
                                 height: heightChanged ? frame.height : nil, for: start.page)
            if start.page != .today, heightChanged {
                store.setHeightRatio(Double(frame.height / screen.visibleFrame.height), for: start.page)
            }
            if !isFloating, heightChanged { dockAnchor = .init(frame: frame, usable: screen.visibleFrame) }
        }
        liveResize = nil
        resizeStart = nil
        layoutSelection(animate: true)
        if isFloating, widthChanged || heightChanged { saveFloatingFrame(panel.frame, screen: activeScreen) }
        interactionChanged.send()
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        beginLiveResize(pointerDown: NSEvent.pressedMouseButtons & 1 != 0)
    }

    func beginLiveResize(pointerDown: Bool) {
        guard pointerDown, isEdge, !resizing, !isMovingWindow, !applyingWorkspaceFrame else { return }
        liveResize = startResize(at: NSEvent.mouseLocation, widthOnly: false)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let start = liveResize else { return }
        finishResize(start)
    }

    private func saveFloatingFrame(_ frame: NSRect, screen: NSScreen?) {
        let state = FloatingWindowState(frame: frame, screenIdentifier: screen.flatMap(WindowGeometry.screenIdentifier),
                                        page: store.selection.presentation)
        if state != store.floatingWindow { store.floatingWindow = state }
    }

    private func setContentMinimumSize(_ size: NSSize) {
        guard panel.contentMinSize != size else { return }
        let wasApplying = applyingWorkspaceFrame
        applyingWorkspaceFrame = true
        panel.contentMinSize = size
        applyingWorkspaceFrame = wasApplying
    }

    private func handleDisplayChange() {
        guard isEdge else { workspaceWindow.fitToScreen(); return }
        // Changed screen bounds invalidate pointer coordinates and any
        // half-finished resize. Do not persist the system's temporary fit.
        liveResize = nil
        resizeStart = nil
        dragPhase = .idle
        clearPreview()
        dockAnchor = nil
        // The previous screen may have stopped delivering display-link ticks.
        stopFlight()
        if isFloating {
            guard let screen = WindowGeometry.restorationScreen(for: store.floatingWindow) else { return }
            activeScreen = screen
            configureFloatingWorkspace(on: screen)
        } else if let screen = activeScreen.flatMap({ current in NSScreen.screens.first(where: {
            WindowGeometry.screenIdentifier($0) == WindowGeometry.screenIdentifier(current) }) })
            ?? NSScreen.main ?? NSScreen.screens.first {
            configureDocked(on: screen)
        }
    }

    private func apply(_ frame: NSRect) {
        guard panel.frame != frame else { return }
        applyingWorkspaceFrame = true
        if frame.size == panel.frame.size { panel.setFrameOrigin(frame.origin) }
        else { panel.setFrame(frame, display: true) }
        applyingWorkspaceFrame = false
    }

    /// The real window frame is the source of truth, including on reversal. Only
    /// one display link owns it, and no old completion can order out a new reveal.
    private func transition(to frame: NSRect, animated: Bool, motion: PadMotion = .panel,
                            pageDuration: TimeInterval? = nil) {
        let remaining = flight.map { $0.remaining(at: CACurrentMediaTime()) }
        stopFlight()
        guard animated, !reduceMotion(), frame != panel.frame, let screen = activeScreen else {
            apply(frame)
            restoreMinimum()
            finishHide()
            return
        }
        let distance = abs(frame.minX - panel.frame.minX)
        let fraction = motion == .panel ? min(1, max(0.35, distance / max(frame.width, 1))) : 1
        var duration = motion.rawValue * fraction
        if let pageDuration { duration = pageDuration }
        else if let remaining, distance == 0 { duration = min(duration, remaining) }
        flight = PanelFlight(start: panel.frame, target: frame, startTime: CACurrentMediaTime(),
                             duration: duration, attachment: motion == .attachment)
        firstPageTick = pageDuration != nil
        // Use the screen link: an initially off-screen window can be occluded.
        let link = screen.displayLink(target: self, selector: #selector(step(_:)))
        displayLink = link
        link.add(to: .main, forMode: .common)
        settleIfIdle(link, after: duration)
    }

    private func settleIfIdle(_ link: CADisplayLink, after duration: TimeInterval) {
        // Display-link ticks can pause when the display goes idle. Settle once
        // at the deadline only if this exact transition still owns the panel.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak link] in
            guard let self, let link, link === self.displayLink else { return }
            if let remaining = self.flight?.remaining(at: CACurrentMediaTime()), remaining > 0.001 {
                self.settleIfIdle(link, after: remaining)
            } else {
                self.completeFlight()
            }
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        guard link === displayLink, let flight else { return }
        let time = CACurrentMediaTime()
        // Mounting a cold page can consume most of the interval before
        // the first tick. Start the visible motion at that tick instead.
        var sample = flight
        if firstPageTick {
            firstPageTick = false
            sample.startTime = max(sample.startTime, time - 1.0 / 90)
            self.flight = sample
        }
        if sample.remaining(at: time) <= 0 || reduceMotion() {
            completeFlight()
        } else {
            apply(sample.frame(at: time))
        }
    }

    private func restoreMinimum() {
        guard !isFloating, let screen = activeScreen else { return }
        setContentMinimumSize(WindowGeometry.minimumSize(floating: false, usable: screen.visibleFrame,
            presentation: store.selection.presentation))
    }

    private func completeFlight() {
        guard let flight else { return }
        stopFlight()
        apply(flight.target)
        restoreMinimum()
        finishHide()
        interactionChanged.send()
    }

    private func stopFlight() {
        displayLink?.invalidate()
        displayLink = nil
        flight = nil
    }
}

struct PanelFlight {
    let start: NSRect
    let target: NSRect
    var startTime: TimeInterval
    let duration: TimeInterval
    let attachment: Bool

    func remaining(at time: TimeInterval) -> TimeInterval { max(0, startTime + duration - time) }

    func frame(at time: TimeInterval) -> NSRect {
        guard duration > 0, time < startTime + duration else { return target }
        guard time > startTime else { return start }
        let t = min(1, max(0, (time - startTime) / duration))
        let progress = attachment ? t * t * (3 - 2 * t) : 1 - pow(1 - t, 2.25)
        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a == b ? a : (a + (b - a) * progress).rounded() }
        let x = lerp(start.minX, target.minX), y = lerp(start.minY, target.minY)
        return NSRect(x: x, y: y, width: lerp(start.maxX, target.maxX) - x,
                      height: lerp(start.maxY, target.maxY) - y)
    }
}
