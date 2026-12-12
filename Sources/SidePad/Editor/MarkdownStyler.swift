import AppKit

extension NSAttributedString.Key {
    static let sidePadCheckbox = NSAttributedString.Key("SidePad.checkbox")
    static let sidePadFence = NSAttributedString.Key("SidePad.fenceAfterLine")
    static let sidePadCode = NSAttributedString.Key("SidePad.codeBlock")
}

/// Markdown stays byte-for-byte editable. Attributes are a disposable view of the
/// content. In particular links are not NSLink attributes and have no URL actions.
@MainActor
enum MarkdownStyler {
    typealias Attributes = [NSAttributedString.Key: Any]
    private static let body = NSFont.preferredFont(forTextStyle: .body)
    private static let strong = NSFontManager.shared.convert(body, toHaveTrait: .boldFontMask)
    private static let caption = NSFont.preferredFont(forTextStyle: .caption1)
    private static let hiddenBullet = NSFont.systemFont(ofSize: 1)
    private static let mono = NSFont.monospacedSystemFont(ofSize: body.pointSize, weight: .regular)
    private static let headings = [NSFont.TextStyle.title1, .title2, .title3, .headline].map {
        NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: $0).pointSize, weight: .semibold)
    }
    private static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.paragraphSpacing = 3
        return style
    }()
    static let plain: Attributes = [.font: body, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph]
    static let source: Attributes = [.font: mono, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph]
    private static let inline = try! NSRegularExpression(pattern:
        #"`([^`\n]+)`|\[([^\[\]\n]+)\]\(([^)\n]+)\)|\*\*([^*\n]+)\*\*|(?<!\*)\*([^*\n]+)\*(?!\*)|(?<![\w_])_([^_\n]+)_(?![\w_])"#)

    /// Re-evaluate the affected lines. A changed code fence can affect later
    /// paragraphs, so continue only until the previous outgoing state agrees.
    @discardableResult
    static func style(_ storage: NSTextStorage, affected: NSRange, sourceMode: Bool) -> NSRange {
        let text = storage.string as NSString
        let start = text.lineRange(for: NSRange(location: affected.location, length: 0)).location
        let end = NSMaxRange(text.lineRange(for: NSRange(location: NSMaxRange(affected), length: 0)))
        guard start < text.length else { return NSRange(location: start, length: 0) }
        storage.beginEditing()
        defer { storage.endEditing() }
        if sourceMode {
            let range = NSRange(location: start, length: end - start)
            storage.setAttributes(source, range: range)
            return range
        }

        var fence = start > 0 ? storage.attribute(.sidePadFence, at: start - 1, effectiveRange: nil) as? String : nil
        var cursor = start
        while cursor < text.length, let line = MarkdownLine(at: cursor, in: text), line.next > cursor {
            let oldFence = storage.attribute(.sidePadFence, at: line.next - 1, effectiveRange: nil) as? String
            let full = NSRange(location: cursor, length: line.next - cursor)
            let value = text.substring(with: line.range)
            let wasCode = fence != nil
            fence = fenceAfter(value, current: fence)
            if wasCode || fence != nil {
                var attributes = source
                attributes[.sidePadCode] = true
                attributes[.sidePadFence] = fence
                attributes[.backgroundColor] = NSColor.quaternaryLabelColor.withAlphaComponent(0.09)
                storage.setAttributes(attributes, range: full)
            } else {
                storage.setAttributes(plain, range: full)
                applyProse(storage, text: text, line: line, value: value)
            }
            cursor = line.next
            if cursor >= end && oldFence == fence { break }
        }
        return NSRange(location: start, length: cursor - start)
    }

    private static func fenceAfter(_ value: String, current: String?) -> String? {
        let first = value.drop(while: { $0 == " " || $0 == "\t" })
        guard let marker = first.first, marker == "`" || marker == "~" else { return current }
        let run = first.prefix(while: { $0 == marker })
        guard run.count >= 3 else { return current }
        guard let current else { return String(run) }
        if run.count >= current.count, current.first == marker,
           first.dropFirst(run.count).allSatisfy(\.isWhitespace) { return nil }
        return current
    }

    private static func applyProse(_ storage: NSTextStorage, text: NSString, line: MarkdownLine, value: String) {
        var font = body
        let start = line.range.location
        if case .heading(let level) = line.kind {
            font = headings[min(level - 1, headings.count - 1)]
            storage.addAttribute(.font, value: font, range: line.range)
        }
        if let end = line.prefixEnd {
            storage.addAttributes([.font: body, .foregroundColor: NSColor.secondaryLabelColor],
                                  range: NSRange(location: start, length: end - start))
        }
        if let box = line.checkbox {
            let checked = text.character(at: box.location + 1) != 32
            // A checkbox already acts as the bullet. Keep the nesting offset.
            let indent = value.prefix { $0 == " " || $0 == "\t" }.utf16.count
            storage.addAttributes([.font: hiddenBullet, .foregroundColor: NSColor.clear],
                                  range: NSRange(location: start + indent, length: box.location - start - indent))
            storage.addAttributes([.sidePadCheckbox: checked, .font: mono, .foregroundColor: NSColor.clear], range: box)
            if checked, let end = line.prefixEnd {
                storage.addAttributes([.foregroundColor: NSColor.secondaryLabelColor,
                                       .strikethroughStyle: NSUnderlineStyle.single.rawValue],
                                      range: NSRange(location: end, length: NSMaxRange(line.range) - end))
            }
        }
        let prefixLength = (line.prefixEnd ?? start) - start
        guard value.dropFirst(prefixLength).contains(where: { "*_[`".contains($0) }) else { return }
        let prose = NSRange(location: prefixLength, length: line.range.length - prefixLength)
        inline.enumerateMatches(in: value, range: prose) { match, _, _ in
            guard let match else { return }
            let full = NSRange(location: start + match.range.location, length: match.range.length)
            if match.range(at: 1).location != NSNotFound {
                storage.addAttributes([.font: mono, .backgroundColor: NSColor.quaternaryLabelColor], range: full)
            } else if match.range(at: 2).location != NSNotFound {
                storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: full)
                let title = match.range(at: 2)
                storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue,
                                     range: NSRange(location: start + title.location, length: title.length))
            } else {
                let bold = match.range(at: 4).location != NSNotFound
                let count = bold ? 2 : 1
                let content = NSRange(location: full.location + count, length: full.length - 2 * count)
                for marker in [full.location, NSMaxRange(content)] {
                    storage.addAttributes([.font: caption,
                                           .foregroundColor: NSColor.secondaryLabelColor],
                                          range: NSRange(location: marker, length: count))
                }
                if bold {
                    storage.addAttribute(.font, value: font == body ? strong : font, range: content)
                } else {
                    storage.addAttribute(.obliqueness, value: 0.18, range: content)
                }
            }
        }
    }
}
