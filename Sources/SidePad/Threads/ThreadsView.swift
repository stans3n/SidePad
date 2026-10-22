import AppKit
import SwiftUI

/// Kept by the panel so switching to Today or a website never discards a local draft.
@MainActor
final class ThreadsViewState: ObservableObject {
    @Published var search = ""
    @Published var expandedIDs = Set<UUID>()
    @Published var captureText = ""
    var submittedCaptureText: String?
    @Published var errorMessage: String?
    @Published var feedback: String?
    @Published private(set) var drafts: [UUID: ThreadRecord] = [:]
    private var bases: [UUID: ThreadRecord] = [:]

    func value(for thread: ThreadRecord) -> ThreadRecord { drafts[thread.id] ?? thread }
    func isDirty(_ id: UUID) -> Bool { drafts[id] != nil }
    func hasConflict(_ thread: ThreadRecord) -> Bool {
        guard let base = bases[thread.id] else { return false }
        return base != thread
    }
    func update(_ value: ThreadRecord, base: ThreadRecord) {
        if bases[base.id] == nil { bases[base.id] = base }
        if value == bases[base.id] {
            drafts.removeValue(forKey: base.id)
            bases.removeValue(forKey: base.id)
        } else { drafts[base.id] = value }
    }
    func save(_ id: UUID, in store: ThreadStore) throws {
        guard var draft = drafts[id] else { return }
        guard let current = store.threads.first(where: { $0.id == id }), bases[id] == current else {
            throw DraftError.changed
        }
        draft.updatedAt = Date()
        draft.lastActivity = draft.updatedAt
        if ProgressSnapshot(thread: draft) != ProgressSnapshot(thread: current) {
            draft.progressEvents.append(ProgressEvent(timestamp: draft.updatedAt,
                summary: "Context updated", source: .manual, snapshot: ProgressSnapshot(thread: draft)))
        }
        try store.save(draft)
        discard(id)
        feedback = "Thread saved."
    }
    func discard(_ id: UUID) {
        drafts.removeValue(forKey: id)
        bases.removeValue(forKey: id)
    }
    func reloadDiscardingDraft(_ id: UUID, in store: ThreadStore) throws {
        try store.reload()
        discard(id)
        errorMessage = nil
        feedback = "Loaded the Markdown file."
    }
    func saveLocalCopy(_ id: UUID, in store: ThreadStore) throws -> UUID {
        guard var copy = drafts[id] else { throw DraftError.missing }
        try store.reload()
        copy.id = UUID()
        copy.title += " (local copy)"
        copy.createdAt = Date()
        copy.updatedAt = copy.createdAt
        copy.lastActivity = copy.createdAt
        if let parentID = copy.parentID, !store.threads.contains(where: { $0.id == parentID }) {
            copy.parentID = nil
        }
        try store.save(copy)
        discard(id)
        errorMessage = nil
        feedback = "Saved your draft as a new Thread. The original file is unchanged."
        return copy.id
    }

    private enum DraftError: LocalizedError {
        case changed, missing
        var errorDescription: String? {
            switch self {
            case .changed: "This Thread changed after you started editing. Reload the external version or save your draft as a separate copy."
            case .missing: "There is no local draft to copy."
            }
        }
    }
}

struct ThreadTreeRow: Identifiable {
    let thread: ThreadRecord
    let depth: Int
    let hasChildren: Bool
    let breadcrumb: String
    var id: UUID { thread.id }
}

/// Iterative traversal supports deep libraries without recursive SwiftUI view types.
enum ThreadTreeProjection {
    static func path(to id: UUID, in threads: [ThreadRecord]) -> String {
        let byID = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return path(to: id, byID: byID)
    }

    private static func path(to id: UUID, byID: [UUID: ThreadRecord]) -> String {
        var names: [String] = []
        var current: UUID? = id
        var seen = Set<UUID>()
        while let id = current, seen.insert(id).inserted, let thread = byID[id] {
            names.append(thread.title)
            current = thread.parentID
        }
        return names.reversed().joined(separator: " › ")
    }

    static func descendants(of id: UUID, in threads: [ThreadRecord]) -> Set<UUID> {
        let children = Dictionary(grouping: threads, by: \.parentID)
        var seen: Set<UUID> = [id]
        var pending = [id]
        while let current = pending.popLast() {
            for child in children[current] ?? [] where seen.insert(child.id).inserted {
                pending.append(child.id)
            }
        }
        return seen
    }

