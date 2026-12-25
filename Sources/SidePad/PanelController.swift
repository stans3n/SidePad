import AppKit
import Combine
import QuartzCore
import SwiftUI

final class SidePadPanel: NSPanel {
    var onInteraction: (() -> Void)?
    var onDismiss: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) {
        guard !hasMarkedInput else { return }
        if firstResponder is NSTextView { makeFirstResponder(nil) }
        else { onDismiss?() }
    }
    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) { onInteraction?() }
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
    private let reduceMotion: () -> Bool
    private var trackingMenus = Set<ObjectIdentifier>()
    private(set) var visibleFrame: NSRect = .zero
    private(set) var hiddenFrame: NSRect = .zero
    var isFloating: Bool { store.placement == .floating }
    var effectiveAutoHide: Bool { isEdge && store.autoHide && !isFloating }
    var needsEdgeMonitor: Bool { isEdge && !isFloating && (!panelShown || store.autoHide) }
    var isMovingWindow: Bool {
        if case .idle = dragPhase { return false }
        return true
    }
    var panelInteractionActive: Bool {
        isMovingWindow || workspaceWindow.isDragging || resizeStart != nil ||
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
    private var previousApplication: NSRunningApplication?
    private var interacted = false
    private var subscriptions = Set<AnyCancellable>()
    private var dragPhase: DragPhase = .idle
    private var preview: NSWindow?
    private var previewTarget: (screen: NSScreen, edge: DockEdge, frame: NSRect)?
    private var resizeStart: (point: NSPoint, frame: NSRect)?
    private var todayPreferredHeight: CGFloat?
    private var todayNeedsRefit = false
    private var applyingWorkspaceFrame = false
    private var adjustingScreenDuringFlight = false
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
            beginResize: { [weak self] in self?.beginResize(at: $0) },
            resize: { [weak self] in self?.resize(to: $0) },
            endResize: { [weak self] in self?.endResize(at: $0) },
            preferredTodayHeight: { [weak self] in self?.setTodayPreferredHeight($0) },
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
        panel.onInteraction = { [weak self] in
            guard let self else { return }
            if !self.isShown && self.isAnimating { self.show() }
            self.rememberForegroundApplication()
            self.interacted = true
        }
        panel.onDismiss = { [weak self] in self?.hide() }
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
        self.store.$draggedTaskID.dropFirst().sink { [weak self] id in
            if id == nil { DispatchQueue.main.async { self?.refitTodayIfNeeded() } }
        }.store(in: &subscriptions)
        self.store.$autoHide.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isEdge, !self.effectiveAutoHide, !self.isShown else { return }
                self.show(on: self.activeScreen, animated: true)
            }
        }.store(in: &subscriptions)
        self.store.$selection.removeDuplicates().dropFirst().sink { [weak self] selection in
            self?.workspaceWindow.sidebar.dismiss()
            self?.restoreWebsiteWhenShown = false
            self?.webContent.select(selection, store: self?.store)
            DispatchQueue.main.async {
                guard let self, self.store.selection == selection, let screen = self.activeScreen else { return }
                if self.isFloating { self.configureFloatingWorkspace(on: screen) }
                else { self.configureDocked(on: screen) }
            }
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
            DispatchQueue.main.async {
                guard let self, self.store.selection.presentation == .today,
                      let screen = self.activeScreen else { return }
                if self.isFloating { self.configureFloatingWorkspace(on: screen) }
                else { self.configureDocked(on: screen) }
            }
        }.store(in: &subscriptions)
        self.store.$webHeightRatio.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, !self.isFloating, self.store.selection.presentation == .web,
                      let screen = self.activeScreen else { return }
                self.configureDocked(on: screen)
            }
        }.store(in: &subscriptions)
        for publisher in [self.store.$tasksSize.eraseToAnyPublisher(),
                          self.store.$threadsSize.eraseToAnyPublisher(),
                          self.store.$webSize.eraseToAnyPublisher()] {
            publisher.dropFirst().sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, !self.panelInteractionActive, let screen = self.activeScreen else { return }
                    if self.isFloating { self.configureFloatingWorkspace(on: screen) }
                    else { self.configureDocked(on: screen) }
                }
            }.store(in: &subscriptions)
        }
        for publisher in [self.store.$todayHeightRatio.eraseToAnyPublisher(),
                          self.store.$threadsHeightRatio.eraseToAnyPublisher(),
                          self.store.$tasksHeightRatio.eraseToAnyPublisher()] {
            publisher.dropFirst().sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, !self.isFloating, let screen = self.activeScreen else { return }
                    self.configureDocked(on: screen)
                }
            }.store(in: &subscriptions)
        }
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
        adjustingScreenDuringFlight = false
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

    private func configureDocked(on screen: NSScreen, animated: Bool = false, targetFrame: NSRect? = nil) {
        guard isEdge else { return }
        activeScreen = screen
        setContentMinimumSize(WindowGeometry.minimumSize(floating: false, usable: screen.visibleFrame,
            presentation: store.selection.presentation))
        let frames = Self.frames(screen: screen.frame, usable: screen.visibleFrame, side: store.side,
            presentation: store.selection.presentation,
            webHeightRatio: store.heightRatio(for: store.selection.presentation),
            anchorY: revealAnchorY, savedSize: store.size(for: store.selection.presentation),
            todayHeight: todayPanelHeight)
        visibleFrame = targetFrame ?? frames.visible
        hiddenFrame = WindowGeometry.hiddenFrame(visibleFrame, screen: screen.frame, edge: store.side)
        // A content measurement during reveal should retarget the current flight,
        // never restart from the offscreen frame or persist a half-sized window.
        let target = isShown ? visibleFrame : hiddenFrame
        if flight?.target == target { return }
        transition(to: target, animated: animated || isAnimating, motion: animated ? .attachment : .panel)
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
        if isFloating { saveFloatingFrame(panel.frame, screen: activeScreen) }
        stopFlight()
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
        guard isEdge else { workspaceWindow.beginDrag(at: point); return }
        // Anchor a drag under the pointer even if the panel is still sliding.
        // A short drag returns to visibleFrame on release.
        if isAnimating {
            stopFlight()
            panelShown = true
        }
        dragPhase = isFloating ? .floating(start: point, frame: panel.frame)
            : .docked(start: point, frame: panel.frame, edge: store.side)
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
        guard isEdge else { workspaceWindow.endDrag(); return }
        defer { dragPhase = .idle; clearPreview(); refitTodayIfNeeded(); interactionChanged.send() }
        if case .docked = dragPhase {
            transition(to: visibleFrame, animated: true, motion: .attachment)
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

    private func configureFloatingWorkspace(on screen: NSScreen) {
        guard isEdge else { return }
        let presentation = store.selection.presentation
        setContentMinimumSize(WindowGeometry.minimumSize(floating: true, usable: screen.visibleFrame,
            presentation: presentation))
        var frame = panel.frame
        frame.size = preferredSize(for: presentation, usable: screen.visibleFrame)
        frame.origin.y = panel.frame.maxY - frame.height
        frame = WindowGeometry.clampedFloatingFrame(frame, usable: screen.visibleFrame,
            presentation: presentation)
        guard abs(frame.width - panel.frame.width) > 1 || abs(frame.height - panel.frame.height) > 1 else { return }
        stopFlight()
        apply(frame)
        saveFloatingFrame(frame, screen: screen)
    }

    private func setTodayPreferredHeight(_ contentHeight: CGFloat) {
        guard contentHeight.isFinite, contentHeight > 0 else { return }
        let preferred = contentHeight + HeaderMetrics.todayHeight
        guard abs((todayPreferredHeight ?? 0) - preferred) > 1 else { return }
        todayPreferredHeight = preferred
        todayNeedsRefit = true
        refitTodayIfNeeded()
    }

    private func refitTodayIfNeeded() {
        guard isEdge, todayNeedsRefit, store.selection == .today, !panelInteractionActive,
              let screen = activeScreen else { return }
        todayNeedsRefit = false
        if isFloating { configureFloatingWorkspace(on: screen) }
        else { configureDocked(on: screen) }
    }

    private var todayPanelHeight: CGFloat {
        max(todayPreferredHeight ?? 280, RailMetrics.requiredHeight(websiteCount: store.webItems.count))
    }

    func setActionMenuPresented(_ presented: Bool) {
        isActionMenuPresented = presented
        if presented { workspaceWindow.sidebar.suspend() }
        else {
            refitTodayIfNeeded()
            DispatchQueue.main.async { [weak self] in self?.workspaceWindow.sidebar.resumeAfterInteraction() }
        }
        interactionChanged.send()
    }

    func windowDidEndSheet(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.refitTodayIfNeeded()
            self?.interactionChanged.send()
        }
    }

    func beginResize(at point: NSPoint) {
        settleForResize()
        resizeStart = (point, panel.frame)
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
        resize(to: point)
        resizeStart = nil
        defer { refitTodayIfNeeded(); interactionChanged.send() }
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
        guard store.selection.presentation == .today, !applyingWorkspaceFrame, !isAnimating else { return frameSize }
        return NSSize(width: frameSize.width, height: panel.frame.height)
    }

    private func saveFloatingFrame(_ frame: NSRect, screen: NSScreen?) {
        let state = FloatingWindowState(frame: frame, screenIdentifier: screen.flatMap(WindowGeometry.screenIdentifier))
        if state != store.floatingWindow { store.floatingWindow = state }
    }

    private func setContentMinimumSize(_ size: NSSize) {
        guard panel.contentMinSize != size else { return }
        let wasApplying = applyingWorkspaceFrame
        applyingWorkspaceFrame = true
        panel.contentMinSize = size
        applyingWorkspaceFrame = wasApplying
    }

    private func settleForResize() {
        guard let flight else { return }
        stopFlight()
        panelShown = true
        apply(isFloating ? flight.target : visibleFrame)
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        beginLiveResize(pointerDown: NSEvent.pressedMouseButtons & 1 != 0)
    }

    func beginLiveResize(pointerDown: Bool) {
        // AppKit can also issue live-resize notifications while fitting a
        // moving window to a screen. Cancelling here strands a reversing
        // reveal at the intermediate frame supplied by the window server.
        adjustingScreenDuringFlight = isAnimating && !pointerDown
        if !adjustingScreenDuringFlight { settleForResize() }
    }

    func windowDidResize(_ notification: Notification) {
        guard !panel.inLiveResize, !adjustingScreenDuringFlight else { return }
        persistResize()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard isEdge else { return }
        if adjustingScreenDuringFlight {
            adjustingScreenDuringFlight = false
            if !isAnimating && !isFloating && !isMovingWindow && resizeStart == nil {
                apply(isShown ? visibleFrame : hiddenFrame)
            }
        } else {
            persistResize()
        }
        refitTodayIfNeeded()
        interactionChanged.send()
    }

    private func persistResize() {
        guard isEdge, isShown, resizeStart == nil, !isMovingWindow, !isAnimating, !applyingWorkspaceFrame else { return }
        if isFloating { saveFloatingFrame(panel.frame, screen: panel.screen ?? activeScreen) }
        store.setSize(panel.frame.size, for: store.selection.presentation)
        if store.selection == .today, let screen = activeScreen {
            if isFloating { configureFloatingWorkspace(on: screen) }
            else { configureDocked(on: screen) }
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard isEdge, isFloating, !isMovingWindow, !isAnimating, !applyingWorkspaceFrame,
              resizeStart == nil, !panel.inLiveResize else { return }
        saveFloatingFrame(panel.frame, screen: panel.screen ?? activeScreen)
    }

    private func handleDisplayChange() {
        guard isEdge else { workspaceWindow.fitToScreen(); return }
        // The previous screen may have stopped delivering display-link ticks.
        stopFlight()
        if isFloating {
            guard let screen = WindowGeometry.restorationScreen(for: store.floatingWindow) else { return }
            activeScreen = screen
            setContentMinimumSize(WindowGeometry.minimumSize(floating: true, usable: screen.visibleFrame,
                presentation: store.selection.presentation))
            let frame = WindowGeometry.clampedFloatingFrame(panel.frame, usable: screen.visibleFrame,
                presentation: store.selection.presentation)
            applyingWorkspaceFrame = true
            panel.setFrame(frame, display: true)
            applyingWorkspaceFrame = false
            saveFloatingFrame(frame, screen: screen)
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
    private func transition(to frame: NSRect, animated: Bool, motion: PadMotion = .panel) {
        let remaining = flight.map { $0.remaining(at: CACurrentMediaTime()) }
        stopFlight()
        guard animated, !reduceMotion(), frame != panel.frame, let screen = activeScreen else {
            apply(frame)
            finishHide()
            return
        }
        let distance = abs(frame.minX - panel.frame.minX)
        let fraction = motion == .panel ? min(1, max(0.35, distance / max(frame.width, 1))) : 1
        var duration = motion.rawValue * fraction
        if let remaining, distance == 0 { duration = min(duration, remaining) }
        flight = PanelFlight(start: panel.frame, target: frame, startTime: CACurrentMediaTime(),
                             duration: duration, attachment: motion == .attachment)
        // Use the screen link: an initially off-screen window can be occluded.
        let link = screen.displayLink(target: self, selector: #selector(step(_:)))
        displayLink = link
        link.add(to: .main, forMode: .common)
        // Display-link ticks can pause when the display goes idle. Settle once
        // at the deadline only if this exact transition still owns the panel.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak link] in
            guard let self, let link, link === self.displayLink else { return }
            self.completeFlight()
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        guard link === displayLink, let flight else { return }
        let time = CACurrentMediaTime()
        if flight.remaining(at: time) <= 0 || reduceMotion() {
            completeFlight()
        } else {
            apply(flight.frame(at: time))
        }
    }

    private func completeFlight() {
        guard let flight else { return }
        stopFlight()
        apply(flight.target)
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
    let startTime: TimeInterval
    let duration: TimeInterval
    let attachment: Bool

    func remaining(at time: TimeInterval) -> TimeInterval { max(0, startTime + duration - time) }

    func frame(at time: TimeInterval) -> NSRect {
        guard duration > 0, time < startTime + duration else { return target }
        let t = min(1, max(0, (time - startTime) / duration))
        let progress = attachment ? t * t * (3 - 2 * t) : 1 - pow(1 - t, 3)
        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * progress).rounded() }
        return NSRect(x: lerp(start.minX, target.minX), y: lerp(start.minY, target.minY),
                      width: lerp(start.width, target.width), height: lerp(start.height, target.height))
    }
}
