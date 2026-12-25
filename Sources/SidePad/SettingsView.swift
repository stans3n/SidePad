import AppKit
import SwiftUI

@MainActor
final class SettingsNavigation: ObservableObject {
    enum Page: String, CaseIterable {
        case general = "General"
        case notion = "Notion"
        case ai = "AI Capture"
        case attachments = "Attachments"
    }
    @Published var page = Page.general
}

struct SettingsView: View {
    @ObservedObject var store: WorkspaceStore
    let aiSettings: AISettingsStore
    let attachments: AttachmentStore
    @ObservedObject var navigation: SettingsNavigation

    @ObservedObject var presentation: WindowPresentation
    let back: () -> Void
    private var inline: Bool { presentation.mode == .window }

    @State private var width: CGFloat = 0

    var body: some View {
        let stacked = width < (Localization.shared.resolved == .english ? 788 : 660)
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                HStack(spacing: 8) {
                    leading
                    Spacer(minLength: 0)
                    LanguageControl().fixedSize()
                }
                categories.padding(.top, stacked ? 48 : 5)
            }
            .padding(.horizontal, PadStyle.gutter).padding(.bottom, 10)
            .background(InteractionRegion(kind: .move, began: { _ in }, changed: { _ in }, ended: { _ in }))
            content
                .formStyle(.grouped)
                .toggleStyle(.switch)
                .scrollContentBackground(.hidden)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .environment(\.locale, Localization.shared.locale)
        .background(PadStyle.document)
        .ignoresSafeArea(.container, edges: .top)
    }

    @ViewBuilder private var content: some View {
        switch navigation.page {
        case .general: general
        case .notion: NotionSettings(library: store.documents)
        case .ai: Form { AISettingsView(settings: aiSettings) }
        case .attachments: Form { AttachmentSettingsView(store: attachments) }
        }
    }

    private var leading: some View {
        HStack(spacing: 8) {
            if inline {
                Button(action: back) {
                    Image(systemName: "chevron.left").padIcon(tr("Back"))
                }.buttonStyle(PadRowStyle()).keyboardShortcut("[", modifiers: .command)
            }
            Text(tr("Settings")).font(PadStyle.title).accessibilityAddTraits(.isHeader)
        }
        .padding(.leading, inline ? 0 : 74).frame(height: 48)
    }

    private var categories: some View {
        SettingsCategoryPicker(page: $navigation.page)
    }

    private var general: some View {
        Form {
            Section(tr("Workspace")) {
                LaunchPresentationPicker()
                SettingsMenuRow(title: tr("Open on launch"), selection: $store.defaultPage,
                    choices: [(.today, tr("Today")), (.lastOpened, tr("Last opened"))])
                Toggle(tr("Show completed tasks in Today"), isOn: $store.showCompletedToday)
            }
            Section(tr("Panel")) {
                PanelLevelToggle()
                SettingsMenuRow(title: tr("Dock edge"), selection: $store.side,
                    choices: [(.left, tr("Left")), (.right, tr("Right"))])
                SettingsMenuRow(title: tr("Rail width"), selection: $store.railWidthPreference,
                    choices: [(.minimal, tr("Minimal")), (.compact, tr("Compact")), (.standard, tr("Standard"))])
                Toggle(tr("Auto-hide when docked"), isOn: $store.autoHide)
                if store.autoHide {
                    SettingsMenuRow(title: tr("Hide when"), selection: $store.hideUntilExternalClick,
                        choices: [(true, tr("On outside click")), (false, tr("After pointer leaves"))])
                    if !store.hideUntilExternalClick {
                        HideDelayControl(store: store)
                    }
                }
            }
            Section(tr("Edge panel sizes")) {
                sizeRow(tr("Tasks"), size: $store.tasksSize, ratio: $store.tasksHeightRatio)
                sizeRow(tr("Projects"), size: $store.threadsSize, ratio: $store.threadsHeightRatio)
                sizeRow(tr("Websites"), size: $store.webSize, ratio: $store.webHeightRatio)
            }
        }
    }

    private func sizeRow(_ title: String, size: Binding<CGSize?>, ratio: Binding<Double?>) -> some View {
        SettingsRow(title: title) {
            Button(tr("Restore Defaults")) {
                size.wrappedValue = nil
                ratio.wrappedValue = nil
            }
            .buttonStyle(.bordered)
            .disabled(size.wrappedValue == nil && ratio.wrappedValue == nil)
            .accessibilityLabel(tr("Restore default size for {0}", title))
        }
    }
}

/// Mouse tracking updates this row only. Keyboard and accessibility nudges
/// that do not start tracking commit immediately.
struct HideDelayControl: View {
    @ObservedObject var store: WorkspaceStore
    @State private var draft: Double?
    @State private var tracking = false

    private var value: Double { draft ?? store.hoverDelay }
    private func commit() {
        if let draft, draft != store.hoverDelay { store.hoverDelay = draft }
        draft = nil
        tracking = false
    }

    var body: some View {
        HStack {
            Slider(value: Binding(get: { value }, set: { newValue in
                draft = newValue
                if !tracking { commit() }
            }), in: 0...1.5, step: 0.05) { Text(tr("Hide delay")) }
                onEditingChanged: { active in
                    if active { tracking = true } else { commit() }
                }
                .accessibilityValue(String(format: tr("%.2f seconds"), value))
            Text(String(format: tr("%.2f s"), value))
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 54, alignment: .trailing)
        }
        .onDisappear(perform: commit)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in
            if tracking { commit() }
        }
    }
}