    static func rows(in threads: [ThreadRecord], expanded: Set<UUID>, search: String) -> [ThreadTreeRow] {
        let children = Dictionary(grouping: threads, by: \.parentID)
        let byID = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        func sorted(_ values: [ThreadRecord]) -> [ThreadRecord] {
            values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        if !query.isEmpty {
            return sorted(threads.filter {
                [$0.title, $0.summary, $0.currentState].contains { $0.localizedCaseInsensitiveContains(query) }
            }).map {
                ThreadTreeRow(thread: $0, depth: 0, hasChildren: !(children[$0.id] ?? []).isEmpty,
                              breadcrumb: path(to: $0.id, byID: byID))
            }
        }
        var pending = sorted(children[nil] ?? []).reversed().map { ($0, 0) }
        var seen = Set<UUID>()
        var rows: [ThreadTreeRow] = []
        while let (thread, depth) = pending.popLast(), seen.insert(thread.id).inserted {
            let nested = sorted(children[thread.id] ?? [])
            rows.append(ThreadTreeRow(thread: thread, depth: depth, hasChildren: !nested.isEmpty,
                                      breadcrumb: path(to: thread.id, byID: byID)))
            if expanded.contains(thread.id) {
                pending.append(contentsOf: nested.reversed().map { ($0, depth + 1) })
            }
        }
        return rows
    }
}

private enum ThreadsSheet: Identifiable {
    case createThread(UUID?), rename(UUID), createTask(UUID?, UUID?), taskDetails(UUID), linkTask(UUID), taskProgress(UUID)
    var id: String {
        switch self {
        case let .createThread(parent): "thread-\(parent?.uuidString ?? "root")"
        case let .rename(id): "rename-\(id)"
        case let .createTask(thread, parent): "task-\(thread?.uuidString ?? "inbox")-\(parent?.uuidString ?? "root")"
        case let .taskDetails(id): "task-details-\(id)"
        case let .linkTask(id): "link-\(id)"
        case let .taskProgress(id): "progress-\(id)"
        }
    }
}

@MainActor
struct ThreadsView: View {
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var threads: ThreadStore
    @ObservedObject var settings: AISettingsStore
    @ObservedObject var coordinator: ThreadsCoordinator
    @ObservedObject var viewState: ThreadsViewState
    @State private var sheet: ThreadsSheet?

    private var selectedThread: ThreadRecord? {
        guard let id = coordinator.selectedThreadID else { return nil }
        return threads.threads.first { $0.id == id } ?? viewState.drafts[id]
    }
    private var rows: [ThreadTreeRow] {
        ThreadTreeProjection.rows(in: threads.threads, expanded: viewState.expandedIDs, search: viewState.search)
    }

