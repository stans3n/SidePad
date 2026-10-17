import Foundation
import Combine

@MainActor
enum ActionExecutor {
    static func sameThreads(_ left: [ThreadRecord], _ right: [ThreadRecord]) -> Bool {
        left.sorted { $0.id.uuidString < $1.id.uuidString } == right.sorted { $0.id.uuidString < $1.id.uuidString }
    }
    static func apply(_ prepared: PreparedIntent, workspace: WorkspaceStore, threads: ThreadStore, confirmed: Bool = false) throws {
        guard !prepared.requiresConfirmation || confirmed else { throw IntentError.confirmationRequired }
        guard sameThreads(threads.threads, prepared.beforeThreads), workspace.tasks == prepared.beforeTasks else { throw IntentError.stale }
        try WorkspaceStore.validateTasks(prepared.afterTasks)
        // Every operation has already run on value copies. Disk conflict checks precede the first write.
        try threads.commit(prepared.afterThreads)
        do { try workspace.replaceTasks(prepared.afterTasks) }
        catch {
            // This path is defensive: TaskItem encoding and hierarchy were validated before the disk commit.
            try threads.commit(prepared.beforeThreads)
            throw error
        }
    }
}

@MainActor
final class ThreadsCoordinator: ObservableObject {
    let workspace: WorkspaceStore
    let threads: ThreadStore
    let settings: AISettingsStore
    @Published var selectedThreadID: UUID?
    @Published private(set) var isLoading = false
    @Published var feedback: String?
    @Published var errorMessage: String?
    @Published private(set) var pendingPlan: IntentPlan?
    @Published private(set) var pendingSummary = ""
    @Published private(set) var canUndo = false
    private var pending: PreparedIntent?
    private var undoStack: [PreparedIntent] = []
    private var parsingTask: Task<IntentPlan, Error>?
    private var requestID: UUID?

    init(workspace: WorkspaceStore, threads: ThreadStore, settings: AISettingsStore) {
        self.workspace = workspace; self.threads = threads; self.settings = settings
    }

    @discardableResult
    func capture(_ text: String) async -> Bool {
        guard !isLoading else { return false }
        errorMessage = nil; feedback = nil; discardPending()
        let id = UUID(); requestID = id; isLoading = true
        defer { if requestID == id { parsingTask = nil; isLoading = false; requestID = nil } }
        do {
            // Reload before assembling metadata so known external edits are visible to reference resolution.
            try threads.reload()
            let beforeThreads = threads.threads; let beforeTasks = workspace.tasks
            let selection = selectedThreadID; let providerKind = settings.provider
            let now = Date(); let timeZone = TimeZone.current
            let context = try IntentInputContext(threads: beforeThreads, tasks: beforeTasks, selectedThreadID: selection, now: now, timeZone: timeZone)
            let provider: any AIProvider = providerKind == .offline ? OfflineIntentParser() : try settings.makeProvider()
            let request = AIParseRequest(input: text, contextJSON: try context.json(), now: now, timeZone: timeZone)
            let parser = IntentParserService(provider: provider)
            let task = Task { try await parser.parse(request) }; parsingTask = task
            let plan = try await task.value
            guard requestID == id, !Task.isCancelled else { return false }
            guard ActionExecutor.sameThreads(beforeThreads, threads.threads), beforeTasks == workspace.tasks,
                  selectedThreadID == selection, settings.provider == providerKind else { throw IntentError.stale }
            let prepared = try IntentValidator.prepare(plan, threads: beforeThreads, tasks: beforeTasks,
                                                       selectedThreadID: selection, now: now, timeZone: timeZone)
            if prepared.requiresConfirmation {
                pending = prepared; pendingPlan = plan; pendingSummary = prepared.summary
                feedback = "请检查操作预览后确认。"
            } else { try execute(prepared); return true }
        } catch is CancellationError {
            if requestID == id { feedback = "已取消，未应用操作。" }
        } catch {
            if requestID == id { errorMessage = error.localizedDescription }
        }
        return false
    }

    func cancel() {
        parsingTask?.cancel(); parsingTask = nil; requestID = nil; isLoading = false
        feedback = "已取消，未应用操作。"
    }

    func confirmPending() throws {
        guard let pending else { return }
        try execute(pending, confirmed: true)
        discardPending()
    }
    func discardPending() { pending = nil; pendingPlan = nil; pendingSummary = "" }

    private func execute(_ prepared: PreparedIntent, confirmed: Bool = false) throws {
        try ActionExecutor.apply(prepared, workspace: workspace, threads: threads, confirmed: confirmed)
        var committed = prepared
        // The Markdown codec normalizes dates to milliseconds and section delimiters.
        // Undo must compare the canonical committed values, not pre-serialization drafts.
        committed.afterThreads = threads.threads
        committed.afterTasks = workspace.tasks
        undoStack.append(committed)
        if undoStack.count > 20 { undoStack.removeFirst() }
        canUndo = true; errorMessage = nil
        feedback = "已完成 \(prepared.afterTasks.count - prepared.beforeTasks.count) 个任务、\(prepared.afterThreads.count - prepared.beforeThreads.count) 个 Thread 的新增或上下文更新。可撤销。"
        if let first = prepared.createdThreadIDs.first { selectedThreadID = first }
    }

    @discardableResult
    func createThread(title: String, parentID: UUID?) throws -> UUID {
        let plan = IntentPlan(operations: [IntentOperation(operation: .createThread, ref: "temp:manual", parentRef: parentID?.uuidString, title: title)])
        let prepared = try IntentValidator.prepare(plan, threads: threads.threads, tasks: workspace.tasks, selectedThreadID: nil)
        try execute(prepared)
        return prepared.createdThreadIDs[0]
    }

    @discardableResult
    func addTask(title: String, threadID: UUID?, parentTaskID: UUID? = nil, dueDate: Date? = nil, priority: Int? = nil) throws -> UUID {
        let due = dueDate.map { IntentDueDate(date: IntentValidator.localDate($0, timeZone: .current), timeZone: TimeZone.current.identifier) }
        let plan = IntentPlan(operations: [IntentOperation(operation: parentTaskID == nil ? .createTask : .createSubtask,
            ref: "temp:manual", parentRef: parentTaskID?.uuidString, threadRef: threadID?.uuidString,
            title: title, dueDate: due, priority: priority)])
        let prepared = try IntentValidator.prepare(plan, threads: threads.threads, tasks: workspace.tasks, selectedThreadID: threadID)
        try execute(prepared)
        return prepared.afterTasks.last!.id
    }

    func undo() throws {
        guard let previous = undoStack.last else { return }
        guard ActionExecutor.sameThreads(threads.threads, previous.afterThreads), workspace.tasks == previous.afterTasks else { throw IntentError.stale }
        // commit also checks the actual files, so Undo cannot erase a later external edit.
        let reversal = PreparedIntent(beforeThreads: previous.afterThreads, afterThreads: previous.beforeThreads,
            beforeTasks: previous.afterTasks, afterTasks: previous.beforeTasks, requiresConfirmation: false,
            summary: "Undo", createdThreadIDs: [])
        try ActionExecutor.apply(reversal, workspace: workspace, threads: threads)
        undoStack.removeLast(); canUndo = !undoStack.isEmpty
        if let selectedThreadID, !threads.threads.contains(where: { $0.id == selectedThreadID }) { self.selectedThreadID = nil }
        feedback = "已撤销。"; errorMessage = nil
    }
}
