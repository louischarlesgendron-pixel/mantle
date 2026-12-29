import SwiftUI
import UniformTypeIdentifiers
import CoreGraphics
import MantleCore
import MantleSystem

final class SettingsTab: ObservableObject {
    static let shared = SettingsTab()
    @Published var selected = "general"
    /// An ignored-app bundle ID typed but not yet added. Kept here, above the section
    /// switch, so moving to another section and back doesn't lose it.
    @Published var ignoredAppDraft = ""
}

struct SettingsView: View {
    @ObservedObject private var tab = SettingsTab.shared
    @EnvironmentObject private var model: AppModel

    /// Nine sections never fit as tabs across 560 pt (their names got cut off), so they
    /// sit in a sidebar like System Settings: every name whole, every row the same height.
    static let sections: [(tag: String, title: String, symbol: String)] = [
        ("general", "General", "gearshape"),
        ("home", "Home", "square.grid.2x2"),
        ("appearance", "Appearance", "paintbrush"),
        ("clipboard", "Clipboard", "doc.on.clipboard"),
        ("shortcuts", "Shortcuts", "keyboard"),
        ("trackpad", "Trackpad", "rectangle.and.hand.point.up.left"),
        ("alerts", "Alerts", "bell"),
        ("fans", "Fans", "fan"),
        ("permissions", "Permissions", "lock.shield"),
    ]
    static let sidebarWidth: CGFloat = 180

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 2) {
                ForEach(Self.sections, id: \.tag) { s in
                    let on = tab.selected == s.tag
                    Button { tab.selected = s.tag } label: {
                        // A Mac without fans only has temperatures to show there.
                        let noFans = s.tag == "fans" && model.fanHardware == .none
                        Label(noFans ? "Temperatures" : s.title, systemImage: noFans ? "thermometer.medium" : s.symbol)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).frame(height: 30)
                            .foregroundStyle(on ? Color.white : Color.primary)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(on ? Color.accentColor : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 10).padding(.top, 12)
            .frame(width: Self.sidebarWidth)
            .background(.background.secondary)
            Divider()
            Group {
                switch tab.selected {
                case "home": HomeSettings()
                case "appearance": AppearanceSettings()
                case "clipboard": ClipboardSettings()
                case "shortcuts": ShortcutSettings()
                case "trackpad": TrackpadSettingsPane()
                case "alerts": AlertSettings()
                case "fans": FanSettings()
                case "permissions": PermissionSettings()
                default: GeneralSettings()
                }
            }
            .frame(width: 560)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

/// The real panel, live, beside the settings. It takes the theme's look on its own
/// (local color scheme), so changing the theme never restyles the Settings page itself.
struct LivePanelPreview: View {
    @EnvironmentObject private var model: AppModel

    /// The Settings window is 980 wide and doesn't resize; the settings take 560 of it.
    static let width: CGFloat = 420
    static func scale(panelWidth: Double) -> CGFloat {
        let room = width - 40
        return panelWidth > room ? room / CGFloat(panelWidth) : 1
    }

    var body: some View {
        let theme = model.theme
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.55, green: 0.65, blue: 0.9), Color(red: 0.85, green: 0.6, blue: 0.75), Color(red: 0.98, green: 0.78, blue: 0.6)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 10) {
                Text("Live preview").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                PanelView(isPreview: true)
                    .environment(\.theme, theme)
                    .modifier(ForcedScheme(scheme: theme.colorScheme))
                    // A picture of the panel: clicks here would really run its buttons.
                    .allowsHitTesting(false)
                    // A wide panel shrinks to fit instead of spilling past the window's edge.
                    .scaleEffect(Self.scale(panelWidth: theme.panelWidth), anchor: .top)
            }
            .padding(.top, 14)
        }
        .frame(width: Self.width)
        .clipped()
    }
}

// MARK: Home

/// What the panel's home screen shows, and in what order. The same as Edit in the panel.
private struct HomeSettings: View {
    @EnvironmentObject private var model: AppModel

    /// Control Center has its own home; the other styles show the one Liquid Glass and Frost share.
    private var path: WritableKeyPath<AppSettings, HomeLayout> {
        let style = model.settings.panelStyle
        return AppSettings.homeIsEditable(style) ? AppSettings.layoutPath(for: style) : \AppSettings.homeLayout
    }

    private var isControlCenter: Bool { model.settings.panelStyle == .controlCenter }

