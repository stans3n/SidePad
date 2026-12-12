import AppKit
import SwiftUI

/// AppKit supplies adaptive foreground, accent, surface and separator colours.
enum PadStyle {
    static let title = Font.title2.weight(.semibold)
    static let heading = Font.headline
    static let body = Font.body
    static let secondary = Font.callout
    static let metadata = Font.caption
    static let icon = Font.system(size: 15, weight: .medium)
    static let actionIcon = Font.system(size: 14, weight: .medium)
    static let symbolColumn: CGFloat = 22
    static let groupGap: CGFloat = 12
    static let valueHeight: CGFloat = 32
    static let disabledOpacity = 0.48
    static let noteFont = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize + 1)
    static let noteLineSpacing: CGFloat = 3
    static let smallGap: CGFloat = 4
    static let rowInset: CGFloat = 8
    static let gutter: CGFloat = 16
    static let sectionGap: CGFloat = 16
    static let dialogInset: CGFloat = 20
    static let controlHeight: CGFloat = 36
    static let iconTarget: CGFloat = 32
    static let radius: CGFloat = 8
    static let panelRadius: CGFloat = 20
    static let outline: CGFloat = 0.5
    static let separator = Color(nsColor: .separatorColor)
    static let selection = Color.primary.opacity(0.105)
    static let hover = Color.primary.opacity(0.055)
    static let press = Color.primary.opacity(0.12)
    static let error = Color(nsColor: .systemRed)
    static let document = Color(nsColor: .controlBackgroundColor)
    static let surface = Color(nsColor: .windowBackgroundColor)
    static let field = Color(nsColor: .textBackgroundColor)
    static let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
}

enum PadMotion: TimeInterval {
    case feedback = 0.08
    case selection = 0.12
    case navigation = 0.14
    case disclosure = 0.16
    case panel = 0.18
    case attachment = 0.20

    func animation(reduced: Bool) -> Animation? {
        guard !reduced else { return nil }
        switch self {
        case .disclosure, .attachment: return .easeInOut(duration: rawValue)
        default: return .easeOut(duration: rawValue)
        }
    }
}

/// Limit feedback to the background. Label layout, insertion points and siblings
/// do not inherit an animation when the pointer crosses a row.
struct PadRowStyle: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, selected: selected)
    }

    private struct Row: View {
        let configuration: ButtonStyle.Configuration
        let selected: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduced
        @State private var hovered = false
        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background {
                    PadStyle.shape
                        .fill(selected ? PadStyle.selection : .clear)
                        .overlay(PadStyle.shape.fill(!enabled ? .clear : configuration.isPressed
                            ? PadStyle.press : hovered ? PadStyle.hover : .clear))
                        .animation(PadMotion.feedback.animation(reduced: reduced), value: hovered)
                        .animation(PadMotion.feedback.animation(reduced: reduced), value: configuration.isPressed)
                }
                .opacity(enabled ? 1 : PadStyle.disabledOpacity)
                .onHover { hovered = $0 }
        }
    }
}

private struct FieldSurface: ViewModifier {
    let focused: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduced
    func body(content: Content) -> some View {
        content
            .background(PadStyle.field.opacity(opaque || focused ? 1 : 0.75), in: PadStyle.shape)
            .overlay {
                PadStyle.shape.strokeBorder(focused ? Color.accentColor : PadStyle.separator,
                    lineWidth: focused ? 2 : (contrast == .increased ? 1 : PadStyle.outline))
                    .animation(PadMotion.feedback.animation(reduced: reduced), value: focused)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func padField(focused: Bool) -> some View { modifier(FieldSurface(focused: focused)) }
    func padIcon(_ description: String) -> some View {
        font(PadStyle.actionIcon).frame(width: PadStyle.iconTarget, height: PadStyle.iconTarget)
            .contentShape(Rectangle()).help(description).accessibilityLabel(description)
    }
    func padDialog(width: CGFloat = 360) -> some View {
        padding(PadStyle.dialogInset).frame(width: width, alignment: .leading)
    }
}

/// Use the same native, multiline editor for notes, checkpoint details and logs.
struct PadTextField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var lines: ClosedRange<Int> = 2...5
    var initiallyFocused = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: PadStyle.smallGap) {
            Text(label).font(PadStyle.secondary.weight(.medium)).foregroundStyle(.secondary)
            TextField(placeholder, text: $text, axis: .vertical)
                .font(PadStyle.body).textFieldStyle(.plain).lineLimit(lines)
                .focused($focused).padding(PadStyle.rowInset).padField(focused: focused)
                .accessibilityLabel(label)
                .task {
                    guard initiallyFocused else { return }
                    await Task.yield()
                    if !Task.isCancelled && text.isEmpty { focused = true }
                }
        }
    }
}

