import Foundation

public enum FeatureID: String, Codable, CaseIterable, Sendable, Identifiable {
    case system, clipboard, windows, keepAwake, toggles, quitApps, scratchpad, colorPicker, cleanURL, alerts, fans, privacy

    /// The features that existed before settings remembered which ones they knew. A feature
    /// added later is switched on for people upgrading, like it is for new installs.
    static let firstKnown: Set<FeatureID> = [.system, .clipboard, .windows, .keepAwake, .toggles, .quitApps,
                                             .scratchpad, .colorPicker, .cleanURL, .alerts, .fans]

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "System Monitor"
        case .clipboard: return "Clipboard History"
        case .windows: return "Window Snapping"
        case .keepAwake: return "Keep Awake"
        case .toggles: return "Quick Toggles"
        case .quitApps: return "Quit Apps"
        case .scratchpad: return "Scratchpad"
        case .colorPicker: return "Color Picker"
        case .cleanURL: return "Clean Links"
        case .alerts: return "Alerts"
        case .fans: return "Fans & Temperatures"
        case .privacy: return "Mic & Camera Light"
        }
    }

    public var symbol: String {
        switch self {
        case .system: return "cpu"
        case .clipboard: return "doc.on.clipboard"
        case .windows: return "rectangle.split.2x1"
        case .keepAwake: return "cup.and.saucer"
        case .toggles: return "switch.2"
        case .quitApps: return "xmark.app"
        case .scratchpad: return "note.text"
        case .colorPicker: return "eyedropper"
        case .cleanURL: return "link"
        case .alerts: return "bell.badge"
        case .fans: return "fan"
        case .privacy: return "mic.fill"
        }
    }

    public var permissionNote: String? {
        switch self {
        case .windows: return "Needs Accessibility permission."
        case .toggles: return "Dark mode and Empty Trash ask for Automation permission the first time."
        case .fans: return "Reading works as is. Changing fan speed needs the fan helper (installed once with admin rights)."
        case .alerts: return "Needs Notifications permission."
        case .privacy: return "Lights a dot on the notch while an app uses the microphone or camera. Needs no permission."
        default: return nil
        }
    }
}

public enum MenuBarReadout: String, Codable, CaseIterable, Sendable, Identifiable {
    case cpu, memory, network, battery, temperature
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return "Memory"
        case .network: return "Network"
        case .battery: return "Battery"
        case .temperature: return "CPU temperature"
        }
    }
}

/// The panel's overall design. Each one has its own layout, not just different colors.
public enum PanelStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Matched to the real Control Center: clear glass controls floating over the desktop.
    case liquidGlass
    /// "Frost": one milky sheet of glass with raised tiles. Called Glass List before Liquid
    /// Glass got a look of its own; the saved name stays so nobody's settings change.
    case glassList
    /// Glass tiles like macOS Control Center: an overview of everything, tap a tile for details.
    case controlCenter
    /// Black, compact and dense, like a Dynamic Island growing out of the notch, with tabs.
    case island
    /// A grouped list like System Settings: one row per feature, with values and switches.
    case classic

    public var id: String { rawValue }

    /// Liquid Glass and Frost share one home screen, drawn in two materials.
    public var usesHomeGrid: Bool { self == .liquidGlass || self == .glassList }

    public var title: String {
        switch self {
        case .liquidGlass: return "Liquid Glass"
        case .glassList: return "Frost"
        case .controlCenter: return "Control Center"
        case .island: return "Island"
        case .classic: return "Classic List"
        }
    }

    public var summary: String {
        switch self {
        case .liquidGlass: return "Clear glass controls that float over your desktop, like Apple's own."
        case .glassList: return "One frosted sheet with raised tiles and a name on each."
        case .controlCenter: return "Glass tiles, like Control Center. Tap a tile for details."
        case .island: return "Black and compact, grows out of the notch. Tabs along the top."
        case .classic: return "A tidy list like System Settings, with switches and values."
        }
    }
}

/// All user settings. Stored as one JSON blob; any key missing from older saves
/// falls back to its default, so updates never wipe settings.
public struct AppSettings: Codable, Equatable, Sendable {
    public var enabledFeatures: Set<FeatureID> = Set(FeatureID.allCases)
    /// Every feature that existed when these settings were saved (see FeatureID.firstKnown).
    public var knownFeatures: Set<FeatureID> = Set(FeatureID.allCases)
    public var featureOrder: [FeatureID] = FeatureID.allCases
    public var themeName: String = Theme.standard.name
    public var customTheme: Theme? = nil
    public var menuBarReadouts: [MenuBarReadout] = []
    public var menuBarSymbol: String = "square.grid.2x2"
    public var refreshInterval: Double = 2

