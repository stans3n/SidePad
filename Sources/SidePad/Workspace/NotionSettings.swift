import SwiftUI

struct NotionSettings: View {
    @ObservedObject var library: DocumentLibrary
    @State private var key = ""
    @State private var disconnecting = false
    @State private var pending: StorageRules?

    var body: some View {
        Form {
            Section(tr("Notion connection")) {
                if !library.allowConnection {
                    Text(tr("The demo uses an isolated local library and cannot connect to Notion."))
                } else if library.connected {
                    Label(tr("Connected · {0} approved pages", library.settings.grants.count), systemImage: "checkmark.circle")
                    HStack {
                        Button(tr("Test Connection")) { Task { await library.testConnection() } }.disabled(library.connecting)
                        Button(tr("Disconnect…")) { disconnecting = true }
                    }
                } else {
                    SecureField(tr("Internal integration secret"), text: $key)
                        .textContentType(.password).privacySensitive()
                    HStack {
                        Button(tr("Test & Connect")) {
                            let input = key
                            key = ""
                            Task { await library.connect(token: input) }
                        }.disabled(key.isEmpty || library.connecting)
                        if library.connecting { ProgressView().controlSize(.small) }
                        if library.message != nil {
                            Button(tr("Remove Stored Key…")) { disconnecting = true }
                        }
                    }
                    Text(tr("Share only dedicated pages with the integration. A verified secret is stored in this Mac’s Keychain. Choose a page from the storage button in a daily or project notebook."))
                        .font(PadStyle.secondary).foregroundStyle(.secondary)
                }
                if let message = library.message { Text(displayMessage(message)).font(PadStyle.secondary).textSelection(.enabled) }
                Toggle(tr("Prefer Notion desktop app"), isOn: Binding(get: { library.settings.preferDesktop },
                    set: { do { try library.setDesktop($0) } catch { library.message = error.localizedDescription } }))
            }
            Section(tr("Storage defaults")) {
                picker(tr("Workspace"), \.workspace, inherit: false)
                picker(tr("Daily plans"), \.days)
                picker(tr("Project notebooks"), \.projects)
                Text(tr("Automatic follows the nearest default. New destinations always require approval. Other project fields, attachments and task references stay local."))
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
            }
            Section(tr("Local library")) {
                Text(library.files.directory.path).textSelection(.enabled).font(PadStyle.secondary)
                if LocalPrivacy.appearsSynced(library.files.directory) {
                    PadNotice(message: tr("The library appears to be in cloud storage. New writes are paused. Restore the folder to local Application Support."))
                }
                Text(tr("Local files can still be included in macOS backups and other software’s copies."))
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
            }
        }
        .onDisappear { key = "" }
        .confirmationDialog(tr("Disconnect Notion?"), isPresented: $disconnecting, titleVisibility: .visible) {
            Button(tr("Disconnect"), role: .destructive) { key = ""; library.disconnect() }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("SidePad stops queued writes, removes the credential and unlinks all pages. Your local text and Notion pages remain. An in-flight request may finish."))
        }
        .confirmationDialog(tr("Change storage defaults?"), isPresented: Binding(get: { pending != nil },
            set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            Button(tr("Apply Defaults")) { if let pending { apply(pending) } }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("Previously approved automatic documents that change mode will disconnect. Local text and remote pages remain. No new uploads will be authorized."))
        }
    }

    private func picker(_ name: String, _ path: WritableKeyPath<StorageRules, StorageChoice>, inherit: Bool = true) -> some View {
        Picker(name, selection: Binding(get: { library.settings.rules[keyPath: path] }, set: { mode in
            var rules = library.settings.rules
            rules[keyPath: path] = mode
            if library.settings.grants.isEmpty { apply(rules) } else { pending = rules }
        })) {
            ForEach(StorageChoice.allCases.filter { inherit || $0 != .automatic }, id: \.self) {
                Text($0 == .automatic ? tr("Inherit") : tr($0.rawValue)).tag($0)
            }
        }
    }

    private func apply(_ rules: StorageRules) {
        do { try library.changeRules(rules) }
        catch { library.message = error.localizedDescription }
        pending = nil
    }
}
