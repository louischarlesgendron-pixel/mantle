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
    @Published private(set) var geometry: NotchGeometry?

    /// Size of the opened panel, ears included.
    static let earRadius: CGFloat = 10
    var openSize: CGSize {
        let theme = AppModel.shared.theme
        return CGSize(width: theme.panelWidth + 2 * Self.earRadius,
                      height: (geometry?.notch.height ?? 32) + 520)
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
            .map { [$0.notchPanelEnabled ? 1 : 0, $0.notchOpenDelay] }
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

    func open() { tracker.force(.open); setOpen(true) }
    func close() { tracker.force(.closed); setOpen(false) }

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

        guard let geometry else { return }
        // The window is always the open size (plus room for the shadow); while closed it
        // only draws the notch shape and lets every click through.
        let margin: CGFloat = 40
        let size = CGSize(width: openSize.width + margin * 2, height: openSize.height + margin)
        let frame = geometry.expandedFrame(size: size)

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
        w.contentView = NSHostingView(rootView:
            NotchRootView(notch: self)
                .environmentObject(AppModel.shared))
        w.setFrame(frame, display: true)
        w.orderFrontRegardless()
        window = w

        // Polling the pointer 20 times a second is cheaper than it sounds and needs no
        // permission (global mouse monitors would).
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func teardown() {
        timer?.invalidate()
        timer = nil
        window?.orderOut(nil)
        window = nil
        isOpen = false
        geometry = nil
    }

    private func poll() {
        guard let geometry else { return }
        let p = NSEvent.mouseLocation
        let panel = geometry.expandedFrame(size: openSize)
        let state = tracker.update(inHoverZone: geometry.hoverZone().contains(p),
                                   inPanel: panel.contains(p),
                                   now: ProcessInfo.processInfo.systemUptime)
        setOpen(state == .open)
    }

    private func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        window?.ignoresMouseEvents = !open
        if !open, let window, window.isKeyWindow { window.resignKey() }
    }
}
