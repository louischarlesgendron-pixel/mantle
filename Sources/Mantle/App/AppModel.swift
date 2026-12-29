import AppKit
import ServiceManagement
import CoreAudio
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
            if settings.themeName != oldValue.themeName || settings.customTheme != oldValue.customTheme {
                theme = settings.theme
            }
            scheduleSettingsSave()
            applySettings(old: oldValue)
        }
    }

    /// Worked out once per change: views read it constantly.
    private(set) var theme: Theme = .standard

    // MARK: Live system state

    /// The readings themselves; the properties below are shortcuts to them. Views that show
    /// one must observe `live` (see `Live`), or they won't refresh.
    let live = LiveStats()
    var cpu: CPUUsage { live.cpu }
    var cpuHistory: RingBuffer<Double> { live.cpuHistory }
    var memory: MemoryStats? { live.memory }
    var disk: DiskStats? { live.disk }
    var network: NetworkRate { live.network }
    var networkInHistory: RingBuffer<Double> { live.networkInHistory }
    var networkOutHistory: RingBuffer<Double> { live.networkOutHistory }
    var battery: BatteryInfo? { live.battery }
    var localIP: String? { live.localIP }
    var temperatures: [TemperatureReading] { live.temperatures }
    var fans: [FanInfo] { live.fans }
    var smcAvailable: Bool { live.smcAvailable }
    var gpu: Double? { live.gpu }
    var gpuHistory: RingBuffer<Double> { live.gpuHistory }
    @Published private(set) var fanHelperVersion: String?
    @Published private(set) var fanHelperStatus: FanHelperStatus = .notInstalled
    /// True while the password prompt or the install/uninstall is running.
    @Published private(set) var fanHelperBusy = false
    @Published private(set) var fanHelperInstallError: String?
    @Published private(set) var fanError: String?
    /// Who has the fans right now and why, for the line under the mood picker. Lives in
    /// `live` because it changes with every ramp step: read it inside `Live { }`.
    var fanReason: FanGovernor.Reason { live.fanReason }
    /// Whether this Mac has fans. Fan controls hide on Macs known to have none.
    @Published private(set) var fanHardware: FanHardware = .unknown

    // Updates (logic in AppModel+Updates.swift; stored properties can't live in an extension).
    @Published var updateState: UpdateState = .idle
    let updater = Updater()
    var updateTimer: Timer?

    var hottestCPU: Double? {
        let cpu = temperatures.filter { $0.group == .cpu }.map(\.celsius)
        return (cpu.isEmpty ? temperatures.map(\.celsius) : cpu).max()
    }

    // MARK: Feature state

    @Published var clipboard: ClipboardHistory
    @Published var scratchpad: Scratchpad
    @Published var snippets: SnippetList
    @Published var shelf: FileShelf
    @Published private(set) var keepAwakeActive = false
    @Published private(set) var keepAwakeRemaining: TimeInterval?
    @Published private(set) var runningApps: [RunningAppInfo] = []
    @Published var accessibilityGranted = AccessibilityPermission.isGranted
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var toast: String?

    // MARK: Controls (sound, display, timer, music)

    let nowPlaying = NowPlayingController()
    let net = NetworkToolsModel()
    let quitGuard = QuitGuardController()
    let mixer = VolumeMixerModel()
    let power = PowerModel()
    let wifi = WiFiModel()
    @Published var volume: Double?
    @Published var muted = false
    @Published var outputs: [AudioDevice] = []
    @Published var output: AudioDeviceID?
    @Published var brightness: Double?
    @Published var countdown = CountdownTimer()
    /// Panel edit mode (adding, removing and moving home widgets).
    @Published var editingHome = false
    /// A widget just added in edit mode: the panel scrolls to it and it glows briefly.
    @Published var homeHighlight: HomeWidget?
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
    private var toggleStates: [QuickAction] = []
    private var lastCPUTicks: CPUTicks?
    private var lastNetwork: NetworkCounters?
    private var lastCopyDate: Date?
    private var lastExternalPID: pid_t?
    private var lastFanTargets: [Int: Double]?
    /// Smoothing, ramps and the safety boost for every fan mode (MantleCore, unit-tested).
    private var fanGovernor = FanGovernor()
    /// Debug hook only: pretend the Mac has this fan hardware.
    private var fanHardwareOverride: FanHardware?
    #if DEBUG
    func debugFanHardware(_ h: FanHardware?) {
        fanHardwareOverride = h
        fanHardware = h ?? .unknown
        sampleSMC()
    }
    #endif
    /// When targets were last sent to the helper (drift checks wait a little after that).
    private var lastFanApply = Date.distantPast
    /// Handing the fans back to macOS failed: keep retrying on later samples, since a fan
    /// may still be forced at its old speed.
    private var fanReleasePending = false
    /// The installed helper is older than this app expects (re-run the install script).
    /// Too old to control the fans with this app (re-run the install script).
    var fanHelperOutdated: Bool {
        fanHelperVersion.map { FanHelperInfo.number($0) < FanHelperInfo.minimumForFans } ?? false
    }
    /// Older than this app's helper: works for fans, but has no Low Power Mode switch.
    var fanHelperBehind: Bool {
        fanHelperVersion.map { FanHelperInfo.number($0) < FanHelperInfo.number(FanHelperInfo.version) } ?? false
    }
    private var saveClipboardTask: Task<Void, Never>?
    private var saveNotesTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    private static let settingsKey = "settings.v1"

    /// Where settings live. A test copy (MANTLE_SUPPORT_DIR set) keeps them in its own
    /// throwaway defaults file, so it can never read or overwrite your real settings, even
    /// when it runs as an app bundle with Mantle's real bundle id.
    static let settingsDefaults: UserDefaults = {
        if let dir = ProcessInfo.processInfo.environment["MANTLE_SUPPORT_DIR"], !dir.isEmpty,
           let d = UserDefaults(suiteName: URL(fileURLWithPath: dir).appendingPathComponent("settings").path) {
            return d
        }
        return .standard
    }()
    private let clipboardStore: JSONFileStore<ClipboardHistory>
    private let notesStore: JSONFileStore<Scratchpad>
    let snippetsStore: JSONFileStore<SnippetList>
    let shelfStore: JSONFileStore<FileShelf>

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
        let loaded = Self.settingsDefaults.data(forKey: Self.settingsKey).map(AppSettings.decode) ?? AppSettings()
        settings = loaded
        theme = loaded.theme
        clipboardStore = JSONFileStore(url: Self.supportDirectory.appendingPathComponent("clipboard.json"))
        notesStore = JSONFileStore(url: Self.supportDirectory.appendingPathComponent("scratchpad.json"))
        var history = clipboardStore.load() ?? ClipboardHistory()
        history.maxItems = loaded.clipboardMaxItems
        clipboard = history
        scratchpad = notesStore.load() ?? Scratchpad()
        snippetsStore = JSONFileStore(url: Self.supportDirectory.appendingPathComponent("snippets.json"))
        shelfStore = JSONFileStore(url: Self.supportDirectory.appendingPathComponent("shelf.json"))
        snippets = snippetsStore.load() ?? SnippetList()
        let loadedShelf = shelfStore.load() ?? FileShelf()
        var savedShelf = loadedShelf
        savedShelf.pruneMissing()
        // Save the pruned shelf, so a different file that later appears at a forgotten
        // path doesn't bring the old entry back.
        if savedShelf != loadedShelf { try? shelfStore.save(savedShelf) }
        shelf = savedShelf
        if let first = loaded.orderedEnabledFeatures.first { selectedFeature = first }
        // Known from an earlier launch: a fanless Mac hides fan controls from the first frame.
        fanHardware = loaded.knownFanCount.map { FanHardware(fanCount: $0) } ?? .unknown
    }

    /// Saving waits for a pause, so dragging a slider doesn't write to disk at every step.
    private var settingsSaveTask: Task<Void, Never>?
    private func scheduleSettingsSave() {
        settingsSaveTask?.cancel()
        settingsSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            Self.settingsDefaults.set(self.settings.encoded(), forKey: Self.settingsKey)
        }
    }

    func saveSettingsNow() {
        settingsSaveTask?.cancel()
        Self.settingsDefaults.set(settings.encoded(), forKey: Self.settingsKey)
    }

    // MARK: Lifecycle

    func start() {
        guard timer == nil else { return }
        windows.gap = settings.windowGap
        keepAwake.preventDisplaySleep = settings.keepAwakePreventDisplaySleep
        tightenStoredFiles()
        expireClipboard()
        pruneClipboardImages()
        configurePasteboard()
        registerShortcuts()
        observeSystem()
        if settings.enabledFeatures.contains(.alerts) { Notifier.requestPermission() }
        refreshFanHelper()
        startUpdateChecks()
        configureQuitGuard()
        configureTrackpad()
        power.start()
        sample()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.tick() }
        }
        t.tolerance = Self.closedTolerance
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// How late the once-a-second tick may fire. Generous while nothing is on screen, so
    /// macOS can bundle Mantle's wake-up with other work (fewer CPU wake-ups, less energy);
    /// tight while the panel shows live numbers.
    static let closedTolerance: TimeInterval = 0.5
    static let openTolerance: TimeInterval = 0.1

    func configureQuitGuard() {
        quitGuard.configure(enabled: settings.quitHoldEnabled, holdDuration: settings.quitHoldDuration,
                            excludedApps: settings.quitHoldExcludedApps, accessibility: accessibilityGranted)
    }

    func shutdown() {
        TrackpadController.shared.end()
        PadPanelController.shared.close()
        keepAwake.stop()
        mixer.shutdown()
        if lastFanTargets != nil {
            fanClient.apply(targets: nil) { _ in }
        }
        saveClipboardNow()
        saveNotesNow()
        saveSettingsNow()
    }

    private func tick() {
        tickCount += 1
        if keepAwake.tick() { showToast("Keep Awake ended") }
        if FanModeDuration.hasExpired(mode: settings.fanMode, until: settings.fanModeUntil, now: Date()) {
            settings.fanModeUntil = nil
            settings.fanMode = .automatic
            showToast("Fans are back to macOS", detail: "Your fan mood's time ran out.", symbol: "fan")
        }
        // Assigning a @Published value redraws every view that reads the model, even when
        // the value is the same, so only assign real changes.
        set(\.keepAwakeActive, keepAwake.isActive)
        set(\.keepAwakeRemaining, keepAwake.remaining().map { $0.rounded() })

        if settings.autoClear.shouldClear(lastCopy: lastCopyDate, now: Date()) {
            pasteboard.clear()
            lastCopyDate = nil
        }
        sample(SamplingPlan.at(tick: tickCount, panelVisible: panelVisible,
                               refreshEvery: Int(settings.refreshInterval), needs: samplingNeeds))
        if tickCount % 3600 == 0 { expireClipboard() }
        if tickCount % 5 == 0 {
            set(\.accessibilityGranted, AccessibilityPermission.isGranted)
            // Starts the ⌘Q tap as soon as Accessibility is granted (and stops it if revoked).
            configureQuitGuard()
            configureTrackpad()
        }
        if panelVisible { refreshToggleStates() }
        tickControls()
        tickHooks.forEach { $0() }
        mixer.heartbeat()
    }

    /// Extra once-a-second work (timers and the like).
    var tickHooks: [() -> Void] = []

    func set<T: Equatable>(_ key: ReferenceWritableKeyPath<AppModel, T>, _ value: T) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }

    // MARK: Visibility

    /// How many panels (notch, menu bar) are on screen. Mantle measures little while none is.
    private var panelViewers = 0
    var panelVisible: Bool { panelViewers > 0 }
    /// Notch or menu-bar panel only. A Settings pane that reads live values counts as a viewer
    /// for sampling, but must not wake pages left loaded in a hidden menu-bar panel.
    private var pageViewers = 0
    var pagesVisible: Bool { pageViewers > 0 }

    func panelAppeared(_ on: Bool, fromSettings: Bool = false) {
        let was = panelVisible
        let pagesWere = pagesVisible
        panelViewers = max(0, panelViewers + (on ? 1 : -1))
        if !fromSettings { pageViewers = max(0, pageViewers + (on ? 1 : -1)) }
        timer?.tolerance = panelVisible ? Self.openTolerance : Self.closedTolerance
        if pagesVisible != pagesWere { power.updateTimer(); wifi.updateTimer() }
        if panelVisible && !was {
            refreshRunningApps()
            refreshControls(full: true)
            sample(SamplingPlan.at(tick: 0, panelVisible: true, refreshEvery: 1, needs: samplingNeeds))
        }
        if !panelVisible {
            // Keep the watcher count: the menu-bar panel stays loaded while hidden, so its
            // Activity page doesn't appear again to restart sampling when it reopens.
            lastProcessSample = nil; processes = []
            set(\.editingHome, false)
        }
    }

    private var samplingNeeds: SamplingPlan.Needs {
        let enabled = settings.enabledFeatures
        var n = SamplingPlan.Needs()
        n.systemFeature = enabled.contains(.system)
        n.fansFeature = enabled.contains(.fans)
        n.readouts = Set(settings.menuBarReadouts)
        n.alertsOn = enabled.contains(.alerts) && settings.alertRules.contains { $0.enabled }
        n.alertsWatchTemperature = n.alertsOn && settings.alertRules.contains { $0.metric == .temperature && $0.enabled }
        // Moods follow the temperature; forced speeds keep being checked for the safety boost
        // and for drift (fans released behind Mantle's back). Nothing on Macs without fans.
        if fanHardware != .none, n.fansFeature, !settings.fanMode.leavesFansToMacOS { n.fanCurve = true }
        if fanReleasePending { n.fanCurve = true }
        n.watchingProcesses = processWatchers > 0 && pagesVisible
        return n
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
        if settings.clipboardMaxAgeDays != old.clipboardMaxAgeDays { expireClipboard() }
        if settings.enabledFeatures.contains(.clipboard) != old.enabledFeatures.contains(.clipboard)
            || settings.enabledFeatures.contains(.cleanURL) != old.enabledFeatures.contains(.cleanURL)
            || settings.autoCleanCopiedLinks != old.autoCleanCopiedLinks
            || settings.clipboardKeepImages != old.clipboardKeepImages
            || settings.autoClear.enabled != old.autoClear.enabled {
            configurePasteboard()
        }
        windows.gap = settings.windowGap
        keepAwake.preventDisplaySleep = settings.keepAwakePreventDisplaySleep
        configureQuitGuard()
        if settings.trackpad != old.trackpad { configureTrackpad() }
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
        sample(SamplingPlan.at(tick: 0, panelVisible: true, refreshEvery: 1, needs: samplingNeeds))
    }

    func sample(_ plan: SamplingPlan) {
        if plan.stats {
            if let ticks = SystemSampler.cpuTicks() {
                if let last = lastCPUTicks { live.set(\.cpu, CPUUsage.between(last, ticks)) }
                lastCPUTicks = ticks
                if plan.histories { live.cpuHistory.append(cpu.total) }
            }
            live.set(\.memory, SystemSampler.memory())
            if tickCount % 10 == 0 || disk == nil { live.set(\.disk, SystemSampler.disk()) }
            if let counters = SystemSampler.networkCounters() {
                if let last = lastNetwork { live.set(\.network, NetworkRate.between(last, counters)) }
                lastNetwork = counters
                if plan.histories {
                    live.networkInHistory.append(network.inPerSecond)
                    live.networkOutHistory.append(network.outPerSecond)
                }
            }
            live.set(\.battery, SystemSampler.battery())
            if plan.histories, tickCount % 15 == 0 || localIP == nil { live.set(\.localIP, SystemSampler.localIPv4()) }
        }
        if plan.gpu, let g = ProcessSampler.gpuUtilization() {
            live.set(\.gpu, g)
            if plan.histories { live.gpuHistory.append(g) }
        }
        if plan.processes { sampleProcesses() }
        if plan.smc { sampleSMC() } else if plan.stats { evaluateAlerts() }
    }

    private func sampleSMC() {
        let box = smcBox
        // Everything but the Fans page only uses the hottest CPU sensor.
        let cpuOnly = sensorWatchers == 0
        smcQueue.async {
            let client = box.client()
            let temps = client?.temperatures(cpuOnly: cpuOnly) ?? []
            let fans = client?.fans() ?? []
            // A missing FNum key means no fans (MacBook Air); an unreadable one stays unknown.
            let read = client?.fanHardware ?? .unknown
            DispatchQueue.main.async {
                MainActor.assumeIsolated { () -> Void in
                    self.live.set(\.smcAvailable, client != nil)
                    self.live.set(\.temperatures, temps)
                    self.live.set(\.fans, fans)
                    let hardware = self.fanHardwareOverride ?? read
                    if hardware != .unknown, hardware != self.fanHardware { self.fanHardware = hardware }
                    if self.fanHardwareOverride == nil, let n = read.savedCount, self.settings.knownFanCount != n {
                        self.settings.knownFanCount = n
                    }
                    self.evaluateAlerts()
                    if self.fanReleasePending {
                        self.applyFanMode(force: true)
                    } else if !self.settings.fanMode.leavesFansToMacOS {
                        // The SMC says a fan Mantle holds is back on automatic (the helper's
                        // watchdog let go during sleep, or another app changed it): send again.
                        let drifted = FanDrift.needsReapply(expected: self.lastFanTargets, fans: fans)
                            && Date().timeIntervalSince(self.lastFanApply) > 6
                        self.applyFanMode(force: drifted || (self.settings.fanMode.holdsSteadySpeed && self.lastFanTargets == nil))
                    }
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
        pasteboard.imageDirectory = Self.clipboardImagesDirectory
        // With history off nothing lists the pictures, so don't save them either.
        pasteboard.recordImages = settings.clipboardKeepImages && settings.enabledFeatures.contains(.clipboard)
        pasteboard.shouldRecord = { [weak self] types, source, recent in
            guard let self else { return false }
            return MainActor.assumeIsolated {
                ClipboardPolicy.shouldRecord(types: types, sourceBundleID: source, recentBundleIDs: recent,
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
        pasteboard.onAnyChange = { [weak self] in
            MainActor.assumeIsolated { () -> Void in self?.lastCopyDate = Date() }
        }
        pasteboard.onOwnCopy = { [weak self] in
            MainActor.assumeIsolated { () -> Void in self?.lastCopyDate = Date() }
        }
        pasteboard.onCopy = { [weak self] item in
            guard let self else { return }
            MainActor.assumeIsolated { () -> Void in
                guard self.settings.enabledFeatures.contains(.clipboard) else { return }
                if self.clipboard.add(item) { self.scheduleClipboardSave() }
            }
        }
        pasteboard.start()
    }

    func copyClip(_ item: ClipItem, paste: Bool) {
        guard pasteboard.copy(item) else {
            // The saved picture is gone (deleted by hand): drop the dead entry.
            removeClip(item.id)
            return showToast("That image is no longer saved", page: .clipboard)
        }
        var again = item
        again.date = Date()
        clipboard.add(again)
        scheduleClipboardSave()
        if paste && AccessibilityPermission.isGranted {
            activateLastExternalApp()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 150_000_000)
                KeySender.pasteCommand()
            }
        } else if paste {
            // Copied, but pasting for you needs Accessibility: say so instead of just "Copied".
            askPermission(.accessibility, for: "Paste")
        } else {
            showToast("Copied", page: .clipboard)
        }
    }

    func togglePin(_ id: UUID) { clipboard.togglePin(id); scheduleClipboardSave() }
    func removeClip(_ id: UUID) { clipboard.remove(id); scheduleClipboardSave() }
    func clearClipboardHistory() { clipboard.clearUnpinned(); scheduleClipboardSave() }

    func pasteAsPlainText() {
        if pasteboard.convertToPlainText() { showToast("Clipboard is now plain text", page: .clipboard) }
    }

    func cleanClipboardLink() {
        guard let text = pasteboard.pasteboard.string(forType: .string) else {
            return showToast("No link on the clipboard", page: .clipboard)
        }
        if let cleaned = urlCleaner.cleanedClipboardText(text) {
            pasteboard.write(text: cleaned)
            showToast("Link cleaned", page: .clipboard)
        } else {
            showToast(urlCleaner.clean(text) == nil ? "No link on the clipboard" : "Link was already clean", page: .clipboard)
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

    /// Forgets unpinned copies older than the age picked in Settings (never, by default).
    private func expireClipboard() {
        if clipboard.removeExpired(days: settings.clipboardMaxAgeDays) { scheduleClipboardSave() }
    }

    /// Files saved by older versions could be read by other accounts on this Mac.
    private func tightenStoredFiles() {
        let fm = FileManager.default
        let dir = Self.supportDirectory
        for name in ["clipboard.json", "scratchpad.json", "snippets.json", "shelf.json"] {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dir.appendingPathComponent(name).path)
        }
        for folder in [dir, Self.clipboardImagesDirectory] {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        }
    }

    private func saveClipboardNow() {
        do { try clipboardStore.save(clipboard) } catch { NSLog("Mantle: clipboard save failed: \(error)") }
        pruneClipboardImages()
    }

    /// Copied pictures live next to the history as PNG files.
    static var clipboardImagesDirectory: URL {
        supportDirectory.appendingPathComponent("ClipboardImages", isDirectory: true)
    }

    func clipboardImageURL(_ item: ClipItem) -> URL? {
        item.imageFileName.map { Self.clipboardImagesDirectory.appendingPathComponent($0) }
    }

    /// Deletes saved pictures that no history entry uses any more (trimmed, deleted, cleared).
    private func pruneClipboardImages() {
        let dir = Self.clipboardImagesDirectory
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for name in ClipImageFiles.orphans(in: names, referenced: clipboard.imageFileNames) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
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
            askPermission(.accessibility, for: "Window layouts")
        } catch {
            showToast(String(describing: error), page: .windows)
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

    /// The switches can also be flipped outside Mantle: redraw them when that happens.
    private func refreshToggleStates() {
        let now = QuickAction.allCases.filter { $0.isToggle && ActionRunner.isOn($0) }
        guard now != toggleStates else { return }
        toggleStates = now
        objectWillChange.send()
    }

    func run(_ action: QuickAction) {
        let work = { try ActionRunner.run(action) }
        DispatchQueue.global(qos: .userInitiated).async {
            let message: String?
            var missing: ActionError.Missing?
            do { try work(); message = nil } catch {
                message = String(describing: error)
                missing = (error as? ActionError)?.missing
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { () -> Void in
                    if let message {
                        // Point at the permission that is actually missing.
                        if missing == .automation {
                            self.askPermission(.automation, for: action.title)
                        } else if missing == .accessibility {
                            self.askPermission(.accessibility, for: action.title)
                        } else {
                            self.showToast(message, warning: true, page: .tools)
                        }
                    }
                    self.objectWillChange.send()
                }
            }
        }
    }

    // MARK: Quit apps

    func refreshRunningApps() { runningApps = RunningApps.list() }

    func quit(_ apps: [RunningAppInfo]) {
        let n = RunningApps.quit(apps)
        showToast(n == 1 ? "Asked 1 app to quit" : "Asked \(n) apps to quit", page: .tools)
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
        fanClient.checkStatus { [weak self] status in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { () -> Void in
                    guard let self else { return }
                    let wasUnknown = self.fanHelperVersion == nil
                    let version = status.version
                    self.fanHelperStatus = status
                    self.fanHelperVersion = version
                    // A saved fixed speed or curve is applied once the helper answers (at launch,
                    // or after it's installed), not only when the setting next changes.
                    if wasUnknown, version != nil { self.applyFanMode(force: true) }
                }
            }
        }
    }

    /// Installs, updates or reconnects the helper (one password prompt), then checks it again.
    func installFanHelper() { runFanHelperInstaller { FanHelperInstaller.install(done: $0) } }

    func uninstallFanHelper() {
        // Hand the fans back before the helper goes away.
        fanClient.apply(targets: nil) { _ in }
        lastFanTargets = nil
        runFanHelperInstaller { FanHelperInstaller.uninstall(done: $0) }
    }

    private func runFanHelperInstaller(_ start: (@escaping @Sendable (FanHelperInstallResult) -> Void) -> Void) {
        guard !fanHelperBusy else { return }
        fanHelperBusy = true
        fanHelperInstallError = nil
        start { [weak self] result in
            MainActor.assumeIsolated { () -> Void in
                guard let self else { return }
                self.fanHelperBusy = false
                if case .failed(let message) = result { self.fanHelperInstallError = message }
                self.refreshFanHelper()
            }
        }
    }

    /// `force` skips the "nothing changed much" shortcut, for when the mode itself changed.
    private func applyFanMode(force: Bool = false) {
        guard settings.enabledFeatures.contains(.fans), fanHardware != .none else {
            if lastFanTargets != nil { fanClient.apply(targets: nil) { _ in } ; lastFanTargets = nil }
            live.set(\.fanReason, .macOS)
            return
        }
        let onBattery = settings.fanMode.followsTemperature && settings.fanPauseOnBattery
            ? SystemSampler.isOnBattery() : false
        let plan = fanGovernor.plan(.init(mode: settings.fanMode, fans: fans, celsius: hottestCPU,
                                          thermal: power.thermal, onBattery: onBattery,
                                          pauseOnBattery: settings.fanPauseOnBattery, now: Date()))
        live.set(\.fanReason, plan.reason)
        let targets = plan.targets
        // Fans not read yet: nothing to aim at. Try again on the next sample.
        if let targets, targets.isEmpty { return }
        // Skip tiny changes so the helper isn't hammered every two seconds.
        if !force, let targets, let last = lastFanTargets, Set(targets.keys) == Set(last.keys),
           targets.allSatisfy({ abs($0.value - (last[$0.key] ?? 0)) < 100 }) { return }
        // Nothing forced now and nothing forced before: no need to tell the helper again. (A curve
        // resting at 0% used to send "automatic" to the root helper on every sample.)
        if targets == nil && lastFanTargets == nil && !fanReleasePending
            && (!force || settings.fanMode == .automatic) { return }
        guard fanHelperVersion != nil || targets == nil else {
            fanError = "Install the fan helper to change fan speeds (see Settings > Fans)."
            return
        }
        lastFanTargets = targets
        lastFanApply = Date()
        // Fans this mode doesn't force go back to macOS one by one (manual mode, per fan).
        let leftToMacOS = targets.map { t in fans.map(\.index).filter { t[$0] == nil } } ?? []
        fanClient.apply(targets: targets, automatic: leftToMacOS) { [weak self] error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { () -> Void in
                    guard let self else { return }
                    self.fanError = error
                    // Forget what failed, so the next sample tries again instead of thinking it's set.
                    if error != nil { self.lastFanTargets = nil }
                    // A failed release must be retried too, or a fan could stay forced.
                    if targets == nil { self.fanReleasePending = error != nil && self.fanHelperVersion != nil }
                }
            }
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
            case .commandBar:
                center.register(combo) { CommandBarController.shared.toggle() }
            }
        }
    }

    // MARK: Launch at login

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            showToast("Launch at login: \(error.localizedDescription)", settings: "general")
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
    /// `page` / `settings`: where a click on the notice takes you (default: the panel's home).
    func showToast(_ text: String, detail: String? = nil, symbol: String? = nil, warning: Bool = false,
                   page: PanelPage? = nil, settings: String? = nil) {
        toast = text
        HUDController.shared.show(HUDMessage(title: text, detail: detail,
                                             symbol: symbol ?? (warning ? "exclamationmark" : "checkmark"),
                                             tint: warning ? .orange : nil, page: page, settingsSection: settings))
    }

    /// Opens the notch panel on a page (.overview: its home), from a notice, the command bar...
    func openPage(_ page: PanelPage) {
        NotchController.shared.openPage(page)
    }

    // MARK: Colors

    /// Copies a picked color in the chosen format and confirms it with its swatch.
    func copyColor(_ picked: PickedColor, as format: ColorFormat? = nil) {
        let f = format ?? settings.colorFormat
        let text = picked.string(f)
        pasteboard.write(text: text)
        HUDController.shared.show(HUDMessage(title: "Copied \(f.title) color", detail: text, swatch: picked.color, page: .colors))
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
    @Published var activityRanking: ProcessRanking = .cpu {
        didSet {
            guard activityRanking != oldValue else { return }
            if activityRanking == .network, processWatchers > 0 { sampleNetTop() }
            if oldValue == .network { lastNetTop = nil; netRates = [] }
        }
    }
    /// The page the panel shows (for checks and Esc).
    var currentPage = "overview"

    /// Reopening the panel within a few seconds (after picking a color, say) brings you
    /// back to the page you were on; later it starts at home.
    private var lastPage: (page: PanelPage, at: Date)?
    func rememberPage(_ p: PanelPage?) { lastPage = p.map { ($0, Date()) } }
    /// A page the panel must open on next (a file dragged onto the notch opens the shelf).
    var requestedPage: PanelPage?
    func pageToRestore() -> PanelPage? {
        // .overview asks for the home screen, over the page you were last on.
        if let r = requestedPage { requestedPage = nil; return r == .overview ? nil : r }
        guard let last = lastPage, Date().timeIntervalSince(last.at) < 15 else { return nil }
        return last.page
    }
    private var sensorWatchers = 0

    /// The Fans page, which lists every sensor, calls this on appear and disappear.
    func watchSensors(_ on: Bool) {
        sensorWatchers = max(0, sensorWatchers + (on ? 1 : -1))
        if on { sampleSMC() }
    }

    private var processWatchers = 0
    private var lastProcessSample: (date: Date, list: [ProcessSample])?

    /// Pages that show per-app usage call this on appear and disappear; sampling every
    /// process costs a little, so it only runs while someone is looking.
    func watchProcesses(_ on: Bool) {
        processWatchers = max(0, processWatchers + (on ? 1 : -1))
        if on { sampleProcesses() }
        if processWatchers == 0 { lastProcessSample = nil; lastNetTop = nil; netRates = [] }
    }

    func sampleProcesses() {
        let now = Date()
        let list = ProcessSampler.snapshot()
        var usage: [ProcessUsage]
        if let last = lastProcessSample {
            usage = ProcessUsage.between(last.list, list, interval: now.timeIntervalSince(last.date))
        } else {
            usage = ProcessUsage.between([], list, interval: 1)
        }
        lastProcessSample = (now, list)
        // Per-app traffic comes from nettop, a separate tool: only run it for the Network list.
        if activityRanking == .network {
            usage = ProcessUsage.merging(usage, network: netRates)
            sampleNetTop()
        }
        processes = usage
    }

    // MARK: Per-app network

    private var lastNetTop: (date: Date, list: [NetTopSample])?
    private var netRates: [AppNetRate] = []
    private var netTopRunning = false
    /// nettop couldn't be run (shown on the Network list instead of "Measuring…").
    @Published private(set) var netTopFailed = false
    /// The first nettop reading has no rates yet; the list fills from the second one on.
    var netTopWarmingUp: Bool { activityRanking == .network && lastNetTop != nil && netRates.isEmpty }

    private func sampleNetTop() {
        guard !netTopRunning else { return }
        netTopRunning = true
        DispatchQueue.global(qos: .utility).async {
            let sample = PowerTools.netTopSample()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { () -> Void in
                    self.netTopRunning = false
                    self.set(\.netTopFailed, sample == nil)
                    guard let sample, self.processWatchers > 0 else { return }
                    let now = Date()
                    if let last = self.lastNetTop {
                        self.netRates = NetTop.rates(last.list, sample, interval: now.timeIntervalSince(last.date))
                    }
                    self.lastNetTop = (now, sample)
                    if self.activityRanking == .network {
                        self.processes = ProcessUsage.merging(self.processes, network: self.netRates)
                    }
                }
            }
        }
    }

    func quitProcess(_ p: ProcessUsage) {
        if let app = NSRunningApplication(processIdentifier: p.pid) {
            app.terminate()
        } else if !ProcessSampler.terminate(p.pid) {
            return showToast("Couldn't quit \(p.name)", detail: "It belongs to the system", warning: true, page: .activity)
        }
        showToast("Asked \(p.name) to quit", symbol: "xmark", page: .activity)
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