    var body: some View {
        VStack(spacing: 0) {
            navigation
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let thread = selectedThread {
                        ThreadDetailView(thread: thread, workspace: workspace, threads: threads,
                            coordinator: coordinator, viewState: viewState,
                            addTask: { sheet = .createTask(thread.id, nil) },
                            addSubtask: { sheet = .createTask(thread.id, $0) },
                            editTask: { sheet = .taskDetails($0) },
                            openTaskHistory: { sheet = .taskProgress($0) },
                            linkTask: { sheet = .linkTask(thread.id) },
                            addChild: { sheet = .createThread(thread.id) })
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(threads.threads.isEmpty ? "Keep the thread of your work." : "Select a Thread to continue.")
                                .font(.headline)
                            Text("Project context stays in Markdown. Tasks also appear in Today, Inbox and Completed.")
                                .font(.callout).foregroundStyle(.secondary)
                            Button("Create Thread…") { sheet = .createThread(nil) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            quickCapture
        }
        .background(.ultraThinMaterial)
        .sheet(item: $sheet) { sheetContent($0) }
        .onAppear {
            if coordinator.selectedThreadID == nil { coordinator.selectedThreadID = threads.threads.first?.id }
        }
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Threads", text: $viewState.search).textFieldStyle(.plain)
                    .accessibilityLabel("Search Threads")
                Button {
                    perform { try threads.reload(); viewState.feedback = "Markdown reloaded; local drafts are retained." }
                } label: { Image(systemName: "arrow.clockwise").frame(width: 24, height: 24) }
                    .buttonStyle(.plain).help("Reload Markdown files; keep local drafts")
                    .accessibilityLabel("Reload Markdown files")
                Menu {
                    Button("New Thread…") { sheet = .createThread(nil) }
                    if let selectedThread {
                        Button("New Child Thread…") { sheet = .createThread(selectedThread.id) }
                        Button("New Task…") { sheet = .createTask(selectedThread.id, nil) }
                    }
                    Button("New Inbox Task…") { sheet = .createTask(nil, nil) }
                } label: { Image(systemName: "plus").frame(width: 24, height: 24) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .help("Create a Thread or task").accessibilityLabel("Create a Thread or task")
            }
            if !threads.threads.isEmpty || !viewState.drafts.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(rows) { row in treeRow(row) }
                        ForEach(viewState.drafts.values.filter { draft in !threads.threads.contains { $0.id == draft.id } }
                            .sorted { $0.title < $1.title }) { draft in
                            Button { coordinator.selectedThreadID = draft.id } label: {
                                Label("\(draft.title) — local draft", systemImage: "pencil")
                                    .font(.caption).foregroundStyle(.secondary).padding(.vertical, 6)
                            }
                            .buttonStyle(.plain)
                        }
                        if rows.isEmpty { Text("No matching Threads").foregroundStyle(.secondary).padding(.vertical, 6) }
                    }
                }
                .frame(maxHeight: 155)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    private func treeRow(_ row: ThreadTreeRow) -> some View {
        HStack(spacing: 4) {
            Button {
                if !viewState.expandedIDs.insert(row.id).inserted { viewState.expandedIDs.remove(row.id) }
            } label: {
                Image(systemName: viewState.expandedIDs.contains(row.id) ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold)).frame(width: 18, height: 28)
            }
            .buttonStyle(.plain).opacity(row.hasChildren && viewState.search.isEmpty ? 1 : 0)
            .disabled(!row.hasChildren || !viewState.search.isEmpty)
            .accessibilityLabel("\(viewState.expandedIDs.contains(row.id) ? "Collapse" : "Expand") \(row.thread.title)")
            Button {
                coordinator.selectedThreadID = row.id
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: statusSymbol(row.thread.status)).font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(viewState.value(for: row.thread).title).lineLimit(1)
                        if row.depth > 3 || !viewState.search.isEmpty {
                            Text(row.breadcrumb).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    if viewState.isDirty(row.id) { Circle().fill(Color.accentColor).frame(width: 4, height: 4) }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(row.breadcrumb)
        }
        .padding(.leading, CGFloat(min(row.depth, 3)) * 12)
        .padding(.trailing, 5)
        .background(coordinator.selectedThreadID == row.id ? Color.accentColor.opacity(0.13) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5))
        .contextMenu {
            Button("New Child Thread…") { sheet = .createThread(row.id) }
            Button("Rename…") { sheet = .rename(row.id) }
            Menu("Move to") {
                Button("Top Level") { change(row.thread) { $0.parentID = nil } }
                let excluded = ThreadTreeProjection.descendants(of: row.id, in: threads.threads)
                ForEach(threads.threads.filter { !excluded.contains($0.id) }) { parent in
                    Button(ThreadTreeProjection.path(to: parent.id, in: threads.threads)) {
                        change(row.thread) { $0.parentID = parent.id }
                    }
                }
            }
            Menu("Status") {
                ForEach(ThreadStatus.allCases, id: \.self) { status in
                    Button(status.rawValue.capitalized) { change(row.thread) { $0.status = status } }
                }
            }
            Button("Open Markdown") { openMarkdown(row.id) }
        }
    }

