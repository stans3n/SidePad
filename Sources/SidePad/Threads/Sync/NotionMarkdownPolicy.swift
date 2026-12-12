import Foundation

/// Validate the approved *body*, never a concatenation of the rendered view,
/// referenced tasks, local resources or a Thread's Markdown file. The store owns
/// authorization. The client repeats these checks before serialization.
enum NotionMarkdownPolicy {
    static let maximumBytes = 200_000

    static func validate(_ markdown: String) throws {
        guard markdown.utf8.count <= maximumBytes else { throw NotionDocumentError.tooLarge }
        guard !markdown.unicodeScalars.contains(where: {
            CharacterSet.controlCharacters.contains($0) && ![9, 10, 13].contains($0.value)
        }), !markdown.contains("!["), !markdown.contains("[["),
           !matches(#"<\s*/?\s*[a-z][\w-]*(?:\s[^<>]*)?/?>"#, in: markdown),
           !containsProtectedData(markdown) else { throw NotionDocumentError.unsupportedContent }

        var fence = 0
        let lines = normalized(markdown).components(separatedBy: "\n")
        guard lines.count <= 4_000 else { throw NotionDocumentError.tooLarge }
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let ticks = trimmed.prefix(while: { $0 == "`" }).count
            if fence != 0 {
                if ticks >= fence && trimmed.count == ticks { fence = 0 }
                continue
            }
            if ticks >= 3 {
                guard !trimmed.dropFirst(ticks).contains("`") else { throw NotionDocumentError.unsupportedContent }
                fence = ticks
                continue
            }
            // Fail closed on Notion XML (including synced blocks, subpages,
            // mentions and media), HTML, wiki embeds and indirect links.
            guard !line.contains("<"), !trimmed.hasPrefix(">"), !trimmed.hasPrefix("~~~"),
                  !trimmed.hasPrefix("#####"), !trimmed.hasPrefix("$$"), trimmed != "---", trimmed != "***",
                  !trimmed.hasPrefix("|"), !line.contains("]["),
                  !(line.contains("]") && matches(#"^\s*\[[^\]]+\]\s*:|\]\s*\((?!https?://)"#, in: line)) else {
                throw NotionDocumentError.unsupportedContent
            }
        }
        guard fence == 0 else { throw NotionDocumentError.unsupportedContent }
    }

    /// Ignore only CRLF and one terminal document newline. Never collapse prose,
    /// inline spaces, indentation, a blank paragraph or a code block's contents.
    static func equivalent(_ lhs: String, _ rhs: String) -> Bool {
        normalized(lhs).utf8.elementsEqual(normalized(rhs).utf8)
    }

    private static func normalized(_ markdown: String) -> String {
        var value = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        if value.last == "\n" { value.removeLast() }
        return value
    }

    private static func matches(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func containsProtectedData(_ markdown: String) -> Bool {
        // These checks apply even inside a code block. They supplement isolation
        // of local model fields. A text scanner cannot recognize arbitrary secrets.
        var text = markdown
        for _ in 0..<2 {
            if protectedText(text) { return true }
            guard matches(#"%[0-9a-f]{2}"#, in: text) else { return false }
            // Prose such as "100% done" must not disable decoding of links.
            let escaped = text.replacingOccurrences(of: #"%(?![0-9a-fA-F]{2})"#, with: "%25", options: .regularExpression)
            guard let decoded = escaped.removingPercentEncoding else { return true }
            text = decoded
        }
        return protectedText(text) || matches(#"%[0-9a-f]{2}"#, in: text)
    }

    private static func protectedText(_ text: String) -> Bool {
        guard text != "" else { return false }
        if matches(#"(?:^|[^a-z0-9])(?:ntn_|secret_)[a-z0-9_-]{8,}|(?<![a-z0-9])(?:~|\.\.)/|/(?:users|private|volumes|home|tmp|var|mnt)/|(?<![a-z])[a-z]:[\\/]|\\\\"#, in: text)
            || matches(#"(?<![a-z0-9])(?:sidepad|attachment|file|javascript|ssh|smb|obsidian|x-apple|x-callback-url):|(?<![a-z0-9])data:[^\s,]*,|x-amz-(?:signature|credential)=|(?:^|\s)#[ ]SidePad (?:project memory|(?:Agent )?Handoff)|handoff_schema_version:"#, in: text)
            || AttachmentExtraction.redactSecrets(text) != text { return true }
        guard text.contains("://") else { return false }
        // Include an empty authority in the matches. Truncated links and
        // bracketed IPv6 literals must fail the same checks as ordinary hosts.
        let urls = try! NSRegularExpression(pattern: #"(?i)(?<![a-z0-9])[a-z][a-z0-9+.-]{0,31}://[^\s<>"()]*"#)
        for match in urls.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text), safeLink(String(text[range])) else { return true }
        }
        return false
    }

    /// No local schemes, credentials, literals, single-label intranet hosts
    /// or signed Notion attachment links. These URLs are never dereferenced.
    static func safeLink(_ str: String) -> Bool {
        guard let parts = URLComponents(string: str),
              ["https", "http"].contains(parts.scheme?.lowercased() ?? ""),
              parts.user == nil, parts.password == nil,
              let host = parts.host?.lowercased(), host.contains("."), !host.contains(":"),
              !host.hasSuffix("."), host.last?.isLetter == true,
              ![".local", ".localhost", ".internal", ".lan", ".home", ".home.arpa", ".notionusercontent.com"].contains(where: host.hasSuffix),
              host != "secure.notion-static.com", !str.lowercased().contains("x-amz-signature=")
        else { return false }
        return true
    }

    /// Generate one exact, unique search-and-replace operation. A multi-edit
    /// request could partially apply. A replace_content could remove other edits.
    static func command(from old: String, to new: String) throws -> Data {
        try validate(old)
        try validate(new)
        let source = normalized(old), desired = normalized(new)
        guard !desired.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NotionDocumentError.conflict
        }
        var body: [String: Any] = ["markdown_version": "v2", "allow_async": false]
        if source.isEmpty {
            body["type"] = "insert_content"
            body["insert_content"] = ["content": desired, "position": ["type": "end"]] as [String: Any]
        } else {
            let before = source.components(separatedBy: "\n"), after = desired.components(separatedBy: "\n")
            var prefix = 0, suffix = 0
            let shorter = min(before.count, after.count)
            while prefix < shorter, before[prefix].utf8.elementsEqual(after[prefix].utf8) { prefix += 1 }
            while prefix + suffix < shorter,
                  before[before.count - 1 - suffix].utf8.elementsEqual(after[after.count - 1 - suffix].utf8) {
                suffix += 1
            }
            // Anchor a pure insertion to a nonblank line on either side.
            if prefix + suffix == before.count {
                if let i = before.prefix(prefix).lastIndex(where: { !$0.isEmpty }) {
                    prefix = i
                } else if let i = before.suffix(suffix).firstIndex(where: { !$0.isEmpty }) {
                    suffix = before.count - i - 1
                } else { throw NotionDocumentError.conflict }
            }
            var oldString = before[prefix..<(before.count - suffix)].joined(separator: "\n")
            let newString = after[prefix..<(after.count - suffix)].joined(separator: "\n")
            if prefix + suffix == after.count {
                // Consume exactly one adjacent separator when deleting a line.
                oldString = prefix > 0 ? "\n" + oldString : oldString + "\n"
            }
            guard (before.count == 1 || prefix + suffix > 0),
                  !oldString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let match = source.range(of: oldString, options: .literal),
                  source[source.index(after: match.lowerBound)...].range(of: oldString, options: .literal) == nil,
                  source.replacingCharacters(in: match, with: newString).utf8.elementsEqual(desired.utf8)
            else { throw NotionDocumentError.conflict }
            body["type"] = "update_content"
            body["update_content"] = [
                "content_updates": [["old_str": oldString, "new_str": newString]],
                "allow_deleting_content": false
            ] as [String: Any]
        }
        let bytes = try JSONSerialization.data(withJSONObject: body)
        guard bytes.count <= 450_000 else { throw NotionDocumentError.tooLarge }
        return bytes
    }
}
