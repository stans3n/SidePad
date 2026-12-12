// From the repository root, run swift scripts/render-brand.swift.
// Original vector artwork. All measurements use a lower-left 1024-point grid.
import AppKit

let destination = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Brand")
let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let iconset = temporary.appendingPathComponent("SidePad.iconset")
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: temporary) }

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: radius, yRadius: radius)
}

func shadow(_ blur: CGFloat, _ dy: CGFloat, _ opacity: CGFloat, scale: CGFloat, draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow()
    s.shadowBlurRadius = blur * scale
    s.shadowOffset = NSSize(width: 0, height: dy * scale)
    s.shadowColor = color(0x031530, opacity)
    s.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

func artwork(_ pixels: Int) {
    let scale = CGFloat(pixels)/1024
    let tile = box(100, 100, 824, 824, 188)
    shadow(24, -14, 0.35, scale: scale) {
        color(0x135171).setFill()
        tile.fill()
        NSGradient(colors: [color(0x45C0BC), color(0x128095), color(0x135171)])!.draw(in: tile, angle: -70)
    }
    if pixels >= 64 {
        color(0xFFFFFF, 0.26).setStroke()
        tile.lineWidth = 4
        tile.stroke()
    }
    // The book stock peeks out below the sheet.
    let sheets = box(266, 219, 448, 562, 60)
    shadow(38, -26, 0.57, scale: scale) {
        color(0x81AFCA).setFill()
        sheets.fill()
        NSGradient(starting: color(0xCDDDE6), ending: color(0x81AFCA))!
            .draw(in: sheets, angle: -90)
    }
    let page = box(266, 248, 448, 554, 60)
    shadow(7, -5, 0.26, scale: scale) {
        color(0xE3EFF6).setFill()
        page.fill()
        NSGradient(colors: [color(0xFFFFFF), color(0xF8FBFE), color(0xE3EFF6)])!.draw(in: page, angle: -105)
    }
    if pixels >= 64 {
        // A shallow binding fold stays subordinate to the single coloured tab.
        NSGradient(colors: [color(0xB0C5DB, 0), color(0x8FAEC9, 0.51), color(0xFFFFFF, 0.75)])!
            .draw(in: box(311, 248, 26, 554, 0), angle: 0)
    }
    let tab = box(570, 494, 240, 176, 38)
    shadow(16, -11, 0.34, scale: scale) {
        color(0xFFAA41).setFill()
        tab.fill()
        NSGradient(colors: [color(0xFFD476), color(0xFFAA41), color(0xF57534)])!.draw(in: tab, angle: -78)
    }
    if pixels >= 64 {
        color(0xFFE8B1, 0.72).setStroke()
        tab.lineWidth = 4
        tab.stroke()
    }
}

func template() {
    // Pixel-aligned page, punched-out interior and filled tab at menu size.
    let paper = box(2, 1, 12, 16, 3)
    paper.append(box(3.7, 2.7, 8.6, 12.6, 1.5))
    paper.windingRule = .evenOdd
    NSColor.black.setFill()
    paper.fill()
    box(9, 8, 8, 5, 1.3).fill()
}

func render(_ size: Int, unit: CGFloat, to file: URL, draw: () -> Void) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(size)/unit, y: CGFloat(size)/unit)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: file, options: .atomic)
}

for factor in [1, 2] {
    let suffix = factor == 1 ? "" : "@2x"
    for points in [16, 32, 128, 256, 512] {
        let filename = "icon_\(points)x\(points)\(suffix).png"
        try render(points * factor, unit: 1024, to: iconset.appendingPathComponent(filename)) {
            artwork(points * factor)
        }
    }
    try render(18 * factor, unit: 18, to: destination.appendingPathComponent("SidePadTemplate\(suffix).png"), draw: template)
}

let command = Process()
command.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
command.arguments = ["-c", "icns", "-o", destination.appendingPathComponent("SidePad.icns").path, iconset.path]
try command.run()
command.waitUntilExit()
exit(command.terminationStatus)