    private var quickCapture: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Quick Capture").font(.caption.weight(.semibold))
                Spacer()
                Picker("Provider", selection: $settings.provider) {
                    ForEach(AIProviderKind.allCases) { provider in Text(provider.title).tag(provider) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize().controlSize(.small)
                .disabled(coordinator.isLoading)
                .help("AI provider; API key and CLI settings are in Settings > AI Providers")
            }
            TextField("添加任务、创建项目，或者描述下一步要做什么…", text: $viewState.captureText, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...4)
                .accessibilityLabel("Quick Capture request")
                .disabled(coordinator.isLoading)
            if let error = viewState.errorMessage ?? coordinator.errorMessage ?? threads.errorMessage {
                Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            } else if let feedback = viewState.feedback ?? coordinator.feedback {
                Text(feedback).font(.caption).foregroundStyle(.secondary)
            }
            if coordinator.pendingPlan != nil {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Review proposed changes").font(.caption.weight(.semibold))
                    ScrollView { Text(coordinator.pendingSummary).font(.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 110)
                    HStack {
                        Button("Discard") { coordinator.discardPending(); viewState.submittedCaptureText = nil }
                        Spacer()
                        Button("Apply Changes") {
                            perform { try coordinator.confirmPending(); clearSubmittedCapture() }
                        }
                            .disabled(coordinator.pendingPlan?.needsClarification == true)
                    }
                    .controlSize(.small)
                }
                .padding(8).background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
            }
            HStack(spacing: 8) {
                if coordinator.isLoading {
                    ProgressView().controlSize(.small)
                    Text("Interpreting…").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { coordinator.cancel() }
                } else {
                    Menu("Manual") {
                        Button("New Thread…") { sheet = .createThread(nil) }
                        Button("New Task…") { sheet = .createTask(coordinator.selectedThreadID, nil) }
                    }
                    if coordinator.canUndo { Button("Undo") { perform { try coordinator.undo() } } }
                    Spacer()
                    Button("Capture", action: capture)
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(viewState.captureText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || coordinator.pendingPlan != nil)
                }
            }
            .controlSize(.small)
        }
        .padding(10)
    }

    @ViewBuilder private func sheetContent(_ sheet: ThreadsSheet) -> some View {
        switch sheet {
        case let .createThread(parent):
            ThreadNameSheet(title: parent == nil ? "New Thread" : "New Child Thread", initialName: "",
                            detail: parent.flatMap { id in threads.threads.first { $0.id == id }?.title }) { title in
                let id = try coordinator.createThread(title: title, parentID: parent)
                if let parent { viewState.expandedIDs.insert(parent) }
                coordinator.selectedThreadID = id
            }
        case let .rename(id):
            if let thread = threads.threads.first(where: { $0.id == id }) {
                ThreadNameSheet(title: "Rename Thread", initialName: viewState.value(for: thread).title) { name in
                    var draft = viewState.value(for: thread)
                    draft.title = name
                    viewState.update(draft, base: thread)
                    try viewState.save(id, in: threads)
                }
            }
        case let .createTask(thread, parent):
            ThreadTaskEditor(workspace: workspace, threads: threads, coordinator: coordinator,
                             task: nil, threadID: thread, parentTaskID: parent)
        case let .taskDetails(id):
            if let task = workspace.tasks.first(where: { $0.id == id }) {
                ThreadTaskEditor(workspace: workspace, threads: threads, coordinator: coordinator,
                                 task: task, threadID: task.threadID, parentTaskID: task.parentTaskID)
            }
        case let .linkTask(thread):
            ThreadLinkTaskSheet(workspace: workspace, threadID: thread)
        case let .taskProgress(id):
            ProgressMemorySheet(target: .task(id), workspace: workspace, threads: threads,
                                coordinator: coordinator, viewState: viewState)
        }
    }

    private func capture() {
        viewState.errorMessage = nil
        viewState.feedback = nil
        let text = viewState.captureText
        viewState.submittedCaptureText = text
        Task {
            if await coordinator.capture(text) { clearSubmittedCapture() }
        }
    }
    private func clearSubmittedCapture() {
        if viewState.captureText == viewState.submittedCaptureText { viewState.captureText = "" }
        viewState.submittedCaptureText = nil
    }
    private func change(_ thread: ThreadRecord, edit: (inout ThreadRecord) -> Void) {
        var draft = viewState.value(for: thread)
        edit(&draft)
        viewState.update(draft, base: thread)
        perform { try viewState.save(thread.id, in: threads) }
    }
    private func perform(_ action: () throws -> Void) {
        viewState.errorMessage = nil
        viewState.feedback = nil
        do { try action() } catch { viewState.errorMessage = error.localizedDescription }
    }
    private func openMarkdown(_ id: UUID) {
        if !NSWorkspace.shared.open(threads.fileURL(for: id)) {
            viewState.errorMessage = "macOS could not open this Markdown file. Set a default editor for .md files in Finder."
        }
    }
    private func statusSymbol(_ status: ThreadStatus) -> String {
        switch status {
        case .active: "circle.dotted"
        case .paused: "pause.circle"
        case .completed: "checkmark.circle"
        case .archived: "archivebox"
        }
    }
}

