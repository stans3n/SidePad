import AppKit
import SwiftUI

struct AttachmentSettingsView: View {
    @ObservedObject var store: AttachmentStore
    @State private var customDays = "7"
    @State private var usingCustomDays = false
    @State private var localError: String?
    @State private var confirmingCleanup = false
    @State private var compact = false
    private let presets = [1, 3, 7, 14, 30]

    var body: some View {
        Section(tr("Temporary copies")) {
            VStack(alignment: .leading, spacing: 5) {
                Text(tr("Storage folder"))
                if !store.storagePath.isEmpty && LocalPrivacy.appearsSynced(URL(fileURLWithPath: store.storagePath)) {
                    PadNotice(message: tr("This folder appears to sync with a cloud service. Choose a local folder for private attachments."))
                }
                Text(store.storagePath)
                    .font(PadStyle.secondary).foregroundStyle(.secondary).textSelection(.enabled)
                    .lineLimit(3)
                let layout = compact ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    Button(tr("Choose Folder…")) { chooseFolder() }
                    Button(tr("Reset to Default")) { perform { try store.resetStorageLocation() } }
                    Button(tr("Open in Finder")) { store.openStorageFolder() }
                }
                .disabled(store.isImporting || store.isCaptureActive)
                Text(tr("New imports use this location. Existing copies remain registered in their original managed folders until expiry. Originals and Linked Resources are never removed."))
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
            }
            .onGeometryChange(for: Bool.self) { $0.size.width < 390 } action: { compact = $0 }
            SettingsMenuRow(title: tr("Remove copies"), selection: Binding(
                get: { usingCustomDays ? -1 : store.retentionDays ?? 0 },
                set: { value in
                    usingCustomDays = value == -1
                    if value != -1 { perform { try store.setRetentionDays(value == 0 ? nil : value) } }
                }
            ), choices: [(0, tr("Never"))] + presets.map { day in
                (day, tr("After {0} day{1}", day, day == 1 ? "" : "s"))
            } + [(-1, tr("Custom…"))])
            if usingCustomDays {
                HStack {
                    TextField(tr("Days (1–365)"), text: $customDays)
                        .frame(maxWidth: 140)
                        .onSubmit { saveCustomDays() }
                    Text(tr("days")).foregroundStyle(.secondary)
                    Button(tr("Save")) { saveCustomDays() }
                }
            }
            HStack {
                Button(tr("Clean Up Now…")) { confirmingCleanup = true }
                    .disabled(store.isImporting || store.eligibleCleanupCount == 0)
                Text(tr("{0} expired copies", store.eligibleCleanupCount))
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
            }
            Text(tr("SidePad keeps copies in the selected folder. When you submit, the provider receives filenames and bounded, redacted extracted text. Images use local OCR."))
                .font(PadStyle.secondary).foregroundStyle(.secondary)
            if let message = localError ?? store.errorMessage {
                Text(displayMessage(message)).font(PadStyle.secondary).foregroundStyle(PadStyle.error).textSelection(.enabled)
            }
            if let message = store.cleanupMessage {
                Text(displayMessage(message)).font(PadStyle.secondary).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            customDays = String(store.retentionDays ?? 7)
            usingCustomDays = store.retentionDays.map { !presets.contains($0) } ?? false
        }
        .confirmationDialog(tr("Remove expired temporary attachments?"), isPresented: $confirmingCleanup, titleVisibility: .visible) {
            Button(tr("Remove {0} Expired Copies", store.eligibleCleanupCount), role: .destructive) { store.cleanupNow() }
            Button(tr("Cancel"), role: .cancel) { }
        } message: {
            Text(tr("Only registered expired SidePad copies will be removed. Original files, active captures, and permanent project resources are preserved. This cannot be undone."))
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = tr("Choose an Attachment Storage Folder")
        panel.prompt = tr("Use Folder")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if LocalPrivacy.appearsSynced(url) {
            let alert = NSAlert()
            alert.messageText = tr("This folder may be synced to the cloud")
            alert.informativeText = tr("A storage provider could copy private attachments to other devices.")
            alert.addButton(withTitle: tr("Cancel"))
            alert.addButton(withTitle: tr("Use Folder Anyway"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        perform { try store.setCustomDirectory(url) }
    }

    private func saveCustomDays() {
        guard let value = Int(customDays), (1...365).contains(value) else {
            localError = "Enter a whole number between 1 and 365."
            return
        }
        perform { try store.setRetentionDays(value) }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action(); localError = nil }
        catch { localError = error.localizedDescription }
    }
}
