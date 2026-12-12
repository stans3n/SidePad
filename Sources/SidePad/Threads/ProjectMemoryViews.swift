import AppKit
import SwiftUI

struct MemoryDisclosure<Content: View>: View {
    let title: String
    let symbol: String
    var detail: String?
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, symbol: String, detail: String? = nil, isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.symbol = symbol; self.detail = detail
        _isExpanded = isExpanded; self.content = content
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { isExpanded.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: symbol).frame(width: 18)
                    Text(title).foregroundStyle(.primary)
                    Spacer(minLength: 2)
                    if let detail { Text(detail).font(PadStyle.metadata) }
                    Image(systemName: "chevron.right").font(PadStyle.metadata.weight(.medium))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .font(PadStyle.body).foregroundStyle(.secondary).padding(.horizontal, PadStyle.rowInset)
                .frame(maxWidth: .infinity, minHeight: 36).contentShape(Rectangle())
            }
            .buttonStyle(PadRowStyle())
            .accessibilityLabel(title).accessibilityValue([detail, isExpanded ? tr("Expanded") : tr("Collapsed")].compactMap { $0 }.joined(separator: ", "))
            if isExpanded {
                content().padding(.top, 4).padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
        }
        .animation(PadMotion.disclosure.animation(reduced: reduceMotion), value: isExpanded)
    }
}

struct ProjectResumeTimeline: View {
    let thread: ThreadRecord
    let tasks: [TaskItem]
    let showHistory: () -> Void
    let openTask: (UUID) -> Void
    let setNext: () -> Void
    private var previous: ProjectResumeStep? { ProjectResumeProjection.previous(thread: thread, tasks: tasks) }
    private var next: ProjectResumeStep { ProjectResumeProjection.next(thread: thread, tasks: tasks) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let previous {
                station(title: tr("Previous"), text: previous.text, completed: true, connected: true, date: previous.timestamp) {
                    showHistory()
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "circle.dashed").font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 18, height: 20)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("Previous")).font(PadStyle.secondary).foregroundStyle(.secondary)
                        Text(tr("No checkpoint or completed step recorded.")).font(PadStyle.body).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, PadStyle.rowInset).padding(.vertical, 8)
            }
            station(title: tr("Next Step"), text: next.displayText, completed: false, connected: false, date: nil) {
                if let taskID = next.taskID { openTask(taskID) } else { setNext() }
            }
        }
    }

    private func station(title: String, text: String, completed: Bool, connected: Bool, date: Date?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 4) {
                    Image(systemName: completed ? "circle.fill" : "circle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(completed ? Color.secondary : Color.accentColor)
                        .frame(width: 18, height: 20)
                    if connected { Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: 1).frame(minHeight: 24) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(title).font(PadStyle.secondary.weight(.medium)).foregroundStyle(.secondary)
                        Spacer(minLength: 2)
                        if let date { Text(date, format: .dateTime.month(.abbreviated).day()).font(PadStyle.metadata).foregroundStyle(.secondary) }
                    }
                    Text(text).font(PadStyle.body.weight(completed ? .regular : .medium))
                        .foregroundStyle(completed ? .secondary : .primary)
                        .lineLimit(4).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.bottom, connected ? 12 : 4)
            }
            .padding(.horizontal, PadStyle.rowInset).padding(.top, 4).padding(.bottom, 4)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(PadRowStyle()).help(text)
        .accessibilityLabel("\(title): \(text)")
    }
}

struct ProjectHistoryEntry: Identifiable {
    let id: String
    let timestamp: Date
    let title: String
    let kind: String
    let symbol: String
    let event: ProgressEvent?
    let checkpoint: ThreadCheckpoint?
}

enum ProjectHistoryProjection {
    static func entries(thread: ThreadRecord, tasks: [TaskItem]) -> [ProjectHistoryEntry] {
        var seen = Set<UUID>()
        let events = (thread.progressEvents + tasks.filter { $0.threadID == thread.id }.flatMap { $0.progressEvents ?? [] })
            .filter { seen.insert($0.id).inserted }
        var entries = events.map { event in
            let completion = event.taskCompleted == true && event.summary == "Task completed"
            return ProjectHistoryEntry(id: "event-\(event.id)", timestamp: event.timestamp,
                title: event.taskTitle.map { "\(event.summary) · \($0)" } ?? event.summary,
                kind: completion ? "Task completed" : (event.taskID != nil ? "Task activity" : "Project update"),
                symbol: completion ? "checkmark.circle.fill" : "text.bubble", event: event, checkpoint: nil)
        }
        entries += thread.checkpoints.map { checkpoint in
            ProjectHistoryEntry(id: "checkpoint-\(checkpoint.id)", timestamp: checkpoint.createdAt,
                title: checkpoint.note, kind: "Checkpoint", symbol: "bookmark.fill", event: nil, checkpoint: checkpoint)
        }
        entries.append(ProjectHistoryEntry(id: "created-\(thread.id)", timestamp: thread.createdAt,
            title: "Project created", kind: "Created", symbol: "plus.circle", event: nil, checkpoint: nil))
        return entries.enumerated().sorted {
            if $0.element.timestamp != $1.element.timestamp { return $0.element.timestamp > $1.element.timestamp }
            return $0.offset > $1.offset
        }.map(\.element)
    }
}

