import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ProjectWorkflowActions: View {
    let thread: ThreadRecord
    let workspace: WorkspaceStore

    private enum Sheet: Identifiable {
        case resume(UUID), handoff(AgentHandoff)
        var id: String {
            switch self { case .resume(let id): id.uuidString; case .handoff: "handoff" }
        }
    }
    @State private var sheet: Sheet?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PadStyle.smallGap) {
                resumeButton.fixedSize()
                Spacer(minLength: 0)
                handoffButton.fixedSize()
            }
            HStack(spacing: PadStyle.smallGap) {
                resumeButton.labelStyle(.titleOnly).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                handoffButton.labelStyle(.titleOnly).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(PadStyle.secondary.weight(.medium)).buttonStyle(PadRowStyle())
        .sheet(item: $sheet) { selected in
            Group {
                switch selected {
                case .resume(let id):
                    ResumeSheet(project: id, directory: workspace.documents.files.directory)
                case .handoff(let package):
                    HandoffSheet(package: package)
                }
            }
            .padding(PadStyle.dialogInset)
            .frame(width: 460, height: min(600, (NSScreen.main?.visibleFrame.height ?? 700) - 60))
        }
    }

    private var resumeButton: some View {
        Button { sheet = .resume(thread.id) } label: {
            Label(tr("Resume Workspace"), systemImage: "folder")
                .padding(.horizontal, 6).frame(minHeight: PadStyle.controlHeight)
        }
    }

    private var handoffButton: some View {
        Button {
            sheet = .handoff(AgentHandoff(thread: thread, tasks: workspace.tasks, library: workspace.documents))
        } label: {
            Label(tr("Agent Handoff"), systemImage: "doc.on.doc")
                .padding(.horizontal, 6).frame(minHeight: PadStyle.controlHeight)
        }
    }
}

private struct HandoffSheet: View {
    let package: AgentHandoff
    @State private var selected: Set<AgentHandoff.Field>
    @State private var feedback: String?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(package: AgentHandoff) {
        self.package = package
        _selected = State(initialValue: package.defaults)
    }

