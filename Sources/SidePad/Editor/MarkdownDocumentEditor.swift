import AppKit
import SwiftUI

/// The caller owns the document and persists committed text. Keep its binding
/// scoped to documentID so changing selection cannot redirect a final IME edit.
@MainActor
struct MarkdownDocumentEditor: View {
    @Binding private var text: String
    private let documentID: String
    private let label: String
    private let minimumHeading: Int
    private let readOnly: Bool
    private let onEditingChanged: (Bool) -> Void
    @StateObject private var handle = MarkdownEditorHandle()
    @State private var source = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.workspaceCovered) private var covered

    init(text: Binding<String>, documentID: String, label: String, minimumHeading: Int = 1,
         readOnly: Bool = false, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        _text = text
        self.documentID = documentID
        self.label = label
        self.minimumHeading = max(1, min(6, minimumHeading))
        self.readOnly = readOnly
        self.onEditingChanged = onEditingChanged
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if !readOnly {
                    Menu {
                        ForEach(minimumHeading...max(minimumHeading, 3), id: \.self) { level in
                            Button(tr("Heading {0}", level)) { handle.perform(.heading(level)) }
                        }
                        Divider()
                        Button(tr("Bulleted list")) { handle.perform(.bullet) }
                        Button(tr("Numbered list")) { handle.perform(.number) }
                        Button(tr("Checklist")) { handle.perform(.checklist) }
                        Button(tr("Toggle task (⇧⌘X)")) { handle.perform(.toggleTask) }
                        Button(tr("Indent")) { handle.perform(.indent) }
                        Button(tr("Outdent")) { handle.perform(.outdent) }
                        Divider()
                        Button(tr("Code block")) { handle.perform(.codeBlock) }
                    } label: {
                        Image(systemName: "textformat").padIcon(tr("Headings, lists and code"))
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(tr("Headings, lists and code"))
                    tool(.bold, "bold", tr("Bold (⌘B)"))
                    tool(.italic, "italic", tr("Italic (⌘I)"))
                    tool(.link, "link", tr("Insert link (⌘K)"))
                    tool(.checklist, "checklist", tr("Checklist"))
                }
                Spacer(minLength: 0)
                Button { source.toggle() } label: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .padIcon(source ? tr("Show formatted text") : tr("Show Markdown source"))
                }
                .buttonStyle(PadRowStyle(selected: source))
                .accessibilityValue(source ? tr("Source") : tr("Formatted"))
            }
            .font(PadStyle.body)
            .padding(.horizontal, PadStyle.smallGap)
            MarkdownScrollView(text: $text, documentID: documentID, label: label,
                               minimumHeading: minimumHeading, readOnly: readOnly || (!enabled && !covered),
                               source: source, handle: handle, onEditingChanged: onEditingChanged)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 2).padding(.bottom, 2)
        }
        .padField(focused: handle.focused)
    }

    private func tool(_ command: MarkdownCommand, _ symbol: String, _ title: String) -> some View {
        Button { handle.perform(command) } label: { Image(systemName: symbol).padIcon(title) }
            .buttonStyle(PadRowStyle())
    }
}

@MainActor
private final class MarkdownEditorHandle: ObservableObject {
    weak var view: MarkdownTextView?
    @Published var focused = false

    func perform(_ command: MarkdownCommand) {
        guard let view, !view.hasMarkedText() else { return }
        view.window?.makeFirstResponder(view)
        view.apply(command)
    }
}

private struct MarkdownScrollView: NSViewRepresentable {
    @Binding var text: String
    let documentID: String
    let label: String
    let minimumHeading: Int
    let readOnly: Bool
    let source: Bool
    let handle: MarkdownEditorHandle
    let onEditingChanged: (Bool) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = MarkdownViewport()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let view = MarkdownTextView.make()
        scroll.documentView = view
        handle.view = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? MarkdownTextView else { return }
        scroll.isHidden = context.environment.workspaceCovered
        view.setAccessibilityLabel(label)
        view.update(documentID: documentID, text: text, source: source, minimumHeading: minimumHeading,
                    readOnly: readOnly, onChange: { [binding = $text] in binding.wrappedValue = $0 },
                    onFocus: { [weak handle, onEditingChanged] focused in
                        handle?.focused = focused
                        onEditingChanged(focused)
                    })
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        (scroll.documentView as? MarkdownTextView)?.detach()
    }
}

/// Short notes still need a full-height click target after a window resize.
private final class MarkdownViewport: NSScrollView {
    override func layout() {
        super.layout()
        guard let editor = documentView as? MarkdownTextView else { return }
        let height = contentView.bounds.height
        if editor.minSize.height != height {
            editor.minSize = NSSize(width: 0, height: height)
            if editor.frame.height < height {
                editor.setFrameSize(NSSize(width: editor.frame.width, height: height))
            }
        }
    }
}
