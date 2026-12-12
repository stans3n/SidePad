import Foundation

/// Existing pages only. The durable queue owns retries and disconnect cancellation.
/// No credentials, response text or attachment URLs are part of error values.
@MainActor
final class NotionDocumentClient: NotionDocumentRemote {
    static let apiVersion = "2026-12-01"
    private let transport: any NotionHTTPTransport
    // Exists only in memory. A different Keychain value must be tested
    // against the same authorized bot before any page operation.
    private var verifiedKey: String?
    private let token: () throws -> String?

    init(transport: (any NotionHTTPTransport)? = nil,
         token: @escaping () throws -> String?) {
        self.transport = transport ?? EphemeralTransport()
        self.token = token
    }

    func testConnection() async throws -> UUID {
        struct Bot: Decodable { let object, type: String; let id: UUID }
        let key = try credential(checkIdentity: false)
        let bot: Bot = try await request("users/me", key: key)
        guard bot.object == "user", bot.type == "bot" else { throw NotionDocumentError.invalidResponse }
        verifiedKey = MemoryRevision.hash(key)
        return bot.id
    }

    func fetch(pageID: UUID) async throws -> NotionDocumentPage {
        try await read(pageID, key: credential())
    }

    func update(expected: NotionDocumentPage, markdown: String, beforeSend: () throws -> Void = {}) async throws -> NotionDocumentPage {
        guard expected.isEditable else { throw NotionDocumentError.unsupportedContent }
        try NotionMarkdownPolicy.validate(markdown)
        let key = try credential()
        // One operation uses one credential. A connection change requires new approval.
        guard !markdown.contains(key), !expected.markdown.contains(key) else {
            throw NotionDocumentError.unsupportedContent
        }
        let latest = try await read(expected.pageID, key: key)
        guard latest.isEditable, latest.revision == expected.revision,
              expected.lastEditedTime == nil || expected.lastEditedTime == latest.lastEditedTime
        else { throw NotionDocumentError.conflict }
        if NotionMarkdownPolicy.equivalent(latest.markdown, markdown) { return latest }

        let body = try NotionMarkdownPolicy.command(from: latest.markdown, to: markdown)
        guard try credential() == key else { throw NotionDocumentError.notConnected }
        try beforeSend()
        let result: Markdown = try await request("pages/\(expected.pageID.uuidString.lowercased())/markdown",
                                                 key: key, body: body)
        // A nominal 200 can still contain parser warnings or a partial change.
        guard result.isComplete(for: expected.pageID),
              NotionMarkdownPolicy.equivalent(result.markdown, markdown) else {
            throw NotionDocumentError.uncertainWrite
        }
        do {
            let confirmed = try await read(expected.pageID, key: key)
            guard confirmed.isEditable, NotionMarkdownPolicy.equivalent(confirmed.markdown, markdown) else {
                throw NotionDocumentError.uncertainWrite
            }
            return confirmed
        } catch NotionDocumentError.rateLimited(let seconds) {
            // This throttle concerns the confirming GET. The PATCH already ran.
            throw NotionDocumentError.verificationDelayed(retryAfter: seconds)
        } catch {
            // Includes cancellation or a lost response after the server applied the edit.
            throw NotionDocumentError.uncertainWrite
        }
    }

    private struct Markdown: Decodable {
        let object: String, id: UUID, markdown: String, truncated: Bool, unknown_block_ids: [UUID]
        struct Warning: Decodable { let code: String }
        let warnings: [Warning]?

        func isComplete(for pageID: UUID) -> Bool {
            object == "page_markdown" && id == pageID && !truncated && unknown_block_ids.isEmpty
                && warnings?.isEmpty != false && !markdown.contains("<unknown")
        }
    }

