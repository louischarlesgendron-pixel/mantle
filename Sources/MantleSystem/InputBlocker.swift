import AppKit
import CoreGraphics

/// Swallows every key press, click, scroll and trackpad gesture while running (keyboard
/// cleaning), and reports each key going down and up so the app can watch for the unlock
/// combination. The pointer may still move: that does nothing on its own. Uses a session event
/// tap, which needs Accessibility permission (Mantle already asks for it).
@MainActor
public final class InputBlocker {
    public enum Key { case down(Int64), up(Int64) }
    public var onKey: (Key) -> Void = { _ in }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    public init() {}

    public var isRunning: Bool { tap != nil }

    /// Event types held back: keys, modifier keys, media and brightness keys (14), clicks,
    /// drags, scrolls and trackpad gestures.
    static let blockedTypes: [UInt32] = [1, 2, 3, 4, 6, 7, 10, 11, 12, 14, 18, 19, 20, 22, 25, 26, 27, 29, 30, 31, 32, 34]

    /// Returns false when the tap can't be made (no Accessibility permission).
    @discardableResult
    public func start() -> Bool {
        guard tap == nil else { return true }
        let mask = Self.blockedTypes.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1)) }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: blockerCallback, userInfo: refcon) else { return false }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        source = src
        return true
    }

    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> CGEvent? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return nil
        case .keyDown:
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                onKey(.down(event.getIntegerValueField(.keyboardEventKeycode)))
            }
            return nil
        case .keyUp:
            onKey(.up(event.getIntegerValueField(.keyboardEventKeycode)))
            return nil
        default:
            return nil
        }
    }
}

private func blockerCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                             refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let blocker = Unmanaged<InputBlocker>.fromOpaque(refcon).takeUnretainedValue()
    let result = MainActor.assumeIsolated { blocker.handle(type, event) }
    return result.map { Unmanaged.passUnretained($0) }
}
