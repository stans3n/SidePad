import AppKit
import SwiftUI

/// The view gets one stable session per ID. The TaskItem rows displayed above
/// it are never part of the text binding, pasteboard contents or remote body.
struct NotebookPane: View {
    @ObservedObject var library: DocumentLibrary
    @ObservedObject var doc: Notebook
    var title: String
    var focusChanged: (Bool) -> Void = { _ in }
    @StateObject private var editor = MarkdownEditorHandle()
    @State private var compactTools = true
    @State private var storage = false
    @State private var openSettings = false
    @State private var confirmOpen = false

    private var status: (String, String) {
        if doc.saveError != nil { return (tr("Save failed"), "exclamationmark.triangle") }
        if doc.record.mirror?.conflict != nil { return (tr("Review conflict"), "arrow.triangle.branch") }
        if doc.dirty { return (tr("Saving…"), "internaldrive") }
        guard let state = doc.record.mirror, library.effective(doc) != .local else {
            return (doc.record.modified == nil ? tr("Local Only") : tr("Saved locally"), "internaldrive")
        }
        if doc.syncing { return (tr("Syncing…"), "arrow.triangle.2.circlepath") }
        if doc.syncError != nil || state.issue != nil {
            if state.isOffline { return (tr("Offline"), "wifi.slash") }
            return (doc.linked ? tr("Check preview") : tr("Sync paused"), "exclamationmark.triangle")
        }
        if doc.needsReview { return (tr("Remote changes"), "arrow.down.circle") }
        if state.pending { return (tr("Pending sync"), "clock") }
        return doc.linked ? (tr("Linked page"), "link") : (tr("Synced"), "checkmark.icloud")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PadStyle.smallGap) {
            HStack(spacing: PadStyle.smallGap) {
                Text(title).font(PadStyle.heading).lineLimit(1)
                Spacer(minLength: 0)
                Button { storage = true } label: {
                    Label(status.0, systemImage: status.1)
                        .foregroundStyle(doc.saveError != nil || doc.record.mirror?.conflict != nil ? PadStyle.error : Color.secondary)
                        .font(PadStyle.secondary).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6).frame(minHeight: PadStyle.iconTarget)
                }.buttonStyle(PadRowStyle()).help(tr("Document storage and sync"))
                if compactTools && !(doc.linked && (doc.record.mirror?.base ?? "").isEmpty) {
                    MarkdownFormattingMenu(handle: editor, minimumHeading: 1,
                                           readOnly: doc.linked || doc.unreadable, compact: true)
                }
                if let state = doc.record.mirror {
                    Button {
                        if !doc.linked && (doc.dirty || doc.syncing || doc.needsReview || state.pending || state.conflict != nil || state.issue != nil) {
                            confirmOpen = true
                        } else { open(state.grant.page) }
                    } label: {
                        Image(systemName: "arrow.up.right.square").padIcon(tr("Open in Notion"))
                    }
                    .buttonStyle(PadRowStyle())
                    .confirmationDialog(tr("Notion may show an older version."), isPresented: $confirmOpen, titleVisibility: .visible) {
                        Button(tr("Open in Notion")) { open(state.grant.page) }
                        Button(tr("Cancel"), role: .cancel) {}
                    } message: { Text(tr("Some changes may only be on this Mac. Return to review any differences.")) }
                }
            }
            if let error = doc.saveError {
                PadNotice(message: error)
                if doc.dirty { Button(tr("Retry Local Save")) { doc.flush() } }
            }
            if doc.needsReview {
                Text(tr("Notion has changes. Finish editing to check both versions."))
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
            }
            if doc.linked && (doc.record.mirror?.base ?? "").isEmpty {
                Text(doc.record.mirror?.issueMessage.map(displayMessage) ?? tr("Read-only page. Refresh or open in Notion to see the latest content."))
                    .font(PadStyle.secondary).foregroundStyle(.secondary).frame(maxHeight: .infinity, alignment: .topLeading)
            } else {
                MarkdownDocumentEditor(text: Binding(get: { doc.record.preview }, set: { doc.edit($0) }),
                    documentID: doc.id.id + "." + (doc.record.mirror?.grant.id.uuidString ?? "local"), label: title,
                    readOnly: doc.linked || doc.unreadable, handle: editor, compactTools: compactTools) { focused in
                        doc.focus(focused)
                        focusChanged(focused)
                    }
            }
        }
        // Both single- and double-column layouts can yield a narrow editor.
        // Only the controls change at this threshold. AppKit keeps its text view.
        .onGeometryChange(for: Bool.self) { $0.size.width < 460 } action: { compactTools = $0 }
        .onAppear { library.observe(doc, visible: true) }
        .onDisappear { library.observe(doc, visible: false); focusChanged(false) }
        .sheet(isPresented: $storage, onDismiss: {
            if openSettings {
                openSettings = false
                NSApp.sendAction(#selector(SidePadApp.showNotionSettings), to: NSApp.delegate, from: nil)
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
                Text(reviewing != nil ? tr("Review differences") : tr("Document storage")).font(PadStyle.title)
                Spacer()
                Button(tr("Done")) { dismiss() }.keyboardShortcut(.cancelAction)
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
        Text(tr("Stored on this Mac")).font(PadStyle.heading)
        Text(tr("Only the notebook text can sync. Scheduled rows, project fields, history, resources and attachments stay separate."))
            .font(PadStyle.secondary).foregroundStyle(.secondary)
        Picker(tr("Storage"), selection: $choice) {
            ForEach(StorageChoice.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
        }
        if case .project(let id) = doc.id {
            Picker(tr("Project default"), selection: Binding(get: { library.settings.rules.projectOverrides[id] ?? .automatic }, set: { mode in
                perform {
                    var rules = library.settings.rules
                    rules.projectOverrides[id] = mode
                    try library.changeRules(rules)
                }
            })) {
                ForEach(StorageChoice.allCases, id: \.self) { Text($0 == .automatic ? tr("Inherit") : tr($0.rawValue)).tag($0) }
            }
        }
        if choice == .automatic { Text(tr("Default · {0}", tr(resolved.rawValue))).font(PadStyle.secondary) }
        if resolved == .local {
            Button(tr("Keep on This Mac")) { perform { try library.detach(doc, choice: choice); dismiss() } }
        } else if library.connected {
            TextField(tr("Existing Notion page URL or ID"), text: $page)
            Text(tr("Choose a dedicated page. The document stays local until you approve this destination."))
                .font(PadStyle.secondary).foregroundStyle(.secondary)
            Button(tr("Review Destination…")) {
                guard let id = NotionPageLink.pageID(from: page) else {
                    failure = "Paste the page link from Notion or its UUID."
                    return
                }
                failure = nil
                approval = Approval(page: id, body: doc.record.body, mode: resolved, choice: choice)
            }.disabled(doc.unreadable)
        } else {
            Text(library.allowConnection ? tr("Connect an internal integration to choose a destination.") : tr("Connections are disabled in the isolated demo."))
                .font(PadStyle.secondary)
            Button(tr("Notion Settings…")) {
                openSettings = true
                dismiss()
            }
        }
    }

    @ViewBuilder private func uploadReview(_ review: Approval) -> some View {
        Text(tr(review.mode.rawValue)).font(PadStyle.heading)
        Text(NotionPageLink.webURL(for: review.page).absoluteString).textSelection(.enabled)
        if review.mode == .sync {
            Text(tr("Allow this notebook and future edits to sync both ways. Anyone with page access may read them. A checklist typed here is part of the text. Private task rows are excluded. Broad or ambiguous replacements may require editing in Notion."))
            preview(tr("Text to share"), review.body)
        } else {
            Text(tr("Cache a read-only preview. This notebook’s existing text remains on this Mac and will be visible again after unlinking."))
        }
        HStack {
            Button(tr("Back")) { approval = nil; failure = nil }
            Spacer()
            Button(review.mode == .sync ? tr("Allow Sync") : tr("Link Read-Only")) {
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
        Text(tr(library.effective(doc).rawValue)).font(PadStyle.heading)
        Text(NotionPageLink.webURL(for: state.grant.page).absoluteString).textSelection(.enabled)
        if let checked = state.lastChecked { Text(tr("Last confirmed {0}", checked.display())).font(PadStyle.secondary) }
        if state.pending { Text(tr("Local changes have not been confirmed in Notion.")).font(PadStyle.secondary) }
        if let issue = doc.syncError ?? state.issueMessage { PadNotice(message: issue) }
        if let retry = state.retryAt { Text(tr("Retry after {0}", retry.display())).font(PadStyle.secondary) }
        if let remote = state.conflict {
            if remote.isEditable {
                Text(tr("The two copies differ. Uploads are paused."))
                Button(tr("Compare Copies…")) {
                    reviewing = doc.record
                    merged = doc.record.body
                }
            } else {
                PadNotice(message: tr("This page is incomplete, locked or contains unsupported blocks. Open it in Notion. Unlink to keep the local copy or link it as a read-only preview."))
            }
        } else {
            Button(tr("Refresh Now")) { library.refresh(doc) }.disabled(doc.syncing || !library.connected)
        }
        Button(tr("Switch to Local Only…")) { confirmDetach = true }
            .confirmationDialog(tr("Stop syncing this notebook?"), isPresented: $confirmDetach, titleVisibility: .visible) {
                Button(tr("Keep Local Only")) { perform { try library.detach(doc); dismiss() } }
                Button(tr("Cancel"), role: .cancel) {}
            } message: {
                Text(tr("Your local text and the Notion page remain. Queued changes stop. A request already sent may finish. A linked preview will be removed."))
            }
    }

    @ViewBuilder private func resolution(_ snapshot: NotebookRecord, _ page: NotionDocumentPage) -> some View {
        preview(tr("On this Mac"), snapshot.body)
        preview(tr("In Notion"), page.markdown)
        Text(tr("Edit the result, or choose a version. SidePad saves both original copies locally before checking the page again."))
            .font(PadStyle.secondary)
        TextEditor(text: $merged).font(PadStyle.body).frame(height: 120).padField(focused: false)
        HStack {
            Button(tr("Use Notion")) { select(snapshot, page.markdown) }
            Button(tr("Keep Local & Sync")) { select(snapshot, snapshot.body) }
            Spacer()
            Button(tr("Sync Edited Text")) { select(snapshot, merged) }
        }
        Button(tr("Back")) { reviewing = nil; failure = nil }
    }

    private func select(_ record: NotebookRecord, _ text: String) {
        perform { try library.resolve(doc, reviewed: record, result: text); dismiss() }
    }

    private func preview(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(PadStyle.heading)
            Text(verbatim: value.isEmpty ? tr("(empty)") : value)
                .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(8).background(PadStyle.field, in: PadStyle.shape)
        }
    }

    private func perform(_ work: () throws -> Void) {
        do { failure = nil; try work() }
        catch { failure = error.localizedDescription }
    }
}