    public var clipboardMaxItems: Int = 200
    public var clipboardExcludedApps: Set<String> = ClipboardPolicy.defaultExcludedApps
    public var autoClear: AutoClearPolicy = AutoClearPolicy()
    public var autoCleanCopiedLinks: Bool = false
    /// Record copied pictures in clipboard history (saved as PNG files on this Mac).
    public var clipboardKeepImages: Bool = true
    /// Unpinned history items older than this many days are forgotten. 0 keeps them.
    public var clipboardMaxAgeDays: Int = 0

    public var windowGap: Double = 0
    public var shortcuts: [String: KeyCombo] = DefaultShortcuts.map {
        // A default the person cleared stays cleared: remember it, so loading doesn't
        // bring the default back (a missing key otherwise means "new action, use default").
        didSet {
            for key in Set(oldValue.keys).subtracting(shortcuts.keys) { clearedShortcuts.insert(key) }
            for key in shortcuts.keys { clearedShortcuts.remove(key) }
        }
    }
    /// Actions whose shortcut was removed on purpose.
    public var clearedShortcuts: Set<String> = []
    public var shortcutsEnabled: Bool = true

    public var keepAwakePreventDisplaySleep: Bool = true
    public var protectedApps: Set<String> = []
    /// Hold ⌘Q to quit: a quick ⌘Q does nothing, holding it quits.
    public var quitHoldEnabled: Bool = true
    public var quitHoldDuration: Double = QuitHold.defaultHold
    /// Apps where ⌘Q quits right away, as usual.
    public var quitHoldExcludedApps: Set<String> = []
    /// Volume Mixer levels by app (bundle ID). Missing means 100%.
    public var appVolumes: [String: Double] = [:]
    public var colorFormat: ColorFormat = .hex
    public var alertRules: [AlertRule] = AlertRule.defaults
    public var fanMode: FanMode = .automatic
    /// Show fan speeds in rpm or as a percentage of each fan's range.
    public var fanUnit: FanUnit = .rpm
    /// The last per-fan manual settings, so choosing Manual again brings them back.
    public var lastManualFans: [Int: FanTarget] = [:]
    /// On battery, moods hand the fans to macOS (fans cost battery).
    public var fanPauseOnBattery: Bool = true
    /// How long a picked mood lasts before the fans go back to macOS.
    public var fanModeDuration: FanModeDuration = .untilChanged
    /// When the current mood ends (nil: it doesn't).
    public var fanModeUntil: Date? = nil
    /// How many fans this Mac was found to have (0 = none, nil = not checked yet), so fan
    /// controls are hidden on a fanless Mac from the first frame, before the SMC is read.
    public var knownFanCount: Int? = nil
    /// Hovering over the camera notch opens the panel under it.
    public var notchPanelEnabled: Bool = true
    /// Seconds the pointer must rest on the notch before the panel opens.
    public var notchOpenDelay: Double = 0.06
    /// Open by resting the pointer on the notch, or only when you click it.
    public var notchOpenMode: NotchOpenMode = .hover
    /// The overall look and layout of the panel.
    public var panelStyle: PanelStyle = .liquidGlass
    /// Saves from before Liquid Glass was a panel style don't have this.
    public private(set) var knowsLiquidGlassStyle = true
    /// Show each round icon's name under it, for layouts whose icons are otherwise bare.
    public var showIconNames: Bool = false
    /// Colors picked with the color picker, newest first.
    public var colorHistory = ColorHistory()
    public var homeLayout = HomeLayout.standard
    /// The Control Center style's own home layout.
    public var controlCenterLayout = HomeLayout.controlCenterStandard
    /// Look for new versions on GitHub about once a day.
    public var autoCheckUpdates: Bool = true
    public var lastUpdateCheck: Date? = nil
    /// A version the person chose not to be told about again.
    public var skippedVersion: String? = nil
    /// A notice drops from the notch when an app starts using the mic or camera.
    public var privacyNotices: Bool = true
    /// How long keyboard cleaning blocks the keys, in seconds.
    public var cleanModeSeconds: Double = CleanSession.defaultDuration
    /// Hold a key and the trackpad's edges become sliders and buttons.
    public var trackpad = TrackpadSettings()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            if let value = try? c.decodeIfPresent(T.self, forKey: key) { return value }
            return fallback
        }
        enabledFeatures = v(.enabledFeatures, d.enabledFeatures)
        // Features added since this was saved start switched on, as for a new install.
        let known: Set<FeatureID> = v(.knownFeatures, FeatureID.firstKnown)
        enabledFeatures.formUnion(Set(FeatureID.allCases).subtracting(known))
        knownFeatures = Set(FeatureID.allCases)
        // New features added in later versions get appended so they show up.
        let order: [FeatureID] = v(.featureOrder, d.featureOrder)
        featureOrder = order + FeatureID.allCases.filter { !order.contains($0) }
        themeName = v(.themeName, d.themeName)
        customTheme = (try? c.decodeIfPresent(Theme.self, forKey: .customTheme)) ?? nil
        menuBarReadouts = v(.menuBarReadouts, d.menuBarReadouts)
        menuBarSymbol = v(.menuBarSymbol, d.menuBarSymbol)
        refreshInterval = min(max(v(.refreshInterval, d.refreshInterval), 1), 10)
        clipboardMaxItems = min(max(v(.clipboardMaxItems, d.clipboardMaxItems), 10), 5000)
        clipboardExcludedApps = v(.clipboardExcludedApps, d.clipboardExcludedApps)
        autoClear = v(.autoClear, d.autoClear)
        autoCleanCopiedLinks = v(.autoCleanCopiedLinks, d.autoCleanCopiedLinks)
        clipboardKeepImages = v(.clipboardKeepImages, d.clipboardKeepImages)
        clipboardMaxAgeDays = min(max(v(.clipboardMaxAgeDays, d.clipboardMaxAgeDays), 0), 3650)
        windowGap = min(max(v(.windowGap, d.windowGap), 0), 40)
        // Keep user overrides, and add defaults for any action that is new.
        let saved: [String: KeyCombo] = v(.shortcuts, [:])
        let cleared: Set<String> = v(.clearedShortcuts, [])
        shortcuts = d.shortcuts.filter { !cleared.contains($0.key) }.merging(saved) { _, user in user }
        clearedShortcuts = cleared.subtracting(shortcuts.keys)
        shortcutsEnabled = v(.shortcutsEnabled, d.shortcutsEnabled)
        keepAwakePreventDisplaySleep = v(.keepAwakePreventDisplaySleep, d.keepAwakePreventDisplaySleep)
        protectedApps = v(.protectedApps, d.protectedApps)
        quitHoldEnabled = v(.quitHoldEnabled, d.quitHoldEnabled)
        quitHoldDuration = min(max(v(.quitHoldDuration, d.quitHoldDuration), QuitHold.holdRange.lowerBound),
                               QuitHold.holdRange.upperBound)
        quitHoldExcludedApps = v(.quitHoldExcludedApps, d.quitHoldExcludedApps)
        let volumes: [String: Double] = v(.appVolumes, d.appVolumes)
        appVolumes = volumes.mapValues(MixerLevel.clamp).filter { !MixerLevel.isNeutral($0.value) }
        colorFormat = v(.colorFormat, d.colorFormat)
        let rules: [AlertRule] = v(.alertRules, d.alertRules)
        alertRules = AlertRule.defaults.map { def in rules.first { $0.metric == def.metric } ?? def }
        fanMode = v(.fanMode, d.fanMode).migrated.sanitized
        fanUnit = v(.fanUnit, d.fanUnit)
        lastManualFans = v(.lastManualFans, d.lastManualFans).mapValues(\.sanitized)
        fanPauseOnBattery = v(.fanPauseOnBattery, d.fanPauseOnBattery)
        fanModeDuration = v(.fanModeDuration, d.fanModeDuration)
        fanModeUntil = (try? c.decodeIfPresent(Date.self, forKey: .fanModeUntil)) ?? nil
        knownFanCount = (try? c.decodeIfPresent(Int.self, forKey: .knownFanCount)) ?? nil
        notchPanelEnabled = v(.notchPanelEnabled, d.notchPanelEnabled)
        // 0.15 was the old default and felt sluggish; bring saves that never changed it along.
        // Saves since then carry `notchOpenMode`, so a 0.15 there was chosen on purpose.
        let delay = v(.notchOpenDelay, d.notchOpenDelay)
        let oldSave = (try? c.decodeIfPresent(NotchOpenMode.self, forKey: .notchOpenMode)) == nil
        notchOpenDelay = delay == 0.15 && oldSave ? d.notchOpenDelay : min(max(delay, 0), 1)
        panelStyle = v(.panelStyle, .glassList)
        knowsLiquidGlassStyle = true
        if !v(.knowsLiquidGlassStyle, false) {
            // Up to 1.1.12 the "Liquid Glass" background was what is now Frost, so those saves
            // keep the look they had. For a short while after it was the new look (those saves
            // have `showIconNames`), and the old one was a background called "frosted".
            struct Look: Decodable { let material: String? }
            let custom = (try? c.decodeIfPresent(Look.self, forKey: .customTheme))??.material
            let material = customTheme.map { $0.name == themeName } == true ? custom : Theme.preset(named: themeName)?.material.rawValue
            if c.contains(.showIconNames), panelStyle == .glassList, material == MaterialStyle.liquidGlass.rawValue {
                panelStyle = .liquidGlass
            }
            if themeName == "Frosted" { themeName = Theme.standard.name }
        }
        notchOpenMode = v(.notchOpenMode, d.notchOpenMode)
        showIconNames = v(.showIconNames, d.showIconNames)
        colorHistory = v(.colorHistory, d.colorHistory)
        homeLayout = v(.homeLayout, d.homeLayout)
        let cc = v(.controlCenterLayout, d.controlCenterLayout)
        controlCenterLayout = cc.kind == .controlCenter ? cc : d.controlCenterLayout
        autoCheckUpdates = v(.autoCheckUpdates, d.autoCheckUpdates)
        lastUpdateCheck = (try? c.decodeIfPresent(Date.self, forKey: .lastUpdateCheck)) ?? nil
        skippedVersion = (try? c.decodeIfPresent(String.self, forKey: .skippedVersion)) ?? nil
        privacyNotices = v(.privacyNotices, d.privacyNotices)
        cleanModeSeconds = min(max(v(.cleanModeSeconds, d.cleanModeSeconds), 5), 600)
        trackpad = v(.trackpad, d.trackpad)
    }

    public var theme: Theme {
        if let customTheme, customTheme.name == themeName { return customTheme.sanitized() }
        return Theme.preset(named: themeName) ?? customTheme?.sanitized() ?? .standard
    }

    public var orderedEnabledFeatures: [FeatureID] {
        featureOrder.filter { enabledFeatures.contains($0) }
    }

    /// Two actions bound to the same keys would make one of them silently fail.
    public var conflictingShortcuts: [KeyCombo: [String]] {
        Dictionary(grouping: shortcuts.keys.sorted(), by: { shortcuts[$0]! }).filter { $0.value.count > 1 }
    }

    /// Reads an exported settings file, or nil if the data isn't one (a different JSON file,
    /// an array, garbage), instead of quietly falling back to the defaults.
    public static func decodeExport(_ data: Data) -> AppSettings? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              ["enabledFeatures", "themeName", "shortcuts", "panelStyle"].contains(where: { obj[$0] != nil }),
              let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return nil }
        return s
    }

    /// These settings as imported over `current`. Someone else's file may look nice and still
    /// switch protections off, so an import can add privacy protection but never remove it.
    public func imported(over current: AppSettings) -> AppSettings {
        var s = self
        // Describes this Mac, not the one the file came from.
        s.knownFanCount = current.knownFanCount
        s.clipboardExcludedApps.formUnion(current.clipboardExcludedApps)
        if current.autoClear.enabled { s.autoClear = current.autoClear }
        if current.clipboardMaxAgeDays > 0 {
            s.clipboardMaxAgeDays = clipboardMaxAgeDays > 0 ? min(clipboardMaxAgeDays, current.clipboardMaxAgeDays)
                                                            : current.clipboardMaxAgeDays
        }
        s.privacyNotices = privacyNotices || current.privacyNotices
        if current.enabledFeatures.contains(.privacy) { s.enabledFeatures.insert(.privacy) }
        s.autoCheckUpdates = autoCheckUpdates || current.autoCheckUpdates
        s.lastUpdateCheck = current.lastUpdateCheck
        s.skippedVersion = current.skippedVersion
        s.trackpad = trackpad.imported(over: current.trackpad)
        return s
    }

    public static func decode(_ data: Data) -> AppSettings {
        (try? JSONDecoder().decode(AppSettings.self, from: data)) ?? AppSettings()
    }

    public func encoded() -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        return (try? e.encode(self)) ?? Data()
    }
}


/// How the notch panel opens.
public enum NotchOpenMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Rest the pointer on the notch.
    case hover
    /// Click the black notch.
    case click

    public var id: String { rawValue }
    public var title: String { self == .hover ? "Hover over the notch" : "Click the notch" }
}

public extension AppSettings {
    /// The home layout a style shows and edits. Control Center has its own; the others share one.
    static func layoutPath(for style: PanelStyle) -> WritableKeyPath<AppSettings, HomeLayout> {
        style == .controlCenter ? \AppSettings.controlCenterLayout : \AppSettings.homeLayout
    }

    /// Whether a style's home can be edited (add, remove, move).
    static func homeIsEditable(_ style: PanelStyle) -> Bool { style.usesHomeGrid || style == .controlCenter }

    /// The layout of the style in use.
    var activeHomeLayout: HomeLayout {
        get { self[keyPath: Self.layoutPath(for: panelStyle)] }
        set { self[keyPath: Self.layoutPath(for: panelStyle)] = newValue }
    }
}
