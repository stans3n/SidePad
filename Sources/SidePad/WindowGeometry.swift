import AppKit

enum WindowGeometry {
    static let dockWidth: CGFloat = 480
    static let defaultDockHeight: CGFloat = 800
    static let todayWidth: CGFloat = 390
    static let compactHeight: CGFloat = 450
    // Leave room for the fixed controls, grip and at least one scrollable item.
    static let todayMinimumHeight: CGFloat = 240
    static let todaySafetyMargin: CGFloat = 12
    static let minimumWebHeightRatio: CGFloat = 0.40
    static let maximumWebHeightRatio: CGFloat = 0.92
    static let detachThreshold: CGFloat = 64
    static let dockDetectionThreshold: CGFloat = 32
    static let minimumFloatingSize = NSSize(width: 280, height: 280)

    static func minimumSize(floating: Bool, usable: NSRect,
                            presentation: WorkspacePresentation = .web) -> NSSize {
        NSSize(width: min(usable.width, floating ? minimumFloatingSize.width : 280),
               height: min(usable.height, presentation == .today ? todayMinimumHeight : 280))
    }

    static func fittedTodayHeight(_ preferred: CGFloat, railHeight: CGFloat = 0, usable: NSRect) -> CGFloat {
        let minimum = min(todayMinimumHeight, usable.height)
        return min(max(minimum, usable.height - todaySafetyMargin),
                   max(minimum, preferred, railHeight))
    }

    static func dockedFrame(usable: NSRect, edge: DockEdge, presentation: WorkspacePresentation,
                            heightRatio: Double? = nil, anchorY: CGFloat? = nil,
                            savedSize: CGSize? = nil, todayHeight: CGFloat? = nil) -> NSRect {
        let preferredWidth = savedSize?.width ?? (presentation == .today ? todayWidth : dockWidth)
        let width = min(usable.width, max(min(280, usable.width), preferredWidth))
        let height: CGFloat
        let manualHeight = savedSize.flatMap { $0.height > 0 ? $0.height : nil }
        switch presentation {
        case .today:
            if let saved = manualHeight {
                height = min(usable.height, max(todayMinimumHeight, saved))
            } else {
                height = fittedTodayHeight(todayHeight ?? compactHeight, usable: usable)
            }
        case .tasks, .threads, .web:
            if let manualHeight {
                height = manualHeight
            } else if let heightRatio {
                // Respect older per-page ratios, including the Web bounds.
                if presentation == .web {
                    let ratio = min(maximumWebHeightRatio, max(minimumWebHeightRatio, CGFloat(heightRatio)))
                    height = max(320, usable.height * ratio)
                } else {
                    height = usable.height * CGFloat(heightRatio)
                }
            } else {
                // One default for all full pages, even on a tall portrait screen.
                height = min(defaultDockHeight, max(320, usable.height * 0.8))
            }
        }
        let preferredHeight = manualHeight == nil ? height.rounded(.up) : height
        let boundedHeight = min(usable.height, presentation == .today ? preferredHeight : max(280, preferredHeight))
        let x = edge == .right ? usable.maxX - width : usable.minX
        // Integralizing the entire rect grows both edges around half-point
        // anchors. Align the origin independently of the user's saved size.
        let origin = anchorY.map { ($0 - boundedHeight / 2).rounded() } ?? usable.maxY - boundedHeight
        let y = min(usable.maxY - boundedHeight, max(usable.minY, origin))
        return NSRect(x: x, y: y, width: width, height: boundedHeight)
    }

    // Resolve pointer-centred reveal once. Later page changes preserve that
    // top edge (or the bottom edge when revealed against the Dock).
    enum DockAnchor: Equatable {
        case top(CGFloat), bottom(CGFloat)

        init(frame: NSRect, usable: NSRect) {
            if frame.minY <= usable.minY + 1 && frame.maxY < usable.maxY - 1 {
                self = .bottom(usable.minY)
            } else {
                self = .top(frame.maxY)
            }
        }

