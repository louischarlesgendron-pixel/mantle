import AppKit
import Carbon.HIToolbox
import MantleCore
import os

/// The trackpad's own clicks, in the strength the person chose. macOS's public haptics have
/// no strength, so this asks the private trackpad service and falls back to the public ones.
public final class PadHapticPlayer: Sendable {
    private struct API: @unchecked Sendable {
        var create: @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
        var open: @convention(c) (CFTypeRef, UInt32) -> Int32
        var actuate: @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32
        var close: @convention(c) (CFTypeRef) -> Int32
        var list: @convention(c) () -> Unmanaged<CFArray>?
        var deviceID: @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<UInt64>) -> Int32
        var canActuate: @convention(c) (UnsafeRawPointer) -> Bool
    }

    private static let api: API? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY),
              let create = dlsym(h, "MTActuatorCreateFromDeviceID"), let open = dlsym(h, "MTActuatorOpen"),
              let actuate = dlsym(h, "MTActuatorActuate"), let close = dlsym(h, "MTActuatorClose"),
              let list = dlsym(h, "MTDeviceCreateList"), let id = dlsym(h, "MTDeviceGetDeviceID"),
              let can = dlsym(h, "MTDeviceSupportsActuation") else { return nil }
        return API(create: unsafeBitCast(create, to: (@convention(c) (UInt64) -> Unmanaged<CFTypeRef>?).self),
                   open: unsafeBitCast(open, to: (@convention(c) (CFTypeRef, UInt32) -> Int32).self),
                   actuate: unsafeBitCast(actuate, to: (@convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32).self),
                   close: unsafeBitCast(close, to: (@convention(c) (CFTypeRef) -> Int32).self),
                   list: unsafeBitCast(list, to: (@convention(c) () -> Unmanaged<CFArray>?).self),
                   deviceID: unsafeBitCast(id, to: (@convention(c) (UnsafeRawPointer, UnsafeMutablePointer<UInt64>) -> Int32).self),
                   canActuate: unsafeBitCast(can, to: (@convention(c) (UnsafeRawPointer) -> Bool).self))
    }()

    private let queue = DispatchQueue(label: "app.mantle.haptics", qos: .userInteractive)
    private let ids = OSAllocatedUnfairLock(initialState: [UInt64]())
    /// Clicks waiting to play. More than a couple would arrive as a buzz after the fact.
    private let waiting = OSAllocatedUnfairLock(initialState: 0)

    public init() {}

    /// Finds the trackpads that can click. Called when the key goes down, so a Magic Trackpad
    /// connected later works too.
    public func prepare() {
        queue.async { [ids] in
            guard let api = Self.api, let list = api.list()?.takeRetainedValue() else { return }
            let found = (0..<CFArrayGetCount(list)).compactMap { i -> UInt64? in
                guard let d = CFArrayGetValueAtIndex(list, i), api.canActuate(d) else { return nil }
                var id: UInt64 = 0
                return api.deviceID(d, &id) == 0 && id != 0 ? id : nil
            }
            ids.withLock { $0 = found }
        }
    }

    public func play(_ strength: PadHaptics.Strength) {
        guard waiting.withLock({ if $0 >= 2 { return false }; $0 += 1; return true }) else { return }
        queue.async { [ids, waiting] in
            defer { waiting.withLock { $0 -= 1 } }
            // The service's own ids for a weak, medium and strong tap.
            let wave: Int32 = strength == .light ? 3 : strength == .medium ? 4 : 6
            var played = false
            for id in ids.withLock({ $0 }) {
                // A fresh one each time: on some Macs an actuator only plays once.
                guard let api = Self.api, let a = api.create(id)?.takeRetainedValue(), api.open(a, 0) == 0 else { continue }
                if api.actuate(a, wave, 0, 0, 0) == 0 { played = true }
                _ = api.close(a)
            }
            if !played {
                DispatchQueue.main.async {
                    NSHapticFeedbackManager.defaultPerformer.perform(strength == .light ? .alignment : .levelChange, performanceTime: .now)
                }
            }
        }
    }
}

/// Presses one of Mantle's fixed shortcuts in one app. Sent straight to that app, so it can't
/// land anywhere else, and Mantle's own check for typing doesn't notice it.
@MainActor
public enum PadKeySender {
    public static func send(_ key: PadKey, to pid: pid_t) {
        switch key {
        // Control-Tab and the arrows sit in the same place on every keyboard.
        case .nextTab: press(CGKeyCode(kVK_Tab), .maskControl, pid)
        case .previousTab: press(CGKeyCode(kVK_Tab), [.maskControl, .maskShift], pid)
        case .newTab: letter("t", .maskCommand, pid)
        case .closeTab: letter("w", .maskCommand, pid)
        case .reopenTab: letter("t", [.maskCommand, .maskShift], pid)
        case .back: letter("[", .maskCommand, pid, orArrow: kVK_LeftArrow)
        case .forward: letter("]", .maskCommand, pid, orArrow: kVK_RightArrow)
        case .reload: letter("r", .maskCommand, pid)
        case .undo: letter("z", .maskCommand, pid)
        case .redo: letter("z", [.maskCommand, .maskShift], pid)
        }
    }

    /// One frame back or forward in every video editor.
    public static func arrow(right: Bool, to pid: pid_t) {
        press(CGKeyCode(right ? kVK_RightArrow : kVK_LeftArrow), [.maskNumericPad, .maskSecondaryFn], pid)
    }

    private static func letter(_ c: Character, _ flags: CGEventFlags, _ pid: pid_t, orArrow arrow: Int? = nil) {
        if let code = keyCode(for: c) { press(code, flags, pid) }
        // Keyboards without a plain [ or ] (French, for one): browsers take ⌘← and ⌘→ as well.
        else if let arrow { press(CGKeyCode(arrow), [flags, .maskNumericPad, .maskSecondaryFn], pid) }
    }

    private static func press(_ code: CGKeyCode, _ flags: CGEventFlags, _ pid: pid_t) {
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { return }
            e.flags = flags
            e.postToPid(pid)
        }
    }

    /// Which key types this character with Command held, on the keyboard layout in use.
    static func keyCode(for c: Character) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> CGKeyCode? in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            for code in 0..<UInt16(51) {
                var dead: UInt32 = 0, length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let r = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
                                       OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &chars)
                if r == noErr, length == 1, String(utf16CodeUnits: chars, count: 1) == String(c) { return code }
            }
            return nil
        }
    }
}
