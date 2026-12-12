import Foundation
import Darwin
import Testing
@testable import SidePad

@MainActor
private final class PageFixture: NotionDocumentRemote {
    let bot = UUID()
    var page = NotionDocumentPage(pageID: UUID(), markdown: "")
    var writes: [String] = []
    var reads = 0
    var fetchError: NotionDocumentError?
    var updateError: NotionDocumentError?
    var afterFetch: (() -> Void)?
    var beforeDispatch: (() throws -> Void)?
    var afterWrite: (() -> Void)?
    var loseResponse = false

    func testConnection() async throws -> UUID { bot }
    func fetch(pageID: UUID) async throws -> NotionDocumentPage {
        reads += 1
        if let fetchError { throw fetchError }
        afterFetch?()
        return page
    }
    func update(expected: NotionDocumentPage, markdown: String, beforeSend: () throws -> Void) async throws -> NotionDocumentPage {
        if let updateError { throw updateError }
        guard page == expected else { throw NotionDocumentError.conflict }
        try beforeDispatch?()
        try beforeSend()
        writes.append(markdown)
        page = .init(pageID: page.pageID, markdown: markdown)
        afterWrite?()
        if loseResponse { throw NotionDocumentError.uncertainWrite }
        return page
    }
    func change(_ markdown: String, editable: Bool = true) {
        page = NotionDocumentPage(pageID: page.pageID, markdown: markdown, isEditable: editable)
    }
}

@MainActor @Suite(.serialized)
struct DocumentLibraryTests {
    private func fixture(_ body: (DocumentLibrary, Notebook, PageFixture) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = PageFixture()
        let library = DocumentLibrary(directory: root, remote: fake, automated: false)
        defer { library.stop() }
        try await body(library, library.document(.day(PlanDay())), fake)
    }

    private func bind(_ library: DocumentLibrary, _ doc: Notebook, _ fake: PageFixture, text: String = "Local") throws {
        if !library.connected { try library.authorize(bot: fake.bot) }
        doc.edit(text)
        try library.bind(doc, choice: .sync, page: fake.page.pageID, reviewedBody: text)
    }

