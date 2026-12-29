import SwiftUI
import AppKit
import Combine
import MantleCore

/// A borderless panel that sits over the camera notch. It looks like the notch while
/// closed, and grows into the Mantle panel when the pointer rests on the notch.
final class NotchWindow: NSPanel {
    /// macOS draws a flat, simplified glass (no bright rim, no bending at the edges) in apps that
    /// aren't active, and opening the notch panel never activates Mantle. AppKit asks this to pick
    /// the look; answering yes gives the real glass without taking focus from the app you're in.
    /// If a future macOS stops asking, the glass is only drawn simpler.
    @objc(_hasActiveAppearance) func mantleHasActiveAppearance() -> Bool {
        if AppModel.shared.settings.showsLiquidLook { return true }
        // Every other look keeps AppKit's own answer.
        let ask = NSSelectorFromString("_hasActiveAppearance")
        guard let method = class_getInstanceMethod(NSPanel.self, ask) else { return isKeyWindow }
        typealias Answer = @convention(c) (NSPanel, Selector) -> Bool
        return unsafeBitCast(method_getImplementation(method), to: Answer.self)(self, ask)
    }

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

    /// Space between the notch and the first control in the Control Center look.
    static let liquidDrop: CGFloat = 8
    /// In that look there's no panel outline to test clicks against: the size of what's drawn.
    var liquidExtent: CGSize = .zero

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
            .map { [$0.notchPanelEnabled ? 1 : 0, $0.notchOpenDelay, $0.theme.panelWidth, $0.notchOpenMode == .click ? 1 : 0] }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.scheduleRebuild() }
            .store(in: &cancellables)
        // The two looks need different room around the panel. Only the window's size changes, so
        // switching while the panel is open doesn't close it.
        AppModel.shared.$settings.map(\.showsLiquidLook).removeDuplicates().dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, let window = self.window else { return }
                window.setFrame(self.windowFrame(open: true), display: true)
            }
            .store(in: &cancellables)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Fires on wake, Night Shift, display changes... Rebuilding each time closed an
            // open panel for nothing, so rebuild only when the notch screen really changed.
            MainActor.assumeIsolated { () -> Void in
                guard let self else { return }
                if self.currentScreenKey() != self.builtScreenKey { self.scheduleRebuild() }
            }
        }
    }

    private var rebuildTask: Task<Void, Never>?
    private var builtScreenKey: String?

    /// Dragging the delay or width slider changed the settings many times a second;
    /// rebuild once, when it settles. (The very first build happens at once.)
    private func scheduleRebuild() {
        rebuildTask?.cancel()
        let first = builtScreenKey == nil
        rebuildTask = Task { [weak self] in
            if !first { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled, let self else { return }
            self.rebuild()
        }
    }

    private func currentScreenKey() -> String {
        guard let s = notchScreen() else { return "none" }
        return "\(s.frame)|\(s.safeAreaInsets.top)"
    }

    /// Pinned stays open whatever the pointer does, until `close()`.
    private var pinned = false

    /// Whether there's a notch panel to open (a notch screen, and the panel turned on).
    var isAvailable: Bool { window != nil }

    func open(pinned: Bool = false) {
        // No window (no notch, or the panel is off): opening would only leave "open" and
        // "pinned" stuck, which later stops hover from working.
        guard window != nil else { return }
        self.pinned = pinned; tracker.force(.open); setOpen(true)
    }
    func close() { pinned = false; tracker.force(.closed); setOpen(false) }

    /// Opens the panel on `page` (nil: its home) and keeps it open until you click away.
    func openPage(_ page: PanelPage?) {
        guard window != nil else { return }
        let target = page == .overview ? nil : page
        AppModel.shared.requestedPage = target ?? .overview
        // Mounted (open, or still closing): tell the live panel; otherwise it reads
        // requestedPage when it appears.
        if isOpen || contentMounted {
            if let target { NotificationCenter.default.post(name: .mantleOpenPage, object: target) }
            else { AppModel.shared.requestedPage = nil; NotificationCenter.default.post(name: .mantleGoBack, object: nil) }
        }
        open(pinned: true)
    }

    // MARK: Building

    private func notchScreen() -> NSScreen? {
        if let s = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) { return s }
        return allowWithoutNotch ? (NSScreen.main ?? NSScreen.screens.first) : nil
    }

    private func rebuild() {
        teardown()
        builtScreenKey = currentScreenKey()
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
        if let m = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] event in
            MainActor.assumeIsolated { () -> Void in
                if event.type == .leftMouseDragged { self?.checkFileDrag() }
                self?.poll()
            }
        }) { monitors.append(m) }
        // Force click (a firm press on the trackpad) on the home screen starts editing it.
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.pressure], handler: { [weak self] event in
            if event.stage == 2, event.window is NotchWindow {
                MainActor.assumeIsolated { () -> Void in self?.forceClick() }
            }
            return event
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
        // Our window is bigger than the panel (room for its shadow). A click in that
        // see-through margin is "outside" to you but lands in our window, so the global
        // monitor never saw it: it made Mantle the active app (the glass went pale) and it
        // took a second click to close. Close on that first click instead, and swallow it.
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            guard event.window is NotchWindow else { return event }
            return MainActor.assumeIsolated { () -> NSEvent? in
                guard let self, self.isOpen, self.isOutsidePanel(NSEvent.mouseLocation) else { return event }
                self.close()
                return nil
            }
        }) { monitors.append(m) }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated { () -> Void in
                guard let self else { return }
                // Remember the drag pasteboard as it was before this press, so only a drag
                // that starts now (with files) counts as dragging files.
                self.dragCountAtPress = NSPasteboard(name: .drag).changeCount
                // A global event never lands in our own windows, so it is always outside...
                if self.isOpen { return self.close() }
                // ...except the notch itself, which our closed window lets clicks through.
                if event.type == .leftMouseDown, AppModel.shared.settings.notchOpenMode == .click,
                   self.notchClickZone.contains(NSEvent.mouseLocation) {
                    self.open()
                }
            }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: { [weak self] event in
            guard event.keyCode == 53, event.window is NotchWindow else { return event }
            MainActor.assumeIsolated { () -> Void in
                // Esc leaves edit mode first, then steps back out of a page, then closes.
                if AppModel.shared.editingHome {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { AppModel.shared.editingHome = false }
                } else if AppModel.shared.currentPage != "overview" {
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
        // A rebuild (screen or settings change) starts closed and unpinned; a pin left over
        // would make the new panel ignore hover until something closed it.
        pinned = false
        unmountTask?.cancel()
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
            // Room for the panel's shadow, or for the softened desktop around floating controls.
            let margin: CGFloat = AppModel.shared.settings.showsLiquidLook ? LiquidTuning.reach : 40
            return geometry.expandedFrame(size: CGSize(width: openSize.width + margin * 2,
                                                       height: openSize.height + margin))
        }
        return geometry.expandedFrame(size: CGSize(width: geometry.notch.width + 2 * Self.earRadius,
                                                   height: geometry.notch.height))
    }

    private var shrinkTask: Task<Void, Never>?

    /// Whether a point (screen coordinates) is outside the visible panel.
    func isOutsidePanel(_ p: CGPoint) -> Bool {
        guard let g = geometry else { return true }
        if g.notch.contains(p) { return false }
        if AppModel.shared.settings.showsLiquidLook, liquidExtent.height > 0 {
            let size = CGSize(width: liquidExtent.width, height: g.notch.height + Self.liquidDrop + liquidExtent.height)
            return !g.expandedFrame(size: size).insetBy(dx: 0, dy: -4).contains(p)
        }
        let panel = g.expandedFrame(size: openSize)
        // A few points above the panel (the notch strip) count as the panel.
        if p.y >= panel.maxY, p.y <= panel.maxY + 4, p.x >= panel.minX, p.x <= panel.maxX { return false }
        // Test against the drawn outline, not its bounding box: the see-through rounded
        // bottom corners and the space beside the ears are outside, so a click there closes.
        let local = CGPoint(x: p.x - panel.minX, y: panel.maxY - p.y)  // flipped, like SwiftUI
        return !Self.panelOutline(size: panel.size).contains(local)
    }

    /// The open panel's outline, the same shape the glass and the island are cut with.
    static func panelOutline(size: CGSize) -> Path {
        NotchShape(earRadius: earRadius, bottomRadius: AppModel.shared.theme.panelCornerRadius + 6)
            .path(in: CGRect(origin: .zero, size: size))
    }

    /// The black notch plus a little margin, where a click opens the panel in click mode.
    var notchClickZone: CGRect {
        guard let g = geometry else { return .zero }
        return g.notch.insetBy(dx: -8, dy: -2)
    }

    private var dragCountAtPress = NSPasteboard(name: .drag).changeCount
    /// A file drag reached the notch: open right on the shelf so it can be dropped there.
    @Published private(set) var fileDragOpen = false

    private func checkFileDrag() {
        guard !isOpen, let geometry else { return }
        let pb = NSPasteboard(name: .drag)
        guard pb.changeCount != dragCountAtPress,
              pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]),
              geometry.hoverZone().contains(NSEvent.mouseLocation) else { return }
        openForFileDrop()
    }

    func openForFileDrop() {
        AppModel.shared.requestedPage = .shelf
        fileDragOpen = true
        if isOpen { NotificationCenter.default.post(name: .mantleOpenPage, object: PanelPage.shelf) }
        tracker.force(.open)
        setOpen(true)
    }

    func forceClick() { if isOpen { HoldToEdit.startEditing() } }

    private func poll() {
        guard let geometry, !pinned else { return updateTimer() }
        let p = NSEvent.mouseLocation
        let panel = geometry.expandedFrame(size: openSize)
        // While a button is held (dragging a slider, selecting text) the panel stays open.
        let holding = isOpen && NSEvent.pressedMouseButtons != 0
        // In click mode, hovering never opens it (but it still closes once you leave).
        let clickMode = AppModel.shared.settings.notchOpenMode == .click
        let inZone = geometry.hoverZone().contains(p) && (!clickMode || isOpen)
        let state = tracker.update(inHoverZone: inZone,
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
            fileDragOpen = false
            unmountTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, let self, !self.isOpen else { return }
                self.contentMounted = false
            }
        }
        // An explicit animation: changes coming from an AppKit event handler weren't picked
        // up by the views' implicit animations, so the panel used to pop open at full size.
        let t = OpenMotion.current.slowed(OpenMotion.slowMotion)
        withAnimation(open ? .spring(response: t.shapeResponse, dampingFraction: t.shapeDamping)
                           : .spring(response: t.closeResponse, dampingFraction: 0.95)) {
            isOpen = open
        }
        updateTimer()
        guard let window else { return }
        window.ignoresMouseEvents = !open
        if !open, window.isKeyWindow { window.resignKey() }
    }
}
