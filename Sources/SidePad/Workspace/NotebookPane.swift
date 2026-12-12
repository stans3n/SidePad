import AppKit
import SwiftUI

/// The view gets one stable session per ID. The TaskItem rows displayed above
/// it are never part of the text binding, pasteboard contents or remote body.
struct NotebookPane: View {
    @ObservedObject var library: DocumentLibrary
    @ObservedObject var doc: Notebook
    var title: String
    var focusChanged: (Bool) -> Void = { _ in }
    @State private var storage = false
    @State private var openSettings = false
    @State private var confirmOpen = false

    private var status: (String, String) {
        if doc.saveError != nil { return ("Save failed", "exclamationmark.triangle") }
        if doc.record.mirror?.conflict != nil { return ("Review conflict", "arrow.triangle.branch") }
        if doc.dirty { return ("Saving…", "internaldrive") }
        guard let state = doc.record.mirror, library.effective(doc) != .local else {
            return (doc.record.modified == nil ? "Local Only" : "Saved locally", "lock")
        }
        if doc.syncing { return ("Syncing…", "arrow.triangle.2.circlepath") }
        if doc.syncError != nil || state.issue != nil {
            if state.issue == NotionDocumentError.offline.localizedDescription { return ("Offline", "wifi.slash") }
            return (doc.linked ? "Check preview" : "Sync paused", "exclamationmark.triangle")
        }
        if doc.needsReview { return ("Remote changes", "arrow.down.circle") }
        if state.pending { return ("Pending sync", "clock") }
        return doc.linked ? ("Linked page", "link") : ("Synced", "checkmark.icloud")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PadStyle.smallGap) {
            HStack(spacing: PadStyle.smallGap) {
                Text(title).font(PadStyle.heading).lineLimit(1)
                Spacer(minLength: 0)
                Button { storage = true } label: {
                    Label(status.0, systemImage: status.1)
                        .foregroundStyle(doc.saveError != nil || doc.record.mirror?.conflict != nil ? PadStyle.error : Color.secondary)
                        .font(PadStyle.secondary).lineLimit(1)
                        .padding(.horizontal, 6).frame(minHeight: PadStyle.iconTarget)
                }.buttonStyle(PadRowStyle()).help("Document storage and sync")
                if let state = doc.record.mirror {
                    Button {
                        if !doc.linked && (doc.dirty || doc.syncing || doc.needsReview || state.pending || state.conflict != nil || state.issue != nil) {
                            confirmOpen = true
                        } else { open(state.grant.page) }
                    } label: {
                        Image(systemName: "arrow.up.right.square").padIcon("Open in Notion")
                    }
                    .buttonStyle(PadRowStyle())
                    .confirmationDialog("Notion may show an older version.", isPresented: $confirmOpen, titleVisibility: .visible) {
                        Button("Open in Notion") { open(state.grant.page) }
                        Button("Cancel", role: .cancel) {}
                    } message: { Text("Some changes may only be on this Mac. Return to review any differences.") }
                }
            }
            if let error = doc.saveError {
                PadNotice(message: error)
                if doc.dirty { Button("Retry Local Save") { doc.flush() } }
            }
            if doc.needsReview {
                Text("Notion has changes. Finish editing to check both versions.")
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
            }
            if doc.linked && (doc.record.mirror?.base ?? "").isEmpty {
                Text(doc.record.mirror?.issue ?? "Read-only page. Refresh or open in Notion to see the latest content.")
                    .font(PadStyle.secondary).foregroundStyle(.secondary).frame(maxHeight: .infinity, alignment: .topLeading)
            } else {
                MarkdownDocumentEditor(text: Binding(get: { doc.record.preview }, set: { doc.edit($0) }),
                    documentID: doc.id.id + "." + (doc.record.mirror?.grant.id.uuidString ?? "local"), label: title,
                    readOnly: doc.linked || doc.unreadable) { focused in
                        doc.focus(focused)
                        focusChanged(focused)
                    }
            }
        }
        .onAppear { library.observe(doc, visible: true) }
        .onDisappear { library.observe(doc, visible: false); focusChanged(false) }
        .sheet(isPresented: $storage, onDismiss: {
            if openSettings {
                openSettings = false
                NSApp.sendAction(Selector(("showNotionSettings")), to: NSApp.delegate, from: nil)
            }
        }) { DocumentStorageSheet(library: library, doc: doc, openSettings: $openSettings) }
    }

    private func open(_ page: UUID) {
        if NotionPageLink.open(page, preferDesktop: library.settings.preferDesktop) {
            library.refreshOnReturn()
        } else { doc.syncError = "Could not open this Notion page." }
    }
}