    var body: some View {
        Form {
            Section {
                List {
                    ForEach(model.settings[keyPath: path].items) { w in
                        row(w, shown: true)
                    }
                    .onMove { model.settings[keyPath: path].move(fromOffsets: $0, toOffset: $1) }
                }
                .frame(minHeight: 230)
            } header: {
                Text(isControlCenter ? "On Home (Control Center style)" : "On Home")
            } footer: {
                Text(isControlCenter
                     ? "Drag to reorder. Round buttons sit six to a row; feature pills sit beside System. You can also hold any control in the panel, or click the grid button next to Settings, to edit it there."
                     : "Drag to reorder. Small tiles sit four to a row; Keep Awake and Clipboard sit beside System. You can also hold any widget in the panel, or click the grid button at the bottom, to edit it there.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !model.settings[keyPath: path].hidden.isEmpty {
                Section("Not on Home") {
                    ForEach(model.settings[keyPath: path].hidden) { w in row(w, shown: false) }
                }
            }
            Section {
                Button("Reset to Standard Layout") { model.settings[keyPath: path] = .standard(for: model.settings[keyPath: path].kind) }
            }
        }
        .formStyle(.grouped)

    }

    private func row(_ w: HomeWidget, shown: Bool) -> some View {
        let featureOff = w.feature.map { !model.settings.enabledFeatures.contains($0) } ?? false
        return HStack {
            Image(systemName: w.symbol).frame(width: 22).foregroundStyle(.secondary)
            Text(w.title)
            if featureOff {
                Text("feature off in General").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                if shown { model.settings[keyPath: path].remove(w) } else { model.settings[keyPath: path].add(w) }
            } label: {
                Image(systemName: shown ? "minus.circle.fill" : "plus.circle.fill")
                    .foregroundStyle(shown ? .red : .green)
            }
            .buttonStyle(.plain)
            .help(shown ? "Remove from Home" : "Add to Home")
        }
    }
}

// MARK: Updates

private struct UpdatesSection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Section("Updates") {
            LabeledContent("Version") { Text("\(model.currentVersionText) (build \(model.currentBuildText))").foregroundStyle(.secondary) }
            HStack {
                Button("Check for Updates") { model.checkForUpdates(userInitiated: true) }
                    .disabled(busy)
                statusView
                Spacer()
            }
            if case .available(let release) = model.updateState {
                let v = release.version?.description ?? release.tagName
                HStack {
                    Button("Install \(v) and Relaunch") { model.installUpdate(release) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!release.isInstallable)
                    Button("Skip This Version") { model.skipUpdate(release) }
                    Spacer()
                    Link("Release notes", destination: release.htmlURL)
                }
                if !release.isInstallable {
                    Text("This release has no downloadable build yet.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle("Check for updates automatically", isOn: $model.settings.autoCheckUpdates)
        }
    }

    private var busy: Bool {
        switch model.updateState {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    @ViewBuilder private var statusView: some View {
        switch model.updateState {
        case .idle: EmptyView()
        case .checking: ProgressView().controlSize(.small); Text("Checking…").foregroundStyle(.secondary)
        case .available(let r): Text("Mantle \(r.version?.description ?? r.tagName) is available").foregroundStyle(.secondary)
        case .downloading(let p):
            ProgressView(value: p).frame(width: 120)
            Text("Downloading \(Int(p * 100))%").foregroundStyle(.secondary)
        case .installing: ProgressView().controlSize(.small); Text("Installing…").foregroundStyle(.secondary)
        case .upToDate: Text("Mantle is up to date").foregroundStyle(.secondary)
        case .failed(let m): Text(m).foregroundStyle(.red).lineLimit(3).font(.caption)
        }
    }
}

// MARK: General

private struct GeneralSettings: View {
    @EnvironmentObject private var model: AppModel
    /// nil until macOS answers.
    @State private var notificationsAllowed: Bool?

    private func refreshNotifications() async {
        notificationsAllowed = await Notifier.isAllowed()
    }

    var body: some View {
        Form {
            Section("Features") {
                ForEach(model.settings.featureOrder) { feature in
                    HStack {
                        Toggle(isOn: Binding(
                            get: { model.settings.enabledFeatures.contains(feature) },
                            set: { on in
                                if on { model.settings.enabledFeatures.insert(feature) }
                                else { model.settings.enabledFeatures.remove(feature) }
                            })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(feature.title, systemImage: feature.symbol)
                                if let note = feature.permissionNote {
                                    Text(note).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer()
                        if feature == .windows && !model.accessibilityGranted {
                            AllowButton(title: "Allow…") { model.repairPermission(.accessibility) }
                        } else if feature == .alerts && notificationsAllowed == false {
                            AllowButton(title: "Allow…") { Notifier.requestOrOpenSettings() }
                        }
                        Button { move(feature, -1) } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(.borderless)
                        Button { move(feature, 1) } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(.borderless)
                    }
                }
            }
            Section("Menu Bar") {
                ForEach(MenuBarReadout.allCases) { r in
                    Toggle("Show \(r.title)", isOn: Binding(
                        get: { model.settings.menuBarReadouts.contains(r) },
                        set: { on in
                            model.settings.menuBarReadouts.removeAll { $0 == r }
                            if on {
                                model.settings.menuBarReadouts = MenuBarReadout.allCases.filter {
                                    $0 == r || model.settings.menuBarReadouts.contains($0)
                                }
                            }
                        }))
                }
                TextField("Icon (SF Symbol name)", text: $model.settings.menuBarSymbol)
                Picker("Refresh every", selection: $model.settings.refreshInterval) {
                    Text("1 second").tag(1.0)
                    Text("2 seconds").tag(2.0)
                    Text("5 seconds").tag(5.0)
                }
            }
            Section("Notch") {
                Toggle("Open Mantle from the notch", isOn: $model.settings.notchPanelEnabled)
                Picker("Open by", selection: $model.settings.notchOpenMode) {
                    ForEach(NotchOpenMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                .disabled(!model.settings.notchPanelEnabled)
                if model.settings.notchOpenMode == .hover {
                    LabeledContent("Open after") {
                        Slider(value: $model.settings.notchOpenDelay.snapped(to: 0.05, in: 0...1), in: 0...1)
                        Text("\(Int(model.settings.notchOpenDelay * 1000)) ms").monospacedDigit().frame(width: 60, alignment: .trailing)
                    }
                    .disabled(!model.settings.notchPanelEnabled)
                } else {
                    Text("Click anywhere on the black notch to open Mantle. Dragging a file onto the notch still opens the file shelf.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if NSScreen.screens.allSatisfy({ $0.safeAreaInsets.top == 0 }) {
                    Text("No screen with a notch is connected right now.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Mic & Camera Light") {
                let on = model.settings.enabledFeatures.contains(.privacy)
                Toggle("Light a dot on the notch while an app uses the mic or camera", isOn: Binding(
                    get: { on },
                    set: { if $0 { model.settings.enabledFeatures.insert(.privacy) } else { model.settings.enabledFeatures.remove(.privacy) } }))
                Toggle("Show a notice when one starts", isOn: $model.settings.privacyNotices)
                    .disabled(!on)
                Text(PrivacyMonitor.knowsWhichApp
                     ? "Names the app using the microphone. macOS doesn't tell apps which app uses the camera, only that it's on. Needs no permission."
                     : "Naming the app using the microphone needs macOS 14.2 or later. Needs no permission.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Clean Me") {
                Picker("Block keys and trackpad for", selection: $model.settings.cleanModeSeconds) {
                    ForEach(CleanSession.durations, id: \.self) { Text("\(Int($0)) seconds").tag($0) }
                }
                Text("To stop early, hold Esc and Return together for 3 seconds.")
                    .font(.caption).foregroundStyle(.secondary)
                if !model.accessibilityGranted {
                    AccessibilityNeeded(text: "Needs Accessibility permission to block the keyboard.")
                }
                Button("Start Clean Me Now") { CleanModeController.shared.start() }
                    .disabled(!model.settings.enabledFeatures.contains(.toggles))
            }
            QuitProtectionSection()
            Section("Startup") {
                Toggle("Open Mantle at login", isOn: Binding(
                    get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            }
            UpdatesSection()
            Section("Backup") {
                HStack {
                    Button("Export Settings…") { exportSettings() }
                    Button("Import Settings…") { importSettings() }
                    Spacer()
                    Button("Reset to Defaults", role: .destructive) { model.settings = AppSettings() }
                }
            }
        }
        .formStyle(.grouped)
        .task { await refreshNotifications() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshNotifications() }
        }
    }

    private func move(_ f: FeatureID, _ delta: Int) {
        var order = model.settings.featureOrder
        guard let i = order.firstIndex(of: f) else { return }
        let j = i + delta
        guard order.indices.contains(j) else { return }
        order.swapAt(i, j)
        model.settings.featureOrder = order
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Mantle Settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try model.settings.encoded().write(to: url, options: .atomic) }
        catch { model.showToast("Export failed: \(error.localizedDescription)", settings: "general") }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        // Any other JSON used to decode as "all defaults" and wipe your settings silently.
        guard let s = AppSettings.decodeExport(data) else {
            model.showToast("That file isn't a Mantle settings export. Nothing changed.", warning: true, settings: "general")
            return
        }
        let dropped = !s.trackpad.apps.subtracting(model.settings.trackpad.apps).isEmpty
        model.settings = s.imported(over: model.settings)
        // A file can't decide which apps a trackpad button opens: only picking one here does.
        model.showToast("Settings imported", detail: dropped ? "Pick the apps for your trackpad buttons again" : "Your privacy protections were kept",
                        settings: dropped ? "trackpad" : "general")
    }
}

// MARK: Appearance

private struct AppearanceSettings: View {
    @EnvironmentObject private var model: AppModel

    /// Editing any value turns the current theme into the custom theme.
    private func edit(_ change: (inout Theme) -> Void) {
        var t = model.settings.theme
        if Theme.preset(named: t.name) != nil { t.name = "Custom" }
        change(&t)
        t = t.sanitized()
        model.settings.customTheme = t
        model.settings.themeName = t.name
    }

    private func binding<V>(_ kp: WritableKeyPath<Theme, V>) -> Binding<V> {
        Binding(get: { model.settings.theme[keyPath: kp] }, set: { v in edit { $0[keyPath: kp] = v } })
    }

    /// Liquid Glass brings its own background, corners and text color, like Control Center, so
    /// the settings for those only show with the other styles.
    private var liquid: Bool { model.settings.showsLiquidLook }

    var body: some View {
        Form {
            Section {
                Picker("Style", selection: $model.settings.panelStyle) {
                    ForEach(PanelStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(model.settings.panelStyle.summary)
                    .font(.callout).foregroundStyle(.secondary)
                if model.settings.panelStyle == .controlCenter || liquid {
                    Toggle("Names under icons", isOn: $model.settings.showIconNames)
                }
            } header: {
                Text("Panel Style")
            }
            Section("Theme") {
                Picker("Preset", selection: Binding(
                    get: { model.settings.themeName },
                    set: { model.settings.themeName = $0 })) {
                    ForEach(Theme.presets) { Text($0.name).tag($0.name) }
                    if let custom = model.settings.customTheme, Theme.preset(named: custom.name) == nil {
                        Text(custom.name).tag(custom.name)
                    }
                }
            }
            Section("Colors") {
                ColorPicker("Accent", selection: Binding(
                    get: { model.settings.theme.accentColor },
                    set: { c in edit { $0.accent = RGBA(c) } }))
                Button("Use macOS accent color") { edit { $0.accent = nil } }
                if !liquid {
                    ColorPicker("Tint", selection: Binding(
                        get: { model.settings.theme.tint?.color ?? .clear },
                        set: { c in edit { $0.tint = RGBA(c) } }))
                    Slider(value: binding(\.tintOpacity), in: 0...0.9) { Text("Tint strength") }
                    Picker("Appearance", selection: binding(\.appearance)) {
                        ForEach(AppearancePreference.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    Picker("Background", selection: binding(\.material)) {
                        ForEach(MaterialStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
            Section("Shape and Type") {
                Picker("Font", selection: binding(\.font)) {
                    ForEach(FontStyle.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Slider(value: binding(\.baseFontSize).snapped(to: 1, in: 10...20), in: 10...20) { Text("Text size") }
                if !liquid {
                    Slider(value: binding(\.panelCornerRadius).snapped(to: 1, in: 0...40), in: 0...40) { Text("Panel corners") }
                    Slider(value: binding(\.cardCornerRadius).snapped(to: 1, in: 0...32), in: 0...32) { Text("Card corners") }
                }
                Slider(value: binding(\.spacing).snapped(to: 1, in: 2...32), in: 2...32) { Text("Spacing") }
                Slider(value: binding(\.padding).snapped(to: 1, in: 4...40), in: 4...40) { Text("Padding") }
                Slider(value: binding(\.panelWidth).snapped(to: 10, in: 300...640), in: 300...640) { Text("Panel width") }
                if !liquid { Toggle("Card borders", isOn: binding(\.showCardBorders)) }
                Toggle("Compact", isOn: binding(\.compact))
            }
            Section("Theme File") {
                HStack {
                    Button("Export Theme…") { exportTheme() }
                    Button("Import Theme…") { importTheme() }
                }
                Text("Themes are plain JSON. Edit one in any text editor and import it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)

    }

    private func exportTheme() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(model.settings.theme.name).mantle-theme.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try ThemeFile.save(model.settings.theme, to: url) }
        catch { model.showToast("Export failed: \(error.localizedDescription)", settings: "appearance") }
    }

    private func importTheme() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var t = try ThemeFile.load(from: url)
            if Theme.preset(named: t.name) != nil { t.name += " (imported)" }
            model.settings.customTheme = t
            model.settings.themeName = t.name
        } catch {
            model.showToast("That file isn't a valid theme: \(error.localizedDescription)", settings: "appearance")
        }
    }
}

// MARK: Clipboard

private struct ClipboardSettings: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var drafts = SettingsTab.shared

    var body: some View {
        Form {
            Section("History") {
                Stepper("Keep \(model.settings.clipboardMaxItems) items", value: $model.settings.clipboardMaxItems,
                        in: 10...5000, step: 50)
                Toggle("Keep copied images", isOn: $model.settings.clipboardKeepImages)
                Picker("Forget items after", selection: $model.settings.clipboardMaxAgeDays) {
                    Text("Never").tag(0)
                    Text("1 day").tag(1)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                }
                Text("Pinned items are always kept. Copies made in password manager apps, or marked private, aren't recorded. A password copied from a browser extension may be.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Auto Clear") {
                Toggle("Clear the clipboard automatically", isOn: $model.settings.autoClear.enabled)
                Picker("After", selection: $model.settings.autoClear.delay) {
                    Text("Only on sleep or lock").tag(0.0)
                    Text("30 seconds").tag(30.0)
                    Text("2 minutes").tag(120.0)
                    Text("10 minutes").tag(600.0)
                }
                .disabled(!model.settings.autoClear.enabled)
                Toggle("Also clear when the Mac sleeps or locks", isOn: $model.settings.autoClear.onSleepOrLock)
                    .disabled(!model.settings.autoClear.enabled)
                Text("History inside Mantle is kept; only the system clipboard is cleared.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Ignored Apps (bundle IDs)") {
                ForEach(model.settings.clipboardExcludedApps.sorted(), id: \.self) { id in
                    HStack {
                        Text(id).font(.system(.body, design: .monospaced))
                        Spacer()
                        Button { model.settings.clipboardExcludedApps.remove(id) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField("com.example.app", text: $drafts.ignoredAppDraft)
                    Button("Add") {
                        let id = drafts.ignoredAppDraft.trimmingCharacters(in: .whitespaces)
                        if !id.isEmpty { model.settings.clipboardExcludedApps.insert(id) }
                        drafts.ignoredAppDraft = ""
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Shortcuts

private struct ShortcutSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Enable global shortcuts", isOn: $model.settings.shortcutsEnabled)
                let conflicts = model.settings.conflictingShortcuts
                if !conflicts.isEmpty {
                    Text("Some actions share the same keys: \(conflicts.keys.map(\.displayString).joined(separator: ", ")). Only one of each will work.")
                        .font(.caption).foregroundStyle(.orange)
                }
                if !HotKeyCenter.shared.failed.isEmpty {
                    Text("macOS refused: \(HotKeyCenter.shared.failed.map(\.displayString).joined(separator: ", ")). Another app probably uses them.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Section("Actions") {
                ForEach(ShortcutAction.all, id: \.storageKey) { action in
                    HStack {
                        Text(action.title)
                        Spacer()
                        ShortcutRecorder(combo: Binding(
                            get: { model.settings.shortcuts[action.storageKey] },
                            set: { model.settings.shortcuts[action.storageKey] = $0 }))
                    }
                }
            }
            Section {
                Button("Restore Default Shortcuts") { model.settings.shortcuts = DefaultShortcuts.map }
            }
        }
        .formStyle(.grouped)
    }
}

/// Click, then press the new key combination. Escape cancels, Delete clears.
private struct ShortcutRecorder: View {
    @Binding var combo: KeyCombo?
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(recording ? "Press keys…" : (combo?.displayString ?? "None"))
                .monospaced()
                .frame(minWidth: 90)
        }
        .buttonStyle(.bordered)
        .tint(recording ? .accentColor : nil)
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        // Registered shortcuts grab their keys before this window sees them, so pressing one
        // ran its action instead of recording it. Pause them while recording.
        HotKeyCenter.shared.unregisterAll()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let code = UInt32(event.keyCode)
            if code == KeyCombo.Key.escape { stop(); return nil }
            if code == KeyCombo.Key.delete && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                combo = nil; stop(); return nil
            }
            var mods: KeyCombo.Modifiers = []
            let f = event.modifierFlags
            if f.contains(.control) { mods.insert(.control) }
            if f.contains(.option) { mods.insert(.option) }
            if f.contains(.shift) { mods.insert(.shift) }
            if f.contains(.command) { mods.insert(.command) }
            let new = KeyCombo(keyCode: code, modifiers: mods)
            if new.isValid { combo = new; stop() } else { NSSound.beep() }
            return nil
        }
    }

    private func stop() {
        let was = recording
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if was { AppModel.shared.registerShortcuts() }
    }
}

// MARK: Alerts

private struct AlertSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Alerts", isOn: Binding(
                    get: { model.settings.enabledFeatures.contains(.alerts) },
                    set: { on in
                        if on { model.settings.enabledFeatures.insert(.alerts) }
                        else { model.settings.enabledFeatures.remove(.alerts) }
                    }))
                if !Notifier.isAvailable {
                    Text("Notifications only work when Mantle runs as an installed app (not from `swift run`).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(model.settings.alertRules.indices, id: \.self) { i in
                Section(model.settings.alertRules[i].metric.title) {
                    Toggle("Notify me", isOn: $model.settings.alertRules[i].enabled)
                    let isTemp = model.settings.alertRules[i].metric == .temperature
                    Stepper(value: $model.settings.alertRules[i].threshold, in: isTemp ? 60...105 : 1...99, step: isTemp ? 1 : 5) {
                        Text(model.settings.alertRules[i].metric.firesBelow
                             ? "When at or below \(Int(model.settings.alertRules[i].threshold))%"
                             : "When at or above \(Int(model.settings.alertRules[i].threshold))\(isTemp ? "°C" : "%")")
                    }
                    Picker("For at least", selection: $model.settings.alertRules[i].sustain) {
                        Text("Immediately").tag(0.0)
                        Text("1 minute").tag(60.0)
                        Text("2 minutes").tag(120.0)
                        Text("5 minutes").tag(300.0)
                    }
                }
                .disabled(!model.settings.enabledFeatures.contains(.alerts))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Fans

private struct FanSettings: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var live = AppModel.shared.live

    var body: some View {
        Form {
            if model.fanHardware == .none {
                Section("Fans") {
                    Text(FanCopy.noFans).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Section {
                    FanProfilePicker()
                        .padding(.vertical, 4)
                    LabeledContent("Show speeds in") { FanUnitToggle() }
                    ForEach(model.fans) { fan in
                        FanRow(fan: fan).padding(.vertical, 2)
                    }
                    if model.fans.isEmpty {
                        Text(model.smcAvailable ? "Reading fans…" : "This Mac's fans can't be read.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Fan Control")
                } footer: {
                    Text("The same controls are on the Fans page in the panel. Changes apply right away.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Battery") {
                    Toggle("Let macOS run the fans on battery", isOn: $model.settings.fanPauseOnBattery)
                    Text("Moods hand the fans back to macOS while unplugged, so they never cost battery. Manual and Full blast still apply.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(model.fanHardware == .none ? "Helper" : "Fan Helper") {
                FanHelperCard()
            }
            if model.fanHardware != .none {
                Section("Safety") {
                    Text(FanCopy.safety).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        // Read fans live while this pane is on screen (counts like an open panel).
        .background(WindowVisibilityReader { model.panelAppeared($0, fromSettings: true) })
    }
}

/// Install, update, reconnect and remove the root fan helper, with the system password prompt.
private struct FanHelperCard: View {
    @EnvironmentObject private var model: AppModel

    private var running: Bool { model.fanHelperStatus.version != nil }

    var body: some View {
        HStack {
            Image(systemName: icon.symbol).foregroundStyle(icon.tint)
            Text(title)
            Spacer()
            if model.fanHelperBusy { ProgressView().controlSize(.small) }
            Button("Check Again") { model.refreshFanHelper() }.disabled(model.fanHelperBusy)
        }
        if let line = explanation {
            Text(line).font(.callout).foregroundStyle(.secondary)
        }
        if let err = model.fanHelperInstallError {
            Text(err).font(.callout).foregroundStyle(.red).textSelection(.enabled)
        }
        HStack {
            switch model.fanHelperStatus {
            case .notInstalled:
                Button("Install Fan Helper…") { model.installFanHelper() }
            case .installedButRefusing:
                Button("Reconnect Fan Helper…") { model.installFanHelper() }
            case .running:
                if model.fanHelperOutdated || model.fanHelperBehind { Button("Update Fan Helper…") { model.installFanHelper() } }
            }
            if model.fanHelperStatus != .notInstalled {
                Button("Uninstall…") { model.uninstallFanHelper() }
                    .controlSize(.small)
            }
        }
        .disabled(model.fanHelperBusy)
        Text("""
        Reading temperatures and fan speeds needs nothing extra. Changing fan speed (and switching Low \
        Power Mode) needs a small helper that runs as root. It asks for your password once. It only accepts speeds inside each \
        fan's own limits, holds every fan at full speed if a sensor reaches 98 °C, and hands control \
        back to macOS if Mantle quits or stops responding, or if temperatures can't be read.
        """)
        .font(.callout)
        if model.fanHelperStatus == .notInstalled {
            Text("Or from Terminal: sudo ./scripts/install-fan-helper.sh")
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    private var icon: (symbol: String, tint: Color) {
        switch model.fanHelperStatus {
        case .notInstalled: return ("xmark.circle", .red)
        case .installedButRefusing: return ("exclamationmark.triangle.fill", .orange)
        case .running: return (model.fanHelperOutdated ? "arrow.triangle.2.circlepath" : "checkmark.circle.fill",
                               model.fanHelperOutdated ? .orange : .green)
        }
    }

    private var title: String {
        switch model.fanHelperStatus {
        case .notInstalled: return "Not installed"
        case .installedButRefusing: return "Installed, but not connected to this Mantle"
        case .running: return model.fanHelperOutdated ? "Installed, needs an update" : "Installed and running"
        }
    }

    private var explanation: String? {
        switch model.fanHelperStatus {
        case .installedButRefusing:
            return "This copy of Mantle changed since the helper was installed, so it needs your OK again."
        case .running where model.fanHelperOutdated:
            return "A newer helper comes with this version of Mantle."
        case .running where model.fanHelperBehind:
            return "Fans work as they are. Update the helper so it keeps the fans at full speed when the chip passes 98 °C (the older one hands them to macOS, which runs them slowly), and to switch Low Power Mode."
        default:
            return nil
        }
    }
}

// MARK: Permissions

private struct PermissionSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var notificationsAllowed: Bool?
    /// Read when the pane draws. (macOS only updates it for Mantle after a relaunch.)
    private var screenGranted: Bool { CGPreflightScreenCaptureAccess() }

    var body: some View {
        Form {
            Section("Accessibility") {
                HStack {
                    Image(systemName: model.accessibilityGranted ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(model.accessibilityGranted ? .green : .red)
                    Text(model.accessibilityGranted ? "Granted" : "Not granted")
                    Spacer()
                    if model.accessibilityGranted {
                        Button("Open Settings") { AccessibilityPermission.openSettings() }
                    } else {
                        Button("Allow…") { model.repairPermission(.accessibility) }
                    }
                }
                Text("Used for window snapping, pasting from clipboard history, Hold ⌘Q to quit, trackpad controls and Lock Screen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Screen Recording") {
                HStack {
                    Image(systemName: screenGranted ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(screenGranted ? .green : .red)
                    Text(screenGranted ? "Granted" : "Not granted")
                    Spacer()
                    if screenGranted {
                        Button("Open Settings") { Permission.screenRecording.openSettings() }
                    } else {
                        Button("Allow…") { model.repairPermission(.screenRecording) }
                        Button("Relaunch") { model.relaunch() }
                    }
                }
                Text("Used for Screenshot, Copy Text and Scan QR. macOS applies it after Mantle relaunches.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Not working after an update?") {
                Text("macOS ties each permission to one exact copy of Mantle. After an update, System Settings can show Mantle switched on while macOS still refuses it. Reset clears Mantle's old entries; each feature then asks again.")
                    .font(.callout)
                Button("Reset Mantle's Permissions") { model.resetAllPermissions() }
            }
            Section("Automation") {
                Text("Dark Mode asks to control System Events, Empty Trash asks to control Finder. macOS shows the prompt the first time you use them.")
                    .font(.callout)
                Button("Open Automation Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            Section("Notifications") {
                HStack {
                    Image(systemName: notificationsAllowed == true ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(notificationsAllowed == true ? .green : .red)
                    Text(notificationsAllowed == true ? "Allowed" : notificationsAllowed == false ? "Not allowed" : "Checking…")
                    Spacer()
                    Button(notificationsAllowed == true ? "Open Settings" : "Allow…") { Notifier.requestOrOpenSettings() }
                }
                Text("Used for alerts (battery, CPU, disk) and the mic and camera notice.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { notificationsAllowed = await Notifier.isAllowed() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { notificationsAllowed = await Notifier.isAllowed() }
        }
    }
}

// MARK: Quit protection

/// Hold ⌘Q to quit, with a list of apps where ⌘Q stays instant.
private struct QuitProtectionSection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let candidates = self.candidates
        Section("Quit Protection") {
            Toggle("Hold ⌘Q to quit apps", isOn: $model.settings.quitHoldEnabled)
            LabeledContent("Hold for") {
                Slider(value: $model.settings.quitHoldDuration.snapped(to: 0.1, in: QuitHold.holdRange), in: QuitHold.holdRange)
                Text(String(format: "%.1f s", model.settings.quitHoldDuration)).monospacedDigit()
                    .frame(width: 50, alignment: .trailing)
            }
            .disabled(!model.settings.quitHoldEnabled)
            if model.settings.quitHoldEnabled && !model.accessibilityGranted {
                AccessibilityNeeded(text: "Needs Accessibility permission to see ⌘Q.")
            } else {
                Text("A quick ⌘Q shows a reminder instead of quitting. Keep holding until the ring fills.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(model.settings.quitHoldExcludedApps.sorted(), id: \.self) { id in
                HStack {
                    Text(appName(id))
                    Text(id).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { model.settings.quitHoldExcludedApps.remove(id) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help("Protect this app again")
                }
            }
            Menu("Let an app quit instantly…") {
                ForEach(candidates, id: \.self) { id in
                    Button(appName(id)) { model.settings.quitHoldExcludedApps.insert(id) }
                }
            }
            .disabled(!model.settings.quitHoldEnabled || candidates.isEmpty)
        }
    }

    /// Open apps that aren't already on the list.
    private var candidates: [String] {
        let ids = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleIdentifier)
            .filter { $0 != Bundle.main.bundleIdentifier && $0 != "com.apple.finder"
                && !model.settings.quitHoldExcludedApps.contains($0) }
        return Array(Set(ids)).sorted { appName($0).localizedCaseInsensitiveCompare(appName($1)) == .orderedAscending }
    }

    /// Looking a name up asks macOS about every open app, and this section redraws with each
    /// new reading: remember the answers.
    private static var names: [String: String] = [:]

    private func appName(_ id: String) -> String {
        if let known = Self.names[id] { return known }
        let name = lookUpName(id)
        Self.names[id] = name
        return name
    }

    private func lookUpName(_ id: String) -> String {
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == id }),
           let name = app.localizedName { return name }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return id
    }
}

// MARK: Permission warnings

/// An orange "needs Accessibility" line with the button that fixes it, so a warning is
/// never a dead end. The button shows macOS's prompt and opens the Accessibility pane
/// (clearing a stale entry from an older copy of Mantle first). The line disappears by
/// itself within a few seconds of the switch going on.
struct AccessibilityNeeded: View {
    @EnvironmentObject private var model: AppModel
    let text: String

    var body: some View {
        HStack {
            Label(text, systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.orange)
            Spacer()
            Button("Allow…") { model.repairPermission(.accessibility) }
                .controlSize(.small)
                .help("Opens System Settings › Privacy & Security › Accessibility")
        }
    }
}

/// A small button under a feature's permission note.
private struct AllowButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .controlSize(.small)
    }
}