    @Test func localAutosaveSurvivesRestartWithNoQueueOrTransport() async throws {
        try await fixture { library, doc, fake in
            for n in 1...100 { doc.edit("本地 English \(n)\n- [x] 完成") }
            // The full suite also exercises native windows on MainActor.
            // Wait for the real autosave rather than racing its wake-up.
            for _ in 0..<120 where doc.dirty {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(doc.saveError == nil && !doc.dirty)
            #expect(library.settings.grants.isEmpty && library.jobs.isEmpty)
            let other = DocumentLibrary(directory: library.files.directory, remote: fake)
            let reloaded = other.document(doc.id)
            #expect(reloaded.record.body == "本地 English 100\n- [x] 完成")
            #expect(reloaded === other.document(doc.id))
            #expect(other.effective(reloaded) == .local)
            await other.reconcile(reloaded)
            #expect(fake.reads == 0 && fake.writes.isEmpty)
            let attributes = try FileManager.default.attributesOfItem(atPath: library.files.url(doc.id).path)
            #expect(attributes[.posixPermissions] as? Int == 0o600)
        }
    }

    @Test func automaticQueueDebouncesEditsAndRefreshesAfterEdgeReturn() async throws {
        try await fixture { base, idle, fake in
            let library = DocumentLibrary(directory: base.files.directory, remote: fake)
            defer { library.stop() }
            let doc = library.document(idle.id)
            library.observe(doc, visible: true)
            try bind(library, doc, fake)
            @MainActor func waitForQueue() async throws {
                for _ in 0..<150 {
                    if library.jobs.isEmpty && !doc.dirty && !doc.syncing { return }
                    try await Task.sleep(for: .milliseconds(40))
                }
                Issue.record("The synthetic queue did not settle")
            }
            try await waitForQueue()
            #expect(fake.writes == ["Local"])
            for n in 1...40 { doc.edit("修改 \(n)") }
            try await waitForQueue()
            #expect(fake.writes == ["Local", "修改 40"] && fake.reads == 2)
            fake.change("Return from Notion")
            library.refreshOnReturn()
            library.resume()
            for _ in 0..<20 { library.resume() }
            try await waitForQueue()
            #expect(doc.record.body == "Return from Notion" && fake.reads == 3)
        }
    }

    @Test func staleInstancesAndCorruptFilesCannotOverwrite() async throws {
        try await fixture { library, doc, fake in
            let old = DocumentLibrary(directory: library.files.directory, remote: fake).document(doc.id)
            doc.edit("Current")
            #expect(doc.flush())
            old.edit("Older")
            #expect(!old.flush() && old.saveError != nil && old.dirty)
            let file = library.files.url(doc.id)
            let corrupt = Data("newer version".utf8)
            try corrupt.write(to: file)
            let unreadable = DocumentLibrary(directory: library.files.directory, remote: fake).document(doc.id)
            unreadable.edit("ignored")
            #expect(unreadable.unreadable && !unreadable.flush())
            #expect(try Data(contentsOf: file) == corrupt)
        }
    }

    @Test func privateTasksCannotEnterSyncByReference() async throws {
        try await fixture { library, doc, fake in
            let name = "SidePad.Privacy." + UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let workspace = WorkspaceStore(defaults: defaults)
            let thread = ThreadRecord(title: "Secret project", notes: "Protected note", linkedResources: "file:///private/attachment")
            let task = TaskItem(title: "Confidential reference", sortOrder: 0, threadID: thread.id)
            try workspace.replaceTasks([task])
            workspace.schedule(task.id, on: workspace.today)
            let privateDoc = library.document(.project(thread.id))
            privateDoc.edit(thread.notes)
            #expect(privateDoc.flush())
            try bind(library, doc, fake, text: "Public plan")
            let grant = try #require(doc.record.mirror?.grant)
            #expect(throws: NotebookError.self) { try library.payload(privateDoc, grant: grant) }
            #expect(workspace.todayPageTasks.first?.id == task.id)
            workspace.toggleCompleted(task.id)
            await library.reconcile(doc)
            #expect(fake.writes == ["Public plan"])
            doc.edit("![protected](file:///private/attachment)")
            #expect(doc.flush())
            await library.reconcile(doc)
            #expect(fake.writes == ["Public plan"] && doc.record.mirror?.issue != nil)
        }
    }

    @Test func scopedDefaultsNeverGrantPermissionAndRevocationSurvivesRestart() async throws {
        try await fixture { library, doc, fake in
            var rules = StorageRules()
            rules.workspace = .sync
            rules.projects = .linked
            let project = UUID()
            rules.projectOverrides[project] = .local
            #expect(rules.resolve(.project(project), choice: .automatic) == .local)
            #expect(rules.resolve(.project(project), choice: .sync) == .sync)
            #expect(rules.resolve(.project(UUID()), choice: .automatic) == .linked)
            try library.changeRules(rules)
            try library.authorize(bot: fake.bot)
            doc.edit("One")
            #expect(doc.flush())
            await library.reconcile(doc)
            #expect(fake.reads == 0 && library.effective(doc) == .local)
            #expect(throws: NotebookError.self) {
                try library.bind(doc, choice: .automatic, page: fake.page.pageID, reviewedBody: "Old preview")
            }
            try library.bind(doc, choice: .automatic, page: fake.page.pageID, reviewedBody: "One")
            #expect(library.effective(doc) == .sync)
            rules.days = .local
            try library.changeRules(rules)
            rules.days = .sync
            try library.changeRules(rules)
            let other = DocumentLibrary(directory: library.files.directory, remote: fake)
            let reloaded = other.document(doc.id)
            #expect(other.settings.grants.isEmpty && other.effective(reloaded) == .local)
            #expect(reloaded.record.body == "One")
            await other.reconcile(reloaded)
            #expect(fake.reads == 0)
        }
    }

    @Test func pageMappingIsUniqueAndLinkedPageNeverWrites() async throws {
        try await fixture { library, doc, fake in
            fake.change("Partial", editable: false)
            try library.authorize(bot: fake.bot)
            doc.edit("Private draft")
            try library.bind(doc, choice: .linked, page: fake.page.pageID, reviewedBody: "Private draft")
            let other = library.document(.project(UUID()))
            #expect(throws: NotebookError.self) { try library.bind(other, choice: .sync, page: fake.page.pageID, reviewedBody: "") }
            await library.reconcile(doc)
            doc.edit("Should be ignored")
            #expect(doc.record.preview == "Partial" && doc.record.body == "Private draft")
            try library.detach(doc)
            #expect(doc.record.preview == "Private draft" && doc.record.mirror == nil)
            #expect(fake.writes.isEmpty)
        }
    }

