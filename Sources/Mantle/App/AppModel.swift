import AppKit
import ServiceManagement
import SwiftUI
import MantleCore
import MantleSystem

/// Owns every feature service and the state the UI shows.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    // MARK: Settings and theme

    @Published var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            UserDefaults.standard.set(settings.encoded(), forKey: Self.settingsKey)
            applySettings(old: oldValue)
        }
    }

    var theme: Theme { settings.theme }

    // MARK: Live system state

    @Published private(set) var cpu: CPUUsage = .zero
    @Published private(set) var cpuHistory = RingBuffer<Double>(capacity: 60)
    @Published private(set) var memory: MemoryStats?
    @Published private(set) var disk: DiskStats?
    @Published private(set) var network: NetworkRate = .zero
    @Published private(set) var networkInHistory = RingBuffer<Double>(capacity: 60)
    @Published private(set) var networkOutHistory = RingBuffer<Double>(capacity: 60)
    @Published private(set) var battery: BatteryInfo?
    @Published private(set) var localIP: String?
    @Published private(set) var temperatures: [TemperatureReading] = []
    @Published private(set) var fans: [FanInfo] = []
    @Published private(set) var smcAvailable = true
    @Published private(set) var fanHelperVersion: String?
    @Published private(set) var fanError: String?

    var hottestCPU: Double? {
        let cpu = temperatures.filter { $0.group == .cpu }.map(\.celsius)
        return (cpu.isEmpty ? temperatures.map(\.celsius) : cpu).max()
    }

    // MARK: Feature state

    @Published var clipboard: ClipboardHistory
    @Published var scratchpad: Scratchpad
    @Published private(set) var keepAwakeActive = false
    @Published private(set) var keepAwakeRemaining: TimeInterval?
    @Published private(set) var runningApps: [RunningAppInfo] = []
    @Published private(set) var accessibilityGranted = AccessibilityPermission.isGranted
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var toast: String?
    @Published var selectedFeature: FeatureID = .system

    // MARK: Services

    let pasteboard = PasteboardMonitor()
    let windows = WindowManager()
    let keepAwake = KeepAwakeController(provider: IOKitPowerAssertions())
    let urlCleaner = URLCleaner()
    let fanClient = FanHelperClient()
    private var alerts = AlertEvaluator()
    private let smcQueue = DispatchQueue(label: "app.mantle.smc", qos: .utility)
    private let smcBox = SMCBox()

    private var timer: Timer?
    private var tickCount = 0
    private var lastCPUTicks: CPUTicks?
    private var lastNetwork: NetworkCounters?
    private var lastCopyDate: Date?
    private var lastExternalPID: pid_t?
    private var lastFanTargets: [Int: Double]?
    private var saveClipboardTask: Task<Void, Never>?
    private var saveNotesTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    private static let settingsKey = "settings.v1"
    private let clipboardStore: JSONFileStore<ClipboardHistory>
    private let notesStore: JSONFileStore<Scratchpad>

    static var supportDirectory: URL {
        // Checks run a second copy of the app against a throwaway folder, never your real data.
        if let dir = ProcessInfo.processInfo.environment["MANTLE_SUPPORT_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Mantle", isDirectory: true)
    }

    private init() {
        let loaded = UserDefaults.standard.data(forKey: Self.settingsKey).map(AppSettings.decode) ?? AppSettings()
        settings = loaded
        clipboardStore = JSONFileStore(url: Self.supportDirectory.appendingPathComponent("clipboard.json"))
        notesStore = JSONFileStore(url: Self.supportDirectory.appendingPathComponent("scratchpad.json"))
        var history = clipboardStore.load() ?? ClipboardHistory()
        history.maxItems = loaded.clipboardMaxItems
        clipboard = history
        scratchpad = notesStore.load() ?? Scratchpad()
        if let first = loaded.orderedEnabledFeatures.first { selectedFeature = first }
    }

    // MARK: Lifecycle

    func start() {
        guard timer == nil else { return }
        windows.gap = settings.windowGap
        keepAwake.preventDisplaySleep = settings.keepAwakePreventDisplaySleep
        configurePasteboard()
        registerShortcuts()
        observeSystem()
        if settings.enabledFeatures.contains(.alerts) { Notifier.requestPermission() }
        refreshFanHelper()
        sample()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.tick() }
        }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func shutdown() {
        keepAwake.stop()
        if lastFanTargets != nil {
            fanClient.apply(targets: nil) { _ in }
        }
        saveClipboardNow()
        saveNotesNow()
    }

    private func tick() {
        tickCount += 1
        if keepAwake.tick() { showToast("Keep Awake ended") }
        keepAwakeActive = keepAwake.isActive
        keepAwakeRemaining = keepAwake.remaining()

        if settings.autoClear.shouldClear(lastCopy: lastCopyDate, now: Date()) {
            pasteboard.clear()
            lastCopyDate = nil
        }
        if tickCount % max(1, Int(settings.refreshInterval)) == 0 { sample() }
        if tickCount % 5 == 0 { accessibilityGranted = AccessibilityPermission.isGranted }
    }

    private func applySettings(old: AppSettings) {
        if settings.shortcuts != old.shortcuts || settings.shortcutsEnabled != old.shortcutsEnabled
            || settings.enabledFeatures != old.enabledFeatures {
            registerShortcuts()
        }
        if settings.clipboardMaxItems != old.clipboardMaxItems {
            clipboard.maxItems = settings.clipboardMaxItems
            scheduleClipboardSave()
        }
        if settings.enabledFeatures.contains(.clipboard) != old.enabledFeatures.contains(.clipboard)
            || settings.enabledFeatures.contains(.cleanURL) != old.enabledFeatures.contains(.cleanURL)
            || settings.autoCleanCopiedLinks != old.autoCleanCopiedLinks
            || settings.autoClear.enabled != old.autoClear.enabled {
            configurePasteboard()
        }
        windows.gap = settings.windowGap
        keepAwake.preventDisplaySleep = settings.keepAwakePreventDisplaySleep
        if settings.fanMode != old.fanMode || settings.enabledFeatures.contains(.fans) != old.enabledFeatures.contains(.fans) {
            applyFanMode(force: true)
        }
        if settings.enabledFeatures.contains(.alerts) && !old.enabledFeatures.contains(.alerts) {
            Notifier.requestPermission()
        }
        if !settings.enabledFeatures.contains(selectedFeature), let first = settings.orderedEnabledFeatures.first {
            selectedFeature = first
        }
    }

    // MARK: Sampling

    func sample() {
        let enabled = settings.enabledFeatures
        let needsStats = enabled.contains(.system) || enabled.contains(.alerts) || !settings.menuBarReadouts.isEmpty
        if needsStats {
            if let ticks = SystemSampler.cpuTicks() {
                if let last = lastCPUTicks { cpu = CPUUsage.between(last, ticks) }
                lastCPUTicks = ticks
                cpuHistory.append(cpu.total)
            }
            memory = SystemSampler.memory()
            if tickCount % 10 == 0 || disk == nil { disk = SystemSampler.disk() }
            if let counters = SystemSampler.networkCounters() {
                if let last = lastNetwork { network = NetworkRate.between(last, counters) }
                lastNetwork = counters
                networkInHistory.append(network.inPerSecond)
                networkOutHistory.append(network.outPerSecond)
            }
            battery = SystemSampler.battery()
            if let g = ProcessSampler.gpuUtilization() { gpu = g; gpuHistory.append(g) }
            if processWatchers > 0 { sampleProcesses() }
            if tickCount % 15 == 0 || localIP == nil { localIP = SystemSampler.localIPv4() }
        }
        let wantsSMC = enabled.contains(.fans) || settings.menuBarReadouts.contains(.temperature)
            || settings.alertRules.contains { $0.metric == .temperature && $0.enabled }
        if wantsSMC { sampleSMC() } else { evaluateAlerts() }
    }

    private func sampleSMC() {
        let box = smcBox
        smcQueue.async {
            let client = box.client()
            let temps = client?.temperatures() ?? []
            let fans = client?.fans() ?? []
            DispatchQueue.main.async {
                MainActor.assumeIsolated { () -> Void in
                    self.smcAvailable = client != nil
                    self.temperatures = temps
                    self.fans = fans
                    self.evaluateAlerts()
                    if case .curve = self.settings.fanMode { self.applyFanMode() }
                }
            }
        }
    }

    private func evaluateAlerts() {
        guard settings.enabledFeatures.contains(.alerts) else { return }
        let now = Date()
        for rule in settings.alertRules {
            let value: Double?
            var suppressed = false
            switch rule.metric {
            case .cpu: value = cpu.total * 100
            case .memory: value = memory.map { $0.usedFraction * 100 }
            case .disk: value = disk.map { $0.usedFraction * 100 }
            case .battery:
                value = battery.map { Double($0.percent) }
                suppressed = battery?.isPluggedIn ?? true
            case .temperature: value = hottestCPU
            }
            guard let value else { continue }
            if alerts.feed(rule, value: value, at: now, suppressed: suppressed) {
                Notifier.send(title: rule.metric.title, body: alertBody(rule, value), id: "alert." + rule.metric.rawValue)
            }
        }
    }

    private func alertBody(_ rule: AlertRule, _ value: Double) -> String {
        switch rule.metric {
        case .cpu: return "CPU has been at \(Int(value))% for a while."
        case .memory: return "Memory is \(Int(value))% used."
        case .disk: return "Your startup disk is \(Int(value))% full."
        case .battery: return "Battery is at \(Int(value))%."
        case .temperature: return "CPU is at \(Int(value))°C."
        }
    }

    // MARK: Menu bar readout

    var menuBarText: String {
        settings.menuBarReadouts.compactMap { r -> String? in
            switch r {
            case .cpu: return "CPU " + Format.percent(cpu.total)
            case .memory: return memory.map { "MEM " + Format.percent($0.usedFraction) }
            case .network: return "↓" + Format.rate(network.inPerSecond)
            case .battery: return battery.map { "\($0.percent)%" }
            case .temperature: return hottestCPU.map(Format.celsius)
            }
        }.joined(separator: "  ")
    }

    // MARK: Clipboard

    private func configurePasteboard() {
        pasteboard.stop()
        // The monitor also feeds link cleaning and auto-clear, so it runs if any of them is on.
        guard settings.enabledFeatures.contains(.clipboard) || settings.autoCleanCopiedLinks
            || settings.autoClear.enabled else { return }
        let ownID = Bundle.main.bundleIdentifier
        pasteboard.shouldRecord = { [weak self] types, source in
            guard let self else { return false }
            return MainActor.assumeIsolated {
                ClipboardPolicy.shouldRecord(types: types, sourceBundleID: source,
                                             excludedApps: self.settings.clipboardExcludedApps, ownBundleID: ownID)
            }
        }
        pasteboard.transformText = { [weak self] text in
            guard let self else { return nil }
            return MainActor.assumeIsolated {
                self.settings.autoCleanCopiedLinks && self.settings.enabledFeatures.contains(.cleanURL)
                    ? self.urlCleaner.cleanedClipboardText(text) : nil
            }
        }
        pasteboard.onCopy = { [weak self] item in
            guard let self else { return }
            MainActor.assumeIsolated { () -> Void in
                self.lastCopyDate = Date()
                guard self.settings.enabledFeatures.contains(.clipboard) else { return }
                if self.clipboard.add(item) { self.scheduleClipboardSave() }
            }
        }
        pasteboard.start()
    }

    func copyClip(_ item: ClipItem, paste: Bool) {
        pasteboard.copy(item)
        clipboard.add(ClipItem(id: item.id, kind: item.kind, content: item.content, pinned: item.pinned,
                               sourceApp: item.sourceApp))
        scheduleClipboardSave()
        if paste && accessibilityGranted {
            activateLastExternalApp()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 150_000_000)
                KeySender.pasteCommand()
            }
        } else {
            showToast("Copied")
        }
    }

    func togglePin(_ id: UUID) { clipboard.togglePin(id); scheduleClipboardSave() }
    func removeClip(_ id: UUID) { clipboard.remove(id); scheduleClipboardSave() }
    func clearClipboardHistory() { clipboard.clearUnpinned(); scheduleClipboardSave() }

    func pasteAsPlainText() {
        if pasteboard.convertToPlainText() { showToast("Clipboard is now plain text") }
    }

    func cleanClipboardLink() {
        guard let text = pasteboard.pasteboard.string(forType: .string) else {
            return showToast("No link on the clipboard")
        }
        if let cleaned = urlCleaner.cleanedClipboardText(text) {
            pasteboard.write(text: cleaned)
            showToast("Link cleaned")
        } else {
            showToast(urlCleaner.clean(text) == nil ? "No link on the clipboard" : "Link was already clean")
        }
    }

    private func scheduleClipboardSave() {
        saveClipboardTask?.cancel()
        saveClipboardTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            self?.saveClipboardNow()
        }
    }

    private func saveClipboardNow() {
        do { try clipboardStore.save(clipboard) } catch { NSLog("Mantle: clipboard save failed: \(error)") }
    }

    // MARK: Scratchpad

    func updateNote(_ text: String) {
        scratchpad.updateText(text, for: scratchpad.selectedID)
        saveNotesTask?.cancel()
        saveNotesTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNotesNow()
        }
    }

    func mutateScratchpad(_ change: (inout Scratchpad) -> Void) {
        change(&scratchpad)
        saveNotesNow()
    }

    private func saveNotesNow() {
        do { try notesStore.save(scratchpad) } catch { NSLog("Mantle: notes save failed: \(error)") }
    }

    // MARK: Windows

    func snap(_ action: SnapAction) {
        do {
            try windows.perform(action, pid: frontIsSelf ? lastExternalPID : nil)
        } catch WindowManagerError.notTrusted {
            AccessibilityPermission.request()
            showToast("Allow Mantle in Accessibility settings, then try again")
        } catch {
            showToast(String(describing: error))
        }
    }

    private var frontIsSelf: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }

    private func activateLastExternalApp() {
        if let pid = lastExternalPID { NSRunningApplication(processIdentifier: pid)?.activate() }
    }

    // MARK: Keep awake

    func startKeepAwake(_ duration: KeepAwakeDuration) {
        if keepAwake.start(duration) {
            showToast("Keeping your Mac awake")
        } else {
            showToast(keepAwake.lastError ?? "Couldn't keep the Mac awake")
        }
        keepAwakeActive = keepAwake.isActive
        keepAwakeRemaining = keepAwake.remaining()
    }

    func stopKeepAwake() {
        keepAwake.stop()
        keepAwakeActive = false
        keepAwakeRemaining = nil
    }

    // MARK: Quick actions

    func isOn(_ action: QuickAction) -> Bool { ActionRunner.isOn(action) }

    func run(_ action: QuickAction) {
        let work = { try ActionRunner.run(action) }
        DispatchQueue.global(qos: .userInitiated).async {
            let message: String?
            do { try work(); message = nil } catch { message = String(describing: error) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { () -> Void in
                    if let message { self.showToast(message) }
                    self.objectWillChange.send()
                }
            }
        }
    }

    // MARK: Quit apps

    func refreshRunningApps() { runningApps = RunningApps.list() }

    func quit(_ apps: [RunningAppInfo]) {
        let n = RunningApps.quit(apps)
        showToast(n == 1 ? "Asked 1 app to quit" : "Asked \(n) apps to quit")
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            self?.refreshRunningApps()
        }
    }

    func quitAll(butFrontmost: Bool) {
        let targets = QuitPlanner.targets(runningApps, mode: butFrontmost ? .allButFrontmost : .all,
                                          ownBundleID: Bundle.main.bundleIdentifier, protected: settings.protectedApps)
        quit(targets)
    }

    // MARK: Color picker

    func pickColor() {
        // The panel gets out of the way so the whole screen can be sampled.
        NotchController.shared.close()
        NSColorSampler().show { [weak self] color in
            guard let self, let c = color?.usingColorSpace(.sRGB) else { return }
            MainActor.assumeIsolated { () -> Void in
                self.didPick(RGBA(red: Double(c.redComponent), green: Double(c.greenComponent), blue: Double(c.blueComponent)))
            }
        }
    }

    // MARK: Fans

    func refreshFanHelper() {
        fanClient.checkVersion { [weak self] version in
            DispatchQueue.main.async { MainActor.assumeIsolated { () -> Void in self?.fanHelperVersion = version } }
        }
    }

    /// `force` skips the "nothing changed much" shortcut, for when the mode itself changed.
    private func applyFanMode(force: Bool = false) {
        guard settings.enabledFeatures.contains(.fans) else {
            if lastFanTargets != nil { fanClient.apply(targets: nil) { _ in } ; lastFanTargets = nil }
            return
        }
        let targets = FanPlanner.targets(mode: settings.fanMode, fans: fans, hottestCelsius: hottestCPU)
        // Skip tiny changes so the helper isn't hammered every two seconds.
        if !force, let targets, let last = lastFanTargets, Set(targets.keys) == Set(last.keys),
           targets.allSatisfy({ abs($0.value - (last[$0.key] ?? 0)) < 100 }) { return }
        if targets == nil && lastFanTargets == nil && settings.fanMode == .automatic { return }
        guard fanHelperVersion != nil || targets == nil else {
            fanError = "Install the fan helper to change fan speeds (see Settings > Fans)."
            return
        }
        lastFanTargets = targets
        fanClient.apply(targets: targets) { [weak self] error in
            DispatchQueue.main.async { MainActor.assumeIsolated { () -> Void in self?.fanError = error } }
        }
    }

    // MARK: Shortcuts

    func registerShortcuts() {
        let center = HotKeyCenter.shared
        center.unregisterAll()
        guard settings.shortcutsEnabled else { return }
        let enabled = settings.enabledFeatures
        for (key, combo) in settings.shortcuts {
            guard let action = ShortcutAction(storageKey: key) else { continue }
            switch action {
            case .snap(let snap):
                guard enabled.contains(.windows) else { continue }
                center.register(combo) { [weak self] in self?.snap(snap) }
            case .clipboardPanel:
                guard enabled.contains(.clipboard) else { continue }
                center.register(combo) { ClipboardPanelController.shared.toggle() }
            case .keepAwakeToggle:
                guard enabled.contains(.keepAwake) else { continue }
                center.register(combo) { [weak self] in
                    guard let self else { return }
                    self.keepAwakeActive ? self.stopKeepAwake() : self.startKeepAwake(.indefinite)
                }
            case .colorPicker:
                guard enabled.contains(.colorPicker) else { continue }
                center.register(combo) { [weak self] in self?.pickColor() }
            case .cleanClipboardURL:
                guard enabled.contains(.cleanURL) else { continue }
                center.register(combo) { [weak self] in self?.cleanClipboardLink() }
            }
        }
    }

    // MARK: Launch at login

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            showToast("Launch at login: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: System events

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        let ownPID = ProcessInfo.processInfo.processIdentifier
        observers.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ownPID else { return }
            MainActor.assumeIsolated { () -> Void in self?.lastExternalPID = app.processIdentifier }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.clearClipboardOnLockIfNeeded() }
        })
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.clearClipboardOnLockIfNeeded() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.shutdown() }
        })
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            lastExternalPID = front.processIdentifier
        }
    }

    private func clearClipboardOnLockIfNeeded() {
        guard settings.autoClear.enabled, settings.autoClear.onSleepOrLock else { return }
        pasteboard.clear()
    }

    // MARK: Toast

    /// Shows a short glass confirmation under the notch. Warnings get an orange "!" instead of a check.
    func showToast(_ text: String, detail: String? = nil, symbol: String? = nil, warning: Bool = false) {
        toast = text
        HUDController.shared.show(HUDMessage(title: text, detail: detail,
                                             symbol: symbol ?? (warning ? "exclamationmark" : "checkmark"),
                                             tint: warning ? .orange : nil))
    }

    // MARK: Colors

    /// Copies a picked color in the chosen format and confirms it with its swatch.
    func copyColor(_ picked: PickedColor, as format: ColorFormat? = nil) {
        let f = format ?? settings.colorFormat
        let text = picked.string(f)
        pasteboard.write(text: text)
        HUDController.shared.show(HUDMessage(title: "Copied \(f.title) color", detail: text, swatch: picked.color))
    }

    /// Records a color as if it had been picked from the screen. Used by the picker and by checks.
    func didPick(_ color: RGBA) {
        let picked = settings.colorHistory.add(color)
        copyColor(picked)
    }

    func removeColor(_ id: UUID) { settings.colorHistory.remove(id) }
    func clearColors() { settings.colorHistory.clear() }

    // MARK: Processes

    @Published private(set) var processes: [ProcessUsage] = []
    @Published var activityRanking: ProcessRanking = .cpu
    /// The page the panel shows (for checks).
    var currentPage = "overview"
    @Published private(set) var gpu: Double?
    @Published private(set) var gpuHistory = RingBuffer<Double>(capacity: 60)
    private var processWatchers = 0
    private var lastProcessSample: (date: Date, list: [ProcessSample])?

    /// Pages that show per-app usage call this on appear and disappear; sampling every
    /// process costs a little, so it only runs while someone is looking.
    func watchProcesses(_ on: Bool) {
        processWatchers = max(0, processWatchers + (on ? 1 : -1))
        if on { sampleProcesses() }
        if processWatchers == 0 { lastProcessSample = nil }
    }

    func sampleProcesses() {
        let now = Date()
        let list = ProcessSampler.snapshot()
        if let last = lastProcessSample {
            processes = ProcessUsage.between(last.list, list, interval: now.timeIntervalSince(last.date))
        } else {
            processes = ProcessUsage.between([], list, interval: 1)
        }
        lastProcessSample = (now, list)
    }

    func quitProcess(_ p: ProcessUsage) {
        if let app = NSRunningApplication(processIdentifier: p.pid) {
            app.terminate()
        } else if !ProcessSampler.terminate(p.pid) {
            return showToast("Couldn't quit \(p.name)", detail: "It belongs to the system", warning: true)
        }
        showToast("Asked \(p.name) to quit", symbol: "xmark")
    }
}

/// Holds the SMC connection; only touched on the SMC queue.
final class SMCBox: @unchecked Sendable {
    private var smc: SMCClient?
    private var failed = false

    func client() -> SMCClient? {
        if smc == nil && !failed {
            smc = try? SMCClient()
            failed = smc == nil
        }
        return smc
    }
}
