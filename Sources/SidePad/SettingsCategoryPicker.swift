import AppKit
import SwiftUI

/// AppKit owns the four segments and their accessibility actions. Only the
/// selection lens moves. Both the labels and the hit targets stay in place.
struct SettingsCategoryPicker: View {
    typealias Page = SettingsNavigation.Page
    @Binding var page: Page
    @State private var tracking: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    private var strong: Bool { contrast == .increased }
    private var index: Int { Page.allCases.firstIndex(of: page) ?? 0 }
    private var motion: Animation? {
        reduceMotion ? nil : .smooth(duration: PadMotion.attachment.rawValue)
    }

    var body: some View {
        CategorySegments(page: $page, tracking: $tracking)
            .frame(height: 38)
            .overlay {
                GeometryReader { proxy in
                    let step = proxy.size.width / CGFloat(Page.allCases.count)
                    let x = (tracking ?? CGFloat(index)) * step
                    ZStack(alignment: .leading) {
                        PadStyle.document
                        Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.13 : 0.075))
                            .overlay { Capsule().strokeBorder(Color.primary.opacity(strong ? 0.45 : 0.05)) }
                        lens
                            .frame(width: step - 6, height: 32)
                            .scaleEffect(x: tracking != nil && !reduceMotion ? 1.055 : 1,
                                         y: tracking != nil && !reduceMotion ? 1.12 : 1)
                            .offset(x: x + 3)
                            .animation(motion, value: page)
                            .animation(motion, value: tracking != nil)
                        HStack(spacing: 0) {
                            ForEach(Page.allCases, id: \.self) { choice in
                                Text(verbatim: tr(choice.rawValue))
                                    .font(PadStyle.body.weight(choice == page ? .semibold : .medium))
                                    .foregroundStyle(Color.primary.opacity(choice == page || strong ? 1 : 0.78))
                                    .lineLimit(1).frame(width: step)
                            }
                        }
                    }
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            }
            .frame(maxWidth: Localization.shared.resolved == .english ? 420 : 312)
    }

    @ViewBuilder private var lens: some View {
        let rim = strong ? Color.primary.opacity(0.8) : Color.white.opacity(scheme == .dark ? 0.22 : 0.85)
        Group {
            if opaque {
                Capsule().fill(Color(nsColor: scheme == .dark ? .darkGray : .white))
            } else {
                let tint: Color? = scheme == .dark ? .white.opacity(0.16) : nil
                Color.clear.glassEffect(.regular.tint(tint).interactive(!reduceMotion), in: .capsule)
            }
        }
        .overlay { Capsule().strokeBorder(rim, lineWidth: strong ? 1.5 : 0.7) }
        .shadow(color: .black.opacity(opaque ? 0 : 0.13), radius: 2, y: 1)
    }
}

private struct CategorySegments: NSViewRepresentable {
    typealias Page = SettingsNavigation.Page
    @Binding var page: Page
    @Binding var tracking: CGFloat?

    func makeNSView(context: Context) -> NSView {
        // Keep NSControl's alignment insets out of the track geometry.
        let mount = NSView()
        let control = SettingsSegments(frame: mount.bounds)
        control.autoresizingMask = [.width, .height]
        control.segmentCount = Page.allCases.count
        control.segmentDistribution = .fillEqually
        control.trackingMode = .selectOne
        control.borderShape = .capsule
        control.focusRingType = .exterior
        control.target = control
        control.action = #selector(SettingsSegments.commit)
        mount.addSubview(control)
        return mount
    }

    func updateNSView(_ mount: NSView, context: Context) {
        guard let control = mount.subviews.first as? SettingsSegments else { return }
        control.setAccessibilityLabel(tr("Settings category"))
        control.isEnabled = context.environment.isEnabled
        for (i, choice) in Page.allCases.enumerated() {
            let label = tr(choice.rawValue)
            if control.label(forSegment: i) != label { control.setLabel(label, forSegment: i) }
        }
        let selected = Page.allCases.firstIndex(of: page) ?? 0
        if control.selectedSegment != selected { control.selectedSegment = selected }
        control.choose = { page = Page.allCases[$0] }
        control.preview = { tracking = $0 }
    }
}

final class SettingsSegments: NSSegmentedControl {
    var choose: ((Int) -> Void)?
    var preview: ((CGFloat?) -> Void)?
    private var pressed = false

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

    private func position(_ event: NSEvent) -> CGFloat {
        let x = convert(event.locationInWindow, from: nil).x
        return min(CGFloat(segmentCount - 1), max(0, x * CGFloat(segmentCount) / max(bounds.width, 1) - 0.5))
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = true
        preview?(position(event).rounded())
    }
    override func mouseDragged(with event: NSEvent) {
        if pressed { preview?(position(event)) }
    }
    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }
        pressed = false
        preview?(nil)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { select(Int(position(event).rounded())) }
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if pressed && newWindow !== window { pressed = false; preview?(nil) }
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
