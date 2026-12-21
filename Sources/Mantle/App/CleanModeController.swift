import AppKit
import SwiftUI
import MantleCore
import MantleSystem

/// Keyboard cleaning: blocks keys, clicks and the trackpad for a while so you can wipe them,
/// with a dimmed screen that counts down. Hold Esc and Return together for 3 seconds to stop
/// early. If Mantle quits or crashes, macOS drops the block with it, so input can't stay stuck.
@MainActor
final class CleanModeController: ObservableObject {
    static let shared = CleanModeController()

    @Published private(set) var session: CleanSession?
    /// Ticks ten times a second while cleaning, for the countdown and the unlock ring.
    @Published private(set) var now = Date()
    private let blocker = InputBlocker()
    private var windows: [NSWindow] = []
    private var timer: Timer?
    /// The app that was in front before cleaning, given focus back afterwards.
    private var previousApp: NSRunningApplication?
    private var cursorHidden = false

    var isActive: Bool { session != nil }

    func start() {
        guard session == nil else { return }
        let model = AppModel.shared
        guard model.accessibilityGranted else { return model.askPermission(.accessibility, for: "Clean Me") }
        blocker.onKey = { [weak self] key in self?.handle(key) }
        guard blocker.start() else { return model.askPermission(.accessibility, for: "Clean Me") }
        NotchController.shared.close()
        now = Date()
        session = CleanSession(startedAt: now, duration: model.settings.cleanModeSeconds)
        showOverlays()
        hideCursor()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop(_ reason: CleanSession.End? = nil) {
        guard session != nil else { return }
        blocker.stop()
        timer?.invalidate(); timer = nil
        showCursor()
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
        session = nil
        if let app = previousApp, !app.isTerminated { app.activate() }
        previousApp = nil
        HUDController.shared.show(HUDMessage(title: reason == .unlocked ? "Keyboard unlocked" : "Cleaning done",
                                             detail: "Keys and trackpad work again", symbol: "keyboard"))
    }

    private func handle(_ key: InputBlocker.Key) {
        switch key {
        case .down(let code): session?.keyDown(code, at: Date())
        case .up(let code): session?.keyUp(code, at: Date())
        }
        tick()
    }

    private func tick() {
        now = Date()
        if let end = session?.end(at: now) { stop(end) }
    }

    /// For checks: press or release a key as if on the keyboard.
    func simulateKey(_ code: Int64, down: Bool) { handle(down ? .down(code) : .up(code)) }

    /// macOS only hides the pointer for the app in front, so Mantle comes forward while the
    /// screen is black (keys and clicks are blocked anyway) and hands focus back at the end.
    private func hideCursor() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        NSApp.activate(ignoringOtherApps: true)
        windows.first?.makeKeyAndOrderFront(nil)
        if !cursorHidden, CGDisplayHideCursor(CGMainDisplayID()) == .success { cursorHidden = true }
    }

    private func showCursor() {
        guard cursorHidden else { return }
        CGDisplayShowCursor(CGMainDisplayID())
        cursorHidden = false
    }

    private func showOverlays() {
        for screen in NSScreen.screens {
            let w = CleanWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.level = .screenSaver
            // Fully black, as if the screen were off, so smudges and dust show up.
            w.isOpaque = true
            w.backgroundColor = .black
            w.ignoresMouseEvents = true
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.title = "Mantle Clean Me"
            w.contentView = NSHostingView(rootView: CleanOverlay(controller: self).environment(\.theme, AppModel.shared.theme))
            w.setFrame(screen.frame, display: true)
            w.alphaValue = 0
            w.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                w.animator().alphaValue = 1
            }
            windows.append(w)
        }
    }
}

/// A borderless window that can become key, so Mantle can come forward and hide the pointer.
private final class CleanWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private struct CleanOverlay: View {
    @ObservedObject var controller: CleanModeController

    var body: some View {
        let now = controller.now
        let s = controller.session
        let remaining = s?.remaining(at: now) ?? 0
        let unlock = s?.unlockProgress(at: now) ?? 0
        ZStack {
            Color.black
            VStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.15), lineWidth: 6)
                    Circle().trim(from: 0, to: s.map { remaining / $0.duration } ?? 0)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.1), value: remaining)
                    VStack(spacing: 2) {
                        Image(systemName: "keyboard").font(.system(size: 26, weight: .semibold))
                        Text("\(Int(remaining.rounded(.up)))").font(.system(size: 44, weight: .bold, design: .rounded))
                            .monospacedDigit()
                    }
                }
                .frame(width: 160, height: 160)
                Text("Cleaning mode").font(.system(size: 28, weight: .bold))
                Text("Keys, clicks and the trackpad are off. Wipe away.")
                    .font(.system(size: 16)).foregroundStyle(.white.opacity(0.8))
                HStack(spacing: 10) {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.2), lineWidth: 3)
                        Circle().trim(from: 0, to: unlock)
                            .stroke(Color.green, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 22, height: 22)
                    Text(unlock > 0 ? "Keep holding…" : "To stop early, hold Esc + Return for 3 seconds")
                        .font(.system(size: 14, weight: .medium))
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Capsule().fill(Color.white.opacity(0.12)))
                Text("The power button and Touch ID still work.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
            }
            .foregroundStyle(.white)
        }
        .ignoresSafeArea()
    }
}
