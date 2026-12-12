import AppKit
import SwiftUI

/// Kept by the panel so switching to Today or a website never discards a local draft.
@MainActor
final class ThreadsViewState: ObservableObject {
    @Published var search = ""
    @Published var treeExpanded = false
    @Published var expandedIDs = Set<UUID>()
    let capture = CaptureDraft()
    @Published var checkpoint: CheckpointDraft?
    @Published private(set) var browserAnchor: UUID?
    @Published var captureExpanded = false

    func open(_ id: UUID, coordinator: ThreadsCoordinator) {
        if treeExpanded { browserAnchor = id }
        treeExpanded = false
        coordinator.selectedThreadID = id
    }

    func back(coordinator: ThreadsCoordinator) {
        if treeExpanded {
            search = ""
            browserAnchor = nil
            treeExpanded = false
        } else {
            treeExpanded = browserAnchor != nil
        }
        coordinator.selectedThreadID = nil
    }

    func browse(coordinator: ThreadsCoordinator) {
        if let id = coordinator.selectedThreadID { browserAnchor = id }
        coordinator.selectedThreadID = nil
        treeExpanded = true
    }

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
        if feedback != nil { feedback = nil }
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
        if draft.status != current.status {
            draft.progressEvents.append(ProgressEvent(timestamp: draft.updatedAt,
                summary: "Thread status changed to \(draft.status.rawValue)", source: .manual,
                snapshot: ProgressSnapshot(thread: draft)))
        }
        try store.save(draft)
        discard(id)
        feedback = "Saved to Markdown"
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
    @ObservedObject var attachments: AttachmentStore
    @ObservedObject var coordinator: ThreadsCoordinator
    @ObservedObject var viewState: ThreadsViewState
    @State private var sheet: ThreadsSheet?
    let moveRegion: InteractionRegion
    @FocusState private var searchFocused: Bool
    @State private var focusSearchOnAppear = false
    @State private var requestCaptureFocus = false
    @State private var composerHeight: CGFloat = 86
    @State private var availableHeight: CGFloat = 575
    @Environment(\.workspaceMode) private var mode
    @State private var contentWidth: CGFloat = 0
    private var split: Bool {
        selectedThread != nil && !viewState.treeExpanded && DesktopLayout.split(mode, contentWidth: contentWidth)
    }
    @State private var confirmDiscard = false
    @StateObject private var pins: ProjectPinsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(workspace: WorkspaceStore, threads: ThreadStore, settings: AISettingsStore,
         attachments: AttachmentStore, coordinator: ThreadsCoordinator, viewState: ThreadsViewState, moveRegion: InteractionRegion) {
        self.moveRegion = moveRegion
        self.workspace = workspace; self.threads = threads; self.settings = settings
        self.attachments = attachments; self.coordinator = coordinator; self.viewState = viewState
        _pins = StateObject(wrappedValue: ProjectPinsStore(library: threads.directory))
    }

