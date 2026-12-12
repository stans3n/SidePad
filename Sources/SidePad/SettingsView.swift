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
        let compact = width < 540
        let stacked = width < (Localization.shared.resolved == .english ? 754 : 620)
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                HStack(spacing: 8) {
                    leading
                    Spacer(minLength: 0)
                    LanguageControl(compact: compact)
                }
                categories.padding(.top, stacked ? 49 : 11)
            }
            .padding(.horizontal, PadStyle.gutter).padding(.bottom, 10)
            .background(InteractionRegion(kind: .move, began: { _ in }, changed: { _ in }, ended: { _ in }))
            content
                .formStyle(.grouped)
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
                    Label(tr("Back"), systemImage: "chevron.left").padding(.horizontal, 8).frame(height: 32)
                }.buttonStyle(PadRowStyle()).keyboardShortcut("[", modifiers: .command)
            }
            Text(tr("Settings")).font(PadStyle.title).accessibilityAddTraits(.isHeader)
        }
        .padding(.leading, inline ? 0 : 74).frame(height: 48)
    }

    private var categories: some View {
        Picker(tr("Settings category"), selection: $navigation.page) {
            ForEach(SettingsNavigation.Page.allCases, id: \.self) { page in Text(tr(page.rawValue)).tag(page) }
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
    }

    private var general: some View {
        Form {
            Section(tr("Workspace")) {
                LaunchPresentationPicker()
                Picker(tr("Open on launch"), selection: $store.defaultPage) {
                    Text(tr("Today")).tag(DefaultPage.today)
                    Text(tr("Last opened")).tag(DefaultPage.lastOpened)
                }
                Toggle(tr("Show completed tasks in Today"), isOn: $store.showCompletedToday)
            }
            Section(tr("Panel")) {
                PanelLevelToggle()
                Picker(tr("Dock edge"), selection: $store.side) {
                    Text(tr("Left")).tag(DockEdge.left)
                    Text(tr("Right")).tag(DockEdge.right)
                }.pickerStyle(.segmented)
                Picker(tr("Rail width"), selection: $store.railWidthPreference) {
                    Text(tr("Minimal")).tag(RailWidthPreference.minimal)
                    Text(tr("Compact")).tag(RailWidthPreference.compact)
                    Text(tr("Standard")).tag(RailWidthPreference.standard)
                }.pickerStyle(.segmented)
                Toggle(tr("Auto-hide when docked"), isOn: $store.autoHide)
                if store.autoHide {
                    Picker(tr("Hide panel"), selection: $store.hideUntilExternalClick) {
                        Text(tr("After pointer leaves")).tag(false)
                        Text(tr("On outside click")).tag(true)
                    }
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