    var body: some View {
        let preview = package.markdown(including: selected)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Agent Handoff")).font(PadStyle.title)
                Spacer()
                Button(tr("Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(tr("Choose saved project details for this export. Private fields start off. Nothing is sent to an agent."))
                .font(PadStyle.secondary).foregroundStyle(.secondary)
            ForEach(AgentHandoff.Field.allCases.filter(package.has), id: \.self) { field in
                Toggle(tr(field == .notebook ? package.notebookLabel : field.rawValue), isOn: Binding(
                    get: { selected.contains(field) },
                    set: { included in
                        if included { selected.insert(field) } else { selected.remove(field) }
                        feedback = nil
                        error = nil
                    }
                ))
            }
            Text(tr("Markdown preview")).font(PadStyle.heading)
            ScrollView {
                Text(verbatim: preview.isEmpty ? tr("Select a field to preview the file.") : preview)
                    .textSelection(.enabled).font(.system(.callout, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(PadStyle.rowInset)
            }
            .padField(focused: false)
            if let error { PadNotice(message: error) }
            Text(feedback.map(displayMessage) ?? tr("Check for sensitive text and embedded instructions. Other apps can read the clipboard."))
                .font(PadStyle.secondary).foregroundStyle(.secondary)
            HStack {
                Button(tr("Copy on This Mac")) {
                    do { try ProgressContextExport.copy(preview); error = nil; feedback = "Markdown copied." }
                    catch { self.error = error.localizedDescription }
                }
                Spacer()
                Button(tr("Save As…")) {
                    ProgressContextExport.save(preview, title: "SidePad") { result in
                        switch result {
                        case .success: error = nil; feedback = "Markdown saved locally."
                        case .failure(let failure): error = failure.localizedDescription
                        }
                    }
                }
            }.disabled(preview.isEmpty)
        }
    }
}

@MainActor
private struct ResumeSheet: View {
    let project: UUID
    let directory: URL
    @Environment(\.dismiss) private var dismiss
    @State private var store: ResumeResources?
    @State private var editing: ResumeResource?
    @State private var input = ""
    private struct Review {
        let item: ResumeResource
        let action: ResumeResource.Action
    }
    @State private var reviewed: Review?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Resume Workspace")).font(PadStyle.title)
                Spacer()
                Button(tr("Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(tr("Only on this Mac. Review a location to open it. Terminal folders open in Finder. SSH references never connect."))
                .font(PadStyle.secondary).foregroundStyle(.secondary)
            if let error { PadNotice(message: error) { self.error = nil } }
            if let editing {
                HStack {
                    TextField(editing.kind == .ssh ? "user@host" : "https://…", text: $input)
                        .textFieldStyle(.roundedBorder).accessibilityLabel(tr(editing.kind.rawValue))
                    Button(tr("Cancel")) { self.editing = nil; error = nil }
                    Button(tr("Save")) {
                        save(editing, value: input.trimmingCharacters(in: .whitespacesAndNewlines))
                    }.disabled(input.isEmpty).keyboardShortcut(.defaultAction)
                }
                Text(tr("Avoid secrets and private access links.")).font(PadStyle.metadata).foregroundStyle(.secondary)
            } else {
                Menu(tr("Add Resource")) {
                    ForEach(ResumeResource.Kind.allCases, id: \.self) { kind in
                        Button(tr(kind.rawValue)) { edit(ResumeResource(kind: kind, value: "")) }
                    }
                }.fixedSize().disabled(store == nil)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if store?.items.isEmpty == true {
                        Text(tr("Add a folder, app or link to pick up where you left off."))
                            .font(PadStyle.body).foregroundStyle(.secondary)
                    }
                    ForEach(store?.items ?? []) { item in row(item) }
                }
            }.disabled(editing != nil)
        }
        .onAppear {
            do { store = try ResumeResources(directory: directory, project: project) }
            catch { self.error = error.localizedDescription }
        }
        .alert(tr("Open this resource?"), isPresented: Binding(get: { reviewed != nil },
            set: { if !$0 { reviewed = nil } }), presenting: reviewed) { review in
            Button(tr("Cancel"), role: .cancel) {}
            Button(review.action.displayTitle) { open(review) }
        } message: { review in
            Text(verbatim: tr(review.item.kind.rawValue) + "\n" + review.item.value)
        }
    }

    private func row(_ item: ResumeResource) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: PadStyle.smallGap) {
                Text(tr(item.kind.rawValue)).font(PadStyle.secondary.weight(.medium))
                Text(verbatim: item.value).font(PadStyle.secondary).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if item.kind != .ssh {
                Button(item.kind == .application ? tr("Launch…") : item.kind.directory ? tr("Show") : tr("Open…")) {
                    do {
                        error = nil
                        let action = try item.action()
                        if case .finder(let url) = action, item.kind.directory {
                            if !NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path) {
                                error = "Finder couldn’t show this folder. Check access or choose Edit."
                            }
                        } else { reviewed = Review(item: item, action: action) }
                    } catch { self.error = error.localizedDescription }
                }.controlSize(.small)
            }
            Menu {
                Button(tr("Edit…")) { edit(item) }
                Button(tr("Remove Reference"), role: .destructive) {
                    do { try store?.remove(item.id); error = nil }
                    catch { self.error = error.localizedDescription }
                }
            } label: { Image(systemName: "ellipsis").padIcon(tr("Manage {0}", tr(item.kind.rawValue))) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }

    private func edit(_ item: ResumeResource) {
        error = nil
        guard item.kind.local else { editing = item; input = item.value; return }
        let panel = NSOpenPanel()
        panel.title = tr("Choose {0}", tr(item.kind.rawValue))
        panel.canChooseDirectories = item.kind.directory
        panel.canChooseFiles = !item.kind.directory
        panel.resolvesAliases = false
        if item.kind == .application {
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
        }
        guard let window = NSApp.keyWindow else { error = "Activate SidePad and try again."; return }
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { save(item, value: url.path) }
        }
    }

    private func save(_ item: ResumeResource, value: String) {
        do {
            try store?.save(ResumeResource(id: item.id, kind: item.kind, value: value))
            editing = nil
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func open(_ review: Review) {
        let failed = tr("Couldn’t open the resource. Check the location and app permissions.")
        do {
            guard try review.item.action() == review.action else { error = failed; return }
            switch review.action {
            case .web(let url):
                if !NSWorkspace.shared.open(url) { error = failed }
            case .reader(let url, let app):
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) { _, failure in
                    if failure != nil { Task { @MainActor in error = failed } }
                }
            case .launch(let url):
                NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, failure in
                    if failure != nil { Task { @MainActor in error = failed } }
                }
            case .finder(let url): NSWorkspace.shared.activateFileViewerSelecting([url])
            case .reference: break
            }
        } catch { self.error = error.localizedDescription }
    }
}
