// Isolated visual QA entry point; never reads the production task defaults.
import AppKit
import SwiftUI
@main @MainActor final class PreviewApp: NSObject, NSApplicationDelegate {
    var controller: PanelController?
    var monitor: EdgeTriggerMonitor?
    let suite = "SidePad.QA." + UUID().uuidString
    static func main() {
        let app = NSApplication.shared
        let delegate = PreviewApp()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keep before/after screenshots comparable without changing the system appearance.
        NSApp.appearance = NSAppearance(named: .aqua)
        let menu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Preview", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "Edit")
        for (title, selector, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key)
        }
        editItem.submenu = edit
        menu.addItem(editItem)
        NSApp.mainMenu = menu
        let store = WorkspaceStore(defaults: UserDefaults(suiteName: suite)!)
        store.addTask("Review the interaction model", toToday: true)
        store.addTask("Check docked and floating behavior", toToday: true)
        store.addTask("Write the next small step", toToday: true)
        store.addTask("An Inbox task", toToday: false)
        store.autoHide = false
        let controller = PanelController(loadPage: false, store: store)
        controller.panel.title = "SidePad Preview"
        self.controller = controller
        let monitor = EdgeTriggerMonitor(controller: controller)
        self.monitor = monitor
        monitor.start()
        controller.show(animated: false)
    }
    func applicationWillTerminate(_ notification: Notification) {
        monitor?.stop()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }
}
