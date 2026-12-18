import AppKit
import Combine
import SwiftUI
import MantleCore
import MantleSystem

/// The mic and camera light: an orange dot on the notch while an app records sound, a green one
/// while a camera is on, plus a notice naming the app when it starts. Off in Settings > General
/// (Mic & Camera Light). The monitor listens for changes, so a quiet Mac costs nothing.
@MainActor
final class PrivacyController: ObservableObject {
    static let shared = PrivacyController()

    @Published private(set) var state: PrivacyState = .idle
    private let monitor = PrivacyMonitor()
    private var window: NSPanel?
    private var cancellables: Set<AnyCancellable> = []
    private var screenObserver: NSObjectProtocol?
    /// Set by checks to show a made-up state; the real monitor is ignored meanwhile.
    private var simulated = false

    var enabled: Bool { AppModel.shared.settings.enabledFeatures.contains(.privacy) }

    func start() {
        monitor.onChange = { [weak self] s in
            guard let self, !self.simulated else { return }
            self.update(s)
        }
        AppModel.shared.$settings
            .map { $0.enabledFeatures.contains(.privacy) }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] on in
                guard let self else { return }
                if on { self.monitor.start() } else { self.monitor.stop(); self.simulated = false; self.update(.idle) }
            }
            .store(in: &cancellables)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.positionWindow() }
        }
    }

    private func update(_ new: PrivacyState) {
        let notices = PrivacyState.notices(from: state, to: new)
        state = new
        if AppModel.shared.settings.privacyNotices, let n = notices.first {
            let camera: Bool = { if case .cameraStarted = n { return true } else { return false } }()
            HUDController.shared.show(HUDMessage(
                title: n.title,
                detail: camera ? "macOS doesn't say which app" : "The light on the notch stays on while it records",
                symbol: camera ? "video.fill" : "mic.fill", tint: camera ? .green : .orange, page: .overview))
        }
        updateWindow()
    }

    /// For checks: show a state without a real app recording (nil goes back to the real one).
    func simulate(_ s: PrivacyState?) {
        if let s {
            simulated = true
            update(s)
        } else {
            simulated = false
            if monitor.isRunning { monitor.refresh() }
            update(monitor.isRunning ? monitor.state : .idle)
        }
    }

    // MARK: The light

    private func notchGeometry() -> NotchGeometry? {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) else { return nil }
        let g = NotchGeometry.make(screen: screen.frame, safeAreaTop: screen.safeAreaInsets.top,
                                   leftAreaWidth: screen.auxiliaryTopLeftArea?.width,
                                   rightAreaWidth: screen.auxiliaryTopRightArea?.width)
        return g.isHardware ? g : nil
    }

    private func updateWindow() {
        guard state.isActive, enabled, notchGeometry() != nil else {
            window?.orderOut(nil)
            return
        }
        if window == nil {
            let w = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            // Under the open panel (mainMenu + 3), which shows the same thing in words.
            w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            w.ignoresMouseEvents = true
            w.title = "Mantle Privacy Light"
            w.contentView = NSHostingView(rootView: PrivacyDots(controller: self))
            window = w
        }
        positionWindow()
        window?.orderFrontRegardless()
    }

    /// Right beside the notch, joined to it.
    private func positionWindow() {
        guard let window, let g = notchGeometry() else { window?.orderOut(nil); return }
        window.setFrame(g.lightFrame(visibleWidth: PrivacyDots.maxWidth), display: true)
    }
}

private struct PrivacyDots: View {
    @ObservedObject var controller: PrivacyController
    /// Room for both dots.
    static let maxWidth: CGFloat = 38

    var body: some View {
        HStack(spacing: 5) {
            if controller.state.cameraInUse { dot(.green) }
            if controller.state.micInUse { dot(.orange) }
        }
        .padding(.leading, NotchGeometry.lightOverlap + 6).padding(.trailing, 11)
        .frame(maxHeight: .infinity)
        .background(UnevenRoundedRectangle(bottomTrailingRadius: 10, style: .continuous).fill(.black))
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: controller.state)
    }

    /// A still glow: an animated pulse would redraw for the whole length of a call.
    private func dot(_ color: Color) -> some View {
        Circle().fill(color)
            .frame(width: 7, height: 7)
            .shadow(color: color.opacity(0.9), radius: 4)
            .transition(.scale.combined(with: .opacity))
    }
}

/// "Zoom is using the microphone" at the top of the panel's home while it does.
struct PrivacyBanner: View {
    @ObservedObject var controller = PrivacyController.shared
    @Environment(\.theme) private var theme

    var body: some View {
        let s = controller.state
        if controller.enabled, s.isActive {
            VStack(alignment: .leading, spacing: 6) {
                if let mic = s.micText { line(mic, symbol: "mic.fill", tint: .orange, pid: s.micUsers.first?.appPID) }
                if let cam = s.cameraText { line(cam, symbol: "video.fill", tint: .green, pid: nil) }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tileSurface(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .transition(.move(edge: .top).combined(with: .opacity))
            .help("Shown while an app uses the microphone or camera. Turn it off in Settings > General.")
        }
    }

    private func line(_ text: String, symbol: String, tint: Color, pid: Int32?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(Circle().fill(tint))
            Text(text).font(theme.font(0.88, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
            if let pid, let icon = AppIconCache.icon(for: pid) {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
            }
        }
    }
}
