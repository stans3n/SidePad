import AppKit
import Testing
@testable import SidePad

@MainActor @Suite(.serialized)
struct CreationTests {
    private let key = "SidePad.workspace.v4"

    private func isolated(_ test: (UserDefaults) throws -> Void) throws {
        let name = "SidePad.Creation." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try test(defaults)
    }

    @Test func dayCaptureKeepsItsCivilDateAcrossMidnightAndRestart() throws {
        try isolated { defaults in
            let store = WorkspaceStore(defaults: defaults)
            let base = try #require(PlanDay(id: "2026-12-31"))
            let days = [-31, -1, 0, 1, 32].map(base.adding)
            store.refreshClock(now: base.localNoon)
            for day in days {
                store.selectedDay = day
                let target = CaptureDestination.day(store.defaultCaptureDay)
                #expect(target.date == day)
                let options = target.options(initial: day, today: base)
                #expect(options.count == (day == base ? 2 : 3))
                #expect(Set(options.map(\.0)).count == options.count)
                #expect(store.capture(day.id, kind: .task, day: target.date))
            }
            let frozen = CaptureDestination.day(store.defaultCaptureDay)
            store.refreshClock(now: base.adding(1).localNoon)
            #expect(frozen.date == days.last)
            #expect(CaptureDestination.day(base).label(today: store.today).contains("2026"))
            #expect(CaptureDestination.day(base.adding(1)).label(today: base).contains("2027"))
            let manual = CaptureDestination.day(base.adding(4))
            #expect(manual.options(initial: base, today: store.today).count == 4)
            #expect(store.capture("Other", kind: .task, day: manual.date))
            store.selection = .tasks
            #expect(store.defaultCaptureDay == store.today)
            #expect(store.capture("Inbox", kind: .task, day: CaptureDestination.inbox.date))
            let copy = WorkspaceStore(defaults: defaults)
            #expect(copy.tasks.compactMap(\.scheduled) == days + [base.adding(4)])
            #expect(copy.inboxTasks.map(\.title) == ["Inbox"])
        }
    }

    @Test func countActionsBeforeFiltering() throws {
        try isolated { defaults in
            let store = WorkspaceStore(defaults: defaults)
            let day = store.today
            @MainActor func scope() -> TaskScope { TaskScope(store.tasks, on: day) }
            #expect(scope().status == nil)
            for kind in [CaptureKind.note, .link, .idea] {
                #expect(store.capture(kind.rawValue, kind: kind, day: day))
            }
            #expect(scope().total == 0 && scope().status == nil)
            #expect(scope().visible(showCompleted: false).count == 3)
            #expect(store.capture("Only action", kind: .task, day: day))
            let id = try #require(store.tasks.last?.id)
            for visible in [true, false] {
                store.showCompletedToday = visible
                #expect(scope().remaining == 1 && scope().status == tr("{0} remaining", 1))
                store.toggleCompleted(id)
                #expect(scope().completed == 1 && scope().status == tr("All done"))
                #expect(store.todayPageTasks.count == (visible ? 4 : 3))
                #expect(scope().visible(showCompleted: true).last?.id == id)
                #expect(store.showCompletedToday == visible)
                store.toggleCompleted(id)
                #expect(store.todayPageTasks.count == 4)
            }
            store.schedule(id, on: day.adding(1))
            #expect(scope().status == nil)
            #expect(TaskScope(store.tasks).remaining == 1)
            #expect(TaskScope(store.tasks, on: day.adding(1)).remaining == 1)
        }
    }

    @Test func cachedSectionsFollowEditsMovesAndMidnight() throws {
        try isolated { defaults in
            let store = WorkspaceStore(defaults: defaults)
            let today = store.today, next = today.adding(1)
            #expect(store.overview.scope.total == 0 && store.dayPlan.scope.total == 0)
            #expect(store.capture("Read", kind: .task, day: today))
            let id = try #require(store.tasks.first?.id)
            #expect(store.todayTasks.first?.id == id && store.dayPlan.scope.remaining == 1)
            store.schedule(id, on: next)
            #expect(store.todayTasks.isEmpty && store.otherPlans.first?.id == id)
            #expect(store.dayPlan.moves.count == 1 && store.dayPlan.scope.status == nil)
            store.selectedDay = next
            #expect(store.dayPlan.moves.isEmpty && store.dayPlan.scope.remaining == 1)
            store.selectedDay = nil
            store.refreshClock(now: next.localNoon)
            #expect(store.dayPlan.scope.remaining == 1 && store.todayTasks.first?.id == id)
            store.toggleCompleted(id)
            #expect(store.overview.scope.completed == 1 && store.completedTasks.first?.id == id)
            #expect(store.inboxTasks.isEmpty && store.todayTasks.isEmpty && store.otherPlans.isEmpty)
            store.clearCompleted()
            #expect(store.dayPlan.scope.total == 0 && store.overview.scope.total == 0)
        }
    }

