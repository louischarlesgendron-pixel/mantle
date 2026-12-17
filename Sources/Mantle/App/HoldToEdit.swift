import AppKit
import SwiftUI
import MantleCore

/// Holding the button down on the home screen starts editing it, like iOS, in the notch panel
/// and in the menu-bar panel. Any mouse or trackpad can do this (force click, which also works,
/// needs a Force Touch trackpad).
@MainActor
final class HoldToEdit {
    static let shared = HoldToEdit()

    /// How long the button must be held still. iOS uses about half a second.
    static let duration: TimeInterval = 0.5
    /// Points the pointer may wander while holding before it counts as a drag instead.
    static let slop: CGFloat = 5

    private var monitor: Any?
    private var timer: Timer?
    private var start: NSPoint = .zero
    private var firedForPress = false

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { () -> NSEvent? in self?.track(event) ?? event }
        }
    }

    /// Starts editing the home screen, if one is showing that can be edited.
    @discardableResult
    static func startEditing() -> Bool {
        let model = AppModel.shared
        guard model.panelVisible, model.currentPage == "overview", !model.editingHome,
              AppSettings.homeIsEditable(model.settings.panelStyle) else { return false }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { model.editingHome = true }
        return true
    }

    /// The notch panel while open, or the menu bar's panel window.
    private static func isPanel(_ window: NSWindow?) -> Bool {
        guard let window, window.isVisible else { return false }
        if window is NotchWindow { return NotchController.shared.isOpen }
        return String(describing: type(of: window)).contains("MenuBarExtra")
    }

    private func track(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .leftMouseDown:
            cancel()
            firedForPress = false
            let model = AppModel.shared
            guard Self.isPanel(event.window), !model.editingHome, model.currentPage == "overview",
                  AppSettings.homeIsEditable(model.settings.panelStyle) else { return event }
            start = NSEvent.mouseLocation
            // Common modes, so it also fires while a control is tracking the press.
            let t = Timer(timeInterval: Self.duration, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.elapsed() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        case .leftMouseDragged:
            if timer != nil, Self.distance(NSEvent.mouseLocation, start) > Self.slop { cancel() }
        case .leftMouseUp:
            cancel()
            if firedForPress {
                firedForPress = false
                // The press that started editing must not also click what was under it (say,
                // Lock Screen): release it far outside every control instead.
                return Self.releasedOffscreen(event) ?? event
            }
        default: break
        }
        return event
    }

    private func elapsed() {
        timer = nil
        // Still held, and still where it started (a menu or a slider drag would have moved or let go).
        guard NSEvent.pressedMouseButtons & 1 == 1,
              Self.distance(NSEvent.mouseLocation, start) <= Self.slop else { return }
        if Self.startEditing() { firedForPress = true }
    }

    private func cancel() {
        timer?.invalidate()
        timer = nil
    }

    private static func distance(_ a: NSPoint, _ b: NSPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private static func releasedOffscreen(_ event: NSEvent) -> NSEvent? {
        NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000),
                           modifierFlags: event.modifierFlags, timestamp: event.timestamp,
                           windowNumber: event.windowNumber, context: nil, eventNumber: event.eventNumber,
                           clickCount: event.clickCount, pressure: 0)
    }
}
