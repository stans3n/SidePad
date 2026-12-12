import AppKit
import SwiftUI

enum WorkspaceMode: String { case window, edge }
enum LaunchPresentation: String { case last, window, edge }

private struct WorkspaceModeKey: EnvironmentKey {
    static let defaultValue = WorkspaceMode.edge
}

extension EnvironmentValues {
    var workspaceMode: WorkspaceMode {
        get { self[WorkspaceModeKey.self] }
        set { self[WorkspaceModeKey.self] = newValue }
    }
}

/// Device preferences. The panel's historical docked / floating geometry and
/// the task snapshot stay independent of the normal window's frame.
@MainActor
final class WindowPresentation: ObservableObject {
    private enum Key {
        static let launch = "SidePad.presentation.launch"
        static let last = "SidePad.presentation.last"
        static let top = "SidePad.presentation.alwaysOnTop"
        static let frame = "SidePad.presentation.windowFrame"
    }

    private let defaults: UserDefaults
    @Published private(set) var mode = WorkspaceMode.edge
    @Published var waitingForInput = false
    @Published var launch: LaunchPresentation {
        didSet { defaults.set(launch.rawValue, forKey: Key.launch) }
    }
    @Published var alwaysOnTop: Bool {
        didSet { defaults.set(alwaysOnTop, forKey: Key.top) }
    }
    var windowFrame: FloatingWindowState? {
        didSet {
            if windowFrame != oldValue, let windowFrame, let data = try? JSONEncoder().encode(windowFrame) {
                defaults.set(data, forKey: Key.frame)
            }
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        launch = defaults.string(forKey: Key.launch).flatMap(LaunchPresentation.init) ?? .last
        alwaysOnTop = defaults.object(forKey: Key.top) as? Bool ?? true
        windowFrame = defaults.data(forKey: Key.frame).flatMap {
            try? JSONDecoder().decode(FloatingWindowState.self, from: $0)
        }
    }

    func launchMode(existingWorkspace: Bool) -> WorkspaceMode {
        switch launch {
        case .last:
            return defaults.string(forKey: Key.last).flatMap(WorkspaceMode.init)
                ?? (existingWorkspace ? .edge : .window)
        case .window: return .window
        case .edge: return .edge
        }
    }

    func select(_ mode: WorkspaceMode) {
        if mode != self.mode { self.mode = mode }
        defaults.set(mode.rawValue, forKey: Key.last)
    }
}

struct LaunchPresentationPicker: View {
    @EnvironmentObject private var presentation: WindowPresentation
    var body: some View {
        Picker("Window on launch", selection: $presentation.launch) {
            Text("Remember last mode").tag(LaunchPresentation.last)
            Text("Window").tag(LaunchPresentation.window)
            Text("Edge panel").tag(LaunchPresentation.edge)
        }
    }
}

struct PanelLevelToggle: View {
    @EnvironmentObject private var presentation: WindowPresentation
    var body: some View {
        Toggle("Keep panel above other windows", isOn: $presentation.alwaysOnTop)
    }
}
