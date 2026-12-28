import AppKit
import CoreGraphics
import MantleCore

/// Tells when one modifier key is held alone. It asks macOS for modifier changes only, so
/// letters, numbers and everything else typed never reach Mantle through it.
/// Needs Accessibility, like Mantle's other taps.
@MainActor
public final class HoldKeyTap {
    public var key: PadHoldKey = .fn
    public var onChange: (Bool) -> Void = { _ in }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var held = false

    /// Modifier changes, and nothing else.
    static let mask = CGEventMask(1) << CGEventMask(CGEventType.flagsChanged.rawValue)

    public init() {}
    public var isRunning: Bool { tap != nil }

    @discardableResult
    public func start() -> Bool {
        guard tap == nil else { return true }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: Self.mask, callback: holdCallback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port; source = src
        return true
    }

    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
        update(false)
    }

    /// Asks macOS directly, in case the key was let go while the tap was off.
    public var isStillHeld: Bool { key.isHeld(flags: CGEventSource.flagsState(.combinedSessionState).rawValue) }

    /// How many keys have been pressed since login. Only the number: enough to notice that a
    /// shortcut is being typed, with no idea which one.
    public static var keyPressCount: UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown) }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            update(isStillHeld)
        } else if type == .flagsChanged {
            update(key.isHeld(flags: event.flags.rawValue))
        }
    }

    private func update(_ now: Bool) {
        guard now != held else { return }
        held = now
        onChange(now)
    }
}

private func holdCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if let refcon {
        let tap = Unmanaged<HoldKeyTap>.fromOpaque(refcon).takeUnretainedValue()
        MainActor.assumeIsolated { tap.handle(type, event) }
    }
    return Unmanaged.passUnretained(event)
}

/// Holds the pointer still, and keeps clicks, scrolls and gestures from reaching apps, while
/// the trackpad is a control surface. Exists only for that long.
@MainActor
public final class PointerFreeze {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var spot = CGPoint.zero
    /// Clicks, moves, drags, scrolls and trackpad gestures. No keys.
    static let types: [UInt32] = [1, 2, 3, 4, 5, 6, 7, 22, 25, 26, 27, 29, 30, 31, 32, 34]

    public init() {}

    public static var buttonIsDown: Bool {
        [CGMouseButton.left, .right, .center].contains { CGEventSource.buttonState(.combinedSessionState, button: $0) }
    }

    @discardableResult
    public func start() -> Bool {
        guard tap == nil else { return true }
        let mask = Self.types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1)) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: freezeCallback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port; source = src
        spot = CGEvent(source: nil)?.location ?? .zero
        CGAssociateMouseAndMouseCursorPosition(0)
        return true
    }

    public func stop() {
        guard let tap else { return }
        CGAssociateMouseAndMouseCursorPosition(1)
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        self.tap = nil; source = nil
    }

    /// Something moved it anyway (another app, or a mouse macOS didn't hold back): put it back.
    fileprivate func moved(to p: CGPoint) {
        if abs(p.x - spot.x) + abs(p.y - spot.y) > 1 { CGWarpMouseCursorPosition(spot) }
    }

    fileprivate func reenable() { if let tap { CGEvent.tapEnable(tap: tap, enable: true) } }
}

private func freezeCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return nil }
    let freeze = Unmanaged<PointerFreeze>.fromOpaque(refcon).takeUnretainedValue()
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput: MainActor.assumeIsolated { freeze.reenable() }
    case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
        let p = event.location
        MainActor.assumeIsolated { freeze.moved(to: p) }
    default: break
    }
    return nil
}
