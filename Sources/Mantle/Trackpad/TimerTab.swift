import AppKit
import Combine
import SwiftUI
import MantleCore

/// The time left, on a small black tab beside the notch while a timer runs. It exists only
/// for that long, and only on Macs with a notch.
@MainActor
final class TimerTabController {
    static let shared = TimerTabController()
    private var window: NSPanel?
    private var cancellables: Set<AnyCancellable> = []
    private static let width: CGFloat = 66

    var isShown: Bool { window != nil }

    func start() {
        let model = AppModel.shared
        model.$countdown.map(\.isActive).combineLatest(model.$settings.map(\.trackpad.timerInNotch))
            .map { $0 && $1 }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] on in self?.update(on) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { () -> Void in if let self, self.window != nil { self.place() } } }
            .store(in: &cancellables)
    }

    private func update(_ on: Bool) {
        guard on else { window?.orderOut(nil); window = nil; return }
        let w = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        // Under the open panel, which shows the timer itself.
        w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.ignoresMouseEvents = true
        w.title = "Mantle Timer"
        w.contentView = NSHostingView(rootView: TimerTab().environmentObject(AppModel.shared))
        window = w
        place()
    }

    private func place() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) else { window?.orderOut(nil); return }
        let g = NotchGeometry.make(screen: screen.frame, safeAreaTop: screen.safeAreaInsets.top,
                                   leftAreaWidth: screen.auxiliaryTopLeftArea?.width, rightAreaWidth: screen.auxiliaryTopRightArea?.width)
        guard g.isHardware else { window?.orderOut(nil); return }
        window?.setFrame(g.leftTabFrame(visibleWidth: Self.width), display: true)
        window?.orderFrontRegardless()
    }
}

private struct TimerTab: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(Format.countdown(seconds: model.countdown.remaining(at: ctx.date) ?? 0))
                .font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(model.countdown.isPaused ? .white.opacity(0.55) : .orange)
        }
        .padding(.leading, 10).padding(.trailing, NotchGeometry.lightOverlap + 5)
        .frame(maxHeight: .infinity)
        .background(UnevenRoundedRectangle(bottomLeadingRadius: 10, style: .continuous).fill(.black))
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