@MainActor
private struct ThreadDetailView: View {
    let thread: ThreadRecord
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var threads: ThreadStore
    @ObservedObject var coordinator: ThreadsCoordinator
    @ObservedObject var viewState: ThreadsViewState
    let addTask: () -> Void
    let addSubtask: (UUID) -> Void
    let editTask: (UUID) -> Void
    let openTaskHistory: (UUID) -> Void
    let linkTask: () -> Void
    let addChild: () -> Void
    @State private var confirmDiscard = false

    private var draft: ThreadRecord { viewState.value(for: thread) }
    private var tasks: [TaskItem] { workspace.tasks.filter { $0.threadID == thread.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 5) {
                if thread.parentID != nil {
                    Text(ThreadTreeProjection.path(to: thread.id, in: threads.threads))
                        .font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                }
                TextField("Thread title", text: binding(\.title), axis: .vertical)
                    .font(.title3.weight(.semibold)).textFieldStyle(.plain).lineLimit(1...3)
                HStack(spacing: 8) {
                    Picker("Status", selection: binding(\.status)) {
                        ForEach(ThreadStatus.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .labelsHidden().controlSize(.small).fixedSize()
                    Spacer()
                    Button(action: addChild) { Image(systemName: "folder.badge.plus") }
                        .help("New child Thread").accessibilityLabel("New child Thread")
                    Button {
                        if !NSWorkspace.shared.open(threads.fileURL(for: thread.id)) {
                            viewState.errorMessage = "Set a default Markdown editor in Finder to open this file."
                        }
                    } label: { Image(systemName: "doc.text") }
                        .help("Open Markdown in your editor").accessibilityLabel("Open Thread Markdown")
                }
                .buttonStyle(.plain)
                if viewState.isDirty(thread.id) { draftActions }
            }
            ThreadMemoryActions(thread: thread, workspace: workspace, threads: threads,
                                coordinator: coordinator, viewState: viewState)
            contextField("Current State", keyPath: \.currentState, placeholder: "Where the work stands now")
            contextField("Next Action", keyPath: \.nextAction, placeholder: "The next concrete step")
            taskSection
            contextField("Blockers", keyPath: \.blockers, placeholder: "What is blocking progress?")
            contextField("Resume Point", keyPath: \.resumePoint, placeholder: "Where to pick up next time")
            contextField("Summary", keyPath: \.summary, placeholder: "A short description of this Thread")
            contextField("Notes", keyPath: \.notes, placeholder: "Notes and decisions", lines: 3...10)
            if !draft.progressHistory.isEmpty {
                contextField("Earlier Markdown Notes", keyPath: \.progressHistory,
                             placeholder: "Unstructured progress notes", lines: 2...8)
            }
            contextField("Linked Resources", keyPath: \.linkedResources, placeholder: "URLs, file references, or Markdown links", lines: 2...6)
            ForEach(resourceLinks, id: \.absoluteString) { url in
                Link(destination: url) {
                    Label(url.absoluteString, systemImage: "arrow.up.right")
                        .font(.caption).lineLimit(1).truncationMode(.middle)
                }
                .help(url.absoluteString)
            }
            Text("Last activity: \(thread.lastActivity.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .confirmationDialog("Discard this local draft and load the Markdown file?", isPresented: $confirmDiscard) {
            Button("Discard Draft and Reload", role: .destructive) {
                perform { try viewState.reloadDiscardingDraft(thread.id, in: threads) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var draftActions: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Unsaved draft").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Reload…") { confirmDiscard = true }
                Button("Save") { perform { try viewState.save(thread.id, in: threads) } }
                    .keyboardShortcut("s", modifiers: [.command])
            }
            .controlSize(.small)
            if viewState.hasConflict(thread) || viewState.errorMessage != nil {
                Text("Your draft is retained. Reload to use the file version, or keep both versions as separate Threads.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Save Local Copy") {
                    perform { coordinator.selectedThreadID = try viewState.saveLocalCopy(thread.id, in: threads) }
                }
                .controlSize(.small)
            }
        }
    }

    private var taskSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Tasks").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text("\(tasks.filter { !$0.isCompleted }.count)").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("Add Task…", action: addTask)
                    Button("Link Existing Task…", action: linkTask)
                } label: { Image(systemName: "plus").frame(width: 22, height: 22) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .accessibilityLabel("Add or link a task")
            }
            if tasks.isEmpty { Button("Add a task…", action: addTask).buttonStyle(.plain).foregroundStyle(.secondary).padding(.vertical, 6) }
            ForEach(taskRows, id: \.task.id) { row in
                VStack(alignment: .leading, spacing: 0) {
                    TaskRow(task: row.task, store: workspace,
                            addSubtask: { addSubtask(row.task.id) }, editDetails: { editTask(row.task.id) },
                            openHistory: { openTaskHistory(row.task.id) })
                    if row.task.dueDate != nil || row.task.priority != nil || row.depth > 3 {
                        HStack(spacing: 8) {
                            if let due = row.task.dueDate { Text(due, format: .dateTime.day().month().year()) }
                            if let priority = row.task.priority { Text("Priority \(priority)") }
                            if row.depth > 3 { Text("Level \(row.depth + 1)") }
                        }
                        .font(.caption2).foregroundStyle(.secondary).padding(.leading, 32)
                    }
                }
                .padding(.leading, CGFloat(min(row.depth, 3)) * 10)
            }
        }
    }

    private var taskRows: [(task: TaskItem, depth: Int)] {
        let ids = Set(tasks.map(\.id))
        let children = Dictionary(grouping: tasks, by: \.parentTaskID)
        func sorted(_ values: [TaskItem]) -> [TaskItem] { values.sorted { $0.sortOrder < $1.sortOrder } }
        var pending = sorted(tasks.filter { $0.parentTaskID == nil || !ids.contains($0.parentTaskID!) }).reversed().map { ($0, 0) }
        var seen = Set<UUID>()
        var result: [(TaskItem, Int)] = []
        while let (task, depth) = pending.popLast(), seen.insert(task.id).inserted {
            result.append((task, depth))
            pending.append(contentsOf: sorted(children[task.id] ?? []).reversed().map { ($0, depth + 1) })
        }
        return result
    }

    private func contextField(_ title: String, keyPath: WritableKeyPath<ThreadRecord, String>, placeholder: String,
                              lines: ClosedRange<Int> = 2...5) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            TextField(placeholder, text: binding(keyPath), axis: .vertical)
                .textFieldStyle(.plain).lineLimit(lines)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.45), in: RoundedRectangle(cornerRadius: 4))
                .accessibilityLabel(title)
        }
    }
    private func binding<Value>(_ keyPath: WritableKeyPath<ThreadRecord, Value>) -> Binding<Value> {
        Binding(get: { viewState.value(for: thread)[keyPath: keyPath] }, set: { value in
            var draft = viewState.value(for: thread)
            draft[keyPath: keyPath] = value
            viewState.update(draft, base: thread)
        })
    }
    private var resourceLinks: [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        let source = draft.linkedResources
        var seen = Set<URL>()
        return detector.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap { result in
            guard let url = result.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  seen.insert(url).inserted else { return nil }
            return url
        }
    }
    private func perform(_ action: () throws -> Void) {
        viewState.errorMessage = nil
        viewState.feedback = nil
        do { try action() } catch { viewState.errorMessage = error.localizedDescription }
    }
}