struct ProjectHistoryView: View {
    let thread: ThreadRecord
    let tasks: [TaskItem]
    @State private var selectedID: String?
    @State private var limit = 50
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let entries = ProjectHistoryProjection.entries(thread: thread, tasks: tasks)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(tr("History")).font(PadStyle.heading)
                Spacer()
                Text(tr("{0} entries", entries.count)).font(PadStyle.metadata).foregroundStyle(.secondary)
            }.padding(.bottom, 4)
            ForEach(Array(entries.prefix(limit))) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    Button { selectedID = selectedID == entry.id ? nil : entry.id } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: entry.symbol).font(PadStyle.secondary).foregroundStyle(.secondary).frame(width: 18).padding(.top, 3)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.checkpoint == nil && entry.event == nil ? tr(entry.title) : entry.title).font(PadStyle.body).lineLimit(selectedID == entry.id ? nil : 2)
                                Text("\(tr(entry.kind)) · \(entry.timestamp.display(date: .abbreviated, time: .shortened))")
                                    .font(PadStyle.metadata).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(PadStyle.metadata).foregroundStyle(.secondary)
                                .rotationEffect(.degrees(selectedID == entry.id ? 90 : 0)).padding(.top, 5)
                        }
                        .padding(8).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(PadRowStyle())
                        .accessibilityValue(selectedID == entry.id ? tr("Expanded") : tr("Collapsed"))
                    if selectedID == entry.id { evidence(entry).padding(.leading, 34).padding(.bottom, 12).transition(.opacity) }
                }
            }
            if entries.count > limit {
                Button(tr("Load Earlier 50")) { limit += 50 }
                    .frame(maxWidth: .infinity, minHeight: 36).buttonStyle(.borderless)
            }
        }
        .animation(PadMotion.disclosure.animation(reduced: reduceMotion), value: selectedID)
    }

    @ViewBuilder private func evidence(_ entry: ProjectHistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(entry.timestamp.display(time: .standard)).font(PadStyle.metadata).foregroundStyle(.secondary).textSelection(.enabled)
            if let checkpoint = entry.checkpoint {
                Text(tr("Saved checkpoint · {0}", tr(checkpoint.origin.rawValue))).font(PadStyle.secondary).foregroundStyle(.secondary)
                if let snapshot = checkpoint.snapshot { MemorySnapshotView(snapshot: snapshot) }
                if !checkpoint.relatedTaskIDs.isEmpty {
                    let titles = checkpoint.relatedTaskIDs.map { id in tasks.first(where: { $0.id == id })?.title ?? id.uuidString }
                    Text(tr("Related tasks: {0}", titles.joined(separator: ", ")))
                        .help(checkpoint.relatedTaskIDs.map(\.uuidString).joined(separator: ", "))
                        .font(PadStyle.metadata).foregroundStyle(.secondary).textSelection(.enabled)
                }
                ForEach(MemoryResourceLinks.urls(in: checkpoint.resources.joined(separator: "\n")), id: \.absoluteString) { url in
                    if let web = MemoryResourceLinks.webDestination(url) {
                        Link(destination: web) { Text(verbatim: web.absoluteString) }
                            .font(PadStyle.secondary).lineLimit(2)
                    } else {
                        Text(verbatim: url.isFileURL ? url.path : url.absoluteString)
                            .font(PadStyle.secondary).textSelection(.enabled)
                            .help(tr("Review local locations in Resume Workspace"))
                    }
                }
            } else if let event = entry.event {
                Text(tr("Recorded activity · {0}", tr(event.source.rawValue))).font(PadStyle.secondary).foregroundStyle(.secondary)
                if let completed = event.taskCompleted {
                    Text(completed ? tr("Task was complete") : tr("Task was open")).font(PadStyle.secondary).foregroundStyle(.secondary)
                }
                MemorySnapshotView(snapshot: event.snapshot)
                if let raw = event.rawInput, !raw.isEmpty {
                    Text(tr("Original input")).font(PadStyle.secondary.weight(.medium))
                    Text(raw).font(PadStyle.secondary).textSelection(.enabled)
                }
            } else {
                Text(tr("Creation time from the saved record. No earlier state was recorded.")).font(PadStyle.secondary).foregroundStyle(.secondary)
            }
        }
    }
}

