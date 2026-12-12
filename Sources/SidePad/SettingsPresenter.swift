import AppKit
import SwiftUI

extension EnvironmentValues {
    @Entry var workspaceCovered = false
}

/// One transient presentation. Keep the settings host alive during a transfer,
/// and release it on dismissal so an unsent secret cannot survive reopening.
@MainActor
final class SettingsPresenter: NSObject, ObservableObject, NSWindowDelegate {
    let navigation = SettingsNavigation()
    @Published private(set) var isOpen = false
    private(set) var window: NSWindow?
    private(set) var host: NSView?
    weak var owner: PanelController?
    private var returnFocus: WorkspaceFocus?
    private var movingFocus: WorkspaceFocus?
    private var inline: Bool { owner?.presentation.mode == .window }
    var busy: Bool { window?.attachedSheet != nil || window?.inLiveResize == true }
    var composing: Bool { isOpen && window?.hasMarkedInput == true }

    func show(_ page: SettingsNavigation.Page? = nil) {
        guard let owner, !busy, !composing, !owner.activeWindow.hasMarkedInput,
              NSApp.modalWindow == nil, !owner.panelInteractionActive else { NSSound.beep(); return }
        if !isOpen && inline && !owner.store.documents.flushAll() { return }
        owner.workspaceWindow.sidebar.dismiss()
        if let page { navigation.page = page }
        if !isOpen {
            if inline { captureWorkspaceFocus() }
            let view = SettingsView(store: owner.store, aiSettings: owner.aiSettings,
                attachments: owner.attachments, navigation: navigation, presentation: owner.presentation,
                back: { [weak self] in self?.dismiss() })
            let hosting = FirstMouseHostingView(rootView: view.environmentObject(owner.presentation))
            hosting.sizingOptions = []
            hosting.autoresizingMask = [.width, .height]
            host = hosting
            isOpen = true
        }
        present()
    }

    private func captureWorkspaceFocus() {
        guard let owner else { return }
        returnFocus = WorkspaceFocus(owner.activeWindow)
        owner.activeWindow.makeFirstResponder(nil)
    }

    private func present() {
        guard let owner, let host else { return }
        if inline {
            window?.orderOut(nil)
            owner.workspaceWindow.show()
            owner.workspaceRoot.layoutSubtreeIfNeeded()
        } else {
            if window == nil {
                let dialog = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
                    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                    backing: .buffered, defer: false)
                dialog.title = tr("SidePad Settings")
                dialog.titleVisibility = .hidden
                dialog.titlebarAppearsTransparent = true
                dialog.titlebarSeparatorStyle = .none
                dialog.tabbingMode = .disallowed
                dialog.collectionBehavior = [.fullScreenNone]
                dialog.isReleasedWhenClosed = false
                dialog.minSize = NSSize(width: 480, height: 400)
                dialog.delegate = self
                dialog.center()
                window = dialog
            }
            if let mount = window?.contentView { Self.mount(host, in: mount) }
            if window?.isMiniaturized == true { window?.deminiaturize(nil) }
            window?.makeKeyAndOrderFront(nil)
        }
    }

    static func mount(_ host: NSView, in parent: NSView) {
        if host.superview !== parent { parent.addSubview(host) }
        host.frame = parent.bounds
    }

    func willTransfer(to mode: WorkspaceMode) {
        guard isOpen, let owner else { return }
        movingFocus = host?.window.map(WorkspaceFocus.init)
        if mode == .window {
            captureWorkspaceFocus()
            window?.orderOut(nil)
        } else { owner.window.makeFirstResponder(nil) }
        host?.removeFromSuperview()
    }

    func didTransfer() {
        guard isOpen, let owner else { return }
        if !inline { restoreWorkspaceFocus(in: owner) }
        present()
        if let target = host?.window { movingFocus?.restore(in: target) }
        movingFocus = nil
    }

    private func restoreWorkspaceFocus(in owner: PanelController) {
        owner.workspaceRoot.layoutSubtreeIfNeeded()
        returnFocus?.restore(in: owner.activeWindow)
        returnFocus = nil
    }

    @discardableResult
    func dismiss() -> Bool {
        guard isOpen, let owner else { return true }
        guard !busy, !composing, !owner.activeWindow.hasMarkedInput,
              owner.activeWindow.attachedSheet == nil, NSApp.modalWindow == nil else { NSSound.beep(); return false }
        host?.window?.makeFirstResponder(nil)
        host?.removeFromSuperview()
        host = nil
        isOpen = false
        window?.orderOut(nil)
        if inline { restoreWorkspaceFocus(in: owner) }
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { dismiss() }
}

struct SettingsSlot: NSViewRepresentable {
    let host: NSView
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) { SettingsPresenter.mount(host, in: nsView) }
}
