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
        let stacked = width < (Localization.shared.resolved == .english ? 774 : 640)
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
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").accessibilityHidden(width >= 440)
                        if width >= 440 { Text(tr("Back")) }
                    }.padding(.horizontal, 6).frame(minWidth: 28, minHeight: 32)
                        .accessibilityLabel(tr("Back"))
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
                SettingsRow(title: tr("Dock edge")) {
                    SettingsChoices(title: tr("Dock edge"), selection: $store.side,
                        choices: [(.left, tr("Left")), (.right, tr("Right"))])
                        .frame(width: 146)
                }
                SettingsRow(title: tr("Rail width")) {
                    SettingsChoices(title: tr("Rail width"), selection: $store.railWidthPreference,
                        choices: [(.minimal, tr("Minimal")), (.compact, tr("Compact")), (.standard, tr("Standard"))])
                        .frame(width: Localization.shared.resolved == .english ? 222 : 186)
                }
                Toggle(tr("Auto-hide when docked"), isOn: $store.autoHide)
                if store.autoHide {
                    SettingsMenuRow(title: tr("Hide when"), selection: $store.hideUntilExternalClick,
                        choices: [(true, tr("On outside click")), (false, tr("After pointer leaves"))])
                    if !store.hideUntilExternalClick {
                        HStack {
                            Slider(value: $store.hoverDelay, in: 0...1.5, step: 0.05) { Text(tr("Hide delay")) }
                                .accessibilityValue(String(format: tr("%.2f seconds"), store.hoverDelay))
                            Text(String(format: tr("%.2f s"), store.hoverDelay))
                                .monospacedDigit().foregroundStyle(.secondary).frame(width: 54, alignment: .trailing)
                        }
                    }
                }
            }
            Section(tr("Websites")) {
                Button(tr("Reset Website Size")) { store.webSize = nil; store.webHeightRatio = nil }
                    .disabled(store.webHeightRatio == nil && store.webSize == nil)
            }
        }
    }
}
