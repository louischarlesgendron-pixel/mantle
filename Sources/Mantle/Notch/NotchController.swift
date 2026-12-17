import SwiftUI
import AppKit
import Combine
import MantleCore

/// A borderless panel that sits over the camera notch. It looks like the notch while
/// closed, and grows into the Mantle panel when the pointer rests on the notch.
final class NotchWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // Allow the window to sit over the menu bar, flush with the top of the screen.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
final class NotchController: ObservableObject {
    static let shared = NotchController()

    @Published private(set) var isOpen = false
    /// The panel's contents exist only while open (and through the closing animation).
    /// A closed panel then costs nothing: no layout, no redraws when numbers change.
    @Published private(set) var contentMounted = false
    private var unmountTask: Task<Void, Never>?
    @Published private(set) var geometry: NotchGeometry?

    /// Size of the opened panel, ears included.
    static let earRadius: CGFloat = 10
    var openSize: CGSize {
        let theme = AppModel.shared.theme
        return CGSize(width: theme.panelWidth + 2 * Self.earRadius,
                      height: (geometry?.notch.height ?? 32) + 560)
    }

    /// Set by `--notch-anywhere` so CI (no notch) can still exercise the panel.
    var allowWithoutNotch = false

    private var window: NotchWindow?
    private var tracker = NotchHoverTracker()
    private var timer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var screenObserver: NSObjectProtocol?

    func start() {
        AppModel.shared.$settings
            // Panel width is part of the key: a new width needs a window of the new size.
            .map { [$0.notchPanelEnabled ? 1 : 0, $0.notchOpenDelay, $0.theme.panelWidth] }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuild() }
            .store(in: &cancellables)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.rebuild() }
        }
    }

    /// Pinned stays open whatever the pointer does, until `close()`.
    private var pinned = false

    func open(pinned: Bool = false) { self.pinned = pinned; tracker.force(.open); setOpen(true) }
    func close() { pinned = false; tracker.force(.closed); setOpen(false) }

    // MARK: Building

    private func notchScreen() -> NSScreen? {
        if let s = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) { return s }
        return allowWithoutNotch ? (NSScreen.main ?? NSScreen.screens.first) : nil
    }

    private func rebuild() {
        teardown()
        let settings = AppModel.shared.settings
        guard settings.notchPanelEnabled, let screen = notchScreen() else { return }
        geometry = NotchGeometry.make(screen: screen.frame,
                                      safeAreaTop: screen.safeAreaInsets.top,
                                      leftAreaWidth: screen.auxiliaryTopLeftArea?.width,
                                      rightAreaWidth: screen.auxiliaryTopRightArea?.width)
        tracker = NotchHoverTracker(openDelay: settings.notchOpenDelay, closeDelay: 0.35)

        guard geometry != nil else { return }
        // The window is always the open size and lets every click through while closed.
        // Resizing it at the moment it opens forced a full layout in the first frame of the
        // animation, which made the opening stutter.
        let frame = windowFrame(open: true)

        let w = NotchWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.isMovable = false
        w.becomesKeyOnlyIfNeeded = true
        w.ignoresMouseEvents = true
        w.title = "Mantle Notch"
        w.contentView = FirstClickHostingView(rootView:
            NotchRootView(notch: self)
                .environmentObject(AppModel.shared))
        w.setFrame(frame, display: true)
        w.orderFrontRegardless()
        window = w

        // Mouse-moved monitors react the instant the pointer moves (they need no permission:
        // only key monitors do). A timer runs only while a delay is counting down or the panel
        // is open, so an idle Mac doesn't wake Mantle 30 times a second.
        installMonitors()
    }

    private var monitors: [Any] = []

    /// Clicking anywhere outside the panel, or pressing Esc, closes it.
    private func installMonitors() {
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.poll() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] event in
            MainActor.assumeIsolated { () -> Void in self?.poll() }
            return event
        }) { monitors.append(m) }
        // The mouse's own Back button (button 4) goes back too.
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown], handler: { event in
            guard event.buttonNumber == 3, event.window is NotchWindow else { return event }
            NotificationCenter.default.post(name: .mantleGoBack, object: nil)
            return nil
        }) { monitors.append(m) }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in
                // A global event never lands in our own windows, so it is always outside.
                if self?.isOpen == true { self?.close() }
            }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: { [weak self] event in
            guard event.keyCode == 53, event.window is NotchWindow else { return event }
            MainActor.assumeIsolated { () -> Void in
                // Esc steps back out of a page first, then closes.
                if AppModel.shared.currentPage != "overview" {
                    NotificationCenter.default.post(name: .mantleGoBack, object: nil)
                } else {
                    self?.close()
                }
            }
            return nil
        }) { monitors.append(m) }
    }

    private func teardown() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        shrinkTask?.cancel()
        timer?.invalidate()
        timer = nil
        window?.orderOut(nil)
        window = nil
        isOpen = false
        contentMounted = false
        geometry = nil
    }

    private func windowFrame(open: Bool) -> CGRect {
        guard let geometry else { return .zero }
        if open {
            let margin: CGFloat = 40
            return geometry.expandedFrame(size: CGSize(width: openSize.width + margin * 2,
                                                       height: openSize.height + margin))
        }
        return geometry.expandedFrame(size: CGSize(width: geometry.notch.width + 2 * Self.earRadius,
                                                   height: geometry.notch.height))
    }

    private var shrinkTask: Task<Void, Never>?

    private func poll() {
        guard let geometry, !pinned else { return updateTimer() }
        let p = NSEvent.mouseLocation
        let panel = geometry.expandedFrame(size: openSize)
        // While a button is held (dragging a slider, selecting text) the panel stays open.
        let holding = isOpen && NSEvent.pressedMouseButtons != 0
        let state = tracker.update(inHoverZone: geometry.hoverZone().contains(p),
                                   inPanel: holding || panel.contains(p),
                                   now: ProcessInfo.processInfo.systemUptime)
        setOpen(state == .open)
        updateTimer()
    }

    private func updateTimer() {
        // Pointer movements already call poll(); the timer only finishes a delay that's
        // counting down while the pointer holds still.
        let needed = window != nil && !pinned && tracker.isSettling
        if needed, timer == nil {
            let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { () -> Void in self?.poll() }
            }
            t.tolerance = 0.01
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !needed, let t = timer {
            t.invalidate()
            timer = nil
        }
    }

    /// For checks: is the hover timer running?
    var isPolling: Bool { timer != nil }

    private func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        shrinkTask?.cancel()
        unmountTask?.cancel()
        if open {
            contentMounted = true
        } else {
            unmountTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, let self, !self.isOpen else { return }
                self.contentMounted = false
            }
        }
        isOpen = open
        updateTimer()
        guard let window else { return }
        window.ignoresMouseEvents = !open
        if !open, window.isKeyWindow { window.resignKey() }
    }
}
