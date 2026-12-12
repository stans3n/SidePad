// Compiled by phase-ii-probe.sh into the same disposable demo for each revision.
// Coordinates are local to the demo window. No global event injection or networking.
import AppKit
import SwiftUI

@MainActor @Observable final class ProbeOptions {
    static let shared = ProbeOptions()
    var reduced = true
}
@MainActor enum Measurements {
    static var encoded = 0
    static var loads = 0
}

@MainActor enum WorkspaceProbe {
    static let html = "<p>Offline</p>"
    static func run(_ controller: PanelController) async {
        let env = ProcessInfo.processInfo.environment
        guard Bundle.main.object(forInfoDictionaryKey: "SidePadDemoV2") as? Bool == true,
              let output = env["SIDEPAD_PROBE_OUTPUT"], let label = env["SIDEPAD_PROBE_LABEL"] else { exit(2) }
        let file = URL(fileURLWithPath: output).appendingPathComponent(label + ".txt")
        let store = controller.store
        var results = [String]()
        func log(_ value: String) {
            results.append(value)
            print(value)
            try! results.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        }
        func check(_ value: Bool, line: Int = #line) {
            if !value { log("FAILED line \(line)"); exit(1) }
        }
        func settle() async { try? await Task.sleep(for: .milliseconds(420)) }
        var changes = 0
        let subscription = store.$hoverDelay.dropFirst().sink { _ in changes += 1 }
        func measure(_ name: String, _ action: (Int) -> Void) {
            var elapsed = [Double]()
            for i in 0..<2 { action(i) }
            Measurements.encoded = 0
            changes = 0
            for i in 2..<14 {
                let start = CACurrentMediaTime()
                action(i)
                elapsed.append(1000 * (CACurrentMediaTime() - start))
            }
            elapsed.sort()
            log(String(format: "%@ n=12 snapshots=%d delay_updates=%d median_ms=%.3f p95_ms=%.3f",
                       name, Measurements.encoded, changes, (elapsed[5] + elapsed[6]) / 2, elapsed[11]))
            if label == "gestures-081" { check(Measurements.encoded == 0) }
        }
        func slider(in view: NSView) -> NSSlider? {
            if let result = view as? NSSlider { return result }
            for child in view.subviews {
                if let result = slider(in: child) { return result }
            }
            return nil
        }
        func paint(_ window: NSWindow) {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        log("\(label), \(ProcessInfo.processInfo.operatingSystemVersionString), Release, local NSEvent and AppKit displayIfNeeded")
        let w = controller.window
        Localization.shared.choice = .english
        store.defaultPage = .lastOpened
        for count in [100, 1000, 5000] {
            store.autoHide = false
            store.selection = .today
            controller.switchMode(to: .window, animated: false)
            w.setFrame(NSRect(origin: .zero, size: NSSize(width: 900, height: 720)), display: true)
            w.center()
            w.makeKeyAndOrderFront(nil)
            let past = store.today.adding(-1)
            // Keep the visible workload constant; each historical item has one event.
            let tasks = (0..<count).map { index -> TaskItem in
                var item = TaskItem(title: "Check the report \(index)", isCompleted: index >= 6, sortOrder: index)
                item.schedule(index < 6 ? store.today : past)
                if item.isCompleted {
                    item.progressEvents = [ProgressEvent(summary: "Task completed", source: .taskChange,
                        taskID: item.id, taskTitle: item.title, taskCompleted: true)]
                }
                return item
            }
            try! store.replaceTasks(tasks)
            await settle()
            measure("\(count) navigate+display") { i in
                let page: WorkspaceSelection = i.isMultiple(of: 2) ? .tasks : .today
                check(store.navigate(to: page, composing: false))
                paint(w)
                check(store.selection == page)
            }
            store.autoHide = true
            store.hideUntilExternalClick = false
            controller.settings.show()
            await settle()
            guard let host = controller.settings.host, let control = slider(in: host),
                  let cell = control.cell as? NSSliderCell else { log("Missing slider"); exit(1) }
            control.scrollToVisible(control.bounds)
            await settle()
            let startValue = store.hoverDelay
            measure("\(count) slider drag+display") { i in
                let knob = cell.knobRect(flipped: control.isFlipped)
                let target = control.bounds.width * (i.isMultiple(of: 2) ? 0.82 : 0.18)
                func event(_ type: NSEvent.EventType, _ fraction: CGFloat) -> NSEvent {
                    let point = NSPoint(x: knob.midX + (target - knob.midX) * fraction, y: knob.midY)
                    return NSEvent.mouseEvent(with: type, location: control.convert(point, to: nil),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
                }
                NSApp.postEvent(event(.leftMouseUp, 1), atStart: true)
                for step in (1...6).reversed() { NSApp.postEvent(event(.leftMouseDragged, CGFloat(step)/6), atStart: true) }
                control.mouseDown(with: event(.leftMouseDown, 0))
                paint(w)
            }
            await settle()
            log("Slider model \(startValue) → \(store.hoverDelay), observed \(changes) values")
            check(changes >= 12)
            let prior = store.hoverDelay
            control.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [.numericPad, .function], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: w.windowNumber, context: nil, characters: "\u{f703}",
                charactersIgnoringModifiers: "\u{f703}", isARepeat: false, keyCode: 124)!)
            await settle()
            log("Right arrow \(prior) → \(store.hoverDelay)")
            check(store.hoverDelay != prior)
            check(controller.settings.dismiss())
            store.autoHide = false
            store.selection = .tasks
            store.tasksSize = CGSize(width: 480, height: 600)
            controller.switchMode(to: .edge, animated: false)
            controller.dock(to: .right, animated: false)
            await settle()
            let panel = controller.panel
            measure("\(count) panel drag+display") { i in
                let point = NSPoint(x: panel.frame.minX + 4, y: panel.frame.midY)
                controller.beginResize(at: point)
                let direction: CGFloat = i.isMultiple(of: 2) ? -1 : 1
                controller.resize(to: .init(x: point.x + 6 * direction, y: point.y))
                controller.endResize(at: .init(x: point.x + 12 * direction, y: point.y))
                paint(panel)
            }
            await settle()
            let restored = WorkspaceStore(defaults: store.defaults)
            check(restored.hoverDelay == store.hoverDelay && restored.tasksSize == store.tasksSize &&
                  restored.selection == .tasks && restored.tasks == tasks)
            log("Recovered \(count) tasks, selection, size, delay.")
        }
        subscription.cancel()
        NSApp.terminate(nil)
    }
}