    private func read(_ pageID: UUID, key: String) async throws -> NotionDocumentPage {
        struct Metadata: Decodable {
            let object: String, id: UUID, in_trash: Bool, last_edited_time: String
            let is_locked: Bool?
        }
        let path = "pages/" + pageID.uuidString.lowercased()
        let metadata: Metadata = try await request(path, key: key)
        guard metadata.object == "page", metadata.id == pageID, !metadata.last_edited_time.isEmpty else {
            throw NotionDocumentError.invalidResponse
        }
        guard !metadata.in_trash else { throw NotionDocumentError.permissionDenied }
        let supported = try await auditBlocks(of: pageID, key: key)
        let page: Markdown = try await request(path + "/markdown", key: key,
                                               query: [URLQueryItem(name: "markdown_version", value: "v2")])
        guard page.object == "page_markdown", page.id == pageID else { throw NotionDocumentError.invalidResponse }
        // Do not cache incomplete text, private links or pre-signed file URLs as previews.
        let previewable = page.isComplete(for: pageID) && (try? NotionMarkdownPolicy.validate(page.markdown)) != nil
        return NotionDocumentPage(pageID: pageID, markdown: previewable ? page.markdown : "",
                                  isEditable: previewable && supported && metadata.is_locked != true,
                                  lastEditedTime: metadata.last_edited_time)
    }

    private struct BlockList: Decodable {
        let object: String, results: [Block], has_more: Bool, next_cursor: String?
    }

    private struct Block: Decodable {
        let object: String, id: UUID, type: String, has_children: Bool, in_trash: Bool
        let paragraph, heading_1, heading_2, heading_3, heading_4, bulleted_list_item,
            numbered_list_item, to_do, code: Body?

        struct Body: Decodable {
            let color: String?, is_toggleable: Bool?, rich_text: [Run], caption: [Run]?
        }
        struct Run: Decodable {
            struct Text: Decodable {
                struct Link: Decodable { let url: String }
                let link: Link?
            }
            struct Annotations: Decodable { let color: String? }
            let type: String, text: Text?, annotations: Annotations?
            var supported: Bool {
                guard type == "text", let text, (annotations?.color ?? "default") == "default" else { return false }
                return text.link.map { NotionMarkdownPolicy.safeLink($0.url) } ?? true
            }
        }

        var supported: Bool {
            let body: Body?
            switch type {
            case "paragraph": body = paragraph
            case "heading_1": body = heading_1
            case "heading_2": body = heading_2
            case "heading_3": body = heading_3
            case "heading_4": body = heading_4
            case "bulleted_list_item": body = bulleted_list_item
            case "numbered_list_item": body = numbered_list_item
            case "to_do": body = to_do
            case "code": body = code
            default: return false
            }
            guard let body, !in_trash, body.is_toggleable != true, (body.color ?? "default") == "default",
                  body.caption?.isEmpty != false, body.rich_text.allSatisfy(\.supported) else { return false }
            return !has_children || ["to_do", "bulleted_list_item", "numbered_list_item"].contains(type)
        }
    }

    /// A Markdown-only read cannot tell us whether a supported-looking line was
    /// a complex block. Bound both pagination and traversal of nested list items.
    private func auditBlocks(of id: UUID, key: String) async throws -> Bool {
        var pending = [id], seen: Set<UUID> = [id], pages = 0
        while let parent = pending.popLast() {
            var cursor: String?
            var visited = Set<String>()
            repeat {
                guard pages < 20 else { return false }
                pages += 1
                var query = [URLQueryItem(name: "page_size", value: "100")]
                if let cursor { query.append(.init(name: "start_cursor", value: cursor)) }
                let response: BlockList = try await request("blocks/\(parent.uuidString.lowercased())/children",
                                                             key: key, query: query)
                guard response.object == "list", response.results.count <= 100 else {
                    throw NotionDocumentError.invalidResponse
                }
                for block in response.results {
                    guard block.object == "block", seen.insert(block.id).inserted else {
                        throw NotionDocumentError.invalidResponse
                    }
                    guard seen.count <= 1_001, block.supported else { return false }
                    if block.has_children { pending.append(block.id) }
                }
                if !response.has_more { break }
                guard let next = response.next_cursor, !next.isEmpty, visited.insert(next).inserted else {
                    throw NotionDocumentError.invalidResponse
                }
                cursor = next
            } while true
        }
        return true
    }