private struct DocumentStorageSheet: View {
    @ObservedObject var library: DocumentLibrary
    @ObservedObject var doc: Notebook
    @Environment(\.dismiss) private var dismiss
    @Binding var openSettings: Bool
    @State private var choice = StorageChoice.automatic
    @State private var page = ""
    @State private var failure: String?
    @State private var approval: Approval?
    @State private var confirmDetach = false
    @State private var reviewing: NotebookRecord?
    @State private var merged = ""

    private struct Approval {
        let page: UUID
        let body: String
        let mode: StorageChoice
        let choice: StorageChoice
    }

    private var resolved: StorageChoice { library.settings.rules.resolve(doc.id, choice: choice) }

    var body: some View {
        VStack(alignment: .leading, spacing: PadStyle.rowInset) {
            HStack {
                Text(reviewing != nil ? "Review differences" : "Document storage").font(PadStyle.title)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let snapshot = reviewing, let other = snapshot.mirror?.conflict {
                        resolution(snapshot, other)
                    } else if let approval {
                        uploadReview(approval)
                    } else if let state = doc.record.mirror {
                        connection(state)
                    } else {
                        options
                    }
                    if let failure { PadNotice(message: failure) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
            }
        }
        .padding(PadStyle.dialogInset).frame(width: 480, height: reviewing == nil ? 440 : 560)
        .onAppear { choice = doc.record.choice }
    }

    @ViewBuilder private var options: some View {
        Text("Stored on this Mac").font(PadStyle.heading)
        Text("Only the notebook text can sync. Scheduled rows, project fields, history, resources and attachments stay separate.")
            .font(PadStyle.secondary).foregroundStyle(.secondary)
        Picker("Storage", selection: $choice) {
            ForEach(StorageChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        if case .project(let id) = doc.id {
            Picker("Project default", selection: Binding(get: { library.settings.rules.projectOverrides[id] ?? .automatic }, set: { mode in
                perform {
                    var rules = library.settings.rules
                    rules.projectOverrides[id] = mode
                    try library.changeRules(rules)
                }
            })) {
                ForEach(StorageChoice.allCases, id: \.self) { Text($0 == .automatic ? "Inherit" : $0.rawValue).tag($0) }
            }
        }
        if choice == .automatic { Text("Default · \(resolved.rawValue)").font(PadStyle.secondary) }
        if resolved == .local {
            Button("Keep on This Mac") { perform { try library.detach(doc, choice: choice); dismiss() } }
        } else if library.connected {
            TextField("Existing Notion page URL or ID", text: $page)
            Text("Choose a dedicated page. The document stays local until you approve this destination.")
                .font(PadStyle.secondary).foregroundStyle(.secondary)
            Button("Review Destination…") {
                guard let id = NotionPageLink.pageID(from: page) else {
                    failure = "Paste the page link from Notion or its UUID."
                    return
                }
                failure = nil
                approval = Approval(page: id, body: doc.record.body, mode: resolved, choice: choice)
            }.disabled(doc.unreadable)
        } else {
            Text(library.allowConnection ? "Connect an internal integration to choose a destination." : "Connections are disabled in the isolated demo.")
                .font(PadStyle.secondary)
            Button("Notion Settings…") {
                openSettings = true
                dismiss()
            }
        }
    }

    @ViewBuilder private func uploadReview(_ review: Approval) -> some View {
        Text(review.mode.rawValue).font(PadStyle.heading)
        Text(NotionPageLink.webURL(for: review.page).absoluteString).textSelection(.enabled)
        if review.mode == .sync {
            Text("Allow this notebook and future edits to sync both ways. Anyone with page access may read them. A checklist typed here is part of the text. Private task rows are excluded. Broad or ambiguous replacements may require editing in Notion.")
            preview("Text to share", review.body)
        } else {
            Text("Cache a read-only preview. This notebook’s existing text remains on this Mac and will be visible again after unlinking.")
        }
        HStack {
            Button("Back") { approval = nil; failure = nil }
            Spacer()
            Button(review.mode == .sync ? "Allow Sync" : "Link Read-Only") {
                perform {
                    guard review.mode == library.settings.rules.resolve(doc.id, choice: review.choice) else {
                        throw NotebookError.denied
                    }
                    try library.bind(doc, choice: review.choice, page: review.page, reviewedBody: review.body)
                    approval = nil
                }
            }.buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder private func connection(_ state: PageMirror) -> some View {
        Text(library.effective(doc).rawValue).font(PadStyle.heading)
        Text(NotionPageLink.webURL(for: state.grant.page).absoluteString).textSelection(.enabled)
        if let checked = state.lastChecked { Text("Last confirmed \(checked.formatted())").font(PadStyle.secondary) }
        if state.pending { Text("Local changes have not been confirmed in Notion.").font(PadStyle.secondary) }
        if let issue = doc.syncError ?? state.issue { PadNotice(message: issue) }
        if let retry = state.retryAt { Text("Retry after \(retry.formatted())").font(PadStyle.secondary) }
        if let remote = state.conflict {
            if remote.isEditable {
                Text("The two copies differ. Uploads are paused.")
                Button("Compare Copies…") {
                    reviewing = doc.record
                    merged = doc.record.body
                }
            } else {
                PadNotice(message: "This page is incomplete, locked or contains unsupported blocks. Open it in Notion. Unlink to keep the local copy or link it as a read-only preview.")
            }
        } else {
            Button("Refresh Now") { library.refresh(doc) }.disabled(doc.syncing || !library.connected)
        }
        Button("Switch to Local Only…") { confirmDetach = true }
            .confirmationDialog("Stop syncing this notebook?", isPresented: $confirmDetach, titleVisibility: .visible) {
                Button("Keep Local Only") { perform { try library.detach(doc); dismiss() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your local text and the Notion page remain. Queued changes stop. A request already sent may finish. A linked preview will be removed.")
            }
    }

    @ViewBuilder private func resolution(_ snapshot: NotebookRecord, _ page: NotionDocumentPage) -> some View {
        preview("On this Mac", snapshot.body)
        preview("In Notion", page.markdown)
        Text("Edit the result, or choose a version. SidePad saves both original copies locally before checking the page again.")
            .font(PadStyle.secondary)
        TextEditor(text: $merged).font(PadStyle.body).frame(height: 120).padField(focused: false)
        HStack {
            Button("Use Notion") { select(snapshot, page.markdown) }
            Button("Keep Local & Sync") { select(snapshot, snapshot.body) }
            Spacer()
            Button("Sync Edited Text") { select(snapshot, merged) }
        }
        Button("Back") { reviewing = nil; failure = nil }
    }

    private func select(_ record: NotebookRecord, _ text: String) {
        perform { try library.resolve(doc, reviewed: record, result: text); dismiss() }
    }

    private func preview(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(PadStyle.heading)
            Text(verbatim: value.isEmpty ? "(empty)" : value)
                .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(8).background(PadStyle.field, in: PadStyle.shape)
        }
    }

    private func perform(_ work: () throws -> Void) {
        do { failure = nil; try work() }
        catch { failure = error.localizedDescription }
    }
}
