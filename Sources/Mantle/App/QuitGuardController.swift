import SwiftUI
import AppKit
import MantleCore
import MantleSystem

/// Hold ⌘Q to quit. A quick ⌘Q shows "Hold ⌘Q to quit Safari" with a filling ring; the
/// app quits only when the keys are held until the ring closes.
@MainActor
final class QuitGuardController {
    private let tap = QuitKeyTap()
    private var hold = QuitHold()
    private var target: NSRunningApplication?
    private var ticker: Timer?
    private var excluded: Set<String> = []
    private var wanted = false

    init() {
        tap.shouldIntercept = { [weak self] in
            guard let self else { return false }
            let front = NSWorkspace.shared.frontmostApplication
            guard QuitHold.guards(bundleID: front?.bundleIdentifier, excluded: self.excluded),
                  front?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
            self.target = front
            return true
        }
        tap.onEvent = { [weak self] event in self?.handle(event) }
    }

    var isActive: Bool { tap.isRunning }

    /// Starts or stops the key tap to match Settings. Safe to call often.
    func configure(enabled: Bool, holdDuration: Double, excludedApps: Set<String>, accessibility: Bool) {
        excluded = excludedApps
        if hold.holdDuration != holdDuration && !hold.isHolding { hold = QuitHold(holdDuration: holdDuration) }
        wanted = enabled
        if enabled && accessibility {
            if !tap.isRunning { tap.start() }
        } else if tap.isRunning {
            tap.stop()
        }
    }

    private func handle(_ event: QuitKeyTap.Event) {
        let now = Date()
        let out: QuitHold.Output
        switch event {
        case .down(let isRepeat): out = hold.keyDown(isRepeat: isRepeat, now: now)
        case .up: out = hold.release(now: now)
        }
        react(out)
    }

    private func react(_ out: QuitHold.Output) {
        switch out {
        case .none: break
        case .started:
            let name = target?.localizedName ?? "this app"
            HUDController.shared.show(HUDMessage(title: "Hold ⌘Q to quit \(name)", symbol: "power",
                                                 tint: .red, progressStart: Date(),
                                                 progressDuration: hold.holdDuration),
                                      for: hold.holdDuration + 1)
            startTicker()
        case .quit:
            stopTicker()
            let app = target
            target = nil
            HUDController.shared.hide()
            // terminate() asks the app to quit the normal way (it can still ask to save).
            app?.terminate()
        case .cancelled:
            stopTicker()
            target = nil
            HUDController.shared.hide()
        }
    }

    /// Key repeats can lag or stop (another key pressed): a timer makes sure the quit fires on time.
    private func startTicker() {
        stopTicker()
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in
                guard let self else { return }
                self.react(self.hold.tick(now: Date()))
            }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }
}
