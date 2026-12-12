import AppKit

@MainActor
protocol NotionDocumentRemote {
    func testConnection() async throws -> UUID
    func fetch(pageID: UUID) async throws -> NotionDocumentPage
    func update(expected: NotionDocumentPage, markdown: String, beforeSend: () throws -> Void) async throws -> NotionDocumentPage
}

/// A read-only result is never an upload base, even when it looks like an empty page.
struct NotionDocumentPage: Codable, Equatable, Sendable {
    let pageID: UUID
    let markdown: String
    var isEditable: Bool = true
    var lastEditedTime: String?
    var revision: String { MemoryRevision.hash(markdown) }
}

/// No server-provided message, account details, URL, token or document excerpt in diagnostics.
enum NotionDocumentError: LocalizedError, Equatable {
    case notConnected, permissionDenied, invalidResponse, unsupportedContent, tooLarge
    case conflict, uncertainWrite, offline, unavailable, rateLimited(retryAfter: TimeInterval), http(Int)
    case verificationDelayed(retryAfter: TimeInterval)

    var isRetryable: Bool {
        switch self {
        case .offline, .unavailable, .rateLimited: true
        default: false
        }
    }

    var retryAfter: TimeInterval? {
        switch self {
        case .rateLimited(let delay), .verificationDelayed(let delay): delay
        default: nil
        }
    }

    var requiresReconciliation: Bool {
        switch self {
        case .uncertainWrite, .conflict, .verificationDelayed: true
        default: false
        }
    }

    var errorDescription: String? {
        switch self {
        case .notConnected: "Check the Notion token in Settings. Local editing is available."
        case .permissionDenied: "Check access to this page and the connection’s content permissions."
        case .invalidResponse: "Notion returned an unexpected response. No sync was confirmed."
        case .unsupportedContent: "This document contains unsupported formatting, a private link or protected content. Open it in Notion or keep it local."
        case .tooLarge: "This document exceeds SidePad’s safe sync size. Keep it local or split the page."
        case .conflict: "The page changed or the edit could not be matched safely. Review both copies."
        case .uncertainWrite: "Notion may have saved this edit. Refresh to check before another upload."
        case .verificationDelayed: "Notion asked SidePad to wait before verifying the edit."
        case .offline: "Offline. Changes remain on this Mac."
        case .unavailable: "Notion is temporarily unavailable."
        case .rateLimited: "Notion asked SidePad to pause requests."
        case .http(let code): "Notion rejected the request (HTTP \(code))."
        }
    }
}

enum NotionPageLink {
    /// Accept the stable UUID or the trailing ID of a known Notion page link.
    /// Never follow an input URL, a fragment identifying a block, or a query parameter.
    static func pageID(from value: String) -> UUID? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 4_096 else { return nil }
        if let id = parseUUID(text) { return id }
        guard !text.contains("\\"),
              let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              let host = parts.host?.lowercased(), ["app.notion.com", "www.notion.so", "notion.so"].contains(host),
              parts.user == nil, parts.password == nil, parts.port == nil,
              let last = parts.percentEncodedPath.split(separator: "/").last else { return nil }
        for length in [36, 32] where last.count >= length {
            let prefix = last.dropLast(length)
            if (prefix.isEmpty || prefix.last == "-"), let id = parseUUID(String(last.suffix(length))) { return id }
        }
        return nil
    }

    private static func parseUUID(_ input: String) -> UUID? {
        if input.utf8.count == 36 { return UUID(uuidString: input) }
        guard input.utf8.count == 32, input.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        var formatted = input
        for offset in [20, 16, 12, 8] {
            formatted.insert("-", at: formatted.index(formatted.startIndex, offsetBy: offset))
        }
        return UUID(uuidString: formatted)
    }

    static func webURL(for id: UUID) -> URL {
        let compact = id.uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        return URL(string: "https://app.notion.com/p/" + compact)!
    }

    /// Restrict native dispatch to the installed Notion app. A different handler
    /// for the custom scheme must never receive a private page identifier.
    @MainActor
    @discardableResult
    static func open(_ pageID: UUID, preferDesktop: Bool = true) -> Bool {
        let web = webURL(for: pageID)
        let workspace = NSWorkspace.shared
        if preferDesktop, let native = URL(string: "notion://www.notion.so/" + web.lastPathComponent),
           let app = workspace.urlForApplication(toOpen: native),
           Bundle(url: app)?.bundleIdentifier?.lowercased() == "notion.id",
           workspace.open(native) { return true }
        return workspace.open(web)
    }
}
