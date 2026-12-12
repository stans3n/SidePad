import Foundation
import Testing
@testable import SidePad

@MainActor
private final class NotionPageFixture: NotionHTTPTransport {
    let id = UUID()
    let key = "synthetic-client-credential"
    var requests = [URLRequest]()
    var replies = [(Int, Data, [String: String])]()
    var writes: [URLRequest] { requests.filter { $0.httpMethod == "PATCH" } }
    var client: NotionDocumentClient { NotionDocumentClient(transport: self, token: { self.key }) }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !replies.isEmpty else { throw URLError(.networkConnectionLost) }
        let (code, data, headers) = replies.removeFirst()
        return (data, HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: headers)!)
    }

    func enqueue(_ json: [String: Any], _ status: Int = 200, _ headers: [String: String] = [:]) throws {
        replies.append((status, try JSONSerialization.data(withJSONObject: json), headers))
    }

    func metadata(edited: String = "2026-12-01T12:00:00Z") throws {
        try enqueue(["object": "page", "id": id.uuidString, "in_trash": false, "last_edited_time": edited])
    }

    func block(_ type: String = "paragraph", id: UUID = UUID(), children: Bool = false,
               runs: [[String: Any]] = [["type": "text", "text": ["content": "example"]]]) -> [String: Any] {
        ["object": "block", "id": id.uuidString, "type": type, "has_children": children, "in_trash": false,
         type: ["rich_text": runs, "color": "default"] as [String: Any]]
    }

    func blocks(_ elements: [[String: Any]], next: String? = nil) throws {
        var list: [String: Any] = ["object": "list", "results": elements, "has_more": next != nil]
        list["next_cursor"] = next
        try enqueue(list)
    }

    func markdown(_ text: String, extra: [String: Any] = [:]) throws {
        let value: [String: Any] = ["object": "page_markdown", "id": id.uuidString,
                                    "truncated": false, "unknown_block_ids": [], "markdown": text]
        try enqueue(value.merging(extra) { _, new in new })
    }

    func read(_ text: String, edited: String = "2026-12-01T12:00:00Z") throws {
        try metadata(edited: edited)
        try blocks(text.isEmpty ? [] : [block()])
        try markdown(text)
    }
}

@MainActor
struct NotionDocumentTests {
    @Test func explicitIDDoesNotFollowArbitraryURLsOrConfuseTheBlockWithItsPage() {
        let id = UUID()
        let compact = id.uuidString.replacingOccurrences(of: "-", with: "")
        let link = "https://www.notion.so/team/Shared-plan-" + compact + "?v=abcd#" + UUID().uuidString
        #expect(NotionPageLink.pageID(from: link) == id)
        #expect(NotionPageLink.pageID(from: "  " + id.uuidString + "\n") == id)
        #expect(NotionPageLink.pageID(from: compact) == id)
        #expect(NotionPageLink.pageID(from: NotionPageLink.webURL(for: id).absoluteString) == id)
        #expect(NotionPageLink.webURL(for: id).host == "app.notion.com")
        for origin in ["http://notion.so/", "https://notion.so.example.org/", "https://x@www.notion.so/",
                       "https://www.notion.so:9000/", "file:///tmp/", "https://elsewhere.com/", "https://notion.so/?v="] {
            #expect(NotionPageLink.pageID(from: origin + compact) == nil)
        }
    }

