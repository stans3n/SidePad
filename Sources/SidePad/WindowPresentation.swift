import AppKit
import Combine
import SwiftUI

enum WorkspaceMode: String { case window, edge }
enum LaunchPresentation: String { case last, window, edge }

enum DesktopLayout {
    static let expanded: CGFloat = 192
    static func split(_ mode: WorkspaceMode, contentWidth: CGFloat) -> Bool {
        mode == .window && contentWidth >= 680
    }
}

private struct WorkspaceModeKey: EnvironmentKey {
    static let defaultValue = WorkspaceMode.edge
}

extension EnvironmentValues {
    // A nonactivating panel can own the field editor while NSApp.keyWindow is nil.
    @Entry var workspaceComposing: @MainActor () -> Bool = { NSApp.keyWindow?.hasMarkedInput == true }
    @Entry var workspaceFieldEditor: @MainActor () -> NSTextView? = { NSApp.keyWindow?.firstResponder as? NSTextView }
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
        static let sidebar = "SidePad.presentation.desktopSidebar"
        static let launch = "SidePad.presentation.launch"
        static let last = "SidePad.presentation.last"
        static let top = "SidePad.presentation.alwaysOnTop"
        static let frame = "SidePad.presentation.windowFrame"
    }

    private let defaults: UserDefaults
    @Published private(set) var mode = WorkspaceMode.edge
    // A fixed viewport keeps text and WebKit at the final width while the
    // panel clips the incoming page. The rail and grips follow the real frame.
    @Published var edgeTarget: CGSize?
    @Published var webTarget: CGSize?
    @Published var sidebarExpanded: Bool {
        didSet { defaults.set(sidebarExpanded, forKey: Key.sidebar) }
    }
    var sidebarWidth: CGFloat { mode == .window && sidebarExpanded ? DesktopLayout.expanded : 0 }
    @Published var sidebarPeeking = false
    @Published var titleInset: CGFloat = 34
    let createItem = PassthroughSubject<CreationKind, Never>()
    let websiteControls = PassthroughSubject<Void, Never>()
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
        sidebarExpanded = defaults.object(forKey: Key.sidebar) as? Bool ?? true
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
        SettingsMenuRow(title: tr("Window on launch"), selection: $presentation.launch,
            choices: [(.last, tr("Remember last mode")), (.window, tr("Window")), (.edge, tr("Edge panel"))])
    }
}

struct PanelLevelToggle: View {
    @EnvironmentObject private var presentation: WindowPresentation
    var body: some View {
        Toggle(isOn: $presentation.alwaysOnTop) {
            VStack(alignment: .leading, spacing: PadStyle.smallGap) {
                Text(tr("Keep panel above other windows"))
                Text(tr("Only affects window level.")).font(PadStyle.secondary).foregroundStyle(.secondary)
            }
        }
    }
}
