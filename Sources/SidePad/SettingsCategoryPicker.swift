import AppKit
import SwiftUI

struct SettingsCategoryPicker: View {
    @Binding var page: SettingsNavigation.Page
    var body: some View {
        SettingsChoices(title: tr("Settings category"), selection: $page,
            choices: SettingsNavigation.Page.allCases.map { ($0, tr($0.rawValue)) }, category: true)
            .frame(maxWidth: Localization.shared.resolved == .english ? 416 : 312)
    }
}

/// AppKit owns the single selection, focus ring and accessibility children.
/// The painted labels use the same fixed hit regions as the native segments.
struct SettingsChoices<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let choices: [(Value, String)]
    var category = false
    @State private var hovered: Int?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let labels = choices.map(\.1)
        let current = choices.firstIndex { $0.0 == selection } ?? 0
        SegmentHost(title: title, labels: labels, selected: current,
                    hover: { hovered = $0 }, choose: { selection = choices[$0].0 })
            .frame(height: category ? 36 : 32)
            .clipShape(Capsule().inset(by: 1))
            .overlay {
                GeometryReader { proxy in
                    let width = proxy.size.width / CGFloat(choices.count)
                    HStack(spacing: 0) {
                        ForEach(choices.indices, id: \.self) { index in
                            let selected = index == current
                            Text(verbatim: labels[index])
                                .font(PadStyle.body.weight(selected ? .semibold : .regular))
                                .lineLimit(1).minimumScaleFactor(0.80)
                                .foregroundStyle(Color.primary.opacity(enabled ? 1 : 0.45))
                                .padding(.horizontal, 4)
                                .frame(width: width, height: proxy.size.height)
                                .background {
                                    Capsule()
                                        .fill(selected ? Color.primary.opacity(scheme == .dark ? 0.19 : 0.12)
                                              : hovered == index && enabled ? PadStyle.hover : .clear)
                                        .overlay {
                                            if selected && contrast == .increased { Capsule().strokeBorder(.primary) }
                                        }
                                        .padding(category ? 1 : 2)
                                }
                        }
                    }
                    .background(category ? Color.clear : PadStyle.press, in: Capsule())
                    .background(PadStyle.document, in: Capsule())
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            }
            .transaction { $0.animation = nil }
    }
}

private struct SegmentHost: NSViewRepresentable {
    let title: String
    let labels: [String]
    let selected: Int
    let hover: (Int?) -> Void
    let choose: (Int) -> Void

    func makeNSView(context: Context) -> NSView {
        let mount = NSView()
        let control = SettingsSegments(frame: mount.bounds)
        control.autoresizingMask = [.width, .height]
        control.segmentCount = labels.count
        control.segmentDistribution = .fillEqually
        control.trackingMode = .selectOne
        control.focusRingType = .exterior
        control.target = control
        control.action = #selector(SettingsSegments.commit)
        mount.addSubview(control)
        return mount
    }

    func updateNSView(_ mount: NSView, context: Context) {
        guard let control = mount.subviews.first as? SettingsSegments else { return }
        control.setAccessibilityLabel(title)
        control.isEnabled = context.environment.isEnabled
        for (i, label) in labels.enumerated() where control.label(forSegment: i) != label {
            control.setLabel(label, forSegment: i)
        }
        if control.selectedSegment != selected { control.selectedSegment = selected }
        control.hover = hover
        control.choose = choose
    }
}

final class SettingsSegments: NSSegmentedControl {
    var choose: ((Int) -> Void)?
    var hover: ((Int?) -> Void)?
    private var pointerArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect,
            .mouseEnteredAndExited, .mouseMoved], owner: self, userInfo: nil)
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseEntered(with event: NSEvent) { hover?(hit(event)) }
    override func mouseMoved(with event: NSEvent) { hover?(hit(event)) }
    override func mouseExited(with event: NSEvent) { hover?(nil) }

    private var pressed: Int?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: bounds.midY, yRadius: bounds.midY).fill()
    }

    @objc func commit() {
        guard isEnabled, (0..<segmentCount).contains(selectedSegment) else { return }
        choose?(selectedSegment)
    }

    private func select(_ index: Int) {
        guard isEnabled, (0..<segmentCount).contains(index), isEnabled(forSegment: index) else { return }
        selectedSegment = index
        sendAction(action, to: target)
    }

    private func hit(_ event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return nil }
        return Int(point.x * CGFloat(segmentCount) / max(1, bounds.width))
    }
    override func mouseDown(with event: NSEvent) { pressed = isEnabled ? hit(event) : nil }
    override func mouseDragged(with event: NSEvent) {
        if hit(event) != pressed { pressed = nil }
    }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        if let pressed, pressed == hit(event) { select(pressed) }
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        pressed = nil
        super.viewWillMove(toWindow: newWindow)
    }
    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 123: select(selectedSegment - 1)
        case 124: select(selectedSegment + 1)
        case 49: commit()
        default: super.keyDown(with: event)
        }
    }
}