@MainActor
private struct ThreadNameSheet: View {
    let title: String
    let detail: String?
    let save: (String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var error: String?
    @FocusState private var focused: Bool

    init(title: String, initialName: String, detail: String? = nil, save: @escaping (String) throws -> Void) {
        self.title = title; self.detail = detail; self.save = save
        _name = State(initialValue: initialName)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            if let detail { Text("Parent: \(detail)").font(.caption).foregroundStyle(.secondary) }
            TextField("Thread title", text: $name).focused($focused).onSubmit(submit)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save", action: submit).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).frame(width: 320).onAppear { focused = true }
    }
    private func submit() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do { try save(name); dismiss() } catch { self.error = error.localizedDescription }
    }
}

@MainActor
private struct ThreadTaskEditor: View {
    @ObservedObject var workspace: WorkspaceStore
    @ObservedObject var threads: ThreadStore
    @ObservedObject var coordinator: ThreadsCoordinator
    let task: TaskItem?
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var threadID: UUID?
    @State private var parentTaskID: UUID?
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var priority: Int?
    @State private var error: String?

    init(workspace: WorkspaceStore, threads: ThreadStore, coordinator: ThreadsCoordinator,
         task: TaskItem?, threadID: UUID?, parentTaskID: UUID?) {
        self.workspace = workspace; self.threads = threads; self.coordinator = coordinator; self.task = task
        _title = State(initialValue: task?.title ?? "")
        _threadID = State(initialValue: threadID)
        _parentTaskID = State(initialValue: parentTaskID)
        _hasDueDate = State(initialValue: task?.dueDate != nil)
        _dueDate = State(initialValue: task?.dueDate ?? Date())
        _priority = State(initialValue: task?.priority == 0 ? nil : task?.priority)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(task == nil ? (parentTaskID == nil ? "New Task" : "New Subtask") : "Task Details").font(.headline)
            TextField("Task title", text: $title, axis: .vertical).lineLimit(1...3)
            Picker("Thread", selection: $threadID) {
                Text("No Thread (Inbox)").tag(Optional<UUID>.none)
                ForEach(threads.threads) { thread in
                    Text(ThreadTreeProjection.path(to: thread.id, in: threads.threads)).tag(Optional(thread.id))
                }
            }
            .onChange(of: threadID) { _, _ in parentTaskID = nil }
            Picker("Parent Task", selection: $parentTaskID) {
                Text("None").tag(Optional<UUID>.none)
                ForEach(availableParents) { task in Text(task.title).tag(Optional(task.id)) }
            }
            Toggle("Due date", isOn: $hasDueDate)
            if hasDueDate { DatePicker("Date", selection: $dueDate, displayedComponents: .date) }
            Picker("Priority", selection: $priority) {
                Text("None").tag(Optional<Int>.none)
                Text("Low (1)").tag(Optional(1))
                Text("Normal (2)").tag(Optional(2))
                Text("High (3)").tag(Optional(3))
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            Text("Tasks use SidePad’s existing task store.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save", action: submit).keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20).frame(width: 340)
    }
    private var availableParents: [TaskItem] {
        var excluded = Set<UUID>()
        if let task {
            var pending = [task.id]
            while let id = pending.popLast(), excluded.insert(id).inserted {
                pending.append(contentsOf: workspace.tasks.filter { $0.parentTaskID == id }.map(\.id))
            }
        }
        return workspace.tasks.filter { $0.threadID == threadID && !excluded.contains($0.id) }
    }
    private func submit() {
        do {
            if let threadID, !threads.threads.contains(where: { $0.id == threadID }) {
                throw TaskLinkError.invalid("The selected Thread no longer exists. Choose another Thread.")
            }
            let due = hasDueDate ? Calendar.current.startOfDay(for: dueDate) : nil
            if let task {
                guard workspace.tasks.first(where: { $0.id == task.id }) == task else {
                    throw TaskLinkError.invalid("This task changed while its details were open. Close this form and reopen it to review the latest version.")
                }
                try workspace.editTask(task.id, threadID: threadID, parentTaskID: parentTaskID,
                                       dueDate: due, priority: priority)
                workspace.updateTask(task.id, title: title)
            } else {
                _ = try coordinator.addTask(title: title, threadID: threadID, parentTaskID: parentTaskID,
                                            dueDate: due, priority: priority)
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

@MainActor
private struct ThreadLinkTaskSheet: View {
    @ObservedObject var workspace: WorkspaceStore
    let threadID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Link Existing Task").font(.headline)
            Text("Move a task and its subtasks into this Thread.").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(workspace.tasks.filter { $0.threadID != threadID && $0.parentTaskID == nil }) { task in
                        Button(task.title) {
                            do { try workspace.linkTask(task.id, to: threadID, parentTaskID: nil); dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                        .buttonStyle(.plain).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
                    }
                }
            }
            .frame(maxHeight: 240)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack { Spacer(); Button("Cancel") { dismiss() } }
        }
        .padding(20).frame(width: 330)
    }
}
