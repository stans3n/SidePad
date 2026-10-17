import Foundation

struct IntentInputContext: Codable, Sendable {
    struct ThreadReference: Codable, Sendable {
        var id: UUID; var title: String; var parentID: UUID?
        enum CodingKeys: String, CodingKey { case id, title, parentID = "parent_id" }
    }
    struct TaskReference: Codable, Sendable {
        var id: UUID; var title: String; var threadID: UUID?; var parentTaskID: UUID?
        enum CodingKeys: String, CodingKey { case id, title, threadID = "thread_id", parentTaskID = "parent_task_id" }
    }
    var localDate: String
    var timeZone: String
    var selectedThreadID: UUID?
    var threads: [ThreadReference]
    var tasks: [TaskReference]
    enum CodingKeys: String, CodingKey {
        case localDate = "local_date", timeZone = "timezone", selectedThreadID = "selected_thread_id", threads, tasks
    }
    init(threads: [ThreadRecord], tasks: [TaskItem], selectedThreadID: UUID?, now: Date, timeZone: TimeZone) throws {
        guard threads.count <= 200 else { throw IntentError.invalid("Threads 超过 200 项。请使用手动编辑；此原型限制 AI 上下文大小。") }
        self.localDate = IntentValidator.localDate(now, timeZone: timeZone); self.timeZone = timeZone.identifier
        self.selectedThreadID = selectedThreadID
        self.threads = threads.map { ThreadReference(id: $0.id, title: $0.title, parentID: $0.parentID) }
        // Tasks outside the selected Thread are unnecessary for creating Thread-level actions.
        let relevantTasks = tasks.filter { $0.threadID == selectedThreadID && !$0.isCompleted }
        guard relevantTasks.count <= 100 else { throw IntentError.invalid("当前 Thread 任务过多，请使用手动添加或选择更具体的子 Thread。") }
        self.tasks = relevantTasks.map { TaskReference(id: $0.id, title: $0.title, threadID: $0.threadID, parentTaskID: $0.parentTaskID) }
    }
    func json() throws -> String { String(decoding: try JSONEncoder().encode(self), as: UTF8.self) }
}

/// Intentionally handles explicit simple capture only; complex language stays with a provider or manual UI.
struct OfflineIntentParser: AIProvider {
    func parse(_ request: AIParseRequest) async throws -> Data {
        try Task.checkCancellation()
        let context = try JSONDecoder().decode(IntentInputContext.self, from: Data(request.contextJSON.utf8))
        let text = request.input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4000 else { throw IntentError.invalid("请输入简短的任务或项目名称。") }
        func clarify(_ question: String) throws -> Data {
            try JSONEncoder().encode(IntentPlan(confidence: 0, needsClarification: true, clarification: question))
        }
        let childPrefixes = ["child thread:", "child thread：", "子项目:", "子项目：", "子线程:", "子线程："]
        let threadPrefixes = ["thread:", "thread：", "project:", "project：", "项目:", "项目："]
        if let prefix = (childPrefixes + threadPrefixes).first(where: { text.lowercased().hasPrefix($0) }) {
            let title = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            let isChild = childPrefixes.contains(prefix)
            if isChild && context.selectedThreadID == nil { return try clarify("请先选择父 Thread，再创建子项目。") }
            guard !title.isEmpty, !title.contains("\n") else { return try clarify("请在项目指令后填写一个项目名称。") }
            return try JSONEncoder().encode(IntentPlan(operations: [IntentOperation(operation: .createThread,
                ref: "temp:thread", parentRef: isChild ? context.selectedThreadID?.uuidString : nil, title: title)]))
        }
        let complexMarkers = ["子项目", "下面", "里面", "下次", "目前", "记录", "项目", "删除", "更新", "移动", "标记", "归档", "rename", "project", "under ", "delete ", "update ", "archive ", "mark ", "move "]
        if complexMarkers.contains(where: { text.lowercased().contains($0) }) {
            return try clarify("离线模式支持直接输入任务、‘项目：名称’或‘子项目：名称’。层级批量操作和上下文更新请切换 AI 提供商，或使用手动编辑。")
        }
        let matching = context.threads.filter { text.localizedCaseInsensitiveContains($0.title) }
        if matching.count > 1 { return try clarify("请求中匹配到多个 Thread，请选择目标 Thread 后输入一个明确的任务名称。") }
        let selected = matching.first?.id ?? context.selectedThreadID
        var operations: [IntentOperation] = []
        for (index, raw) in text.split(separator: "\n").enumerated() {
            var title = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            for prefix in ["task:", "task：", "任务:", "任务：", "add task ", "添加任务 "] where title.lowercased().hasPrefix(prefix) {
                title = String(title.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines); break
            }
            var relative: String?
            for (prefix, value) in [("后天", "day_after_tomorrow"), ("明天", "tomorrow"), ("今天", "today"),
                                    ("day after tomorrow ", "day_after_tomorrow"), ("tomorrow ", "tomorrow"), ("today ", "today")] {
                if title.lowercased().hasPrefix(prefix) {
                    relative = value; title = String(title.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines); break
                }
            }
            // Do not guess dates embedded in prose or split a compound instruction into a malformed task.
            if title.range(of: #"\d{4}-\d{2}-\d{2}|\b(next|tomorrow|yesterday|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b|下周|明天|后天|昨天|\d+月\d+日|[；;]"#, options: [.regularExpression, .caseInsensitive]) != nil {
                return try clarify("此日期或多步请求超出离线模式。请使用开头的今天/明天/后天，或手动设置日期。")
            }
            guard !title.isEmpty else { return try clarify("请填写任务名称。") }
            operations.append(IntentOperation(operation: .createTask, ref: "temp:task\(index)", threadRef: selected?.uuidString,
                title: title, dueDate: relative.map { IntentDueDate(relative: $0, timeZone: request.timeZone.identifier) }))
        }
        return try JSONEncoder().encode(IntentPlan(operations: operations))
    }
}

struct IntentParserService {
    let provider: any AIProvider
    func parse(_ request: AIParseRequest) async throws -> IntentPlan {
        let data = try await provider.parse(request)
        try Task.checkCancellation()
        return try IntentValidator.decode(data)
    }
}