struct MemorySnapshotView: View {
    let snapshot: ProgressSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            field(tr("Current State"), snapshot.currentState)
            field(tr("Next Step"), snapshot.nextAction)
            field(tr("Blockers"), snapshot.blockers)
            field(tr("Legacy Resume Point"), snapshot.resumePoint)
            if [snapshot.currentState, snapshot.nextAction, snapshot.blockers, snapshot.resumePoint].allSatisfy(\.isEmpty) {
                Text(tr("No state fields were recorded for this entry.")).font(PadStyle.secondary).foregroundStyle(.secondary)
            }
        }
    }
    @ViewBuilder private func field(_ title: String, _ value: String) -> some View {
        if !value.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(PadStyle.secondary.weight(.medium)).foregroundStyle(.secondary)
                Text(value).font(PadStyle.secondary).textSelection(.enabled)
            }
        }
    }
}

/// Kept by the panel across workspace switches. The baseline and checkpoint ID
/// stay immutable for conflict detection and idempotent retries.
@MainActor
final class CheckpointDraft: ObservableObject {
    let thread: ThreadRecord
    let id = UUID()
    @Published var note = ""
    @Published var nextAction: String
    @Published var currentState: String
    @Published var blockers: String
    @Published var resources = ""
    @Published var relatedTaskIDs = Set<UUID>()
    @Published var showDetails = false

    init(thread: ThreadRecord) {
        self.thread = thread
        nextAction = thread.nextAction
        currentState = thread.currentState
        blockers = thread.blockers
    }

    var isDirty: Bool {
        !note.isEmpty || nextAction != thread.nextAction || currentState != thread.currentState ||
            blockers != thread.blockers || !resources.isEmpty || !relatedTaskIDs.isEmpty
    }

    func save(in store: ThreadStore) throws {
        try store.addCheckpoint(threadID: thread.id, note: note,
            nextAction: nextAction == thread.nextAction ? nil : nextAction,
            currentState: currentState == thread.currentState ? nil : currentState,
            blockers: blockers == thread.blockers ? nil : blockers,
            resources: resources.split(separator: "\n").map(String.init),
            relatedTaskIDs: relatedTaskIDs.sorted { $0.uuidString < $1.uuidString },
            expectedThread: thread, checkpointID: id)
    }
}

struct CheckpointEditor: View {
    @ObservedObject var draft: CheckpointDraft
    let tasks: [TaskItem]
    @ObservedObject var threads: ThreadStore
    let onCancel: () -> Void
    let onSaved: () -> Void
    @State private var confirming = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Label(draft.thread.title, systemImage: "folder").font(PadStyle.secondary)
                        .foregroundStyle(.secondary).lineLimit(2)
                    PadTextField(label: tr("Where did you stop?"), placeholder: tr("A short note for next time…"),
                                 text: $draft.note, lines: 3...8, initiallyFocused: !draft.isDirty)
                    MemoryDisclosure(tr("More details"), symbol: "slider.horizontal.3", isExpanded: $draft.showDetails) {
                        VStack(alignment: .leading, spacing: 10) {
                            PadTextField(label: tr("Next Step"), placeholder: tr("What to do next"), text: $draft.nextAction, lines: 1...4)
                            PadTextField(label: tr("Current State"), placeholder: tr("Where the work stands"), text: $draft.currentState, lines: 1...4)
                            PadTextField(label: tr("Blockers"), placeholder: tr("What is in the way"), text: $draft.blockers, lines: 1...4)
                            PadTextField(label: tr("Resources"), placeholder: tr("One link per line"), text: $draft.resources, lines: 1...4)
                            if !tasks.isEmpty {
                                Text(tr("Related tasks")).font(PadStyle.secondary.weight(.medium))
                                ForEach(tasks) { task in
                                    Toggle(task.title, isOn: Binding(get: { draft.relatedTaskIDs.contains(task.id) }, set: {
                                        if $0 { draft.relatedTaskIDs.insert(task.id) } else { draft.relatedTaskIDs.remove(task.id) }
                                    })).font(PadStyle.secondary).toggleStyle(.checkbox)
                                }
                            }
                        }
                    }
                }.padding(.horizontal, PadStyle.gutter).padding(.vertical, 6)
            }
            if let error {
                ScrollView { PadNotice(message: error).padding(.horizontal, PadStyle.gutter) }.frame(maxHeight: 64)
            }
            Divider()
            HStack(spacing: 4) {
                Button(tr("Cancel")) {
                    if draft.isDirty { confirming = true } else { onCancel() }
                }.keyboardShortcut(.cancelAction)
                Spacer(minLength: 0)
                Button(tr("Save Checkpoint")) {
                    do { try draft.save(in: threads); onSaved() }
                    catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
                .disabled(draft.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || threads.isReadOnly)
            }
            .padding(12).controlSize(.small)
        }
        .confirmationDialog(tr("Discard this checkpoint draft?"), isPresented: $confirming, titleVisibility: .visible) {
            Button(tr("Discard Draft"), role: .destructive, action: onCancel)
            Button(tr("Keep Editing"), role: .cancel) {}
        }
    }
}
