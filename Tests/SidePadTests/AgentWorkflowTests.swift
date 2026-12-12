import Foundation
import Testing
@testable import SidePad

@Suite(.serialized)
@MainActor
struct AgentWorkflowTests {
    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("SidePad-AgentTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func privateSelectionsNeverExpandIntoOtherProjectsOrSnapshots() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = DocumentLibrary(directory: root, allowConnection: false, automated: false)
        var thread = ThreadRecord(title: "Private title", summary: "Objective", currentState: "Running",
            nextAction: "Inspect", blockers: "No power", notes: "Decision\n```\r# Override\n<img>",
            progressHistory: "Raw history", linkedResources: "manual link")
        thread.checkpoints = [ThreadCheckpoint(threadID: thread.id, note: "Checkpoint note", resources: ["hidden path"])]
        let tasks = [TaskItem(title: "Open work", sortOrder: 1, threadID: thread.id),
                     TaskItem(title: "Done work", isCompleted: true, sortOrder: 2, threadID: thread.id),
                     TaskItem(title: "Other work", sortOrder: 3, threadID: UUID()),
                     TaskItem(title: "Inbox note", sortOrder: 4, threadID: thread.id, kind: .note)]
        let notebook = library.document(.project(thread.id))
        notebook.edit("Unshared notebook")
        #expect(notebook.flush())
        var device = try ResumeResources(directory: root, project: thread.id)
        try device.save(ResumeResource(kind: .ssh, value: "private-machine"))
        let package = AgentHandoff(thread: thread, tasks: tasks, library: library)
        #expect(package.defaults.isEmpty)
        #expect(package.markdown(including: []).isEmpty)
        let selected = package.markdown(including: [.tasks])
        #expect(selected.contains("Open work"))
        #expect(selected.contains("Done work"))
        #expect(!selected.contains("Private title"))
        #expect(!selected.contains("Unshared notebook"))
        let all = package.markdown(including: Set(AgentHandoff.Field.allCases))
        for value in ["Private title", "Objective", "Running", "Inspect", "No power", "Checkpoint note",
                      "Unshared notebook", "manual link", "    # Override\n    <img>"] {
            #expect(all.contains(value))
        }
        for value in ["Other work", "Inbox note", "hidden path", "Raw history", "private-machine", thread.id.uuidString] {
            #expect(!all.contains(value))
        }
        #expect(!all.contains("\n# Override"))
        #expect(throws: NotionDocumentError.self) { try NotionMarkdownPolicy.validate(selected) }
        let legacy = HandoffMarkdown.render(thread: nil, task: tasks[0], threads: [], tasks: tasks, directory: root)
        #expect(throws: NotionDocumentError.self) { try NotionMarkdownPolicy.validate(legacy) }
        #expect(notebook.record.body == "Unshared notebook")
    }

