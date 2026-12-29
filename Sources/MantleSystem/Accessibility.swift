import AppKit
import ApplicationServices
import MantleCore

public enum AccessibilityPermission {
    public static var isGranted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that adds the app to Accessibility settings.
    public static func request() {
        // The documented value of kAXTrustedCheckOptionPrompt.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    public static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

public enum WindowManagerError: Error, CustomStringConvertible {
    case notTrusted, noFocusedWindow, cannotRead, cannotWrite(AXError)

    public var description: String {
        switch self {
        case .notTrusted: return "Mantle needs Accessibility permission to move windows."
        case .noFocusedWindow: return "There's no focused window to move."
        case .cannotRead: return "Couldn't read the window's position."
        case .cannotWrite(let e): return "The window refused to move (\(e.rawValue))."
        }
    }
}

/// Moves the frontmost app's focused window with the Accessibility API.
@MainActor
public final class WindowManager {
    public var gap: CGFloat = 0
    /// Last frame before we moved a window, keyed by pid + window title, for "Restore".
    private var previousFrames: [String: CGRect] = [:]

    public init() {}

    /// `pid` picks the app whose focused window moves. nil means the frontmost app.
    /// (When the action comes from Mantle's own panel, Mantle is frontmost, so the
    /// app passes the last app the user was in.)
    public func perform(_ action: SnapAction, pid: pid_t? = nil) throws {
        guard AccessibilityPermission.isGranted else { throw WindowManagerError.notTrusted }
        let window = try focusedWindow(pid: pid)
        let current = try frame(of: window)  // Cocoa coordinates
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let visibleFrames = screens.map(\.visibleFrame)
        let index = WindowLayout.screenIndex(for: current, screens: screens.map(\.frame)) ?? 0
        let key = windowKey(window)

        let target: CGRect?
        switch action {
        case .restore:
            target = previousFrames[key]
        case .nextDisplay, .previousDisplay:
            guard screens.count > 1 else { return }
            let step = action == .nextDisplay ? 1 : -1
            let dest = (index + step + screens.count) % screens.count
            target = WindowLayout.move(current, from: visibleFrames[index], to: visibleFrames[dest])
        default:
            target = WindowLayout.frame(for: action, in: visibleFrames[index], current: current, gap: gap)
        }
        guard let target else { return }
        if action != .restore { previousFrames[key] = current }
        try setFrame(target, of: window)
    }

    /// Puts the focused window on a part of its screen, 0...1 from the bottom-left.
    public func place(_ part: CGRect, pid: pid_t? = nil) throws {
        guard AccessibilityPermission.isGranted else { throw WindowManagerError.notTrusted }
        let window = try focusedWindow(pid: pid)
        let current = try frame(of: window)
        let screens = NSScreen.screens
        guard let i = WindowLayout.screenIndex(for: current, screens: screens.map(\.frame)) else { return }
        previousFrames[windowKey(window)] = current
        try setFrame(WindowLayout.frame(part: part, in: screens[i].visibleFrame, gap: gap), of: window)
    }

    private func focusedWindow(pid: pid_t?) throws -> AXUIElement {
        guard let target = pid ?? NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            throw WindowManagerError.noFocusedWindow
        }
        let axApp = AXUIElementCreateApplication(target)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let v = value, CFGetTypeID(v) == AXUIElementGetTypeID() else {
            throw WindowManagerError.noFocusedWindow
        }
        return v as! AXUIElement
    }

    private var primaryHeight: CGFloat {
        NSScreen.screens.first?.frame.height ?? 0
    }

    private func frame(of window: AXUIElement) throws -> CGRect {
        var posValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let pv = posValue, let sv = sizeValue else { throw WindowManagerError.cannotRead }
        var pos = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &pos)
        AXValueGetValue(sv as! AXValue, .cgSize, &size)
        return WindowLayout.flip(CGRect(origin: pos, size: size), primaryHeight: primaryHeight)
    }

    private func setFrame(_ cocoaFrame: CGRect, of window: AXUIElement) throws {
        let ax = WindowLayout.flip(cocoaFrame, primaryHeight: primaryHeight)
        var pos = ax.origin
        var size = ax.size
        guard let posValue = AXValueCreate(.cgPoint, &pos), let sizeValue = AXValueCreate(.cgSize, &size) else {
            throw WindowManagerError.cannotRead
        }
        // Size, then position, then size again: some apps clamp size to the old screen.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        let r = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posValue)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        if r != .success { throw WindowManagerError.cannotWrite(r) }
    }

    private func windowKey(_ window: AXUIElement) -> String {
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        var title: CFTypeRef?
        AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
        return "\(pid):\((title as? String) ?? "")"
    }
}

/// Sends ⌘V to the frontmost app (used after picking a clipboard item). Needs Accessibility.
public enum KeySender {
    public static func pasteCommand() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 0x09
        let down = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
