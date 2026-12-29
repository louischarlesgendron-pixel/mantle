import Foundation
import CoreGraphics

/// Where the camera notch is, and where the notch panel goes, in AppKit screen
/// coordinates (origin bottom-left, y grows up). Pure math so it can be tested
/// without a notched Mac.
public struct NotchGeometry: Equatable, Sendable {
    /// The notch itself (or a stand-in on screens without one).
    public let notch: CGRect
    /// True when the screen really has a camera housing.
    public let isHardware: Bool
    public let screen: CGRect

    /// Size used on screens without a notch (only when forced, for example in tests).
    public static let standInSize = CGSize(width: 190, height: 32)

    /// - Parameters:
    ///   - screen: the screen's full frame.
    ///   - safeAreaTop: `NSScreen.safeAreaInsets.top` (0 when there is no notch).
    ///   - leftAreaWidth / rightAreaWidth: widths of `auxiliaryTopLeftArea` and
    ///     `auxiliaryTopRightArea`. Only widths are used, so it doesn't matter
    ///     whether macOS reports those rects in global or screen-local coordinates.
    public static func make(screen: CGRect, safeAreaTop: CGFloat,
                            leftAreaWidth: CGFloat?, rightAreaWidth: CGFloat?) -> NotchGeometry {
        if safeAreaTop > 0, let l = leftAreaWidth, let r = rightAreaWidth {
            let width = screen.width - l - r
            if width > 20 && width < screen.width / 2 {
                let rect = CGRect(x: screen.minX + l, y: screen.maxY - safeAreaTop,
                                  width: width, height: safeAreaTop)
                return NotchGeometry(notch: rect, isHardware: true, screen: screen)
            }
        }
        let s = standInSize
        let rect = CGRect(x: screen.midX - s.width / 2, y: screen.maxY - s.height, width: s.width, height: s.height)
        return NotchGeometry(notch: rect, isHardware: false, screen: screen)
    }

    /// Area that opens the panel when the pointer rests in it: the notch, a bit wider and a
    /// little lower. It also reaches past the top edge: when you push the pointer to the top
    /// of the screen it sits exactly on `screen.maxY`, which `CGRect.contains` treats as
    /// outside a rect that ends there. That made the panel ignore you until you nudged the
    /// pointer down.
    public func hoverZone(padding: CGFloat = 16, below: CGFloat = 4) -> CGRect {
        CGRect(x: notch.minX - padding, y: notch.minY - below,
               width: notch.width + 2 * padding, height: notch.height + below + 2)
    }

    /// How far the mic and camera light reaches under the notch, so no gap shows between them.
    public static let lightOverlap: CGFloat = 10

    /// The mic and camera light: a small black tab that continues the notch to the right. The
    /// notch itself has no pixels (a dot drawn inside it shows in screenshots, never to you).
    public func lightFrame(visibleWidth: CGFloat) -> CGRect {
        CGRect(x: notch.maxX - Self.lightOverlap, y: notch.minY,
               width: Self.lightOverlap + visibleWidth, height: notch.height)
    }

    /// The same tab on the notch's other side, for a running timer.
    public func leftTabFrame(visibleWidth: CGFloat) -> CGRect {
        CGRect(x: notch.minX - visibleWidth, y: notch.minY, width: Self.lightOverlap + visibleWidth, height: notch.height)
    }

    /// Frame of the opened panel: centred on the notch, its top flush with the top of
    /// the screen, and kept on screen.
    public func expandedFrame(size: CGSize) -> CGRect {
        let w = min(size.width, screen.width)
        let h = min(size.height, screen.height)
        var x = notch.midX - w / 2
        x = min(max(x, screen.minX), screen.maxX - w)
        return CGRect(x: x, y: screen.maxY - h, width: w, height: h)
    }
}

/// Decides when the notch panel opens and closes. The pointer has to rest on the
/// notch for `openDelay` (so flicking past it does nothing), and has to be away
/// from both the notch and the panel for `closeDelay` before it closes.
public struct NotchHoverTracker: Sendable {
    public enum State: Equatable, Sendable { case closed, open }

    public var openDelay: TimeInterval
    public var closeDelay: TimeInterval
    public private(set) var state: State = .closed
    private var since: TimeInterval?

    public init(openDelay: TimeInterval = 0.15, closeDelay: TimeInterval = 0.35) {
        self.openDelay = max(0, openDelay)
        self.closeDelay = max(0, closeDelay)
    }

    /// Feed the pointer position every few milliseconds. Returns the new state.
    @discardableResult
    public mutating func update(inHoverZone: Bool, inPanel: Bool, now: TimeInterval) -> State {
        switch state {
        case .closed:
            if inHoverZone {
                if since == nil { since = now }
                if now - since! >= openDelay { state = .open; since = nil }
            } else {
                since = nil
            }
        case .open:
            if inHoverZone || inPanel {
                since = nil
            } else {
                if since == nil { since = now }
                if now - since! >= closeDelay { state = .closed; since = nil }
            }
        }
        return state
    }

    /// True while a delay is running (about to open or about to close): the caller must
    /// keep feeding positions until it settles, even if the pointer stops moving.
    public var isSettling: Bool { since != nil }

    /// Open or close right away (a click, a shortcut, a test).
    public mutating func force(_ newState: State) {
        state = newState
        since = nil
    }
}