        func position(_ frame: NSRect, in usable: NSRect) -> NSRect {
            var result = frame
            let origin: CGFloat
            switch self {
            case .top(let y): origin = y - frame.height
            case .bottom(let y): origin = y
            }
            result.origin.y = min(usable.maxY - frame.height, max(usable.minY, origin))
            return result
        }
    }

    static func hiddenFrame(_ visible: NSRect, screen: NSRect, edge: DockEdge) -> NSRect {
        NSRect(x: edge == .right ? screen.maxX : screen.minX - visible.width,
               y: visible.minY, width: visible.width, height: visible.height)
    }

    static func interactionCorridor(visible: NSRect, hidden: NSRect, edge: DockEdge) -> NSRect {
        if edge == .right {
            return NSRect(x: visible.minX, y: visible.minY,
                          width: max(visible.width, hidden.minX - visible.minX), height: visible.height)
        }
        return NSRect(x: hidden.maxX, y: visible.minY,
                      width: max(visible.width, visible.maxX - hidden.maxX), height: visible.height)
    }

    static func shouldDetach(from start: NSPoint, to point: NSPoint, edge: DockEdge) -> Bool {
        let inward = edge == .right ? start.x - point.x : point.x - start.x
        return inward >= detachThreshold
    }

    static func clampedFloatingFrame(_ frame: NSRect, usable: NSRect,
                                     presentation: WorkspacePresentation = .web) -> NSRect {
        let width = min(usable.width, max(min(minimumFloatingSize.width, usable.width), frame.width))
        let minimumHeight = presentation == .today ? todayMinimumHeight : minimumFloatingSize.height
        let height = min(usable.height, max(min(minimumHeight, usable.height), frame.height))
        return NSRect(x: min(usable.maxX - width, max(usable.minX, frame.minX)),
                      y: min(usable.maxY - height, max(usable.minY, frame.minY)),
                      width: width, height: height)
    }

    static func floatingFramePreservingSize(_ frame: NSRect, usable: NSRect) -> NSRect {
        NSRect(x: min(max(usable.minX, usable.maxX - frame.width), max(usable.minX, frame.minX)),
               y: min(max(usable.minY, usable.maxY - frame.height), max(usable.minY, frame.minY)),
               width: frame.width, height: frame.height)
    }

    static func dockTarget(point: NSPoint, screen: NSRect, usable: NSRect) -> DockEdge? {
        guard point.y >= usable.minY, point.y <= usable.maxY,
              point.x >= screen.minX, point.x <= screen.maxX else { return nil }
        let left = point.x - screen.minX
        let right = screen.maxX - point.x
        guard min(left, right) <= dockDetectionThreshold else { return nil }
        return left <= right ? .left : .right
    }

    static func dockTarget(frame: NSRect, usable: NSRect) -> DockEdge? {
        guard frame.midY >= usable.minY, frame.midY <= usable.maxY else { return nil }
        let left = abs(frame.minX - usable.minX)
        let right = abs(frame.maxX - usable.maxX)
        guard min(left, right) <= dockDetectionThreshold else { return nil }
        return left <= right ? .left : .right
    }

    static func screenIdentifier(_ screen: NSScreen) -> String? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue
    }

    static func screen(containing point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    }

    static func restorationScreen(for state: FloatingWindowState?) -> NSScreen? {
        if let id = state?.screenIdentifier,
           let match = NSScreen.screens.first(where: { screenIdentifier($0) == id }) { return match }
        if let frame = state?.frame,
           let match = NSScreen.screens.max(by: { $0.visibleFrame.intersection(frame).area < $1.visibleFrame.intersection(frame).area }),
           match.visibleFrame.intersects(frame) { return match }
        return NSScreen.main ?? NSScreen.screens.first
    }
}

private extension NSRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