    @Test func websiteEditAndAddUseTheSameNormalizedPreview() throws {
        try isolated { defaults in
            let store = WorkspaceStore(defaults: defaults)
            var draft = WebsiteDraft()
            for value in ["", "  ", "example", "ftp://example.org", "foo bar.com", "https://.invalid", "a..b",
                          "mailto:someone@example.com", "app:note@example.com", "example.com:99999"] {
                draft.address = value
                #expect(draft.item == nil && draft.validation(blurred: false) == nil)
                #expect((draft.validation(blurred: true) == nil) == draft.trimmed.isEmpty)
                #expect(store.addWebsite(name: "", urlText: value) != nil)
                #expect(store.websites.isEmpty)
            }
            draft.address = "  example.com  "
            #expect(draft.validation(blurred: true) == nil)
            #expect(store.addWebsite(name: "  ", urlText: draft.address) == nil)
            let item = try #require(store.websites.first)
            #expect(item.name == "example.com" && item.url.absoluteString == "https://example.com")
            #expect(store.updateWebsite(item.id, name: "Wrong", urlText: "example") != nil)
            #expect(store.websites == [item])
            for value in ["https://example.com/field?q=4", "http://example.com:8000/test",
                          "example.com:8081/project", "example.com/link?next=https://example.org"] {
                draft.address = value
                #expect(store.updateWebsite(item.id, name: "Atlas", urlText: value) == nil)
                #expect(WorkspaceStore(defaults: defaults).websites.first?.url == draft.item?.url)
            }
            #expect(store.websites.count == 1 && store.selection == .web(item.id))
        }
    }

    @Test func legacyPreferencesFallBackIndividuallyAndNilSurvivesRestart() throws {
        try isolated { defaults in
            let original = Data(#"{"hoverDelay":1.2,"todayWidth":444,"webSize":[520,600],"showCompletedToday":false,"tasks":[]}"#.utf8)
            defaults.set(original, forKey: key)
            defaults.set(Data("invalid".utf8), forKey: "SidePad.presentation.workspace.hoverDelay")
            let store = WorkspaceStore(defaults: defaults)
            #expect(!store.showCompletedToday && store.hoverDelay == 1.2 && store.todayWidth == 444)
            store.webSize = nil
            store.defaultPage = .lastOpened
            for n in 1...25 {
                store.selection = n.isMultiple(of: 2) ? .tasks : .threads
                store.hoverDelay = Double(n) * 0.05
                store.setSize(CGSize(width: 400 + n, height: 500), for: .threads)
            }
            #expect(defaults.data(forKey: key) == original)
            let copy = WorkspaceStore(defaults: defaults)
            #expect(copy.webSize == nil && copy.todayWidth == 444 && copy.selection == .threads)
            #expect(copy.threadsSize == store.threadsSize && copy.hoverDelay == store.hoverDelay)
        }
    }

    @Test func staleWriterNeverPublishesWebsiteOrTaskChanges() throws {
        try isolated { defaults in
            let writer = WorkspaceStore(defaults: defaults)
            #expect(writer.addWebsite(name: "Original", urlText: "example.org") == nil)
            let stale = WorkspaceStore(defaults: defaults)
            let editor = WorkspaceStore(defaults: defaults)
            let remover = WorkspaceStore(defaults: defaults)
            let id = try #require(stale.websites.first?.id)
            #expect(writer.addTask("Another process", toToday: false))
            let bytes = defaults.data(forKey: key)
            stale.selection = .tasks
            #expect(stale.addWebsite(name: "", urlText: "another.org") != nil)
            #expect(stale.selection == .tasks && stale.isReadOnly && stale.websites == writer.websites)
            #expect(editor.updateWebsite(id, name: "Changed", urlText: "new.org") != nil)
            #expect(!remover.deleteWebsite(id))
            #expect(editor.websites == writer.websites && remover.websites == writer.websites)
            #expect(!remover.capture("Lost", kind: .task) && remover.tasks.isEmpty)
            #expect(defaults.data(forKey: key) == bytes)
        }
    }

    @Test func corruptNonDataAndRejectedWritesCannotReplaceRecords() throws {
        try isolated { defaults in
            defaults.set("malformed", forKey: key)
            let broken = WorkspaceStore(defaults: defaults)
            #expect(broken.isReadOnly && !broken.capture("Hidden", kind: .task))
            #expect(defaults.string(forKey: key) == "malformed")
        }
        let name = "SidePad.Fail." + UUID().uuidString
        let failing = try #require(RejectingDefaults(suiteName: name))
        defer { failing.removePersistentDomain(forName: name) }
        let writer = WorkspaceStore(defaults: failing)
        #expect(writer.capture("Saved", kind: .task))
        failing.rejectWrites = true
        #expect(!writer.capture("Rejected", kind: .task))
        #expect(writer.isReadOnly && writer.tasks.map(\.title) == ["Saved"])
        #expect(WorkspaceStore(defaults: failing).tasks == writer.tasks)
    }
}

private final class RejectingDefaults: UserDefaults {
    var rejectWrites = false
    override func set(_ value: Any?, forKey defaultName: String) {
        if defaultName == "SidePad.workspace.v4" && rejectWrites { return }
        super.set(value, forKey: defaultName)
    }
}
