import AppKit
import SwiftUI

/// Explicit click-through for the first deliberate click, without synthesising or
/// forwarding another event. WebKit keeps its own responder and keyboard handling.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// One native surface owns the whole panel. No opaque container behind its corners.
@MainActor
enum PanelMaterial {
    static let cornerRadius = PadStyle.panelRadius

    static func make(content: NSView) -> NSGlassEffectView {
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.clear.cgColor
        content.layer?.cornerRadius = cornerRadius
        content.layer?.masksToBounds = true
        content.autoresizingMask = [.width, .height]
        let glass = NSGlassEffectView()
        glass.cornerRadius = cornerRadius
        glass.style = .regular
        glass.contentView = content
        // Clip the window shadow's source as well as the hosted content.
        glass.wantsLayer = true
        glass.layer?.cornerRadius = cornerRadius
        glass.layer?.masksToBounds = true
        return glass
    }
}