    @Test func replacingVerifiedCredentialStopsReadsAndWrites() async throws {
        let f = NotionPageFixture()
        var key = f.key
        let client = NotionDocumentClient(transport: f, token: { key })
        try f.enqueue(["object": "user", "id": f.id.uuidString, "type": "bot"])
        _ = try await client.testConnection()
        key = "changed-for-the-test"
        await #expect(throws: NotionDocumentError.notConnected) { try await client.fetch(pageID: f.id) }
        await #expect(throws: NotionDocumentError.notConnected) {
            try await client.update(expected: .init(pageID: f.id, markdown: "Before"), markdown: "After")
        }
        #expect(f.requests.count == 1)
    }

    @Test func connectingUsesOnlyTheBotEndpointAndCredentialHeaders() async throws {
        let f = NotionPageFixture()
        try f.enqueue(["object": "user", "id": f.id.uuidString, "type": "bot"])
        #expect(try await f.client.testConnection() == f.id)
        let request = try #require(f.requests.first)
        #expect(request.url?.absoluteString == "https://api.notion.com/v1/users/me")
        #expect(request.value(forHTTPHeaderField: "Notion-Version") == "2026-12-01")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + f.key)
        #expect(request.httpBody == nil)
        for key in [nil, "", "line\nbreak", "\u{07}test"] as [String?] {
            let client = NotionDocumentClient(transport: f, token: { key })
            await #expect(throws: NotionDocumentError.notConnected) { try await client.testConnection() }
        }
        #expect(f.requests.count == 1)
    }

    @Test func nestedListsAndOpaqueCursorsAreCheckedBeforeUsingMarkdown() async throws {
        let f = NotionPageFixture(), child = UUID(), cursor = "next+chunk/=?&opaque"
        try f.metadata()
        try f.blocks([f.block("bulleted_list_item", id: child, children: true)], next: cursor)
        try f.blocks([f.block("heading_1"), f.block("numbered_list_item"), f.block("code")])
        try f.blocks([f.block("to_do")])
        try f.markdown("- Act\n    - [ ] child")
        let page = try await f.client.fetch(pageID: f.id)
        #expect(page.isEditable)
        #expect(page.lastEditedTime == "2026-12-01T12:00:00Z")
        #expect(f.requests.count == 5)
        let url = try #require(f.requests[2].url)
        #expect(url.absoluteString.contains("%2B"))
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.last?.value == cursor)
        #expect(f.requests[3].url?.path == "/v1/blocks/\(child.uuidString.lowercased())/children")
        #expect(f.requests[4].url?.query == "markdown_version=v2")
        #expect(f.writes.isEmpty)
    }

    @Test func invalidCursorOrPageIdentityCannotBecomeAnEditableBase() async throws {
        let f = NotionPageFixture()
        try f.metadata()
        try f.blocks([], next: "loop")
        try f.blocks([], next: "loop")
        await #expect(throws: NotionDocumentError.invalidResponse) { try await f.client.fetch(pageID: f.id) }
        try f.metadata()
        try f.blocks([])
        try f.markdown("Unrelated page", extra: ["id": UUID().uuidString])
        await #expect(throws: NotionDocumentError.invalidResponse) { try await f.client.fetch(pageID: f.id) }
    }

    @Test func unsupportedOrIncompletePagesRemainReadOnly() async throws {
        let f = NotionPageFixture()
        for block in [f.block("child_page"), f.block("synced_block"), f.block("unsupported"),
                      f.block(runs: [["type": "mention"]]), f.block("image"), f.block("database")] {
            try f.metadata()
            try f.blocks([block])
            try f.markdown("Looks like plain text")
            let page = try await f.client.fetch(pageID: f.id)
            #expect(!page.isEditable)
            await #expect(throws: NotionDocumentError.unsupportedContent) {
                try await f.client.update(expected: page, markdown: "Change")
            }
        }
        for extra: [String: Any] in [["truncated": true], ["unknown_block_ids": [UUID().uuidString]],
                                     ["warnings": [["code": "unsupported_tag"]]]] {
            try f.metadata()
            try f.blocks([])
            try f.markdown("partial", extra: extra)
            let page = try await f.client.fetch(pageID: f.id)
            #expect(!page.isEditable && page.markdown.isEmpty)
        }
        for value in ["<unknown />", "![image](https://example.org/a?X-Amz-Signature=sensitive)"] {
            try f.read(value)
            let page = try await f.client.fetch(pageID: f.id)
            #expect(!page.isEditable && page.markdown.isEmpty)
        }
        #expect(f.writes.isEmpty)
    }

    @Test func insertIntoExistingEmptyPageRoundTripsThePortableSubset() async throws {
        let f = NotionPageFixture()
        let source = """
        # 项目 Week 2

        **Review** the [plan](https://example.org/plan), *then* write.

        - [ ] Read
            - [x] Track #2
        - One more

        1. Mixed 中文

        ```swift
        if i < 2 { print("你好") }
        ```
        """
        try f.read("")
        try f.markdown(source + "\n")
        try f.read(source)
        let base = NotionDocumentPage(pageID: f.id, markdown: "")
        let result = try await f.client.update(expected: base, markdown: source)
        #expect(result.markdown == source)
        #expect(f.writes.count == 1 && f.requests.last?.httpMethod == "GET")
        #expect(f.requests.allSatisfy { ["GET", "PATCH"].contains($0.httpMethod) })
        let data = try #require(f.writes.first?.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["type"] as? String == "insert_content")
        #expect(json["markdown_version"] as? String == "v2")
        #expect(json["allow_async"] as? Bool == false)
        #expect(!String(decoding: data, as: UTF8.self).contains(f.key))
        #expect(NotionMarkdownPolicy.equivalent(source, source.replacingOccurrences(of: "\n", with: "\r\n")))
        #expect(!NotionMarkdownPolicy.equivalent(source, source + "\n\n"))
    }

    @Test func editIsUniqueTargetedAndVerifiedWithAnotherRead() async throws {
        let f = NotionPageFixture()
        let base = NotionDocumentPage(pageID: f.id, markdown: "# Header\n\n- [ ] 调研\n- Keep")
        let desired = base.markdown.replacingOccurrences(of: "[ ]", with: "[x]")
        try f.read(base.markdown)
        try f.markdown(desired)
        try f.read(desired, edited: "2026-12-02T12:00:00Z")
        let outcome = try await f.client.update(expected: base, markdown: desired)
        #expect(outcome.lastEditedTime == "2026-12-02T12:00:00Z")
        let data = try #require(f.writes.first?.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let edit = try #require(body["update_content"] as? [String: Any])
        let changes = try #require(edit["content_updates"] as? [[String: String]])
        #expect(changes == [["old_str": "- [ ] 调研", "new_str": "- [x] 调研"]])
        #expect(edit["allow_deleting_content"] as? Bool == false)
        #expect(!String(decoding: data, as: UTF8.self).contains("# Header"))
        #expect(f.writes.count == 1)
    }

    @Test func staleBaseOrChangedTokenNeverWrites() async throws {
        let f = NotionPageFixture()
        let base = NotionDocumentPage(pageID: f.id, markdown: "Start")
        try f.read("Changed remotely")
        await #expect(throws: NotionDocumentError.conflict) {
            try await f.client.update(expected: base, markdown: "Local edit")
        }
        var timestamped = base
        timestamped.lastEditedTime = "2026-11-30T12:00:00Z"
        try f.read("Start")
        await #expect(throws: NotionDocumentError.conflict) {
            try await f.client.update(expected: timestamped, markdown: "Local edit")
        }
        var keys = [f.key, "rotated-credential"]
        let client = NotionDocumentClient(transport: f, token: { keys.removeFirst() })
        try f.read("Start")
        await #expect(throws: NotionDocumentError.notConnected) {
            try await client.update(expected: base, markdown: "Local edit")
        }
        #expect(f.writes.isEmpty)
    }

    @Test func ambiguousWritesAreNeverRetriedOrReportedAsSuccess() async throws {
        for code in [0, 200, 202, 302, 503, 504] {
            let f = NotionPageFixture()
            let base = NotionDocumentPage(pageID: f.id, markdown: "Old")
            try f.read("Old")
            if code == 200 { try f.markdown("New", extra: ["warnings": [["code": "no_match"]]]) }
            else if code != 0 { try f.enqueue(["message": "SECRET"], code) }
            await #expect(throws: NotionDocumentError.uncertainWrite) {
                try await f.client.update(expected: base, markdown: "New")
            }
            #expect(f.writes.count == 1)
        }
        let f = NotionPageFixture()
        try f.read("Old")
        try f.markdown("New")
        try f.read("New and another author's edit")
        await #expect(throws: NotionDocumentError.uncertainWrite) {
            try await f.client.update(expected: .init(pageID: f.id, markdown: "Old"), markdown: "New")
        }
        #expect(f.writes.count == 1)
        #expect(NotionDocumentError.uncertainWrite.requiresReconciliation)
        #expect(!NotionDocumentError.uncertainWrite.isRetryable)
    }

    @Test func queueReceivesRetryIntervalsAndSanitizedTerminalErrors() async throws {
        let f = NotionPageFixture()
        try f.enqueue([:], 429, ["Retry-After": "127"])
        try f.enqueue(["additional_data": ["retry_after": "8"]], 529)
        try f.enqueue(["additional_data": ["rate_limit_reason": "public_api_request_blocked"]], 429)
        for code in [401, 403, 404, 503] { try f.enqueue(["message": f.key], code) }
        let errors: [NotionDocumentError] = [.rateLimited(retryAfter: 127), .rateLimited(retryAfter: 8),
            .http(429), .notConnected, .permissionDenied, .permissionDenied, .unavailable, .offline]
        for error in errors {
            await #expect(throws: error) { try await f.client.testConnection() }
            #expect(!error.localizedDescription.contains(f.key))
        }
        #expect(f.requests.count == errors.count)
        #expect(errors[0].retryAfter == 127)
        #expect(errors[0].isRetryable && !errors[2].isRetryable)
    }

    @Test func protectedReferencesAndSecretsAreRefusedEvenBeforePreflight() async throws {
        try NotionMarkdownPolicy.validate("100% complete · 参考https://example.org")
        let f = NotionPageFixture()
        let base = NotionDocumentPage(pageID: f.id, markdown: "")
        for text in ["[私密](sidepad://task/private)", "[spec](../Attachments/file.pdf)", "[file](file:///Users/me/a)",
                     "![preview](https://example.org/a.png)", "file%3A%2F%2F%2Ftmp%2Fitem", "[[private]]",
                     "摘要https://localhost/redact", "摘要file:///Desktop/local.txt", "C:/Work/Local/notes.txt",
                     "done 100% file%3A%2F%2F%2Ftmp%2Fitem", "备注file%253A%252F%252F%252FDesktop%252Fitem",
                     "100% complete: https://demo.test/path?uri=%2FUsers%2Ftest%2Ffoo",
                     "ssh://host", "/Users/me/repo", "C:\\Users\\me", "https://localhost/secret",
                     "[a](http://127.0.0.1:8080)", "[v6](https://[::1]/private)", "[empty](https://)",
                     "https://name:password@example.org", "<synced_block />",
                     "<page>Nested</page>", "ntn_synthetic-credential", "Bearer synthetic", f.key,
                     "# SidePad project memory\n\n```json\n{}\n```", "```\nfile:///private/something\n```"] {
            await #expect(throws: NotionDocumentError.unsupportedContent) {
                try await f.client.update(expected: base, markdown: text)
            }
        }
        #expect(f.requests.isEmpty)
        #expect(throws: NotionDocumentError.tooLarge) {
            try NotionMarkdownPolicy.validate(String(repeating: "汉", count: 80_000))
        }
    }

    @Test func noAmbiguousMatchesOrCompleteMultiLineOverwrites() {
        for (old, new) in [("A\nB\nA", "a\nB\nA"), ("A\nB", "C\nD"), ("A", " ")] {
            #expect(throws: NotionDocumentError.conflict) {
                try NotionMarkdownPolicy.command(from: old, to: new)
            }
        }
    }

    @Test func insertionAndDeletionUseOnlyOneLocalRegion() throws {
        for (old, new) in [("# A\n\nB", "# A\n\n文档\n\nB"), ("A\nB", "A"), ("A\nB", "B"),
                           ("A\nB\nC", "A\nC"), ("1. Hi\n2. You", "1. Hi\n2. You\n3. Me")] {
            let data = try NotionMarkdownPolicy.command(from: old, to: new)
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let edit = try #require(body["update_content"] as? [String: Any])
            let changes = try #require(edit["content_updates"] as? [[String: String]])
            let first = try #require(changes.first)
            let original = try #require(first["old_str"])
            let replacement = try #require(first["new_str"])
            #expect(changes.count == 1 && original != old)
            #expect(old.replacingOccurrences(of: original, with: replacement) == new)
        }
    }

    @Test func throttleAfterSuccessfulPatchRetainsWriteIntentAndServerDelay() async throws {
        let f = NotionPageFixture()
        try f.read("A")
        try f.markdown("B")
        try f.enqueue([:], 429, ["Retry-After": "85"])
        let delayed = NotionDocumentError.verificationDelayed(retryAfter: 85)
        await #expect(throws: delayed) {
            try await f.client.update(expected: .init(pageID: f.id, markdown: "A"), markdown: "B")
        }
        #expect(delayed.retryAfter == 85)
        #expect(delayed.requiresReconciliation && !delayed.isRetryable)
        #expect(f.writes.count == 1 && f.requests.last?.httpMethod == "GET")
    }

    @Test func preCancelledTaskNeverSendsCredentialOrContent() async {
        let f = NotionPageFixture()
        let job = Task { @MainActor in
            try await f.client.update(expected: .init(pageID: f.id, markdown: "A"), markdown: "B")
        }
        job.cancel()
        await #expect(throws: CancellationError.self) { try await job.value }
        #expect(f.requests.isEmpty)
    }
}
