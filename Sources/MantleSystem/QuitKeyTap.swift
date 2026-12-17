import AppKit
import CoreGraphics

/// Watches the keyboard for ⌘Q and holds it back, so the app can ask for a long press.
/// Uses a session event tap, which needs Accessibility permission (Mantle already asks for
/// it for window snapping and paste). Only plain ⌘Q is touched: ⌘⇧Q (log out), ⌃⌘Q (lock)
/// and ⌥⌘Q pass straight through.
@MainActor
public final class QuitKeyTap {
    public enum Event { case down(isRepeat: Bool), up }

    /// Return true to hold the ⌘Q back from the front app (decided per press).
    public var shouldIntercept: () -> Bool = { false }
    public var onEvent: (Event) -> Void = { _ in }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// The current press is being held back (so its repeats and key-up are too).
    fileprivate var swallowing = false

    public init() {}

    public var isRunning: Bool { tap != nil }

    /// Returns false if the tap couldn't be created (no Accessibility permission).
    @discardableResult
    public func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: CGEventMask(mask),
                                           callback: quitTapCallback, userInfo: refcon) else { return false }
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
        if swallowing { swallowing = false; onEvent(.up) }
    }

    /// The system turns a tap off if it's ever slow; turn it straight back on.
    fileprivate func reenable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Q's virtual key code on every layout's physical Q position (ANSI kVK_ANSI_Q).
    static let qKey: Int64 = 12

    /// Decides what happens to one event. Returns nil to drop it.
    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> CGEvent? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            reenable()
            return event
        case .keyDown:
            guard event.getIntegerValueField(.keyboardEventKeycode) == Self.qKey else { return event }
            let flags = event.flags
            let plainCommand = flags.contains(.maskCommand)
                && !flags.contains(.maskShift) && !flags.contains(.maskAlternate) && !flags.contains(.maskControl)
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if swallowing {
                onEvent(.down(isRepeat: isRepeat))
                return nil
            }
            guard plainCommand, !isRepeat, shouldIntercept() else { return event }
            swallowing = true
            onEvent(.down(isRepeat: false))
            return nil
        case .keyUp:
            guard swallowing, event.getIntegerValueField(.keyboardEventKeycode) == Self.qKey else { return event }
            swallowing = false
            onEvent(.up)
            return nil
        case .flagsChanged:
            if swallowing && !event.flags.contains(.maskCommand) {
                // ⌘ let go before Q: the press is over. Q's own key-up is swallowed too.
                onEvent(.up)
            }
            return event
        default:
            return event
        }
    }
}

private func quitTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                             refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<QuitKeyTap>.fromOpaque(refcon).takeUnretainedValue()
    // The tap's run loop source is on the main run loop, so this runs on the main thread.
    let result = MainActor.assumeIsolated { tap.handle(type, event) }
    return result.map { Unmanaged.passUnretained($0) }
}
