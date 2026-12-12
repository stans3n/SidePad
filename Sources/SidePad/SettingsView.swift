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

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    leading
                    Spacer(minLength: 0)
                    categories
                    Spacer(minLength: 0)
                    language
                }.fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 6) {
                    HStack {
                        leading
                        Spacer()
                        language
                    }
                    categories
                }
            }
            .padding(.horizontal, PadStyle.gutter).padding(.bottom, 8)
            .background(InteractionRegion(kind: .move, began: { _ in }, changed: { _ in }, ended: { _ in }))
            content
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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
                    Label("Back", systemImage: "chevron.left").padding(.horizontal, 8).frame(height: 32)
                }.buttonStyle(PadRowStyle()).keyboardShortcut("[", modifiers: .command)
            }
            Text("Settings").font(PadStyle.title).accessibilityAddTraits(.isHeader)
        }
        .padding(.leading, inline ? 0 : 74).frame(height: 48)
    }

    private var categories: some View {
        Picker("Settings category", selection: $navigation.page) {
            ForEach(SettingsNavigation.Page.allCases, id: \.self) { page in Text(page.rawValue).tag(page) }
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
    }

    private var language: some View { EmptyView() }

    private var general: some View {
        Form {
            Section("Workspace") {
                LaunchPresentationPicker()
                Picker("Open on launch", selection: $store.defaultPage) {
                    Text("Today").tag(DefaultPage.today)
                    Text("Last opened").tag(DefaultPage.lastOpened)
                }
                Toggle("Show completed tasks in Today", isOn: $store.showCompletedToday)
            }
            Section("Panel") {
                PanelLevelToggle()
                Picker("Dock edge", selection: $store.side) {
                    Text("Left").tag(DockEdge.left)
                    Text("Right").tag(DockEdge.right)
                }.pickerStyle(.segmented)
                Picker("Rail width", selection: $store.railWidthPreference) {
                    Text("Minimal").tag(RailWidthPreference.minimal)
                    Text("Compact").tag(RailWidthPreference.compact)
                    Text("Standard").tag(RailWidthPreference.standard)
                }.pickerStyle(.segmented)
                Toggle("Auto-hide when docked", isOn: $store.autoHide)
                if store.autoHide {
                    Picker("Hide panel", selection: $store.hideUntilExternalClick) {
                        Text("After pointer leaves").tag(false)
                        Text("On outside click").tag(true)
                    }
                    if !store.hideUntilExternalClick {
                        HStack {
                            Slider(value: $store.hoverDelay, in: 0...1.5, step: 0.05) { Text("Hide delay") }
                                .accessibilityValue(String(format: "%.2f seconds", store.hoverDelay))
                            Text(String(format: "%.2f s", store.hoverDelay))
                                .monospacedDigit().foregroundStyle(.secondary).frame(width: 54, alignment: .trailing)
                        }
                    }
                }
            }
            Section("Websites") {
                Button("Reset Website Size") { store.webSize = nil; store.webHeightRatio = nil }
                    .disabled(store.webHeightRatio == nil && store.webSize == nil)
            }
        }
    }
}
