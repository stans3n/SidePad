import AppKit
import SwiftUI
import Testing
import WebKit
@testable import SidePad

@Suite(.serialized)
@MainActor
struct WorkspaceInteractionTests {
    private func fixture(_ run: (WorkspaceStore, ThreadStore, UserDefaults) async throws -> Void) async throws {
        let name = "SidePad.Interaction.\(UUID())"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let defaults = try #require(UserDefaults(suiteName: name))
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: directory)
        }
        try await run(WorkspaceStore(defaults: defaults), ThreadStore(directory: directory), defaults)
    }

    @Test func privateDragHasNoTextAndExplicitTodayExitsDateBrowsing() async throws {
        let marker = TaskDragView.marker()
        #expect(marker.types.map(\.rawValue) == [TaskDragView.markerType.identifier])
        #expect(marker.string(forType: .string) == nil)
        try await fixture { store, _, _ in
            let day = store.today.adding(3)
            store.selectedDay = day
            #expect(!store.navigate(to: .today, composing: true))
            #expect(store.displayedDay == day)
            #expect(store.navigate(to: .tasks, composing: false))
            #expect(store.navigate(to: .today, composing: false))
            #expect(store.displayedDay == store.today && store.selectedDay == nil)
        }
    }

    @Test func returnToBrowserRestoresQueryAndCreationHasVisibleSelection() async throws {
        try await fixture { workspace, threads, defaults in
            let state = ThreadsViewState()
            let coordinator = ThreadsCoordinator(workspace: workspace, threads: threads, settings: AISettingsStore(defaults: defaults))
            let id = try coordinator.createThread(title: "窗口 · Window", parentID: nil)
            state.browse(coordinator: coordinator)
            state.search = "窗口"
            state.expandedIDs.insert(id)
            #expect(coordinator.selectedThreadID == nil && state.treeExpanded)
            state.open(id, coordinator: coordinator)
            #expect(!state.treeExpanded && coordinator.selectedThreadID == id)
            state.back(coordinator: coordinator)
            #expect(state.treeExpanded && state.search == "窗口")
            #expect(state.browserAnchor == id && state.expandedIDs.contains(id))
            let child = try coordinator.createThread(title: "Another project", parentID: nil)
            state.open(child, coordinator: coordinator)
            #expect(!state.treeExpanded && coordinator.selectedThreadID == child)
            state.back(coordinator: coordinator)
            state.back(coordinator: coordinator)
            #expect(!state.treeExpanded && state.search.isEmpty && state.browserAnchor == nil)
            state.open(id, coordinator: coordinator)
            state.back(coordinator: coordinator)
            #expect(!state.treeExpanded && coordinator.selectedThreadID == nil)
        }
    }

    @Test func entryDraftsClearOnlyAfterSuccessfulWrite() async throws {
        try await fixture { store, _, defaults in
            let drafts = TaskEntryDrafts()
            drafts.inbox = "留在收件箱"
            drafts.today = "  Review design  "
            store.selection = .tasks
            drafts.commit(toToday: true, in: store)
            #expect(drafts.today.isEmpty && store.todayTasks.map(\.title) == ["Review design"])
            let other = WorkspaceStore(defaults: defaults)
            other.addTask("External task", toToday: false)
            drafts.commit(toToday: false, in: store)
            #expect(drafts.inbox == "留在收件箱" && store.isReadOnly)
            #expect(WorkspaceStore(defaults: defaults).inboxTasks.map(\.title) == ["External task"])
        }
    }

    @Test func checkpointDraftRetainsOriginalSnapshotAndRetryIdentity() async throws {
        try await fixture { workspace, store, _ in
            try store.save(ThreadRecord(title: "Project", nextAction: "Review"))
            let thread = try #require(store.threads.first)
            let draft = CheckpointDraft(thread: thread)
            let state = ThreadsViewState()
            state.checkpoint = draft
            draft.showDetails = true
            #expect(!draft.isDirty)
            draft.note = "Keyboard pass complete"
            draft.nextAction = "检查窗口"
            workspace.selection = .today
            workspace.selection = .threads
            #expect(state.checkpoint === draft && draft.isDirty && draft.showDetails)
            try draft.save(in: store)
            try draft.save(in: store)
            let reloaded = ThreadStore(directory: store.directory)
            #expect(reloaded.threads.first?.checkpoints.map(\.id) == [draft.id])
            #expect(reloaded.threads.first?.nextAction == "检查窗口")
            let stale = CheckpointDraft(thread: thread)
            stale.note = "Keep me on conflict"
            #expect(throws: ThreadStoreError.self) { try stale.save(in: store) }
            #expect(stale.isDirty && store.threads.first?.checkpoints.count == 1)
        }
    }

    @Test func taskDetailsAndTitleCommitTogether() async throws {
        try await fixture { store, _, defaults in
            store.addTask("Original", toToday: false)
            let initial = try #require(store.tasks.first)
            #expect(throws: TaskLinkError.self) {
                try store.editTask(initial.id, threadID: nil, parentTaskID: nil, dueDate: nil, priority: 2, title: "   ")
            }
            #expect(store.tasks == [initial])
            try store.editTask(initial.id, threadID: nil, parentTaskID: nil, dueDate: nil, priority: 2, title: "  Revised  ")
            let result = WorkspaceStore(defaults: defaults)
            #expect(result.tasks.first?.title == "Revised" && result.tasks.first?.priority == 2)
        }
    }

    @Test func websiteNoticesFollowCurrentNavigationOnly() throws {
        _ = NSApplication.shared
        let content = WebContent(loadPage: false, fixtureHTML: "<p>Offline</p>")
        let id = UUID()
        content.wake(id, url: try #require(URL(string: "about:blank")))
        defer { content.sleep(id) }
        let view = try #require(content.webView)
        let initial = try #require(view.loadHTMLString("First", baseURL: nil))
        let next = try #require(view.loadHTMLString("Second", baseURL: nil))
        content.webView(view, didStartProvisionalNavigation: initial)
        content.webView(view, didStartProvisionalNavigation: next)
        let offline = URLError(.notConnectedToInternet)
        content.webView(view, didFailProvisionalNavigation: initial, withError: offline)
        #expect(content.isLoading && content.loadError == nil)
        content.webView(view, didFailProvisionalNavigation: next, withError: URLError(.cancelled))
        #expect(!content.isLoading && content.loadError == nil)
        content.webView(view, didStartProvisionalNavigation: next)
        content.webView(view, didFail: next, withError: offline)
        #expect(!content.isLoading && content.loadError?.contains("offline") == true)
        content.retry(WebItem(name: "Fixture", url: WebContent.initialURL))
        #expect(content.loadError == nil && content.webView === view)
        content.sleep(id)
        #expect(content.loadError == nil && content.webView == nil)
    }

    @Test func webViewsHaveIndependentHistoryAndReleaseInactiveSessions() async throws {
        _ = NSApplication.shared
        try await fixture { store, _, _ in
            for host in ["a", "b", "c"] {
                #expect(store.addWebsite(name: host, urlText: "\(host).example.org") == nil)
            }
            let a = store.websites[0], b = store.websites[1], c = store.websites[2]
            let web = WebContent(loadPage: false, fixtureHTML: "<p>Local</p>")
            web.select(.web(a.id), store: store)
            let first = try #require(web.webView)
            let request = try #require(first.loadHTMLString("Slow A", baseURL: nil))
            web.webView(first, didStartProvisionalNavigation: request)
            web.select(.web(b.id), store: store)
            let second = try #require(web.webView)
            #expect(first !== second)
            web.webView(first, didFail: request, withError: URLError(.notConnectedToInternet))
            #expect(web.loadError == nil)
            web.select(.web(a.id), store: store)
            #expect(web.webView === first && web.loadError?.contains("offline") == true)
            web.retry(a)
            web.select(.web(c.id), store: store)
            #expect(web.retainedIDs == [a.id, c.id])
            #expect(second.uiDelegate == nil && second.navigationDelegate == nil)
            web.sleep(a.id)
            #expect(web.retainedIDs == [c.id] && !web.isActive(a.id))
            web.select(.web(b.id), store: store)
            web.releaseInactivePages()
            #expect(web.retainedIDs == [b.id])
            web.select(.today, store: store)
            web.releaseInactivePages()
            #expect(web.retainedIDs.isEmpty)
        }
    }

    @Test func stoppedLoadAndRemovedSiteCannotAffectOtherPages() throws {
        _ = NSApplication.shared
        let web = WebContent(loadPage: false, fixtureHTML: "<p>Local</p>")
        var a = WebItem(name: "A", url: URL(string: "https://a.example.org")!)
        let b = WebItem(name: "B", url: URL(string: "https://b.example.org")!)
        web.wake(a.id, url: a.url)
        let view = try #require(web.webView)
        let request = try #require(view.loadHTMLString("A", baseURL: nil))
        web.webView(view, didStartProvisionalNavigation: request)
        web.stop()
        web.webView(view, didFail: request, withError: URLError(.timedOut))
        #expect(!web.isLoading && web.loadError == nil && web.progress.fraction == 0)
        web.wake(b.id, url: b.url)
        let front = web.webView
        a.url = URL(string: "https://updated.example.org")!
        web.updateSite(a, selected: false)
        #expect(web.webView === front && web.lastURL(for: a) == a.url)
        #expect(web.retainedIDs == [b.id] && view.navigationDelegate == nil)
        web.wake(a.id, url: a.url)
        #expect(web.webView !== view)
        web.reconcile([b], selection: .web(b.id))
        #expect(web.retainedIDs == [b.id] && web.restorationURLs[a.id] == nil)
        web.wake(b.id, url: b.url)
        #expect(web.webView === front)
        web.sleep(b.id)
    }

    @Test func motionIsBoundedAndHonoursReduction() {
        for category: PadMotion in [.feedback, .selection, .navigation, .disclosure, .panel, .attachment] {
            #expect(category.animation(reduced: true) == nil)
            #expect(category.animation(reduced: false) != nil)
        }
        let begin = CGRect(x: -480, y: 50, width: 480, height: 600)
        let end = CGRect(x: 0, y: 30, width: 400, height: 640)
        for attaches in [true, false] {
            let flight = PanelFlight(start: begin, target: end, startTime: 10, duration: 0.2, attachment: attaches)
            #expect(flight.frame(at: 9) == begin)
            #expect(flight.frame(at: 11) == end)
            let samples = (0...20).map { flight.frame(at: 10 + Double($0) * 0.01).minX }
            #expect(samples == samples.sorted() && samples.first == begin.minX && samples.last == end.minX)
        }
    }

    @Test func liveReversalResizeAndReducedMotion() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else {
            print("WindowServer unavailable, skipping live reversal assertions")
            return
        }
        try await fixture { store, threads, defaults in
            var reduced = false
            store.selection = .tasks
            let settings = AISettingsStore(defaults: defaults)
            settings.provider = .offline
            let c = PanelController(loadPage: false, store: store, threads: threads, aiSettings: settings,
                attachments: AttachmentStore(defaults: defaults, defaultDirectory: threads.directory.appendingPathComponent("Attachments")),
                reduceMotion: { reduced })
            let panel = c.panel
            defer { c.hide(animated: false) }
            c.show(on: screen)
            #expect(c.isAnimating)
            try await Task.sleep(for: .milliseconds(55))
            c.hide()
            c.show()
            c.beginLiveResize(pointerDown: false)
            #expect(c.isAnimating)
            c.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification))
            #expect(c.isAnimating && store.tasksSize == nil)
            for _ in 0..<8 { c.toggleVisibility(); c.toggleVisibility() }
            try await Task.sleep(for: .milliseconds(330))
            #expect(c.isShown && !c.isAnimating && panel.isVisible && panel.frame == c.visibleFrame)
            #expect(store.tasksSize == nil)
            c.dock(to: .left, on: screen)
            let inFlight = panel.frame
            let grip = NSPoint(x: inFlight.midX, y: inFlight.maxY - 20)
            c.beginMove(at: grip)
            #expect(!c.isAnimating && panel.frame == inFlight)
            c.endMove(at: grip)
            c.hide()
            c.beginLiveResize(pointerDown: true)
            #expect(c.isShown && panel.isVisible && !c.isAnimating && panel.frame == c.visibleFrame)
            c.dock(to: .left, on: screen)
            c.dock(to: .right, on: screen)
            c.hide()
            try await Task.sleep(for: .milliseconds(320))
            #expect(!panel.isVisible && !c.isShown && !c.isAnimating && panel.frame == c.hiddenFrame)
            reduced = true
            c.show(on: screen)
            #expect(!c.isAnimating && panel.frame == c.visibleFrame)
            c.dock(to: .left, on: screen)
            #expect(!c.isAnimating && panel.frame.minX == screen.visibleFrame.minX)
            store.draggedTaskID = UUID()
            c.hide()
            #expect(c.isShown && c.suspendsAutoHide)
            store.draggedTaskID = nil
            c.hide()
            #expect(!c.isShown && !c.isAnimating && !panel.isVisible)
        }
    }
}
