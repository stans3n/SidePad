import SwiftUI

struct PlanHeader: View {
    @ObservedObject var store: WorkspaceStore
    @State private var calendar = false
    private var date: PlanDay { store.displayedDay }

    var body: some View {
        HStack(spacing: 0) {
            Button { calendar = true } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(date == store.today ? tr("Today") : date == store.today.adding(1) ? tr("Tomorrow") :
                             date == store.today.adding(-1) ? tr("Yesterday") : tr("Daily plan"))
                            .font(PadStyle.title).lineLimit(1)
                        Image(systemName: "chevron.down").font(PadStyle.metadata).foregroundStyle(.secondary)
                    }
                    Text(date.localNoon, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
                        .font(PadStyle.secondary).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 4).frame(minHeight: 44)
            }
            .buttonStyle(PadRowStyle()).help(tr("Choose a day"))
            .popover(isPresented: $calendar, arrowEdge: .bottom) {
                VStack {
                    DatePicker(tr("Plan date"), selection: Binding(get: { date.localNoon }, set: { select(PlanDay($0)) }),
                               displayedComponents: .date).datePickerStyle(.graphical).labelsHidden()
                    Button(tr("Go to Today")) { select(store.today) }
                }.padding()
            }
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    let count = store.todayPageTasks.lazy.filter { !$0.isCompleted && $0.isAction }.count
                    Text(count == 0 ? tr("All done") : tr("{0} remaining", count))
                        .lineLimit(1).font(PadStyle.secondary).monospacedDigit().foregroundStyle(.secondary)
                    if date != store.today { Button(tr("Today")) { select(store.today) }.buttonStyle(.link) }
                }.fixedSize().padding(.trailing, 8)
                Color.clear.frame(width: 0, height: 1)
            }.layoutPriority(-1)
            Button { select(date.adding(-1)) } label: {
                Image(systemName: "chevron.left").padIcon(tr("Previous day"))
            }.buttonStyle(PadRowStyle()).keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button { select(date.adding(1)) } label: {
                Image(systemName: "chevron.right").padIcon(tr("Next day"))
            }.buttonStyle(PadRowStyle()).keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
    }

    private func select(_ target: PlanDay) {
        guard NSApp.keyWindow?.hasMarkedInput != true else { NSSound.beep(); return }
        guard store.documents.document(.day(date)).flush() else { return }
        calendar = false
        store.selectedDay = target == store.today ? nil : target
    }
}

struct ItemScheduleSheet: View {
    @ObservedObject var store: WorkspaceStore
    let task: TaskItem
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Plan a day")).font(PadStyle.title)
            Text(task.title).lineLimit(3)
            DatePicker(tr("Schedule"), selection: $selected, displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden()
            HStack {
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Schedule")) { store.schedule(task.id, on: PlanDay(selected)); dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }.padDialog()
        .onAppear { selected = (task.scheduled ?? store.today).localNoon }
    }
}

struct FileCaptureSheet: View {
    let task: TaskItem
    @ObservedObject var coordinator: ThreadsCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var target: UUID?
    @State private var title = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("File in a project")).font(PadStyle.title)
            Text(task.title).lineLimit(3)
            Picker(tr("Project"), selection: $target) {
                Text(tr("New Thread…")).tag(nil as UUID?)
                ForEach(coordinator.threads.threads.filter { $0.status != .archived }) { thread in
                    Text(thread.title).tag(Optional(thread.id))
                }
            }
            if target == nil { TextField(tr("New project name"), text: $title) }
            Text(tr("Keeps the item’s history and moves its subtasks with it. Scheduled dates stay the same."))
                .font(PadStyle.secondary).foregroundStyle(.secondary)
            if let error { PadNotice(message: error) }
            HStack {
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("File in Project")) {
                    do {
                        try coordinator.fileCapture(task.id, into: target, newTitle: target == nil ? title : nil)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .disabled(target == nil && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }.padDialog()
    }
}

struct PlanMoves: View {
    let entries: [PlanHistory]
    @State private var expanded = false
    var body: some View {
        if !entries.isEmpty {
            DisclosureGroup(tr("Rescheduled · {0}", entries.count), isExpanded: $expanded) {
                ForEach(entries) { move in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(move.title).lineLimit(3)
                        Text(move.to.map { tr("Moved to {0}", $0.localNoon.display(time: .omitted)) } ?? tr("Moved off this plan"))
                            .font(PadStyle.metadata).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
                }
            }.font(PadStyle.secondary)
        }
    }
}