    @Test func remoteImportWaitsForEditingAndPreservesNewLocalDraft() async throws {
        try await fixture { library, doc, fake in
            try bind(library, doc, fake)
            await library.reconcile(doc)
            fake.change("远程修改")
            doc.editing = true
            await library.reconcile(doc)
            #expect(doc.record.body == "Local" && doc.needsReview)
            let reopened = DocumentLibrary(directory: library.files.directory, remote: fake, automated: false)
            #expect(reopened.document(doc.id).needsReview)
            doc.editing = false
            await library.reconcile(doc)
            #expect(doc.record.body == "远程修改" && !doc.needsReview)
            fake.change("Other remote")
            fake.afterFetch = { doc.edit("Typing during request") }
            await library.reconcile(doc)
            #expect(doc.record.body == "Typing during request" && doc.record.mirror?.conflict == fake.page)
            #expect(fake.writes == ["Local"])
            fake.afterFetch = nil
            let snapshot = doc.record
            doc.edit("Newer")
            #expect(throws: NotebookError.self) { try library.resolve(doc, reviewed: snapshot, result: "Discarded") }
            try library.resolve(doc, reviewed: doc.record, result: "Merged")
            await library.reconcile(doc)
            #expect(fake.writes == ["Local", "Merged"])
            let files = try FileManager.default.contentsOfDirectory(atPath: library.files.directory.path)
            #expect(files.filter { $0.hasPrefix("review-") }.count == 1)
        }
    }

    @Test func interruptedWriteAndFurtherTypingReconcileExactlyOnce() async throws {
        try await fixture { library, doc, fake in
            try bind(library, doc, fake)
            fake.afterWrite = { doc.edit("New local edit") }
            fake.loseResponse = true
            await library.reconcile(doc)
            #expect(doc.record.mirror?.sent == "Local")
            let other = DocumentLibrary(directory: library.files.directory, remote: fake, automated: false)
            let copy = other.document(doc.id)
            fake.fetchError = .rateLimited(retryAfter: 120)
            await other.reconcile(copy)
            #expect(copy.record.mirror?.sent == "Local")
            fake.fetchError = nil
            fake.afterWrite = nil
            fake.loseResponse = false
            await other.reconcile(copy)
            #expect(copy.record.body == "New local edit" && copy.record.mirror?.pending == true)
            await other.reconcile(copy)
            #expect(fake.writes == ["Local", "New local edit"] && copy.record.mirror?.pending == false)
        }
    }

