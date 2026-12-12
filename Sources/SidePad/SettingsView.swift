import AppKit
import SwiftUI

@MainActor
final class SettingsNavigation: ObservableObject {
    enum Page { case general, ai, attachments, notion }
    @Published var page = Page.general
}

struct SettingsView: View {
    @ObservedObject var store: WorkspaceStore
    let aiSettings: AISettingsStore
    let attachments: AttachmentStore
    @ObservedObject var navigation: SettingsNavigation

    var body: some View {
        TabView(selection: $navigation.page) {
            general.tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsNavigation.Page.general)
            NotionSettings(library: store.documents)
                .tabItem { Label("Notion", systemImage: "square.stack") }.tag(SettingsNavigation.Page.notion)
            Form { AISettingsView(settings: aiSettings) }
                .tabItem { Label("AI Capture", systemImage: "text.bubble") }.tag(SettingsNavigation.Page.ai)
            Form { AttachmentSettingsView(store: attachments) }
                .tabItem { Label("Attachments", systemImage: "paperclip") }.tag(SettingsNavigation.Page.attachments)
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, idealWidth: 500, minHeight: 400, idealHeight: 560)
    }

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
