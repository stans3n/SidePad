import Foundation
import Testing
@testable import SidePad

@MainActor
@Suite(.serialized)
struct PlanDayTests {
    private func fixture(_ body: (WorkspaceStore, ThreadsCoordinator, UserDefaults) throws -> Void) throws {
        let name = "SidePad.Plan.\(UUID())"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let defaults = try #require(UserDefaults(suiteName: name))
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: directory)
        }
        let workspace = WorkspaceStore(defaults: defaults)
        try body(workspace, ThreadsCoordinator(workspace: workspace, threads: ThreadStore(directory: directory),
                                               settings: AISettingsStore(defaults: defaults)), defaults)
    }

    @Test func civilDatesSurviveTimeChangeAndDST() throws {
        let day = try #require(PlanDay(id: "2026-10-04"))
        let sydney = try #require(TimeZone(identifier: "Australia/Sydney"))
        let noon = try #require(day.date(in: sydney))
        #expect(PlanDay(noon, zone: sydney) == day)
        #expect(day.adding(-1).id == "2026-10-03" && day.adding(1).id == "2026-10-05")
        #expect(PlanDay(id: "2026-02-30") == nil && PlanDay(id: "../secrets") == nil)
        try fixture { workspace, _, _ in
            workspace.refreshClock(now: noon, zone: sydney)
            #expect(workspace.capture("Finish", kind: .task, day: day))
            workspace.editingDay = day
            workspace.refreshClock(now: noon, zone: try #require(TimeZone(identifier: "America/Los_Angeles")))
            #expect(workspace.today == day.adding(-1))
            #expect(workspace.displayedDay == day)
            #expect(workspace.todayPageTasks.count == 1 && workspace.todayTasks.isEmpty)
            workspace.editingDay = nil
            workspace.selectedDay = nil
            workspace.refreshClock(now: noon.addingTimeInterval(86400), zone: sydney)
            #expect(workspace.displayedDay == day.adding(1))
            #expect(workspace.otherPlans.count == 1 && workspace.inboxTasks.isEmpty)
        }
    }

    @Test func carryAndFilePreserveHistoryAndCanonicalIdentity() throws {
        try fixture { workspace, coordinator, defaults in
            workspace.capture("准备材料 · Docs", kind: .idea)
            let id = try #require(workspace.inboxTasks.first?.id)
            try workspace.classify(id, as: .note, retain: true)
            #expect(workspace.retainedNotes.map(\.id) == [id] && workspace.inboxTasks.isEmpty)
            workspace.toggleCompleted(id)
            #expect(workspace.completedTasks.isEmpty)
            try workspace.classify(id, as: .task)
            let project = try coordinator.fileCapture(id, newTitle: "Writing")
            #expect(workspace.tasks.count == 1 && workspace.inboxTasks.isEmpty)
            #expect(workspace.tasks.first?.threadID == project)
            let other = try coordinator.createThread(title: "Another", parentID: nil)
            try coordinator.fileCapture(id, into: other)
            #expect(workspace.tasks.first?.threadID == other)
            try coordinator.undo()
            #expect(workspace.tasks.first?.threadID == project)
            let day = workspace.today
            workspace.schedule(id, on: day)
            workspace.schedule(id, on: day.adding(1))
            workspace.schedule(id, on: day.adding(1))
            workspace.updateTask(id, title: "Revised")
            workspace.selectedDay = day.adding(1)
            #expect(workspace.todayPageTasks.map(\.id) == [id])
            workspace.toggleCompleted(id)
            let copy = WorkspaceStore(defaults: defaults)
            #expect(copy.tasks.count == 1 && copy.completedTasks.first?.id == id)
            #expect(copy.tasks.first?.moves?.count == 1)
            #expect(copy.tasks.first?.moves?.first?.title == "准备材料 · Docs")
            #expect(copy.tasks.first?.moves?.first?.from == day)
            #expect(copy.tasks.first?.threadID == project)
            #expect(copy.tasks.first?.progressEvents?.count == 1)
        }
    }

    @Test func oldTaskSnapshotIsRecoverableAndDayIsFrozen() throws {
        try fixture { workspace, _, defaults in
            let key = "SidePad.workspace.v4"
            let old = TaskItem(title: "Original", todayDate: Date(), sortOrder: 1)
            try workspace.replaceTasks([old])
            let bytes = try #require(defaults.data(forKey: key))
            let restored = WorkspaceStore(defaults: defaults)
            #expect(restored.tasks.first?.planDay == PlanDay())
            #expect(defaults.data(forKey: WorkspaceStore.scheduleBackup) == bytes)
            restored.schedule(old.id, on: restored.today.adding(10))
            #expect(defaults.data(forKey: WorkspaceStore.scheduleBackup) == bytes)
            #expect(WorkspaceStore(defaults: defaults).tasks.first?.planDay == restored.today.adding(10))
        }
    }

    @Test func missingDestinationLeavesInboxIntact() throws {
        try fixture { workspace, coordinator, _ in
            workspace.capture("https://example.org", kind: .link)
            let original = workspace.inboxTasks
            #expect(throws: IntentError.self) { try coordinator.fileCapture(original[0].id, into: UUID()) }
            #expect(workspace.inboxTasks == original)
        }
    }
}
