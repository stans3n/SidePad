import Foundation

enum MarkdownCommand: Equatable {
    case heading(Int), bold, italic, bullet, number, checklist, toggleTask, link, codeBlock, indent, outdent
}

/// All ranges are UTF-16, matching AppKit. A command is one validated replacement
/// so it participates in exactly the same undo history as ordinary typing.
struct MarkdownEdit {
    let range: NSRange
    let replacement: String
    let selection: NSRange

    init(_ range: NSRange, _ replacement: String, selecting selection: NSRange? = nil) {
        self.range = range
        self.replacement = replacement
        self.selection = selection ?? NSRange(location: range.location + replacement.utf16.count, length: 0)
    }

    static func command(_ command: MarkdownCommand, in text: NSString, selection: NSRange,
                        minimumHeading: Int = 1) -> MarkdownEdit? {
        let selected = text.substring(with: selection)
        switch command {
        case .bold, .italic:
            let marker = command == .bold ? "**" : "*"
            let size = marker.utf16.count
            if selection.location >= size, NSMaxRange(selection) + size <= text.length,
               text.substring(with: NSRange(location: selection.location - size, length: size)) == marker,
               text.substring(with: NSRange(location: NSMaxRange(selection), length: size)) == marker,
               command == .bold || !surroundedByBold(in: text, selection: selection) {
                return MarkdownEdit(NSRange(location: selection.location - size, length: selection.length + size * 2),
                                    selected, selecting: NSRange(location: selection.location - size, length: selection.length))
            }
            return MarkdownEdit(selection, marker + selected + marker,
                                selecting: NSRange(location: selection.location + size, length: selection.length))
        case .link:
            let title = selected.isEmpty ? "Link" : selected
            let url = "https://"
            let target = selected.isEmpty
                ? NSRange(location: selection.location + 1, length: title.utf16.count)
                : NSRange(location: NSMaxRange(selection) + 3, length: url.utf16.count)
            return MarkdownEdit(selection, "[" + title + "](" + url + ")", selecting: target)
        case .codeBlock:
            let lines = text.lineRange(for: selection)
            let body = text.substring(with: lines)
            let newline = body.contains("\r\n") ? "\r\n" : "\n"
            let hasNewline = body.last?.isNewline == true
            let opening = "```" + newline
            let closing = (hasNewline ? "" : newline) + "```" + (hasNewline ? newline : "")
            return MarkdownEdit(lines, opening + body + closing,
                                selecting: NSRange(location: selection.location + opening.utf16.count, length: selection.length))
        case .heading(let level) where !(minimumHeading...6).contains(level):
            return nil
        case .toggleTask:
            guard let line = MarkdownLine(at: selection.location, in: text), let box = line.checkbox else { return nil }
            return toggle(in: text, checkbox: box, selection: selection)
        default:
            break
        }

        let range = text.lineRange(for: selection)
        let body = text.substring(with: range) as NSString
        var output = ""
        var offset = 0
        var number = 0
        repeat {
            guard let line = MarkdownLine(at: offset, in: body) else { return nil }
            let content = body.substring(with: line.range)
            let indentation = String(content.prefix { $0 == " " || $0 == "\t" })
            var value = content
            switch command {
            case .indent:
                value = "    " + content
            case .outdent:
                value = String(content.dropFirst(indentation.first == "\t" ? 1 : indentation.prefix(4).prefix(while: { $0 == " " }).count))
            default:
                let start = line.prefixEnd ?? (line.range.location + indentation.utf16.count)
                let original = body.substring(with: NSRange(location: start, length: NSMaxRange(line.range) - start))
                number += 1
                let prefix: String
                switch command {
                case .heading(let level): prefix = String(repeating: "#", count: level) + " "
                case .bullet: prefix = "- "
                case .number: prefix = "\(number). "
                case .checklist: prefix = "- [ ] "
                default: return nil
                }
                let remove = line.kind == command
                value = indentation + (remove ? "" : prefix) + original
            }
            output += value + line.ending
            offset = line.next
        } while offset < range.length

        if body.isEqual(to: output) { return nil }
        let newSelection = selection.length == 0
            ? NSRange(location: max(range.location, selection.location + output.utf16.count - range.length), length: 0)
            : NSRange(location: range.location, length: output.utf16.count)
        return MarkdownEdit(range, output, selecting: newSelection)
    }

    private static func surroundedByBold(in text: NSString, selection: NSRange) -> Bool {
        selection.location >= 2 && NSMaxRange(selection) + 2 <= text.length &&
            text.character(at: selection.location - 2) == 42 && text.character(at: NSMaxRange(selection) + 1) == 42
    }

    static func toggle(in text: NSString, checkbox: NSRange, selection: NSRange) -> MarkdownEdit {
        let mark = NSRange(location: checkbox.location + 1, length: 1)
        return MarkdownEdit(mark, text.character(at: mark.location) == 32 ? "x" : " ", selecting: selection)
    }

    static func continueList(in text: NSString, selection: NSRange) -> MarkdownEdit? {
        guard selection.length == 0,
              let line = MarkdownLine(at: selection.location, in: text),
              selection.location == NSMaxRange(line.range),
              let prefixEnd = line.prefixEnd, let kind = line.kind,
              [.number, .bullet, .checklist].contains(kind) else { return nil }
        if prefixEnd == selection.location { return MarkdownEdit(line.range, "") }
        let prefix = text.substring(with: NSRange(location: line.range.location, length: prefixEnd - line.range.location))
        let indent = prefix.prefix { $0 == " " || $0 == "\t" }
        let continuation: String
        switch kind {
        case .number:
            let digits = prefix.dropFirst(indent.count).prefix(while: \.isNumber)
            guard let number = Int(digits), number < Int.max else { return nil }
            continuation = indent + String(number + 1) + prefix.dropFirst(indent.count + digits.count)
        case .checklist: continuation = indent + "- [ ] "
        default: continuation = prefix
        }
        return MarkdownEdit(selection, (line.ending.isEmpty ? "\n" : line.ending) + continuation)
    }
}

/// A line can have either a list marker or a heading. Keep any indentation
/// so nested actions and notes survive list conversions and continued typing.
struct MarkdownLine {
    private static let prefix = try! NSRegularExpression(
        pattern: #"^[ \t]*(?:(#{1,6})[ \t]+|([-*+])[ \t]+(?:(\[[ xX]\])(?:[ \t]+|$))?|([0-9]{1,9}[.)])[ \t]+)"#)
    let range: NSRange
    let next: Int
    let ending: String
    let kind: MarkdownCommand?
    let prefixEnd: Int?
    let checkbox: NSRange?

    init?(at index: Int, in text: NSString) {
        guard index >= 0, index <= text.length else { return nil }
        var start = 0, end = 0, contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: index, length: 0))
        range = NSRange(location: start, length: contentsEnd - start)
        next = end
        ending = text.substring(with: NSRange(location: contentsEnd, length: end - contentsEnd))
        let line = text.substring(with: range)
        let match = Self.prefix.firstMatch(in: line, range: NSRange(location: 0, length: range.length))
        prefixEnd = match.map { start + NSMaxRange($0.range) }
        if let match, match.range(at: 3).location != NSNotFound {
            checkbox = NSRange(location: start + match.range(at: 3).location, length: 3)
            kind = .checklist
        } else {
            checkbox = nil
            if let match, match.range(at: 1).location != NSNotFound { kind = .heading(match.range(at: 1).length) }
            else if let match, match.range(at: 2).location != NSNotFound { kind = .bullet }
            else if let match, match.range(at: 4).location != NSNotFound { kind = .number }
            else { kind = nil }
        }
    }
}