    private var selectedThread: ThreadRecord? {
        guard let id = coordinator.selectedThreadID else { return nil }
        return threads.threads.first { $0.id == id } ?? viewState.drafts[id]
    }
    private var compact: Bool { availableHeight < 380 }
    var body: some View {
        VStack(spacing: 0) {
            if let plan = coordinator.pendingPlan {
                review(plan)
            } else if let draft = viewState.checkpoint, draft.thread.id == selectedThread?.id {
                moveRegion.overlay(alignment: .leading) {
                    Text(tr("Checkpoint")).font(PadStyle.title).padding(.leading, PadStyle.gutter).allowsHitTesting(false)
                }.frame(height: HeaderMetrics.regularHeight)
                CheckpointEditor(draft: draft, tasks: workspace.tasks.filter { $0.threadID == draft.thread.id },
                    threads: threads, onCancel: { viewState.checkpoint = nil }, onSaved: {
                        viewState.checkpoint = nil
                        viewState.feedback = "Checkpoint saved"
                    })
            } else if compact && (viewState.captureExpanded || coordinator.isLoading) {
                compactCapture
            } else {
                navigation
                HStack(spacing: 0) {
                    if split {
                        ScrollViewReader { proxy in
                            ScrollView {
                                projectBrowser.padding(.horizontal, 12).padding(.vertical, 8)
                            }
                            .onAppear {
                                if let id = coordinator.selectedThreadID { proxy.scrollTo(id, anchor: .center) }
                            }
                        }
                        .frame(width: min(296, max(218, contentWidth * 0.30)))
                        Divider()
                    }
                    VStack(spacing: 0) {
                        pages
                        status
                        if let thread = selectedThread, viewState.isDirty(thread.id) {
                            draftActions(thread)
                        } else {
                            quickCapture
                        }
                    }
                    .frame(maxWidth: 850)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { contentWidth = $0 }
        // At 575 pt the inline composer reaches its maximum height of 230 pt.
        .onGeometryChange(for: CGFloat.self) { min(575, $0.size.height.rounded()) }
            action: { availableHeight = $0 }
        .onChange(of: compact) { _, short in
            if short && settings.canUseAICapture && (!viewState.capture.text.isEmpty || !attachments.pending.isEmpty) {
                viewState.captureExpanded = true
            }
        }
        .sheet(item: $sheet) { sheetContent($0) }
        .onAppear {
            if settings.provider == .deepSeek { settings.refreshCredentialStatus() }
            pins.seedIfNeeded(from: threads.threads)
        }
        .onChange(of: threads.threads.map(\.id)) { _, _ in
            pins.reconcile(with: threads.threads)
            pins.seedIfNeeded(from: threads.threads)
            if selectedThread == nil { coordinator.selectedThreadID = nil }
        }
        .onChange(of: coordinator.selectedThreadID) { _, _ in
            viewState.feedback = nil
            coordinator.feedback = nil
        }
        .task(id: viewState.feedback ?? coordinator.feedback) {
            guard viewState.feedback != nil || coordinator.feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            viewState.feedback = nil
            coordinator.feedback = nil
        }
        .confirmationDialog(tr("Discard this local draft and load the Markdown file?"), isPresented: $confirmDiscard,
                            titleVisibility: .visible) {
            Button(tr("Discard Draft and Reload"), role: .destructive) {
                guard let thread = selectedThread else { return }
                perform { try viewState.reloadDiscardingDraft(thread.id, in: threads) }
            }
            Button(tr("Cancel"), role: .cancel) {}
        }
    }

    private var pages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: PadStyle.sectionGap) {
                    if let thread = selectedThread, !viewState.treeExpanded {
                        ThreadDetailView(thread: thread, workspace: workspace, threads: threads,
                            coordinator: coordinator, viewState: viewState, back: back,
                            addTask: { sheet = .createTask(thread.id, nil) },
                            addSubtask: { sheet = .createTask(thread.id, $0) },
                            editTask: { sheet = .taskDetails($0) },
                            openTaskHistory: { sheet = .taskProgress($0) },
                            linkTask: { sheet = .linkTask(thread.id) },
                            addChild: { sheet = .createThread(thread.id) })
                            .id(thread.id)
                            .transition(.opacity)
                    } else if viewState.treeExpanded {
                        projectBrowser
                            .onAppear {
                                if let anchor = viewState.browserAnchor, !focusSearchOnAppear {
                                    proxy.scrollTo(anchor, anchor: .center)
                                }
                            }
                            .transition(.opacity)
                    } else {
                        projectsLanding.transition(.opacity)
                    }
                }
                .padding(.horizontal, PadStyle.gutter).padding(.top, 6).padding(.bottom, PadStyle.sectionGap)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id("pageTop")
            }
            .onChange(of: coordinator.selectedThreadID) { _, id in
                if id != nil || !viewState.treeExpanded { proxy.scrollTo("pageTop", anchor: .top) }
            }
            .animation(PadMotion.navigation.animation(reduced: reduceMotion), value: coordinator.selectedThreadID)
            .animation(PadMotion.navigation.animation(reduced: reduceMotion), value: viewState.treeExpanded)
        }
    }

    private func back() {
        if !viewState.treeExpanded && viewState.browserAnchor != nil && !viewState.search.isEmpty {
            focusSearchOnAppear = true
        }
        viewState.back(coordinator: coordinator)
    }

    private func browse() {
        if split || viewState.treeExpanded { searchFocused = true }
        else {
            focusSearchOnAppear = true
            viewState.browse(coordinator: coordinator)
        }
    }

    private var navigation: some View {
        moveRegion
            .accessibilityLabel(tr("Drag SidePad window"))
            .overlay {
                HStack(spacing: 2) {
                    if selectedThread != nil || viewState.treeExpanded {
                        let destination = !viewState.treeExpanded && viewState.browserAnchor != nil ? tr("All Projects") : tr("Projects")
                        Button(action: back) {
                            Label(destination, systemImage: "chevron.left")
                                .font(PadStyle.body.weight(.medium)).lineLimit(1)
                                .padding(.horizontal, PadStyle.rowInset).frame(minHeight: PadStyle.controlHeight)
                        }
                        .buttonStyle(PadRowStyle())
                        .keyboardShortcut("[", modifiers: .command)
                        .accessibilityLabel(tr("Back to {0}", destination))
                    } else {
                        Text(tr("Threads")).font(PadStyle.title).padding(.leading, PadStyle.rowInset)
                            .accessibilityAddTraits(.isHeader).allowsHitTesting(false)
                    }
                    Spacer(minLength: 0)
                    Button(action: browse) { Image(systemName: "magnifyingglass").padIcon(tr("Search all projects")) }
                        .buttonStyle(PadRowStyle()).keyboardShortcut("f", modifiers: .command)
                    Menu {
                        Button(tr("New Project…")) { sheet = .createThread(nil) }.disabled(threads.isReadOnly)
                        if let selectedThread {
                            Button(tr("New Child Thread…")) { sheet = .createThread(selectedThread.id) }.disabled(threads.isReadOnly)
                            Button(tr("New Project Task…")) { sheet = .createTask(selectedThread.id, nil) }
                        }
                        Button(tr("New Inbox Task…")) { sheet = .createTask(nil, nil) }
                    } label: { Image(systemName: "plus").padIcon(tr("Create a project or task")) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden)
                        .fixedSize().accessibilityLabel(tr("Create a project or task"))
                    Menu {
                        if let selectedThread {
                            Button(tr("Rename Project…")) { sheet = .rename(selectedThread.id) }
                                .disabled(threads.isReadOnly || viewState.isDirty(selectedThread.id))
                            pinActions(selectedThread)
                            Button(tr("Open Markdown")) { openMarkdown(selectedThread.id) }
                            Divider()
                        }
                        Button(tr("Reload Markdown")) {
                            perform { try threads.reload(); viewState.feedback = "Markdown reloaded. Local drafts retained." }
                        }
                        if coordinator.canUndo {
                            Button(tr("Undo Last Batch")) { perform { try coordinator.undo() } }
                        }
                    } label: { Image(systemName: "ellipsis").padIcon(tr("Project actions")) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel(tr("Project actions"))
                }
                .padding(.horizontal, PadStyle.rowInset)
            }
            .frame(height: HeaderMetrics.regularHeight)
    }

    private var projectsLanding: some View {
        VStack(alignment: .leading, spacing: 8) {
            if threads.threads.isEmpty {
                Text(tr("No projects yet")).font(PadStyle.heading).padding(.top, 18)
                Text(tr("Create a project to keep notes, tasks and checkpoints together."))
                    .font(PadStyle.body).foregroundStyle(.secondary)
                Button(tr("Create Project…")) { sheet = .createThread(nil) }
                    .padding(.vertical, 8).disabled(threads.isReadOnly)
            } else {
                Text(tr("Pinned Projects")).font(PadStyle.heading).foregroundStyle(.secondary)
                    .padding(.leading, PadStyle.rowInset).accessibilityAddTraits(.isHeader)
                let pinned = pins.projects(in: threads.threads)
                if pinned.isEmpty {
                    Text(tr("Pin the projects you want to come back to."))
                        .font(PadStyle.body).foregroundStyle(.secondary).padding(.vertical, 20)
                }
                ForEach(pinned) { thread in
                    projectRow(thread)
                        .contextMenu {
                            pinActions(thread)
                            Button(tr("Rename…")) { sheet = .rename(thread.id) }
                                .disabled(threads.isReadOnly || viewState.isDirty(thread.id))
                            Button(tr("Open Markdown")) { openMarkdown(thread.id) }
                        }
                }
            }
            Divider().padding(.horizontal, PadStyle.rowInset)
            Button(action: browse) {
                HStack(spacing: 8) {
                    Image(systemName: "folder").frame(width: 18)
                    Text(tr("All Projects"))
                    Spacer()
                    Text("\(threads.threads.count)").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(PadStyle.metadata)
                }
                .font(PadStyle.body).foregroundStyle(.secondary)
                .padding(.horizontal, PadStyle.rowInset).frame(minHeight: 40).contentShape(Rectangle())
            }
            .buttonStyle(PadRowStyle())
        }
    }

    private func projectRow(_ thread: ThreadRecord) -> some View {
        Button { openProject(thread.id) } label: {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "folder.fill").font(.title3).foregroundStyle(Color.accentColor)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(viewState.value(for: thread).title).font(PadStyle.heading).lineLimit(1)
                        if viewState.isDirty(thread.id) { Text(tr("Draft")).font(PadStyle.metadata).foregroundStyle(.secondary) }
                    }
                    Text(ProjectResumeProjection.next(thread: thread, tasks: workspace.tasks).displayText)
                        .font(PadStyle.secondary).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 2)
                Image(systemName: "chevron.right").font(PadStyle.metadata.weight(.medium)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, PadStyle.rowInset).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(PadRowStyle())
        .accessibilityLabel(tr("Open {0}. {1}Next: {2}", thread.title, viewState.isDirty(thread.id) ? tr("Unsaved draft. ") : "", ProjectResumeProjection.next(thread: thread, tasks: workspace.tasks).displayText))
    }

    private var projectBrowser: some View {
        let rows = ThreadTreeProjection.rows(in: threads.threads, expanded: viewState.expandedIDs, search: viewState.search)
        let drafts = viewState.drafts.values.filter { draft in !threads.threads.contains { $0.id == draft.id } }
            .sorted { $0.title < $1.title }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(tr("Search all projects"), text: $viewState.search).textFieldStyle(.plain)
                    .focused($searchFocused)
                    .accessibilityLabel(tr("Search all projects, including archived"))
                    .onSubmit { if let first = rows.first { openProject(first.id) } }
                    .task {
                        guard focusSearchOnAppear else { return }
                        await Task.yield()
                        searchFocused = true
                        focusSearchOnAppear = false
                    }
                if !viewState.search.isEmpty {
                    Button { viewState.search = ""; searchFocused = true } label: {
                        Image(systemName: "xmark.circle.fill").padIcon(tr("Clear project search"))
                    }.buttonStyle(PadRowStyle()).keyboardShortcut(.cancelAction)
                }
            }
            .padding(.leading, 10).padding(.trailing, 4).frame(minHeight: PadStyle.controlHeight)
            .padField(focused: searchFocused)
            Text(viewState.search.isEmpty ? tr("Pin up to two projects. Archived projects are included.") :
                    tr("{0} matching project{1}", rows.count, rows.count == 1 ? "" : "s"))
                .font(PadStyle.secondary).foregroundStyle(.secondary)
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(rows) { row in treeRow(row).id(row.id) }
                ForEach(drafts) { draft in
                    Button { openProject(draft.id) } label: {
                        Label(tr("{0} — local draft", draft.title), systemImage: "pencil")
                            .font(PadStyle.secondary).frame(maxWidth: .infinity, minHeight: PadStyle.controlHeight, alignment: .leading)
                    }
                    .buttonStyle(PadRowStyle())
                }
                if rows.isEmpty && drafts.isEmpty {
                    Text(viewState.search.isEmpty ? tr("Create a project with the + menu.") : tr("Try a different project name, summary or current state."))
                        .foregroundStyle(.secondary).padding(.vertical, 12)
                }
            }
        }
        .onExitCommand {
            if viewState.search.isEmpty { back() }
            else { viewState.search = ""; searchFocused = true }
        }
    }

    private func treeRow(_ row: ThreadTreeRow) -> some View {
        HStack(spacing: 0) {
            if row.hasChildren && viewState.search.isEmpty {
                Button {
                    if !viewState.expandedIDs.insert(row.id).inserted { viewState.expandedIDs.remove(row.id) }
                } label: {
                    Image(systemName: viewState.expandedIDs.contains(row.id) ? "chevron.down" : "chevron.right")
                        .font(PadStyle.metadata.weight(.medium)).frame(width: split ? 22 : 26, height: 40).contentShape(Rectangle())
                }
                .buttonStyle(PadRowStyle())
                .accessibilityLabel("\(viewState.expandedIDs.contains(row.id) ? tr("Collapse") : tr("Expand")) \(row.thread.title)")
            } else if viewState.search.isEmpty {
                Color.clear.frame(width: split ? 22 : 26, height: 1).accessibilityHidden(true)
            }
            Button { openProject(row.id) } label: {
                HStack(spacing: split ? 5 : 8) {
                    Image(systemName: statusSymbol(row.thread.status)).foregroundStyle(.secondary).frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewState.value(for: row.thread).title)
                            .lineLimit(split ? 2 : 1).fixedSize(horizontal: false, vertical: true)
                        if row.thread.status == .archived || !viewState.search.isEmpty {
                            Text(row.thread.status == .archived ? tr("Archived") : row.breadcrumb)
                                .font(PadStyle.metadata).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    if viewState.isDirty(row.id) { Image(systemName: "pencil").accessibilityLabel(tr("Unsaved draft")) }
                    Spacer(minLength: 0)
                    if !split {
                        Image(systemName: "chevron.right").font(PadStyle.metadata).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, split ? 5 : 8).frame(maxWidth: .infinity, minHeight: 40).contentShape(Rectangle())
            }
            .buttonStyle(PadRowStyle(selected: coordinator.selectedThreadID == row.id)).help(row.breadcrumb)
            .accessibilityAddTraits(coordinator.selectedThreadID == row.id ? .isSelected : [])
            Menu { pinActions(row.thread) } label: {
                Image(systemName: pins.contains(row.id) ? "pin.fill" : "pin")
                    .font(PadStyle.secondary).foregroundStyle(pins.contains(row.id) ? Color.accentColor : Color.secondary)
                    .frame(width: 36, height: 40).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .accessibilityLabel(tr("Pin options for {0}", row.thread.title))
        }
        .padding(.leading, CGFloat(min(row.depth, 3)) * 12)
        .contextMenu {
            pinActions(row.thread)
            Button(tr("New Child Thread…")) { sheet = .createThread(row.id) }.disabled(threads.isReadOnly)
            Button(tr("Rename…")) { sheet = .rename(row.id) }.disabled(threads.isReadOnly || viewState.isDirty(row.id))
            Menu(tr("Move to")) {
                Button(tr("Top Level")) { change(row.thread) { $0.parentID = nil } }
                let excluded = ThreadTreeProjection.descendants(of: row.id, in: threads.threads)
                ForEach(threads.threads.filter { !excluded.contains($0.id) }) { parent in
                    Button(ThreadTreeProjection.path(to: parent.id, in: threads.threads)) { change(row.thread) { $0.parentID = parent.id } }
                }
            }.disabled(threads.isReadOnly || viewState.isDirty(row.id))
            Menu(tr("Status")) {
                ForEach(ThreadStatus.allCases, id: \.self) { status in
                    Button(tr(status.rawValue.capitalized)) { change(row.thread) { $0.status = status } }
                }
            }.disabled(threads.isReadOnly || viewState.isDirty(row.id))
            Button(tr("Open Markdown")) { openMarkdown(row.id) }
        }
    }

    @ViewBuilder private func pinActions(_ thread: ThreadRecord) -> some View {
        if pins.contains(thread.id) {
            Button(tr("Unpin Project")) { pins.unpin(thread.id) }
            if pins.ids.first != thread.id { Button(tr("Move Pin First")) { pins.moveFirst(thread.id) } }
            if pins.ids.last != thread.id { Button(tr("Move Pin Last")) { pins.moveLast(thread.id) } }
        } else {
            Button(tr("Pin Project")) { pins.pin(thread.id) }.disabled(pins.ids.count >= 2)
            if pins.ids.count >= 2 { Text(tr("Unpin a project to make room")) }
        }
    }

    private func openProject(_ id: UUID) {
        searchFocused = false
        viewState.open(id, coordinator: coordinator)
    }

    private func review(_ plan: IntentPlan) -> some View {
        VStack(spacing: 0) {
            moveRegion.overlay(alignment: .leading) {
                Text(tr("Review changes")).font(PadStyle.title).padding(.leading, PadStyle.gutter)
                    .accessibilityAddTraits(.isHeader).allowsHitTesting(false)
            }.frame(height: HeaderMetrics.regularHeight)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let error = viewState.errorMessage ?? coordinator.errorMessage { PadNotice(message: error) }
                    Text(tr("Nothing changes until you apply this proposal.")).font(PadStyle.secondary).foregroundStyle(.secondary)
                    IntentPlanPreviewView(plan: plan, items: coordinator.pendingPreview)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PadStyle.gutter).padding(.bottom, PadStyle.gutter)
            }
            Divider()
            HStack {
                Button(tr("Discard")) {
                    coordinator.discardPending()
                    viewState.submittedCaptureText = nil
                    viewState.errorMessage = nil
                    coordinator.feedback = nil
                    resumeCapture()
                }.keyboardShortcut(.cancelAction)
                Spacer(minLength: 4)
                Button(tr("Apply Changes")) {
                    perform {
                        try coordinator.confirmPending()
                        if let id = coordinator.selectedThreadID { openProject(id) }
                        attachments.markSubmitted()
                        clearSubmittedCapture()
                        resumeCapture()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(plan.needsClarification || threads.isReadOnly || workspace.isReadOnly)
            }
            .controlSize(.small).padding(12)
        }
    }

    @ViewBuilder private var status: some View {
        if let error = viewState.errorMessage ?? coordinator.errorMessage ?? attachments.errorMessage ?? threads.errorMessage {
            ScrollView {
                PadNotice(message: error, dismiss: threads.isReadOnly ? nil : { dismissError() })
                    .padding(.horizontal, PadStyle.gutter).padding(.vertical, 4)
            }.frame(maxHeight: 68)
        } else if let feedback = viewState.feedback ?? coordinator.feedback {
            Text(displayMessage(feedback)).font(PadStyle.secondary).foregroundStyle(.secondary).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PadStyle.gutter).padding(.vertical, 4)
        }
    }

    private func dismissError() {
        if viewState.errorMessage != nil { viewState.errorMessage = nil }
        else if coordinator.errorMessage != nil { coordinator.errorMessage = nil }
        else if attachments.errorMessage != nil { attachments.clearError() }
        else { threads.errorMessage = nil }
    }

    private func resumeCapture() {
        viewState.captureExpanded = true
        requestCaptureFocus = true
    }

    private var composer: some View {
        CaptureComposerView(draft: viewState.capture, settings: settings, attachments: attachments,
            isLoading: coordinator.isLoading, hasPendingPlan: coordinator.pendingPlan != nil,
            submit: capture, cancel: { coordinator.cancel() }, requestFocus: $requestCaptureFocus)
    }

    // At minimum height two stacked scroll views would each show fragments
    // of a row. Give the draft one scroll area and keep its destination visible.
    @ViewBuilder private var compactCapture: some View {
        moveRegion.overlay {
            HStack(spacing: PadStyle.rowInset) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(tr("AI Capture")).font(PadStyle.heading).accessibilityAddTraits(.isHeader)
                    Text(selectedThread?.title ?? tr("All Projects"))
                        .font(PadStyle.secondary).foregroundStyle(.secondary).lineLimit(1)
                }.allowsHitTesting(false)
                Spacer(minLength: 2)
                if !coordinator.isLoading {
                    Button(tr("Close")) {
                        viewState.captureExpanded = false
                        requestCaptureFocus = false
                    }.keyboardShortcut(.cancelAction).controlSize(.small)
                }
            }.padding(.horizontal, PadStyle.gutter)
        }.frame(height: HeaderMetrics.regularHeight)
        status
        ScrollView {
            composer.padding(.horizontal, PadStyle.gutter).padding(.vertical, PadStyle.rowInset)
        }.scrollBounceBehavior(.basedOnSize)
    }

    private var quickCapture: some View {
        VStack(spacing: 6) {
            if !compact && (settings.canUseAICapture || viewState.captureExpanded || coordinator.isLoading) {
                ScrollView {
                    composer.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min((availableHeight * 0.4).rounded(), composerHeight))
            }
            HStack(spacing: 4) {
                Button { sheet = .createTask(selectedThread?.id, nil) } label: {
                    Label(tr("New Task"), systemImage: "plus")
                        .padding(.horizontal, 6).frame(minHeight: PadStyle.iconTarget)
                }
                .buttonStyle(PadRowStyle()).help(selectedThread == nil ? tr("Add to Inbox") : tr("Add to this project"))
                Spacer(minLength: 0)
                if (compact || !settings.canUseAICapture) && !coordinator.isLoading {
                    Button {
                        if viewState.captureExpanded { viewState.captureExpanded = false }
                        else { resumeCapture() }
                    } label: {
                        HStack(spacing: 4) {
                            Text(tr("AI Capture"))
                            Image(systemName: viewState.captureExpanded ? "chevron.down" : "chevron.up").font(PadStyle.metadata)
                        }.padding(.horizontal, 6).frame(minHeight: PadStyle.iconTarget)
                    }.buttonStyle(PadRowStyle())
                        .accessibilityValue(viewState.captureExpanded ? tr("Expanded") : tr("Collapsed"))
                } else if coordinator.canUndo {
                    Button(tr("Undo Last Batch")) { perform { try coordinator.undo() } }.controlSize(.small)
                }
            }
            .font(PadStyle.secondary.weight(.medium))
        }
        .padding(.horizontal, PadStyle.gutter).padding(.bottom, PadStyle.smallGap)
    }

    private func draftActions(_ thread: ThreadRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 4) {
                Text(tr("Unsaved")).font(PadStyle.secondary).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button(tr("Reload…")) { confirmDiscard = true }
                Button(tr("Save")) { perform { try viewState.save(thread.id, in: threads) } }
                    .keyboardShortcut("s", modifiers: .command).buttonStyle(.borderedProminent)
                    .disabled(threads.isReadOnly)
            }.controlSize(.small)
            if viewState.hasConflict(thread) || viewState.errorMessage != nil ||
               !threads.threads.contains(where: { $0.id == thread.id }) {
                Button(tr("Save Local Copy")) {
                    perform { openProject(try viewState.saveLocalCopy(thread.id, in: threads)) }
                }.controlSize(.small).help(tr("Keep both versions as separate projects"))
            }
        }.padding(.horizontal, PadStyle.gutter).padding(.bottom, PadStyle.rowInset)
    }

    @ViewBuilder private func sheetContent(_ sheet: ThreadsSheet) -> some View {
        switch sheet {
        case let .createThread(parent):
            ThreadNameSheet(title: parent == nil ? tr("New Project") : tr("New Child Thread"), initialName: "",
                            detail: parent.flatMap { id in threads.threads.first { $0.id == id }?.title }) { title in
                let id = try coordinator.createThread(title: title, parentID: parent)
                if let parent { viewState.expandedIDs.insert(parent) }
                openProject(id)
            }
        case let .rename(id):
            if let thread = threads.threads.first(where: { $0.id == id }) {
                ThreadNameSheet(title: tr("Rename Project"), initialName: thread.title) { name in
                    guard !viewState.isDirty(id), !threads.isReadOnly else { throw IntentError.stale }
                    var draft = thread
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
        guard settings.canUseAICapture, !coordinator.isLoading, coordinator.pendingPlan == nil,
              !attachments.isImporting, !attachments.isCaptureActive else { return }
        viewState.errorMessage = nil
        viewState.feedback = nil
        let text = viewState.capture.text
        viewState.submittedCaptureText = text
        Task {
            do {
                let contexts = try attachments.beginCapture()
                defer { attachments.endCapture() }
                let inputs = contexts.map { value in
                    AIInputAttachment(name: value.name, type: value.kind, extraction: value.extraction,
                        text: value.text, notice: value.notice + (value.truncated ? tr(" Extracted text was truncated to the attachment budget.") : ""))
                }
                if await coordinator.capture(text, attachments: inputs) { clearSubmittedCapture() }
            } catch { viewState.errorMessage = error.localizedDescription }
        }
    }
    private func clearSubmittedCapture() {
        if viewState.capture.text == viewState.submittedCaptureText { viewState.capture.text = "" }
        viewState.submittedCaptureText = nil
    }
    private func change(_ thread: ThreadRecord, edit: (inout ThreadRecord) -> Void) {
        guard !viewState.isDirty(thread.id), !threads.isReadOnly else { return }
        var draft = thread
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
    let back: () -> Void
    let addTask: () -> Void
    let addSubtask: (UUID) -> Void
    let editTask: (UUID) -> Void
    let openTaskHistory: (UUID) -> Void
    let linkTask: () -> Void
    let addChild: () -> Void
    @State private var showContext = false
    @State private var showTasks = false
    @State private var showCompletedTasks = false
    @State private var showHistory = false
    @State private var showResources = false
    @State private var showNotebook = false
    @State private var showBlockers = false
    @State private var editingNext = false
    @State private var originalNext = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var nextFocused: Bool

    private var draft: ThreadRecord { viewState.value(for: thread) }
    private var tasks: [TaskItem] { workspace.tasks.filter { $0.threadID == thread.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: PadStyle.sectionGap) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(draft.title).font(PadStyle.title).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Menu {
                        ForEach(ThreadStatus.allCases, id: \.self) { status in
                            Button(tr(status.rawValue.capitalized)) {
                                guard !threads.isReadOnly, !viewState.isDirty(thread.id) else { return }
                                var changed = thread; changed.status = status
                                viewState.update(changed, base: thread)
                                perform { try viewState.save(thread.id, in: threads) }
                            }
                        }
                    } label: {
                        Text(tr(draft.status.rawValue.capitalized)).font(PadStyle.secondary).foregroundStyle(.secondary)
                            .frame(minHeight: 24).contentShape(Rectangle())
                    }
                    .disabled(threads.isReadOnly || viewState.isDirty(thread.id))
                    .help(viewState.isDirty(thread.id) ? tr("Save your edits before changing status") : tr("Project status"))
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(tr("Project status: {0}", tr(draft.status.rawValue)))
                }
                Spacer(minLength: 0)
                ThreadMemoryActions(thread: thread, workspace: workspace, threads: threads,
                                    coordinator: coordinator, viewState: viewState)
            }
            ProjectResumeTimeline(thread: thread, tasks: workspace.tasks,
                showHistory: { showHistory.toggle() }, openTask: openTaskHistory,
                setNext: {
                    if !editingNext { originalNext = draft.nextAction; editingNext = true }
                    nextFocused = true
                })
            if editingNext {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(tr("One concrete next step"), text: binding(\.nextAction), axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(1...4).focused($nextFocused)
                        .accessibilityLabel(tr("Next step"))
                        .task { await Task.yield(); nextFocused = true }
                    Button(tr("Cancel"), action: cancelNext).controlSize(.small).keyboardShortcut(.cancelAction)
                }
            }
            HStack(spacing: 4) {
                Button { showHistory.toggle() } label: {
                    Label(tr("History"), systemImage: "clock.arrow.circlepath")
                        .padding(.horizontal, 6).frame(minHeight: PadStyle.controlHeight)
                }
                .buttonStyle(PadRowStyle(selected: showHistory))
                .accessibilityValue(showHistory ? tr("Expanded") : tr("Collapsed"))
                Spacer(minLength: 0)
                Button {
                    guard !coordinator.isLoading, viewState.checkpoint == nil else { return }
                    viewState.checkpoint = CheckpointDraft(thread: thread)
                } label: {
                    Label(tr("Checkpoint"), systemImage: "bookmark")
                        .padding(.horizontal, 6).frame(minHeight: PadStyle.controlHeight)
                }
                .buttonStyle(PadRowStyle())
                .foregroundStyle(Color.accentColor)
                .disabled(threads.isReadOnly || viewState.isDirty(thread.id) || thread.status == .archived ||
                          coordinator.isLoading || viewState.checkpoint != nil)
                .help(coordinator.isLoading ? tr("Wait for capture to finish") : thread.status == .archived ? tr("Reopen this project to save a checkpoint") :
                    viewState.isDirty(thread.id) ? tr("Save your edits first") : tr("Save where you stopped"))
            }
            .font(PadStyle.secondary.weight(.medium)).lineLimit(1)
            ProjectWorkflowActions(thread: thread, workspace: workspace)
            if showHistory {
                ProjectHistoryView(thread: thread, tasks: tasks)
                    .transition(.opacity)
            }
            if !draft.blockers.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                MemoryDisclosure(tr("Blockers"), symbol: "exclamationmark.circle", isExpanded: $showBlockers) {
                    Text(draft.blockers).font(PadStyle.body).textSelection(.enabled)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                MemoryDisclosure(tr("Tasks"), symbol: "checklist", detail: tr("{0} open", tasks.filter { !$0.isCompleted && $0.isAction }.count), isExpanded: $showTasks) {
                    taskSection
                }
                MemoryDisclosure(tr("Project Notebook"), symbol: "book", isExpanded: $showNotebook) {
                    NotebookPane(library: workspace.documents, doc: workspace.documents.document(.project(thread.id)),
                                 title: tr("Notebook")).id(thread.id).frame(height: 320)
                }
                MemoryDisclosure(tr("Project Context"), symbol: "text.alignleft", isExpanded: $showContext) {
                    projectContext
                }
                MemoryDisclosure(tr("Resources"), symbol: "link", isExpanded: $showResources) {
                    VStack(alignment: .leading, spacing: 8) {
                        if resourceLinks.isEmpty { Text(tr("No linked resources yet.")).font(PadStyle.secondary).foregroundStyle(.secondary) }
                        ForEach(resourceLinks, id: \.absoluteString) { url in
                            Button {
                                openReference(url)
                            } label: {
                                Label(url.isFileURL ? url.lastPathComponent : url.absoluteString, systemImage: url.isFileURL ? "doc" : "arrow.up.right")
                                    .font(PadStyle.body).lineLimit(2).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(PadRowStyle()).help(url.absoluteString)
                        }
                        contextField(tr("Links"), keyPath: \.linkedResources, placeholder: tr("A URL, file:/// path, or Markdown link"), lines: 1...4)
                    }
                }
                Button(action: addChild) {
                    Label(tr("Add Child Thread"), systemImage: "folder.badge.plus")
                        .font(PadStyle.secondary).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(PadRowStyle()).disabled(threads.isReadOnly)
            }
        }
        .animation(PadMotion.disclosure.animation(reduced: reduceMotion), value: showHistory)
        .onChange(of: viewState.isDirty(thread.id)) { _, dirty in
            if !dirty && !nextFocused { editingNext = false }
        }
        .onChange(of: thread.updatedAt) { _, _ in if !viewState.isDirty(thread.id) { editingNext = false } }
        .onExitCommand {
            if editingNext { cancelNext() }
            else if showHistory { showHistory = false }
            else if showContext || showTasks || showResources || showBlockers || showNotebook {
                showContext = false; showTasks = false; showResources = false; showBlockers = false; showNotebook = false
            } else { back() }
        }
    }

    private func cancelNext() {
        binding(\.nextAction).wrappedValue = originalNext
        editingNext = false
    }

    private var projectContext: some View {
        VStack(alignment: .leading, spacing: 10) {
            contextField(tr("Project title"), keyPath: \.title, placeholder: tr("Project name"), lines: 1...2)
            contextField(tr("Current State"), keyPath: \.currentState, placeholder: tr("Where the work stands now"))
            if !editingNext { contextField(tr("Next Step"), keyPath: \.nextAction, placeholder: tr("The next concrete step")) }
            contextField(tr("Blockers"), keyPath: \.blockers, placeholder: tr("What is blocking progress?"))
            contextField(tr("Legacy Resume Point"), keyPath: \.resumePoint, placeholder: tr("Earlier saved recovery note"))
            Divider()
            contextField(tr("Summary"), keyPath: \.summary, placeholder: tr("A short description of this Thread"))
            contextField(tr("Notes"), keyPath: \.notes, placeholder: tr("Notes and decisions"), lines: 2...8)
            if !thread.progressHistory.isEmpty || !draft.progressHistory.isEmpty {
                contextField(tr("Earlier Markdown Notes"), keyPath: \.progressHistory,
                             placeholder: tr("Unstructured progress notes"), lines: 2...8)
            }
            Text(tr("Last activity: {0}", thread.lastActivity.display(date: .abbreviated, time: .shortened)))
                .font(PadStyle.metadata).foregroundStyle(.secondary)
        }
    }

    private var taskSection: some View {
        let taskRows = ThreadOverviewProjection.incompleteRows(threadID: thread.id, tasks: tasks)
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Button(tr("Add Task…"), action: addTask)
                Button(tr("Link Existing…"), action: linkTask)
            }
            .controlSize(.small).padding(.bottom, 4)
            if taskRows.isEmpty {
                Text(tasks.isEmpty ? tr("No linked tasks yet.") : tr("All tasks complete."))
                    .font(PadStyle.secondary).foregroundStyle(.secondary).padding(.vertical, 6)
            }
            ForEach(taskRows) { row in
                VStack(alignment: .leading, spacing: 0) {
                    TaskRow(task: row.task, store: workspace,
                            addSubtask: { addSubtask(row.task.id) }, editDetails: { editTask(row.task.id) },
                            openHistory: { openTaskHistory(row.task.id) })
                    if let parentTitle = row.parentTitle, tasks.first(where: { $0.id == row.task.parentTaskID })?.isCompleted == true {
                        Text(tr("In {0}", parentTitle)).font(PadStyle.metadata).foregroundStyle(.secondary).padding(.leading, 32)
                    }
                    if row.task.dueDate != nil || row.task.priority != nil || row.depth > 3 {
                        HStack(spacing: 8) {
                            if let due = row.task.dueDate { Text(due, format: .dateTime.day().month().year()) }
                            if let priority = row.task.priority { Text(tr("Priority {0}", priority)) }
                            if row.depth > 3 { Text(tr("Level {0}", row.depth + 1)) }
                        }
                        .font(PadStyle.metadata).foregroundStyle(.secondary).padding(.leading, 32)
                    }
                }
                .padding(.leading, CGFloat(min(row.depth, 3)) * 10)
            }
            if tasks.contains(where: \.isCompleted) {
                MemoryDisclosure(tr("Completed"), symbol: "checkmark.circle", isExpanded: $showCompletedTasks) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(ThreadOverviewProjection.orderedTasks(threadID: thread.id, tasks: tasks).filter(\.isCompleted)) { task in
                            TaskRow(task: task, store: workspace,
                                addSubtask: { addSubtask(task.id) }, editDetails: { editTask(task.id) },
                                openHistory: { openTaskHistory(task.id) })
                        }
                    }
                }
            }
        }
    }

    private func contextField(_ title: String, keyPath: WritableKeyPath<ThreadRecord, String>, placeholder: String,
                              lines: ClosedRange<Int> = 2...5) -> some View {
        PadTextField(label: title, placeholder: placeholder, text: binding(keyPath), lines: lines)
    }
    private func binding<Value>(_ keyPath: WritableKeyPath<ThreadRecord, Value>) -> Binding<Value> {
        Binding(get: { viewState.value(for: thread)[keyPath: keyPath] }, set: { value in
            var draft = viewState.value(for: thread)
            draft[keyPath: keyPath] = value
            viewState.update(draft, base: thread)
        })
    }
    private func openReference(_ url: URL) {
        // A Markdown link is untrusted. Never pass it to a local app, script
        // or custom scheme handler. Reveal local paths for manual inspection.
        if url.isFileURL, url.host?.isEmpty != false, url.path.hasPrefix("/"),
           !url.path.hasPrefix("//"), FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else if let web = MemoryResourceLinks.webDestination(url), NSWorkspace.shared.open(web) {
            return
        } else {
            viewState.errorMessage = "Unavailable or unsafe link. Review its address or add a trusted location in Resume Workspace."
        }
    }

    private var resourceLinks: [URL] { MemoryResourceLinks.urls(in: draft.linkedResources) }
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
            Text(title).font(PadStyle.title)
            if let detail { Text(tr("Parent: {0}", detail)).font(PadStyle.secondary).foregroundStyle(.secondary) }
            TextField(tr("Project title"), text: $name).focused($focused).onSubmit(submit)
            if let error { Text(displayMessage(error)).font(PadStyle.secondary).foregroundStyle(PadStyle.error) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save"), action: submit).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padDialog().onAppear { focused = true }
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
    @FocusState private var titleFocused: Bool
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
            Text(task == nil ? (parentTaskID == nil ? tr("New Task") : tr("New Subtask")) : tr("Task Details")).font(PadStyle.title)
            TextField(tr("Task title"), text: $title, axis: .vertical).lineLimit(1...3).focused($titleFocused)
                .onAppear { titleFocused = true }
            Picker(tr("Thread"), selection: $threadID) {
                Text(tr("No Thread (Inbox)")).tag(Optional<UUID>.none)
                ForEach(threads.threads) { thread in
                    Text(ThreadTreeProjection.path(to: thread.id, in: threads.threads)).tag(Optional(thread.id))
                }
            }
            .onChange(of: threadID) { _, _ in parentTaskID = nil }
            Picker(tr("Parent Task"), selection: $parentTaskID) {
                Text(tr("None")).tag(Optional<UUID>.none)
                ForEach(availableParents) { task in Text(task.title).tag(Optional(task.id)) }
            }
            Toggle(tr("Due date"), isOn: $hasDueDate)
            if hasDueDate { DatePicker(tr("Date"), selection: $dueDate, displayedComponents: .date) }
            Picker(tr("Priority"), selection: $priority) {
                Text(tr("None")).tag(Optional<Int>.none)
                Text(tr("Low (1)")).tag(Optional(1))
                Text(tr("Normal (2)")).tag(Optional(2))
                Text(tr("High (3)")).tag(Optional(3))
            }
            if let error { Text(displayMessage(error)).font(PadStyle.secondary).foregroundStyle(PadStyle.error) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save"), action: submit).keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padDialog(width: 380)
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
                                       dueDate: due, priority: priority, title: title)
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
            Text(tr("Link Existing Task")).font(PadStyle.title)
            Text(tr("Move a task and its subtasks into this Thread.")).font(PadStyle.secondary).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    let available = workspace.tasks.filter { $0.threadID != threadID && $0.parentTaskID == nil }
                    if available.isEmpty { Text(tr("No tasks available to link.")).foregroundStyle(.secondary) }
                    ForEach(available) { task in
                        Button {
                            do { try workspace.linkTask(task.id, to: threadID, parentTaskID: nil); dismiss() }
                            catch { self.error = error.localizedDescription }
                        } label: {
                            Text(task.title).padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: PadStyle.controlHeight, alignment: .leading)
                        }
                        .buttonStyle(PadRowStyle())
                    }
                }
            }
            .frame(maxHeight: 240)
            if let error { Text(displayMessage(error)).font(PadStyle.secondary).foregroundStyle(PadStyle.error) }
            HStack { Spacer(); Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padDialog()
    }
}
