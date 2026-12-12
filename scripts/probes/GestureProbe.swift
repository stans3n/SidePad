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
        func measure(_ name: String, paced: Bool = false, _ action: (Int) -> Void) async {
            var elapsed = [Double]()
            for i in 0..<2 {
                if paced { try? await Task.sleep(for: .milliseconds(180)) }
                action(i)
            }
            Measurements.encoded = 0
            changes = 0
            for i in 2..<14 {
                if paced { try? await Task.sleep(for: .milliseconds(180)) }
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

        log("\(label), \(ProcessInfo.processInfo.operatingSystemVersionString), \(env["SIDEPAD_PROBE_CONFIGURATION"] ?? "debug"), NSSliderCell, local NSEvent and AppKit displayIfNeeded")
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
            func navigate(_ i: Int) {
                let page: WorkspaceSelection = i.isMultiple(of: 2) ? .tasks : .today
                check(store.navigate(to: page, composing: false))
                paint(w)
                check(store.selection == page)
            }
            await measure("\(count) navigate+display", navigate)
            // Repeat with a run-loop interval between actions. Do not include
            // this interval in the timed layout/display or replace the burst.
            await measure("\(count) paced navigate+display", paced: true, navigate)
            store.autoHide = true
            store.hideUntilExternalClick = false
            controller.settings.show()
            await settle()
            guard let host = controller.settings.host, let control = slider(in: host),
                  let cell = control.cell as? NSSliderCell else { log("Missing slider"); exit(1) }
            control.scrollToVisible(control.bounds)
            await settle()
            _ = w.makeFirstResponder(control)
            let startValue = store.hoverDelay
            log("Slider bounds \(control.bounds), knob \(cell.knobRect(flipped: control.isFlipped)), enabled \(control.isEnabled)")
            await measure("\(count) slider drag+display") { i in
                let knob = cell.knobRect(flipped: control.isFlipped)
                let range = control.maxValue - control.minValue
                let fraction = (control.doubleValue - control.minValue) / range
                // knobRect can still reflect the previous rendered frame on rapid drags.
                let track = control.bounds.width - knob.width
                let target = track * (i.isMultiple(of: 2) ? 0.8 : 0.2) + knob.width/2
                let start = NSPoint(x: knob.width/2 + fraction * track, y: knob.midY)
                var previous = start
                let tracked = cell.startTracking(at: start, in: control)
                for step in 1...6 {
                    let point = NSPoint(x: start.x + (target - start.x) * CGFloat(step) / 6, y: knob.midY)
                    _ = cell.continueTracking(last: previous, current: point, in: control)
                    control.sendAction(control.action, to: control.target)
                    previous = point
                }
                cell.stopTracking(last: previous, current: previous, in: control, mouseIsUp: true)
                if i < 2 { log("Tracked=\(tracked), value=\(control.doubleValue), delay=\(store.hoverDelay)") }
                paint(w)
            }
            await settle()
            log("Slider model \(startValue) → \(store.hoverDelay), observed \(changes) values")
            check(changes >= 12 && abs(store.hoverDelay - 0.3) < 0.001)
            if label == "gestures-081" { check(changes == 12) }
            let prior = store.hoverDelay
            let focused = w.makeFirstResponder(control)
            log("Focused slider=\(focused), NSSlider \(control.doubleValue) in \(control.minValue)...\(control.maxValue)")
            w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [.numericPad, .function], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: w.windowNumber, context: nil, characters: "\u{f703}",
                charactersIgnoringModifiers: "\u{f703}", isARepeat: false, keyCode: 124)!)
            await settle()
            log("Right arrow \(prior) → \(store.hoverDelay)")
            if store.hoverDelay == prior {
                let incremented = control.accessibilityPerformIncrement()
                await settle()
                log("Accessibility increment \(incremented) → \(store.hoverDelay)")
            }
            check(store.hoverDelay > prior)
            check(controller.settings.dismiss())
            store.autoHide = false
            store.selection = .tasks
            store.tasksSize = CGSize(width: 480, height: 600)
            controller.switchMode(to: .edge, animated: false)
            controller.dock(to: .right, animated: false)
            await settle()
            let panel = controller.panel
            await measure("\(count) panel drag+display") { i in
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