    @Test func retrySurvivesOfflineAndRateLimitedPreflight() async throws {
        try await fixture { library, doc, fake in
            try bind(library, doc, fake)
            fake.fetchError = .offline
            await library.reconcile(doc)
            #expect(doc.record.mirror?.retryAt != nil && doc.record.mirror?.lastChecked == nil)
            let domain = UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: domain))
            defer { defaults.removePersistentDomain(forName: domain) }
            let locale = Localization(defaults: defaults)
            let offline = try #require(doc.record.mirror)
            var legacy = offline
            legacy.issue = "Offline. Changes remain on this Mac."
            for state in [offline, legacy] {
                let restored = try JSONDecoder().decode(PageMirror.self, from: JSONEncoder().encode(state))
                let message = try #require(restored.issueMessage)
                locale.choice = .english
                #expect(restored.isOffline && locale.message(message) == "Offline. Changes remain on this Mac.")
                locale.choice = .simplifiedChinese
                #expect(restored.isOffline && locale.message(message) == "当前离线，更改保留在此 Mac 上。")
            }
            #expect(doc.record.mirror == offline && offline.issue == PageMirror.offlineCode)
            fake.fetchError = nil
            fake.updateError = .rateLimited(retryAfter: 120)
            await library.reconcile(doc)
            #expect(try #require(doc.record.mirror?.retryAt).timeIntervalSinceNow > 115)
            #expect(doc.record.mirror?.sent == nil)
            fake.updateError = nil
            await library.reconcile(doc)
            #expect(fake.writes == ["Local"] && doc.record.mirror?.lastChecked != nil)
        }
    }

    @Test func disconnectMidReadStopsPendingWriteAndReconnectRequiresReview() async throws {
        try await fixture { library, doc, fake in
            try bind(library, doc, fake)
            fake.afterFetch = { library.disconnect(removeToken: {}) }
            await library.reconcile(doc)
            #expect(fake.writes.isEmpty && !library.connected && doc.record.body == "Local")
            try library.authorize(bot: fake.bot)
            await library.reconcile(doc)
            #expect(fake.writes.isEmpty && library.settings.grants.isEmpty)
        }
    }

    @Test func unsupportedAndDivergingFirstPageAreNeverOverwritten() async throws {
        try await fixture { library, doc, fake in
            try bind(library, doc, fake)
            fake.change("Already has content")
            await library.reconcile(doc)
            #expect(doc.record.mirror?.conflict != nil && fake.writes.isEmpty)
            try library.detach(doc)
            try bind(library, doc, fake)
            fake.change("", editable: false)
            await library.reconcile(doc)
            #expect(doc.record.body == "Local" && doc.record.mirror?.conflict?.isEditable == false)
            #expect(throws: NotebookError.self) { try library.resolve(doc, reviewed: doc.record, result: "Unsafe") }
            #expect(fake.writes.isEmpty)
        }
    }

    @Test func permissionAndBodyAreRecheckedImmediatelyBeforeDispatch() async throws {
        try await fixture { library, doc, fake in
            try bind(library, doc, fake)
            fake.beforeDispatch = { doc.edit("Revised while reading") }
            await library.reconcile(doc)
            #expect(fake.writes.isEmpty && doc.record.mirror?.sent == nil)
            fake.beforeDispatch = {
                let other = DocumentLibrary(directory: library.files.directory, remote: fake, automated: false)
                try other.detach(other.document(doc.id))
            }
            await library.reconcile(doc)
            #expect(fake.writes.isEmpty && doc.syncError != nil)
        }
    }

    @Test func restoredAuthorizationCannotQueuePrivateTextTypedWithoutManifest() async throws {
        try await fixture { library, doc, fake in
            try bind(library, doc, fake)
            let manifest = library.files.manifest
            let bytes = try Data(contentsOf: manifest)
            try FileManager.default.removeItem(at: manifest)
            let local = DocumentLibrary(directory: library.files.directory, remote: fake, automated: false)
            let current = local.document(doc.id)
            #expect(local.effective(current) == .local)
            current.edit("Written while private")
            #expect(current.flush() && current.record.mirror == nil)
            try bytes.write(to: manifest)
            let restored = DocumentLibrary(directory: library.files.directory, remote: fake, automated: false)
            let copy = restored.document(doc.id)
            await restored.reconcile(copy)
            #expect(restored.effective(copy) == .local && fake.writes.isEmpty && fake.reads == 0)
        }
    }

    @Test func blockedManifestWriteStillRevokesOwnKey() async throws {
        try await fixture { library, doc, fake in
            try bind(library, doc, fake)
            let fd = open(library.files.directory.path, O_RDONLY | O_DIRECTORY)
            try #require(fd >= 0)
            defer { close(fd) }
            try #require(flock(fd, LOCK_EX | LOCK_NB) == 0)
            defer { flock(fd, LOCK_UN) }
            var removed = false
            library.disconnect { removed = true }
            #expect(removed && !library.connected)
            #expect(library.message?.contains("Could not persist") == true)
            await library.reconcile(doc)
            #expect(fake.reads == 0 && fake.writes.isEmpty)
        }
    }

    @Test func staleDisconnectLeavesTheActiveCredentialAlone() async throws {
        try await fixture { library, doc, fake in
            try library.authorize(bot: fake.bot)
            let other = DocumentLibrary(directory: library.files.directory, remote: fake, automated: false)
            try bind(library, doc, fake)
            var removed = false
            other.disconnect { removed = true }
            #expect(!removed && !other.connected)
            #expect(library.connected && library.effective(doc) == .sync)
        }
    }

    @Test func blankRemoteRequiresReviewAndStopLeavesNoJobs() async throws {
        try await fixture { library, doc, fake in
            try bind(library, doc, fake)
            await library.reconcile(doc)
            fake.change("  \n")
            await library.reconcile(doc)
            #expect(doc.record.mirror?.conflict != nil && doc.record.body == "Local")
            try library.detach(doc)
            let active = DocumentLibrary(directory: library.files.directory, remote: fake)
            let copy = active.document(doc.id)
            try bind(active, copy, fake)
            copy.edit("Closing")
            active.stop()
            #expect(active.jobs.isEmpty && !copy.dirty)
        }
    }

    @Test func cloudAndSymlinkBoundaries() async throws {
        #expect(LocalPrivacy.appearsSynced(URL(fileURLWithPath: "/Users/example/Library/CloudStorage/Provider/test")))
        #expect(LocalPrivacy.appearsSynced(URL(fileURLWithPath: "/Users/example/OneDrive - Work/notes")))
        #expect(!LocalPrivacy.appearsSynced(URL(fileURLWithPath: "/Users/example/Library/Application Support/SidePad")))
        try await fixture { library, doc, _ in
            let fm = FileManager.default
            try fm.createDirectory(at: library.files.directory, withIntermediateDirectories: true)
            let target = library.files.directory.appendingPathComponent("target")
            try Data("untouched".utf8).write(to: target)
            try fm.createSymbolicLink(at: library.files.url(doc.id), withDestinationURL: target)
            doc.edit("Unsafe")
            #expect(!doc.flush())
            #expect(try String(contentsOf: target, encoding: .utf8) == "untouched")
        }
    }
}