    private func credential(checkIdentity: Bool = true) throws -> String {
        try Task.checkCancellation()
        guard let key = try? token(), !key.isEmpty, key.utf8.count <= 8_192,
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw NotionDocumentError.notConnected }
        if checkIdentity {
            if let verifiedKey {
                guard MemoryRevision.hash(key) == verifiedKey else { throw NotionDocumentError.notConnected }
            } else if transport is EphemeralTransport { throw NotionDocumentError.notConnected }
        }
        return key
    }

    private func request<T: Decodable>(_ path: String, key: String, query: [URLQueryItem] = [],
                                       body: Data? = nil) async throws -> T {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "api.notion.com"
        parts.path = "/v1/" + path
        if !query.isEmpty {
            parts.queryItems = query
            // Preserve literal '+' in opaque cursors through form-style decoding.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url else { throw NotionDocumentError.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = body == nil ? "GET" : "PATCH"
        request.httpBody = body
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let data: Data, response: HTTPURLResponse
        try Task.checkCancellation()
        do {
            (data, response) = try await transport.send(request)
            try Task.checkCancellation()
        } catch {
            if body != nil { throw NotionDocumentError.uncertainWrite }
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            if let classified = error as? NotionDocumentError { throw classified }
            if let network = error as? URLError {
                switch network.code {
                case .cancelled: throw CancellationError()
                case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
                     .dnsLookupFailed, .dataNotAllowed: throw NotionDocumentError.offline
                default: break
                }
            }
            throw NotionDocumentError.unavailable
        }
        guard response.url == request.url, data.count <= EphemeralTransport.maximumBytes else {
            throw body == nil ? NotionDocumentError.invalidResponse : .uncertainWrite
        }
        if response.statusCode != 200 { throw classify(response, data: data, writing: body != nil) }
        guard let result = try? JSONDecoder().decode(T.self, from: data) else {
            throw body == nil ? NotionDocumentError.invalidResponse : .uncertainWrite
        }
        return result
    }

    private func classify(_ response: HTTPURLResponse, data: Data, writing: Bool) -> NotionDocumentError {
        let status = response.statusCode
        switch status {
        case 401: return .notConnected
        case 403, 404: return .permissionDenied
        case 409: return .conflict
        case 400 where writing: return .conflict
        case 429, 529:
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let info = json?["additional_data"] as? [String: Any]
            if info?["rate_limit_reason"] as? String == "public_api_request_blocked" { return .http(status) }
            let raw = response.value(forHTTPHeaderField: "Retry-After") ?? info?["retry_after"] as? String
            let delay = raw.flatMap(Double.init) ?? 1
            guard delay.isFinite, delay >= 0, delay <= 31_536_000 else { return .http(status) }
            return .rateLimited(retryAfter: max(delay, 1))
        case 500, 502, 503, 504: return writing ? .uncertainWrite : .unavailable
        default:
            if writing && !(400...499).contains(status) { return .uncertainWrite }
            return .http(status)
        }
    }
}

/// Only the approved document client can use the real network transport.
private struct EphemeralTransport: NotionHTTPTransport {
    nonisolated static let maximumBytes = 2_000_000

    nonisolated func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = request.timeoutInterval
        let session = URLSession(configuration: config, delegate: RejectRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse else { throw NotionDocumentError.invalidResponse }
        var result = Data()
        for try await byte in bytes {
            guard result.count < Self.maximumBytes else { throw NotionDocumentError.tooLarge }
            result.append(byte)
        }
        return (result, response)
    }

    private final class RejectRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
