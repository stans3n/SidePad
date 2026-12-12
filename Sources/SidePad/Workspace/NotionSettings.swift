import SwiftUI

struct NotionSettings: View {
    @ObservedObject var library: DocumentLibrary
    @State private var key = ""
    @State private var disconnecting = false
    @State private var pending: StorageRules?

    var body: some View {
        Form {
            Section("Notion connection") {
                if !library.allowConnection {
                    Text("The demo uses an isolated local library and cannot connect to Notion.")
                } else if library.connected {
                    Label("Connected · \(library.settings.grants.count) approved pages", systemImage: "checkmark.circle")
                    HStack {
                        Button("Test Connection") { Task { await library.testConnection() } }.disabled(library.connecting)
                        Button("Disconnect…") { disconnecting = true }
                    }
                } else {
                    SecureField("Internal integration secret", text: $key)
                        .textContentType(.password).privacySensitive()
                    HStack {
                        Button("Test & Connect") {
                            let input = key
                            key = ""
                            Task { await library.connect(token: input) }
                        }.disabled(key.isEmpty || library.connecting)
                        if library.connecting { ProgressView().controlSize(.small) }
                        if library.message != nil {
                            Button("Remove Stored Key…") { disconnecting = true }
                        }
                    }
                    Text("Share only dedicated pages with the integration. A verified secret is stored in this Mac’s Keychain. Choose a page from the storage button in a daily or project notebook.")
                        .font(PadStyle.secondary).foregroundStyle(.secondary)
                }
                if let message = library.message { Text(message).font(PadStyle.secondary).textSelection(.enabled) }
                Toggle("Prefer Notion desktop app", isOn: Binding(get: { library.settings.preferDesktop },
                    set: { do { try library.setDesktop($0) } catch { library.message = error.localizedDescription } }))
            }
            Section("Storage defaults") {
                picker("Workspace", \.workspace, inherit: false)
                picker("Daily plans", \.days)
                picker("Project notebooks", \.projects)
                Text("Automatic follows the nearest default. New destinations always require approval. Other project fields, attachments and task references stay local.")
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
            }
            Section("Local library") {
                Text(library.files.directory.path).textSelection(.enabled).font(PadStyle.secondary)
                if LocalPrivacy.appearsSynced(library.files.directory) {
                    PadNotice(message: "The library appears to be in cloud storage. New writes are paused. Restore the folder to local Application Support.")
                }
                Text("Local files can still be included in macOS backups and other software’s copies.")
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
            }
        }
        .onDisappear { key = "" }
        .confirmationDialog("Disconnect Notion?", isPresented: $disconnecting, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { key = ""; library.disconnect() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("SidePad stops queued writes, removes the credential and unlinks all pages. Your local text and Notion pages remain. An in-flight request may finish.")
        }
        .confirmationDialog("Change storage defaults?", isPresented: Binding(get: { pending != nil },
            set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            Button("Apply Defaults") { if let pending { apply(pending) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Previously approved automatic documents that change mode will disconnect. Local text and remote pages remain. No new uploads will be authorized.")
        }
    }

    private func picker(_ name: String, _ path: WritableKeyPath<StorageRules, StorageChoice>, inherit: Bool = true) -> some View {
        Picker(name, selection: Binding(get: { library.settings.rules[keyPath: path] }, set: { mode in
            var rules = library.settings.rules
            rules[keyPath: path] = mode
            if library.settings.grants.isEmpty { apply(rules) } else { pending = rules }
        })) {
            ForEach(StorageChoice.allCases.filter { inherit || $0 != .automatic }, id: \.self) {
                Text($0 == .automatic ? "Inherit" : $0.rawValue).tag($0)
            }
        }
    }

    private func apply(_ rules: StorageRules) {
        do { try library.changeRules(rules) }
        catch { library.message = error.localizedDescription }
        pending = nil
    }
}