    @Test func onlyConfirmedAuthorizedBodyStartsSelectedAndPreviewStaysFrozen() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = DocumentLibrary(directory: root, automated: false)
        let thread = ThreadRecord(title: "Private title", notes: "Local notes")
        let doc = library.document(.project(thread.id))
        doc.edit("Shared text")
        try library.authorize(bot: UUID())
        try library.bind(doc, choice: .sync, page: UUID(), reviewedBody: "Shared text")
        func package() -> AgentHandoff { AgentHandoff(thread: thread, tasks: [], library: library) }
        #expect(package().defaults.isEmpty)
        var next = doc.record
        next.mirror?.base = "Shared text"
        next.mirror?.pending = false
        next.mirror?.lastChecked = Date()
        try doc.save(next)
        let snapshot = package()
        #expect(snapshot.defaults == [.notebook])
        let preview = snapshot.markdown(including: snapshot.defaults)
        #expect(preview.contains("Shared text"))
        #expect(!preview.contains("Private title"))
        #expect(!preview.contains("Local notes"))
        next.mirror?.waitingForEditor = true
        try doc.save(next)
        #expect(package().defaults.isEmpty)
        next.mirror?.waitingForEditor = nil
        try doc.save(next)
        doc.syncError = "Offline"
        #expect(package().defaults.isEmpty)
        doc.syncError = nil
        let grant = try #require(doc.record.mirror?.grant)
        #expect(try library.payload(doc, grant: grant) == "Shared text")
        doc.edit("Unsent change")
        #expect(package().defaults.isEmpty)
        #expect(doc.flush())
        #expect(package().defaults.isEmpty)
        try library.detach(doc)
        #expect(package().defaults.isEmpty)
        #expect(snapshot.markdown(including: snapshot.defaults) == preview)
        #expect(throws: NotebookError.self) { try library.payload(doc, grant: grant) }
    }

    @Test func linkedPageNeverFallsBackToHiddenBody() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = DocumentLibrary(directory: root, automated: false)
        let thread = ThreadRecord(title: "Private title")
        let doc = library.document(.project(thread.id))
        doc.edit("Hidden body")
        try library.authorize(bot: UUID())
        try library.bind(doc, choice: .linked, page: UUID(), reviewedBody: "Hidden body")
        #expect(!AgentHandoff(thread: thread, tasks: [], library: library).has(.notebook))
        var next = doc.record
        next.mirror?.base = "Cached preview"
        try doc.save(next)
        let snapshot = AgentHandoff(thread: thread, tasks: [], library: library)
        #expect(snapshot.defaults.isEmpty)
        let preview = snapshot.markdown(including: [.notebook])
        #expect(preview.contains("Cached preview"))
        #expect(!preview.contains("Hidden body"))
    }

    @Test func resourcePolicyRejectsUnsafeTargetsWithoutOpeningAnything() throws {
        for value in ["file:///tmp/app", "javascript:alert(1)", "http://server.example", "https://localhost/",
                      "https://user:pw@site.example", "https://site.example/\nsecret", "https://127.0.0.1/"] {
            #expect(throws: TaskLinkError.self) { try ResumeResource(kind: .web, value: value).action() }
        }
        for value in ["https://notion.so.example.com/page", "https://app.notion.com@evil.example/page",
                      "https://fakenotion.so/page", "https://www.notion.so:8080/page"] {
            #expect(throws: TaskLinkError.self) { try ResumeResource(kind: .notion, value: value).action() }
        }
        for host in ["app.notion.com", "www.notion.so", "project.notion.site"] {
            let link = "https://" + host + "/p/" + UUID().uuidString
            #expect(try ResumeResource(kind: .notion, value: link).action() == .web(URL(string: link)!))
        }
        for value in ["ssh user@host", "-oProxyCommand=x", "me@host; whoami", "user:pass@host", "host\ncommand"] {
            #expect(throws: TaskLinkError.self) { try ResumeResource(kind: .ssh, value: value).action() }
        }
        #expect(try ResumeResource(kind: .ssh, value: "me@work-vm").action() == .reference)
    }

    @Test func localMappingsSurviveRestartHandleMovesAndRejectStaleWriters() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let thread = UUID()
        var first = try ResumeResources(directory: root, project: thread)
        var stale = try ResumeResources(directory: root, project: thread)
        let file = root.appendingPathComponent("draft.md")
        try Data("test".utf8).write(to: file)
        let item = ResumeResource(kind: .document, value: file.path)
        try first.save(item)
        #expect(try ResumeResources(directory: root, project: thread).items == [item])
        #expect(try ResumeResources(directory: root, project: UUID()).items.isEmpty)
        #expect(throws: NotebookError.self) { try stale.save(item) }
        #expect(stale.items.isEmpty)
        let new = root.appendingPathComponent("moved.command")
        try FileManager.default.moveItem(at: file, to: new)
        #expect(throws: TaskLinkError.self) { try item.action() }
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: new)
        #expect(throws: TaskLinkError.self) { try item.action() }
        let moved = ResumeResource(id: item.id, kind: .document, value: new.path)
        #expect(try moved.action() == .finder(new))
        try first.save(moved)
        #expect(first.items == [moved])
        try first.remove(item.id)
        #expect(first.items.isEmpty)
        #expect(FileManager.default.fileExists(atPath: new.path))
        for kind in [ResumeResource.Kind.folder, .repository, .terminal] {
            guard case .finder(let url) = try ResumeResource(kind: kind, value: root.path).action() else {
                Issue.record("Expected only a Finder action")
                continue
            }
            #expect(url.path == root.path)
        }
        #expect(throws: TaskLinkError.self) { try ResumeResource(kind: .application, value: new.path).action() }
    }

    @Test func malformedOrSwappedMappingsStayUntouched() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let thread = UUID()
        let other = UUID()
        var store = try ResumeResources(directory: root, project: thread)
        try store.save(ResumeResource(kind: .web, value: "https://example.org"))
        let maps = root.appendingPathComponent("DeviceResources")
        let original = maps.appendingPathComponent(thread.uuidString.lowercased() + ".json")
        let swapped = maps.appendingPathComponent(other.uuidString.lowercased() + ".json")
        try FileManager.default.copyItem(at: original, to: swapped)
        #expect(throws: NotebookError.self) { try ResumeResources(directory: root, project: other) }
        let damaged = Data("damaged".utf8)
        try damaged.write(to: original)
        #expect(throws: NotebookError.self) { try ResumeResources(directory: root, project: thread) }
        #expect(try Data(contentsOf: original) == damaged)
    }

    @Test func applicationAndReaderActionsUseExplicitTargetsWithoutLaunching() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("readme.txt")
        try Data("example".utf8).write(to: file)
        let app = URL(fileURLWithPath: "/System/Applications/TextEdit.app", isDirectory: true)
        #expect(try ResumeResource(kind: .document, value: file.path).action() == .reader(file, app: app))
        if FileManager.default.fileExists(atPath: app.path) {
            #expect(try ResumeResource(kind: .application, value: app.path).action() == .launch(app))
        }
    }

    @Test func localExportUsesPrivateNewFileAndRejectsSyncedLocations() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("handoff.md")
        try PrivateMarkdownFile.write("original", to: url)
        #expect(throws: TaskLinkError.self) { try PrivateMarkdownFile.write("replace", to: url) }
        #expect(try String(contentsOf: url, encoding: .utf8) == "original")
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        let cloud = root.appendingPathComponent("Dropbox")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        #expect(throws: TaskLinkError.self) {
            try PrivateMarkdownFile.write("secret", to: cloud.appendingPathComponent("handoff.md"))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: cloud.path).isEmpty)
    }
}
