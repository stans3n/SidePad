import AppKit
import SwiftUI

@main
@MainActor
final class SidePadApp: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var controller: PanelController?
    private var monitor: EdgeTriggerMonitor?
    private var statusItem: NSStatusItem?

    static func statusIcon() -> NSImage? {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
        for name in ["SidePadTemplate", "SidePadTemplate@2x"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "png"),
               let data = try? Data(contentsOf: url), let bitmap = NSBitmapImageRep(data: data) {
                bitmap.size = size
                image.addRepresentation(bitmap)
            }
        }
        guard !image.representations.isEmpty else {
            return NSImage(systemSymbolName: "doc", accessibilityDescription: "SidePad")
        }
        image.isTemplate = true
        return image
    }

    static func main() {
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-resources"]) {
            guard let url = SidePadResources.url("zh-Hans", extension: "json"),
                  Localization.chinese["Settings"] == "设置", (try? AIResources.systemPrompt()) != nil else {
                exit(EXIT_FAILURE)
            }
            if Bundle.main.bundleURL.pathExtension == "app" {
                guard Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String == "SidePad.icns",
                      let resources = Bundle.main.resourceURL, let mark = statusIcon(), mark.isTemplate,
                      Set(mark.representations.map(\.pixelsWide)) == [18, 36] else { exit(EXIT_FAILURE) }
                for (file, size) in [("SidePad.icns", 1024), ("SidePadTemplate.png", 18), ("SidePadTemplate@2x.png", 36)] {
                    let asset = resources.appendingPathComponent(file)
                    guard let image = NSImage(contentsOf: asset), image.isValid,
                          image.representations.contains(where: { $0.pixelsWide == size && $0.pixelsHigh == size }) else {
                        print("Invalid icon at \(asset.path)")
                        exit(EXIT_FAILURE)
                    }
                }
                print("Icons verified at \(resources.path)")
            }
            print("Resources verified at \(url.path)")
            return
        }
        let app = NSApplication.shared
        let delegate = SidePadApp()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private func installMenus() {
        // Native responder-chain commands are necessary for WebKit editing shortcuts.
        let menu = NSMenu(title: "SidePad")
        let appMenu = NSMenu(title: "SidePad")
        appMenu.addItem(withTitle: tr("About SidePad"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = appMenu.addItem(withTitle: tr("Settings…"), action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("Hide SidePad"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: tr("Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)),
                        keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: tr("Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("Quit SidePad"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem(title: "SidePad", action: nil, keyEquivalent: "")
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let file = NSMenu(title: tr("File"))
        for kind in CreationKind.allCases {
            let item = file.addItem(withTitle: kind.title, action: #selector(createItem(_:)), keyEquivalent: "n")
            item.keyEquivalentModifierMask = kind == .task ? .command : [.option, .command]
            item.target = self
            item.representedObject = kind
            item.image = kind.symbol
        }
        let fileItem = NSMenuItem(title: tr("File"), action: nil, keyEquivalent: "")
        fileItem.submenu = file
        menu.addItem(fileItem)
        let edit = NSMenu(title: tr("Edit"))
        for (title, action, key) in [(tr("Undo"), "undo:", "z"), (tr("Redo"), "redo:", "Z"), (tr("Cut"), "cut:", "x"),
                                     (tr("Copy"), "copy:", "c"), (tr("Paste"), "paste:", "v"),
                                     (tr("Select All"), "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let editItem = NSMenuItem(title: tr("Edit"), action: nil, keyEquivalent: "")
        editItem.submenu = edit
        menu.addItem(editItem)
        let view = NSMenu(title: tr("View"))
        let sidebar = view.addItem(withTitle: sidebarTitle, action: #selector(toggleSidebar), keyEquivalent: "s")
        sidebar.keyEquivalentModifierMask = [.command, .control]
        sidebar.target = self
        let web = view.addItem(withTitle: tr("Website controls"), action: #selector(websiteControls), keyEquivalent: "w")
        web.keyEquivalentModifierMask = [.command, .control]
        web.target = self
        let viewItem = NSMenuItem(title: tr("View"), action: nil, keyEquivalent: "")
        viewItem.submenu = view
        menu.addItem(viewItem)
        let windows = NSMenu(title: tr("Window"))
        windows.addItem(withTitle: tr("Show SidePad"), action: #selector(showWorkspace), keyEquivalent: "0").target = self
        let toggle = windows.addItem(withTitle: tr("Switch Window / Edge Mode"), action: #selector(switchMode), keyEquivalent: "e")
        toggle.target = self
        toggle.keyEquivalentModifierMask = [.command, .option]
        windows.addItem(.separator())
        windows.addItem(withTitle: tr("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: tr("Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windows.addItem(withTitle: tr("Close"), action: #selector(closeWindow), keyEquivalent: "w").target = self
        let windowItem = NSMenuItem(title: tr("Window"), action: nil, keyEquivalent: "")
        windowItem.submenu = windows
        menu.addItem(windowItem)
        NSApp.windowsMenu = windows
        NSApp.mainMenu = menu
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenus()
        Localization.shared.didChange = { [weak self] in
            self?.installMenus()
            self?.controller?.updateTitles()
            if let controller = self?.controller {
                controller.workspaceWindow.sidebar.updateLabel(expanded: controller.presentation.sidebarExpanded)
            }
            self?.statusItem?.button?.toolTip = tr("SidePad status menu")
            self?.statusItem?.button?.setAccessibilityLabel(tr("SidePad status menu"))
        }
        NotificationCenter.default.addObserver(self, selector: #selector(localeChanged),
            name: NSLocale.currentLocaleDidChangeNotification, object: nil)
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
            button.image = Self.statusIcon()
            button.toolTip = tr("SidePad status menu")
            button.setAccessibilityLabel(tr("SidePad status menu"))
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
        if isDemo { controller.show(animated: false) }
        NSLog("SidePad started")
    }

    private var sidebarTitle: String {
        controller?.presentation.sidebarExpanded == false ? tr("Show Sidebar") : tr("Hide Sidebar")
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let controller else { return false }
        switch menuItem.action {
        case #selector(createItem(_:)):
            return controller.presentation.mode == .window && controller.window.isKeyWindow &&
                !controller.store.isReadOnly && !controller.window.hasMarkedInput &&
                !controller.panelInteractionActive && NSApp.modalWindow == nil
        case #selector(toggleSidebar):
            menuItem.title = sidebarTitle
            return controller.window.isKeyWindow && !controller.window.hasMarkedInput
        case #selector(websiteControls):
            return controller.activeWindow.isKeyWindow && controller.store.selection.presentation == .web &&
                !controller.settings.isOpen && !controller.activeWindow.hasMarkedInput
        default: return true
        }
    }

    @objc private func createItem(_ sender: NSMenuItem) {
        guard validateMenuItem(sender), let kind = sender.representedObject as? CreationKind else { return }
        controller?.presentation.createItem.send(kind)
    }

    @objc private func toggleSidebar() { controller?.workspaceWindow.sidebar.toggle() }
    @objc private func websiteControls() { controller?.presentation.websiteControls.send() }

    @objc private func localeChanged() {
        Localization.shared.updateSystemLanguage()
    }

    @objc private func statusItemClicked() {
        guard let controller else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            guard let button = statusItem?.button else { return }
            let menu = NSMenu(title: "SidePad")
            menu.autoenablesItems = false
            func add(_ title: String, _ action: Selector, checked: Bool = false) {
                let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
                item.target = self
                item.state = checked ? .on : .off
            }
            add(controller.isShown ? tr("Hide SidePad") : tr("Show SidePad"), #selector(togglePanel))
            let inWindow = controller.presentation.mode == .window
            if inWindow { add(sidebarTitle, #selector(toggleSidebar)) }
            add(inWindow ? tr("Attach to Screen Edge") : tr("Expand into Window"), #selector(switchMode))
            menu.addItem(.separator())
            add(tr("Today"), #selector(openToday), checked: controller.store.selection == .today)
            add(tr("Tasks"), #selector(openTasks), checked: controller.store.selection == .tasks)
            add(tr("Projects"), #selector(openThreads), checked: controller.store.selection == .threads)
            let websites = menu.addItem(withTitle: tr("Websites"), action: nil, keyEquivalent: "")
            websites.submenu = websiteMenu(for: controller.store)
            menu.addItem(.separator())
            let dockLeft = menu.addItem(withTitle: tr("Dock to Left"), action: #selector(dockLeft), keyEquivalent: "")
            dockLeft.target = self
            dockLeft.isEnabled = inWindow || controller.store.placement != .docked(edge: .left)
            let dockRight = menu.addItem(withTitle: tr("Dock to Right"), action: #selector(dockRight), keyEquivalent: "")
            dockRight.target = self
            dockRight.isEnabled = inWindow || controller.store.placement != .docked(edge: .right)
            if !inWindow {
                let float = menu.addItem(withTitle: tr("Float Panel"), action: #selector(floatWindow), keyEquivalent: "")
                float.target = self
                float.isEnabled = !controller.isFloating
                menu.addItem(.separator())
                add(tr("Always on Top"), #selector(toggleTop), checked: controller.presentation.alwaysOnTop)
                if !controller.isFloating {
                    add(tr("Pin"), #selector(pinPanel), checked: !controller.store.autoHide)
                    add(tr("Auto Hide"), #selector(autoHidePanel), checked: controller.store.autoHide)
                }
            }
            menu.addItem(.separator())
            add(tr("Settings…"), #selector(showSettings))
            add(tr("Quit SidePad"), #selector(quitSidePad))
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

    func websiteMenu(for store: WorkspaceStore) -> NSMenu {
        let menu = NSMenu(title: tr("Websites"))
        for site in store.webItems {
            let item = menu.addItem(withTitle: site.name, action: #selector(openWebsite(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = site.id
            item.state = store.selection == .web(site.id) ? .on : .off
        }
        return menu
    }

    @objc private func openWebsite(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID, controller?.store.webItem(id: id) != nil else { return }
        select(.web(id))
    }
    @objc private func dockLeft() { controller?.dock(to: .left) }
    @objc private func dockRight() { controller?.dock(to: .right) }
    @objc private func floatWindow() { controller?.floatWindow() }
    @objc private func pinPanel() { controller?.store.autoHide = false }
    @objc private func autoHidePanel() { controller?.store.autoHide = true }
    @objc private func quitSidePad() { NSApp.terminate(nil) }

    private func select(_ selection: WorkspaceSelection) {
        guard let controller, !controller.activeWindow.hasMarkedInput, controller.activeWindow.attachedSheet == nil else { return }
        if controller.presentation.mode == .window && !controller.settings.dismiss() { return }
        controller.workspaceWindow.sidebar.dismiss()
        if controller.store.selection == selection, case let .web(id) = selection,
           let item = controller.store.webItem(id: id) {
            controller.webContent.wake(id, url: item.url)
        } else { controller.store.navigate(to: selection, composing: controller.activeWindow.hasMarkedInput) }
        showWorkspace()
    }

    @objc func showNotionSettings() { presentSettings(.notion) }
    @objc func showAISettings() { presentSettings(.ai) }
    @objc func showSettings() { presentSettings(nil) }

    private func presentSettings(_ page: SettingsNavigation.Page?) {
        controller?.settings.show(page)
        NSApp.activate()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.store.documents.stop()
        controller?.threadsCoordinator.cancel()
        controller?.aiSettings.cancelTest()
        monitor?.stop()
        NSLog("SidePad stopped")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let controller else { return .terminateNow }
        if NSApp.keyWindow?.hasMarkedInput == true {
            NSSound.beep()
            return .terminateCancel
        }
        if !controller.store.documents.flushAll() {
            let alert = NSAlert()
            alert.messageText = tr("A notebook could not be saved")
            alert.informativeText = tr("Keep editing to copy the draft or retry the save. Quitting now will lose unsaved notebook changes.")
            alert.addButton(withTitle: tr("Keep Editing"))
            alert.addButton(withTitle: tr("Quit Without Saving"))
            if alert.runModal() != .alertSecondButtonReturn { return .terminateCancel }
        }
        if let checkpoint = controller.threadsViewState.checkpoint, checkpoint.isDirty {
            let alert = NSAlert()
            alert.messageText = tr("Discard the unsaved checkpoint for {0}?", checkpoint.thread.title)
            alert.informativeText = tr("Choose Keep Editing to save the checkpoint before quitting.")
            alert.addButton(withTitle: tr("Keep Editing"))
            alert.addButton(withTitle: tr("Discard Checkpoint"))
            guard alert.runModal() == .alertSecondButtonReturn else {
                controller.threadsViewState.open(checkpoint.thread.id, coordinator: controller.threadsCoordinator)
                select(.threads)
                return .terminateCancel
            }
            controller.threadsViewState.checkpoint = nil
        }
        guard !controller.threadsViewState.drafts.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = tr("Save your project drafts before quitting?")
        alert.informativeText = tr("Unsaved context is kept while you switch workspaces. Save it to Markdown to keep it after quitting.")
        alert.addButton(withTitle: tr("Save All"))
        alert.addButton(withTitle: tr("Keep Editing"))
        alert.addButton(withTitle: tr("Discard Drafts"))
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
