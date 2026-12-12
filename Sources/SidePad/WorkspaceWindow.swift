import AppKit

/// The titled container has ordinary AppKit sizing, closing and Spaces behavior.
/// The controller only has a mount point. The one SwiftUI tree travels with the user.
@MainActor
final class WorkspaceWindow: NSObject, NSWindowDelegate {
    let window = DesktopWindow(contentRect: .zero,
                          styleMask: [.titled, .resizable, .miniaturizable, .closable, .fullSizeContentView],
                          backing: .buffered, defer: true)
    let mount = NSView()
    private(set) lazy var sidebar = DesktopSidebar(window: window, presentation: preferences)
    let undo = UndoManager()
    private let preferences: WindowPresentation
    private var adjusting = false
    private var dragStart: (NSPoint, NSRect)?
    private(set) var changingFullScreen = false
    var didChangeFullScreen: (() -> Void)?
    var shouldClose: (() -> Bool)?
    var isDragging: Bool { dragStart != nil }

    init(preferences: WindowPresentation) {
        self.preferences = preferences
        super.init()
        window.title = "SidePad"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .controlBackgroundColor
        window.isOpaque = true
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentView = mount
        window.delegate = self
        sidebar.layout()
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { undo }

    static func restoredFrame(_ frame: NSRect?, in usable: NSRect) -> NSRect {
        let initial = NSRect(x: usable.midX - 450, y: usable.midY - 360, width: 900, height: 720)
        let rect = frame.flatMap { candidate -> NSRect? in
            guard candidate.minX.isFinite, candidate.minY.isFinite,
                  candidate.width.isFinite, candidate.height.isFinite, !candidate.isEmpty else { return nil }
            return candidate
        } ?? initial
        let width = min(usable.width, max(540, rect.width))
        let height = min(usable.height, max(440, rect.height))
        let x = rect.intersects(usable) ? rect.minX : usable.midX - width / 2
        let y = rect.intersects(usable) ? rect.minY : usable.midY - height / 2
        return NSRect(x: min(usable.maxX - width, max(usable.minX, x)),
                      y: min(usable.maxY - height, max(usable.minY, y)),
                      width: width, height: height).integral
    }

    func fitToScreen(preferred: NSScreen? = nil) {
        guard !changingFullScreen, !window.styleMask.contains(.fullScreen),
              let screen = preferred ?? WindowGeometry.restorationScreen(for: preferences.windowFrame) else { return }
        let usable = screen.visibleFrame
        adjusting = true
        defer { adjusting = false }
        window.minSize = NSSize(width: min(540, usable.width), height: min(440, usable.height))
        let target = Self.restoredFrame(preferences.windowFrame?.frame, in: usable)
        if window.frame != target { window.setFrame(target, display: window.isVisible) }
    }

    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        sidebar.layout()
    }

    func rememberFrame() {
        guard !adjusting, !changingFullScreen, !window.styleMask.contains(.fullScreen),
              window.isVisible, !window.isMiniaturized, !window.inLiveResize, !isDragging else { return }
        preferences.windowFrame = FloatingWindowState(frame: window.frame,
            screenIdentifier: window.screen.flatMap(WindowGeometry.screenIdentifier))
    }

    func beginDrag(at point: NSPoint) {
        guard !window.styleMask.contains(.fullScreen), !changingFullScreen else { return }
        dragStart = (point, window.frame)
    }
    func drag(to point: NSPoint) {
        guard let (origin, frame) = dragStart else { return }
        let moved = frame.offsetBy(dx: point.x - origin.x, dy: point.y - origin.y)
        let screen = WindowGeometry.screen(containing: point)
        window.setFrameOrigin(window.constrainFrameRect(moved, to: screen).origin)
    }
    func endDrag() { dragStart = nil; rememberFrame() }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !sender.hasMarkedInput else { NSSound.beep(); return false }
        guard shouldClose?() != false else { return false }
        rememberFrame()
        return true
    }
    func windowDidEndLiveResize(_ notification: Notification) { rememberFrame() }
    func windowDidMove(_ notification: Notification) { rememberFrame() }
    func windowDidResize(_ notification: Notification) {
        sidebar.layout()
        rememberFrame()
    }
    func windowDidBecomeKey(_ notification: Notification) { sidebar.layout() }
    func windowDidResignKey(_ notification: Notification) {
        sidebar.suspend()
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.window.isKeyWindow, !self.sidebar.interactionActive() else { return }
            self.sidebar.dismiss()
        }
    }
    func windowWillClose(_ notification: Notification) { sidebar.dismiss() }
    func windowWillStartLiveResize(_ notification: Notification) { sidebar.dismiss() }
    func windowWillEnterFullScreen(_ notification: Notification) {
        rememberFrame()
        sidebar.dismiss()
        changingFullScreen = true
    }
    func windowWillExitFullScreen(_ notification: Notification) { changingFullScreen = true }
    func windowDidEnterFullScreen(_ notification: Notification) { finishFullScreen() }
    func windowDidExitFullScreen(_ notification: Notification) { finishFullScreen() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { finishFullScreen() }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { changingFullScreen = false }
    private func finishFullScreen() {
        changingFullScreen = false
        sidebar.layout()
        DispatchQueue.main.async { [weak self] in self?.didChangeFullScreen?() }
    }
}

extension NSWindow {
    var hasMarkedInput: Bool {
        (firstResponder as? NSTextInputClient)?.hasMarkedText() == true
    }
}

/// Field editors belong to their window. Restore their control instead of
/// moving the editor itself. A document NSTextView stays in the hosted tree.
@MainActor
struct WorkspaceFocus {
    private weak var target: NSView?
    private let documentID: String?
    private let selection: [NSValue]?
    private let scrollOrigin: NSPoint?

    init(_ source: NSWindow) {
        let responder = source.firstResponder as? NSView
        let text = responder as? NSTextView
        target = text?.isFieldEditor == true ? text?.delegate as? NSView : responder
        documentID = (text as? MarkdownTextView)?.documentID
        selection = text?.selectedRanges
        scrollOrigin = text?.enclosingScrollView?.contentView.bounds.origin
    }

    func restore(in destination: NSWindow, respectingCurrentEditor: Bool = false) {
        if respectingCurrentEditor, let editor = destination.firstResponder as? NSTextView,
           editor !== target, editor.delegate as? NSView !== target { return }
        guard let target, target.window === destination, !target.isHiddenOrHasHiddenAncestor,
              !destination.hasMarkedInput, (target as? MarkdownTextView)?.documentID == documentID,
              (target as? NSTextView)?.hasMarkedText() != true,
              destination.makeFirstResponder(target),
              let text = destination.firstResponder as? NSTextView, !text.hasMarkedText(),
              let selection, selection.allSatisfy({ NSMaxRange($0.rangeValue) <= text.string.utf16.count }) else { return }
        text.selectedRanges = selection
        if let origin = scrollOrigin, let scroll = text.enclosingScrollView {
            let clip = scroll.contentView
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
            scroll.reflectScrolledClipView(clip)
        }
    }
}