struct PadNotice: View {
    let message: String
    var dismiss: (() -> Void)? = nil
    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(PadStyle.error)
                .accessibilityHidden(true)
            Text(displayMessage(message)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let dismiss {
                Button(action: dismiss) { Image(systemName: "xmark").padIcon(tr("Dismiss error")) }
                    .buttonStyle(PadRowStyle())
            }
        }
        .font(PadStyle.secondary)
    }
}

/// Keep short controls intact. At narrow widths the value moves below its label.
struct SettingsRow<Control: View>: View {
    let title: String
    @ViewBuilder var control: () -> Control

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Text(title).fixedSize()
                Spacer(minLength: 0)
                control().fixedSize()
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                control()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsValueMenu<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let choices: [(Value, String)]
    var language = false
    var extra: (String, () -> Void)? = nil
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let value = choices.first { $0.0 == selection }?.1 ?? ""
        Menu {
            ForEach(choices, id: \.0) { option in
                Toggle(isOn: Binding(get: { selection == option.0 }, set: { _ in
                    if selection != option.0 { selection = option.0 }
                })) { Text(verbatim: option.1) }
            }
            if let extra {
                Divider()
                Button(extra.0, action: extra.1)
            }
        } label: {
            HStack(spacing: 7) {
                if language {
                    HStack(alignment: .bottom, spacing: -3) {
                        Text(verbatim: "文").offset(y: -2)
                        Text(verbatim: "A").font(.system(size: 12, weight: .medium)).offset(y: 2)
                    }.accessibilityHidden(true)
                }
                Text(verbatim: value).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .font(PadStyle.body).padding(.horizontal, PadStyle.groupGap).frame(minHeight: PadStyle.valueHeight)
            .background(Color.primary.opacity(hovered && enabled ? 0.12 : 0.065), in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button).buttonStyle(PadValueStyle()).menuIndicator(.hidden)
        .onHover { hovered = $0 }
        .accessibilityLabel(title).accessibilityValue(value)
        .help(title + " · " + value)
    }
}

struct SettingsMenuRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let choices: [(Value, String)]
    var body: some View {
        SettingsRow(title: title) {
            SettingsValueMenu(title: title, selection: $selection, choices: choices)
        }
    }
}

private struct PadValueStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? PadStyle.press : .clear, in: Capsule())
            .opacity(enabled ? 1 : PadStyle.disabledOpacity)
    }
}

/// SwiftUI and AppKit targets share paint, but keep their native keyboard and
/// accessibility implementations. Only a docked item has a location marker.
struct NavigationSurface: ViewModifier {
    var selected = false
    var pressed = false
    var marker: HorizontalEdge? = nil
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .background {
                Capsule().fill(selected ? PadStyle.selection : .clear)
                    .overlay {
                        Capsule().fill(!enabled ? .clear : pressed ? PadStyle.press : hovered ? PadStyle.hover : .clear)
                    }
                    .overlay {
                        if selected && contrast == .increased { Capsule().strokeBorder(.primary) }
                    }
            }
            .overlay(alignment: marker == .trailing ? .trailing : .leading) {
                if selected && marker != nil {
                    Capsule().fill(Color.accentColor).frame(width: 3, height: 14).allowsHitTesting(false)
                }
            }
            .onHover { hovered = $0 }
            .opacity(enabled ? 1 : PadStyle.disabledOpacity)
    }
}

struct NavigationStyle: ButtonStyle {
    var selected = false
    var marker: HorizontalEdge? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(NavigationSurface(selected: selected, pressed: configuration.isPressed, marker: marker))
    }
}

class NavigationHitButton: NSButton {
    var pressed: ((Bool) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressed?(true)
        defer { pressed?(false) }
        super.mouseDown(with: event)
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: bounds.midY, yRadius: bounds.midY).fill()
    }
}
