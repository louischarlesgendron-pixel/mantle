import AppKit
import SwiftUI
import MantleCore
import MantleSystem

/// Power flow, Low Power Mode, how hot the Mac is, and how much battery it lost asleep.
/// Thermal state and Low Power Mode come from system notifications (free). The power flow is
/// read only while a page showing it is open, and the sleep log only when you open it.
@MainActor
final class PowerModel: ObservableObject {
    @Published private(set) var flow: PowerFlow?
    @Published private(set) var thermal = ThermalLevel(raw: ProcessInfo.processInfo.thermalState.rawValue)
    @Published private(set) var lowPowerOn = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published private(set) var lowPowerBusy = false
    @Published private(set) var sessions: [SleepSession]?
    @Published private(set) var sleepLoading = false
    @Published private(set) var sleepFailed = false

    private var sleepLoadedAt: Date?
    private var watchers = 0
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty else { return }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { () -> Void in self.refreshStates() }
        })
        observers.append(nc.addObserver(forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { () -> Void in self.refreshStates() }
        })
    }

    private func refreshStates() {
        let t = ThermalLevel(raw: ProcessInfo.processInfo.thermalState.rawValue)
        if t != thermal { thermal = t }
        let lp = ProcessInfo.processInfo.isLowPowerModeEnabled
        if lp != lowPowerOn { lowPowerOn = lp }
    }

    // MARK: Power flow

    /// Pages showing the flow call this on appear and disappear.
    func watch(_ on: Bool) {
        watchers = max(0, watchers + (on ? 1 : -1))
        updateTimer()
    }

    /// The menu-bar panel keeps its page loaded while hidden, so onDisappear never comes:
    /// AppModel calls this when panels show or hide, and the watcher count is kept.
    func updateTimer() {
        let run = watchers > 0 && AppModel.shared.pagesVisible
        if run, timer == nil {
            sample()
            let t = Timer(timeInterval: max(1, AppModel.shared.settings.refreshInterval), repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { () -> Void in self?.sample() }
            }
            t.tolerance = 0.3
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !run {
            timer?.invalidate(); timer = nil
        }
    }

    func sample() {
        let f = SystemSampler.powerFlow()
        if f != flow { flow = f }
        refreshStates()
    }

    // MARK: Low Power Mode

    var lowPowerAvailable: Bool {
        FanHelperInfo.number(AppModel.shared.fanHelperVersion) >= FanHelperInfo.minimumForLowPower
    }

    func setLowPower(_ on: Bool) {
        let app = AppModel.shared
        guard lowPowerAvailable else {
            // Switching it needs root: Mantle's helper does it. Without one, say how to get it.
            HUDController.shared.show(HUDMessage(
                title: {
                    switch app.fanHelperStatus {
                    case .notInstalled: return "Low Power Mode needs Mantle's helper"
                    case .installedButRefusing: return "Reconnect the helper for Low Power Mode"
                    case .running: return "Update the helper for Low Power Mode"
                    }
                }(),
                detail: "Asks for your password once", symbol: "leaf.fill", tint: .orange,
                action: { SettingsTab.shared.selected = "fans"; SettingsWindowController.shared.show() },
                actionHint: "Click to set it up in Settings"))
            return
        }
        lowPowerBusy = true
        app.fanClient.setLowPowerMode(on) { [weak self] err in
            MainActor.assumeIsolated { () -> Void in
                guard let self else { return }
                self.lowPowerBusy = false
                self.refreshStates()
                if let err {
                    app.showToast("Couldn't switch Low Power Mode", detail: err, warning: true, page: .power)
                } else {
                    // The system notification can lag a moment behind the switch.
                    self.lowPowerOn = on
                    app.showToast(on ? "Low Power Mode on" : "Low Power Mode off", symbol: "leaf.fill", page: .power)
                }
            }
        }
    }

    // MARK: Sleep log

    /// Reads `pmset -g log` in the background. Kept for ten minutes: the log only grows overnight.
    func loadSleep(force: Bool = false) {
        if sleepLoading { return }
        if !force, let at = sleepLoadedAt, Date().timeIntervalSince(at) < 600, sessions != nil { return }
        sleepLoading = true
        sleepFailed = false
        DispatchQueue.global(qos: .utility).async {
            let result = PowerTools.sleepSessions()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { () -> Void in
                    self.sleepLoading = false
                    self.sleepFailed = result == nil
                    if let result { self.sessions = result; self.sleepLoadedAt = Date() }
                }
            }
        }
    }
}

/// The Wi-Fi link, read only while the Wi-Fi page is open.
@MainActor
final class WiFiModel: ObservableObject {
    @Published private(set) var reading: WiFiReading?
    @Published private(set) var rssiHistory = RingBuffer<Double>(capacity: 60)
    @Published private(set) var measured = false
    private var watchers = 0
    private var timer: Timer?

    func watch(_ on: Bool) {
        watchers = max(0, watchers + (on ? 1 : -1))
        updateTimer()
    }

    /// The menu-bar panel keeps its page loaded while hidden, so onDisappear never comes:
    /// AppModel calls this when panels show or hide, and the watcher count is kept.
    func updateTimer() {
        let run = watchers > 0 && AppModel.shared.pagesVisible
        if run, timer == nil {
            sample()
            let t = Timer(timeInterval: max(1, AppModel.shared.settings.refreshInterval), repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { () -> Void in self?.sample() }
            }
            t.tolerance = 0.3
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !run {
            timer?.invalidate(); timer = nil
            if watchers == 0 { rssiHistory = RingBuffer(capacity: 60) }
        }
    }

    func sample() {
        let r = WiFiSampler.read()
        if r != reading { reading = r }
        if let r { rssiHistory.append(Double(r.rssi)) }
        measured = true
    }
}
