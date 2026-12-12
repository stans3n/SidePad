import AppKit
import SwiftUI

@main
@MainActor
final class SidePadApp: NSObject, NSApplicationDelegate {
    private var controller: PanelController?
    private var monitor: EdgeTriggerMonitor?
    private let settingsNavigation = SettingsNavigation()
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?

    static func main() {
        let app = NSApplication.shared
        let delegate = SidePadApp()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Native responder-chain commands are necessary for WebKit editing shortcuts.
        let menu = NSMenu(title: "Side Pad")
        let appMenu = NSMenu(title: "Side Pad")
        let settings = appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide SidePad", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)),
                        keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Side Pad", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem(title: "Side Pad", action: nil, keyEquivalent: "")
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"),
                                     ("Copy", "copy:", "c"), ("Paste", "paste:", "v"),
                                     ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = edit
        menu.addItem(editItem)
        let windows = NSMenu(title: "Window")
        windows.addItem(withTitle: "Show SidePad", action: #selector(showWorkspace), keyEquivalent: "0").target = self
        let toggle = windows.addItem(withTitle: "Switch Window / Edge Mode", action: #selector(switchMode), keyEquivalent: "e")
        toggle.target = self
        toggle.keyEquivalentModifierMask = [.command, .option]
        windows.addItem(.separator())
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windows.addItem(withTitle: "Close", action: #selector(closeWindow), keyEquivalent: "w").target = self
        let windowItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        windowItem.submenu = windows
        menu.addItem(windowItem)
        NSApp.windowsMenu = windows
        NSApp.mainMenu = menu
        let isDemo = Bundle.main.object(forInfoDictionaryKey: "SidePadDemo") as? Bool == true
        // Optional per-demo appearance supports visual QA without changing macOS settings.
        if isDemo, let appearance = Bundle.main.object(forInfoDictionaryKey: "SidePadDemoAppearance") as? String {
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        let controller = isDemo ? ThreadsDemo.makeController() : PanelController(launchApplication: true)
        self.controller = controller
        if isDemo {
            controller.activateMode = { mode in
                NSApp.setActivationPolicy(mode == .window ? .regular : .accessory)
                if mode == .window { NSApp.activate() }
            }
            if controller.presentation.launchMode(existingWorkspace: true) == .window {
                controller.switchMode(to: .window, animated: false)
            }
        }
        controller.store.documents.projectAvailable = { [weak threads = controller.threads] id in
            guard let threads, !threads.isReadOnly, threads.threads.contains(where: { $0.id == id }) else { return false }
            let file = threads.fileURL(for: id)
            return (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        controller.store.documents.start()
        controller.attachments.cleanupIfDue()
        monitor = EdgeTriggerMonitor(controller: controller)
        monitor?.start()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let icon = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Side Pad")
            icon?.isTemplate = true
            button.image = icon
            button.toolTip = "Side Pad"
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
        if isDemo { controller.show(animated: false) }
        NSLog("Side Pad started")
    }

    @objc private func statusItemClicked() {
        guard let controller else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            guard let button = statusItem?.button else { return }
            let menu = NSMenu(title: "Side Pad")
            menu.autoenablesItems = false
            func add(_ title: String, _ action: Selector, checked: Bool = false) {
                let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
                item.target = self
                item.state = checked ? .on : .off
            }
            add(controller.isShown ? "Hide Side Pad" : "Show Side Pad", #selector(togglePanel))
            let inWindow = controller.presentation.mode == .window
            add(inWindow ? "Attach to Screen Edge" : "Expand into Window", #selector(switchMode))
            menu.addItem(.separator())
            add("Today", #selector(openToday), checked: controller.store.selection == .today)
            add("Tasks", #selector(openTasks), checked: controller.store.selection == .tasks)
            add("Threads", #selector(openThreads), checked: controller.store.selection == .threads)
            add("ChatGPT", #selector(openChatGPT), checked: controller.store.selection == .web(WebItem.chatGPTID))
            menu.addItem(.separator())
            let dockLeft = menu.addItem(withTitle: "Dock to Left", action: #selector(dockLeft), keyEquivalent: "")
            dockLeft.target = self
            dockLeft.isEnabled = inWindow || controller.store.placement != .docked(edge: .left)
            let dockRight = menu.addItem(withTitle: "Dock to Right", action: #selector(dockRight), keyEquivalent: "")
            dockRight.target = self
            dockRight.isEnabled = inWindow || controller.store.placement != .docked(edge: .right)
            if !inWindow {
                let float = menu.addItem(withTitle: "Float Panel", action: #selector(floatWindow), keyEquivalent: "")
                float.target = self
                float.isEnabled = !controller.isFloating
                menu.addItem(.separator())
                add("Always on Top", #selector(toggleTop), checked: controller.presentation.alwaysOnTop)
                if !controller.isFloating {
                    add("Pin", #selector(pinPanel), checked: !controller.store.autoHide)
                    add("Auto Hide", #selector(autoHidePanel), checked: controller.store.autoHide)
                }
            }
            menu.addItem(.separator())
            add("Settings…", #selector(showSettings))
            add("Quit Side Pad", #selector(quitSidePad))
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY - 2), in: button)
        } else {
            togglePanel()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWorkspace()
        return true
    }

    @objc private func showWorkspace() {
        if controller?.presentation.mode == .window { NSApp.activate() }
        controller?.show(on: statusItem?.button?.window?.screen)
    }

    @objc private func togglePanel() {
        if controller?.isShown == true { controller?.hide() } else { showWorkspace() }
    }
    @objc private func switchMode() { controller?.toggleMode() }
    @objc private func toggleTop() { controller?.presentation.alwaysOnTop.toggle() }
    @objc private func closeWindow() {
        if NSApp.keyWindow === controller?.panel { controller?.hide() }
        else { NSApp.keyWindow?.performClose(nil) }
    }
    @objc private func openToday() { select(.today) }
    @objc private func openTasks() { select(.tasks) }
    @objc private func openThreads() { select(.threads) }
    @objc private func openChatGPT() { select(.web(WebItem.chatGPTID)) }
    @objc private func dockLeft() { controller?.dock(to: .left) }
    @objc private func dockRight() { controller?.dock(to: .right) }
    @objc private func floatWindow() { controller?.floatWindow() }
    @objc private func pinPanel() { controller?.store.autoHide = false }
    @objc private func autoHidePanel() { controller?.store.autoHide = true }
    @objc private func quitSidePad() { NSApp.terminate(nil) }

    private func select(_ selection: WorkspaceSelection) {
        guard let controller else { return }
        if controller.store.selection == selection, case .web = selection {
            controller.webContent.select(selection, store: controller.store)
        } else { controller.store.navigate(to: selection, composing: controller.activeWindow.hasMarkedInput) }
        showWorkspace()
    }

    @objc private func showNotionSettings() {
        settingsNavigation.page = .notion
        showSettings()
    }

    @objc private func showAISettings() {
        settingsNavigation.page = .ai
        showSettings()
    }

    @objc private func showSettings() {
        guard let controller else { return }
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "SidePad Settings"
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 480, height: 400)
            window.contentView = NSHostingView(rootView: SettingsView(store: controller.store, aiSettings: controller.aiSettings,
                attachments: controller.attachments, navigation: settingsNavigation)
                .environmentObject(controller.presentation))
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.store.documents.stop()
        controller?.threadsCoordinator.cancel()
        controller?.aiSettings.cancelTest()
        monitor?.stop()
        NSLog("Side Pad stopped")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let controller else { return .terminateNow }
        if NSApp.keyWindow?.hasMarkedInput == true {
            NSSound.beep()
            return .terminateCancel
        }
        if !controller.store.documents.flushAll() {
            let alert = NSAlert()
            alert.messageText = "A notebook could not be saved"
            alert.informativeText = "Keep editing to copy the draft or retry the save. Quitting now will lose unsaved notebook changes."
            alert.addButton(withTitle: "Keep Editing")
            alert.addButton(withTitle: "Quit Without Saving")
            if alert.runModal() != .alertSecondButtonReturn { return .terminateCancel }
        }
        if let checkpoint = controller.threadsViewState.checkpoint, checkpoint.isDirty {
            let alert = NSAlert()
            alert.messageText = "Discard the unsaved checkpoint for \(checkpoint.thread.title)?"
            alert.informativeText = "Choose Keep Editing to save the checkpoint before quitting."
            alert.addButton(withTitle: "Keep Editing")
            alert.addButton(withTitle: "Discard Checkpoint")
            guard alert.runModal() == .alertSecondButtonReturn else {
                controller.threadsViewState.open(checkpoint.thread.id, coordinator: controller.threadsCoordinator)
                select(.threads)
                return .terminateCancel
            }
            controller.threadsViewState.checkpoint = nil
        }
        guard !controller.threadsViewState.drafts.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Save your Thread drafts before quitting?"
        alert.informativeText = "Unsaved context is kept while you switch workspaces. Save it to Markdown to keep it after quitting."
        alert.addButton(withTitle: "Save All")
        alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Discard Drafts")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            do {
                for id in Array(controller.threadsViewState.drafts.keys) {
                    controller.threadsViewState.open(id, coordinator: controller.threadsCoordinator)
                    try controller.threadsViewState.save(id, in: controller.threads)
                }
                return .terminateNow
            } catch {
                controller.threadsViewState.errorMessage = error.localizedDescription
                select(.threads)
                return .terminateCancel
            }
        case .alertThirdButtonReturn: return .terminateNow
        default: return .terminateCancel
        }
    }
}
