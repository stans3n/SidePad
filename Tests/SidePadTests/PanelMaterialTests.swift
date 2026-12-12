import AppKit
import SwiftUI
import Testing
@testable import SidePad

@Suite(.serialized) @MainActor
struct PanelMaterialTests {
    @Test func nativeGlassClipsTheHostAndShadowThroughResizes() throws {
        _ = NSApplication.shared
        let host = FirstMouseHostingView(rootView: Text("Click once"))
        host.sizingOptions = []
        let surface = PanelMaterial.make(content: host)
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.contentView = surface
        defer { window.orderOut(nil) }
        #expect(surface.style == .regular)
        #expect(surface.cornerRadius == PadStyle.panelRadius)
        for size in [NSSize(width: 280, height: 280), NSSize(width: 640, height: 500), NSSize(width: 390, height: 440)] {
            window.setContentSize(size)
            surface.layoutSubtreeIfNeeded()
            #expect(surface.contentView === host)
            #expect(host.window === window && host.acceptsFirstMouse(for: nil))
            #expect(host.bounds.size == size && surface.bounds.size == size)
            for view in [surface as NSView, host] {
                let layer = try #require(view.layer)
                #expect(layer.masksToBounds && layer.cornerRadius == PadStyle.panelRadius)
                #expect(layer.maskedCorners == [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                                .layerMinXMaxYCorner, .layerMaxXMaxYCorner])
            }
        }
    }
}
