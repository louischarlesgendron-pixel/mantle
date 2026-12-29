import Foundation
import CoreGraphics

public enum SnapAction: String, Codable, CaseIterable, Sendable, Identifiable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case maximize, almostMaximize, center
    case nextDisplay, previousDisplay
    case restore

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .leftHalf: return "Left Half"
        case .rightHalf: return "Right Half"
        case .topHalf: return "Top Half"
        case .bottomHalf: return "Bottom Half"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .leftThird: return "Left Third"
        case .centerThird: return "Center Third"
        case .rightThird: return "Right Third"
        case .leftTwoThirds: return "Left Two Thirds"
        case .rightTwoThirds: return "Right Two Thirds"
        case .maximize: return "Maximize"
        case .almostMaximize: return "Almost Maximize"
        case .center: return "Center"
        case .nextDisplay: return "Next Display"
        case .previousDisplay: return "Previous Display"
        case .restore: return "Restore"
        }
    }

    public var symbol: String {
        switch self {
        case .leftHalf: return "rectangle.lefthalf.filled"
        case .rightHalf: return "rectangle.righthalf.filled"
        case .topHalf: return "rectangle.tophalf.filled"
        case .bottomHalf: return "rectangle.bottomhalf.filled"
        case .topLeft: return "rectangle.inset.topleft.filled"
        case .topRight: return "rectangle.inset.topright.filled"
        case .bottomLeft: return "rectangle.inset.bottomleft.filled"
        case .bottomRight: return "rectangle.inset.bottomright.filled"
        case .leftThird: return "rectangle.leadingthird.inset.filled"
        case .centerThird: return "rectangle.center.inset.filled"
        case .rightThird: return "rectangle.trailingthird.inset.filled"
        case .leftTwoThirds: return "rectangle.split.2x1.fill"
        case .rightTwoThirds: return "rectangle.split.2x1"
        case .maximize: return "rectangle.fill"
        case .almostMaximize: return "rectangle.inset.filled"
        case .center: return "rectangle.center.inset.filled"
        case .nextDisplay: return "arrow.right.to.line"
        case .previousDisplay: return "arrow.left.to.line"
        case .restore: return "arrow.uturn.backward"
        }
    }
}

/// Window geometry. All frames here use Cocoa screen coordinates
/// (origin at the bottom-left of the main display, y going up).
public enum WindowLayout {
    /// Target frame for an action inside one screen's visible frame (menu bar and Dock excluded).
    /// Returns nil for actions that don't map to a single-screen frame.
    public static func frame(for action: SnapAction, in visible: CGRect, current: CGRect, gap: CGFloat = 0) -> CGRect? {
        let v = visible.integral
        let w = v.width, h = v.height
        func r(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: v.minX + x, y: v.minY + y, width: width, height: height)
        }
        // Split points are whole pixels so neighbouring frames tile without overlap.
        let w2 = (w / 2).rounded(.down), h2 = (h / 2).rounded(.down)
        let t1 = (w / 3).rounded(.down), t2 = (2 * w / 3).rounded(.down)
        let rect: CGRect
        switch action {
        case .leftHalf: rect = r(0, 0, w2, h)
        case .rightHalf: rect = r(w2, 0, w - w2, h)
        case .topHalf: rect = r(0, h2, w, h - h2)
        case .bottomHalf: rect = r(0, 0, w, h2)
        case .topLeft: rect = r(0, h2, w2, h - h2)
        case .topRight: rect = r(w2, h2, w - w2, h - h2)
        case .bottomLeft: rect = r(0, 0, w2, h2)
        case .bottomRight: rect = r(w2, 0, w - w2, h2)
        case .leftThird: rect = r(0, 0, t1, h)
        case .centerThird: rect = r(t1, 0, t2 - t1, h)
        case .rightThird: rect = r(t2, 0, w - t2, h)
        case .leftTwoThirds: rect = r(0, 0, t2, h)
        case .rightTwoThirds: rect = r(t1, 0, w - t1, h)
        case .maximize: rect = v
        case .almostMaximize:
            let aw = (w * 0.9).rounded(.down), ah = (h * 0.9).rounded(.down)
            rect = r(((w - aw) / 2).rounded(.down), ((h - ah) / 2).rounded(.down), aw, ah)
        case .center:
            let cw = min(current.width, w), ch = min(current.height, h)
            rect = r(((w - cw) / 2).rounded(.down), ((h - ch) / 2).rounded(.down), cw.rounded(.down), ch.rounded(.down))
        case .nextDisplay, .previousDisplay, .restore:
            return nil
        }
        let inset = (action == .center || action == .almostMaximize) ? 0 : max(0, (gap / 2).rounded(.down))
        return rect.insetBy(dx: inset, dy: inset)
    }

    /// Target frame for a part of the screen given as shares of it, 0...1 from the bottom-left.
    /// Edges land on whole pixels, so neighbours tile like the fixed layouts do.
    public static func frame(part: CGRect, in visible: CGRect, gap: CGFloat = 0) -> CGRect {
        let v = visible.integral
        let x0 = (part.minX * v.width).rounded(.down), x1 = (part.maxX * v.width + 0.001).rounded(.down)
        let y0 = (part.minY * v.height).rounded(.down), y1 = (part.maxY * v.height + 0.001).rounded(.down)
        let inset = max(0, (gap / 2).rounded(.down))
        return CGRect(x: v.minX + x0, y: v.minY + y0, width: x1 - x0, height: y1 - y0).insetBy(dx: inset, dy: inset)
    }

    /// Index of the screen that holds most of the window, or the one nearest its center.
    public static func screenIndex(for window: CGRect, screens: [CGRect]) -> Int? {
        guard !screens.isEmpty else { return nil }
        var best: (index: Int, area: CGFloat) = (0, -1)
        for (i, s) in screens.enumerated() {
            let inter = s.intersection(window)
            let area = inter.isNull ? 0 : inter.width * inter.height
            if area > best.area { best = (i, area) }
        }
        if best.area > 0 { return best.index }
        let c = CGPoint(x: window.midX, y: window.midY)
        return screens.indices.min { a, b in
            distance(c, screens[a]) < distance(c, screens[b])
        }
    }

    /// Moves a window to another screen keeping its relative position and size.
    public static func move(_ window: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
        guard source.width > 0, source.height > 0 else { return window }
        let rx = (window.minX - source.minX) / source.width
        let ry = (window.minY - source.minY) / source.height
        let rw = window.width / source.width
        let rh = window.height / source.height
        var out = CGRect(x: target.minX + rx * target.width, y: target.minY + ry * target.height,
                         width: min(rw * target.width, target.width), height: min(rh * target.height, target.height))
        // Keep it fully on screen.
        out.origin.x = min(max(out.minX, target.minX), target.maxX - out.width)
        out.origin.y = min(max(out.minY, target.minY), target.maxY - out.height)
        return out.integral
    }

    /// Accessibility uses top-left origin coordinates; Cocoa uses bottom-left.
    /// `primaryHeight` is the full height of the main display (the one with the menu bar).
    public static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }
}
