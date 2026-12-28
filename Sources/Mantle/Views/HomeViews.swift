import SwiftUI
import MantleCore
import MantleSystem

/// The pages you can open from a home screen.
enum PanelPage: String, Hashable, CaseIterable, Identifiable {
    case overview, system, activity, power, wifi, colors, timer, fans, clipboard, windows, notes, snippets, shelf, ports, cleanup, mixer, tools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .system: return "System"
        case .activity: return "Activity"
        case .power: return "Power & Battery"
        case .wifi: return "Wi-Fi"
        case .colors: return "Colors"
        case .timer: return "Timer"
        case .fans: return "Fans & Temperatures"
        case .clipboard: return "Clipboard"
        case .windows: return "Windows"
        case .notes: return "Notes"
        case .snippets: return "Snippets"
        case .shelf: return "File Shelf"
        case .ports: return "Ports"
        case .cleanup: return "Disk Cleanup"
        case .mixer: return "Volume Mixer"
        case .tools: return "More Tools"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2.fill"
        case .system: return "cpu"
        case .activity: return "chart.bar.xaxis"
        case .power: return "bolt.fill"
        case .wifi: return "wifi"
        case .colors: return "eyedropper"
        case .timer: return "timer"
        case .fans: return "fan"
        case .clipboard: return "doc.on.clipboard"
        case .windows: return "rectangle.split.2x1"
        case .notes: return "note.text"
        case .snippets: return "text.quote"
        case .shelf: return "tray.full"
        case .ports: return "server.rack"
        case .cleanup: return "internaldrive"
        case .mixer: return "slider.vertical.3"
        case .tools: return "wrench.and.screwdriver"
        }
    }

    /// The feature that has to be on for this page to exist.
    var feature: FeatureID? {
        switch self {
        case .overview, .tools, .snippets, .shelf, .ports, .cleanup, .mixer: return nil
        case .system, .activity, .power, .wifi: return .system
        case .colors: return .colorPicker
        case .timer: return .toggles
        case .fans: return .fans
        case .clipboard: return .clipboard
        case .windows: return .windows
        case .notes: return .scratchpad
        }
    }

    @ViewBuilder
    var content: some View {
        switch self {
        case .overview: EmptyView()
        case .system: SystemPage()
        case .activity: ActivityPage()
        case .power: PowerPage()
        case .wifi: WiFiPage()
        case .colors: ColorsPage()
        case .timer: TimerPage()
        case .fans: FansPage()
        case .clipboard: ClipboardPage(compactRows: false)
        case .windows: WindowsPage()
        case .notes: ScratchpadPage()
        case .snippets: SnippetsPage()
        case .shelf: ShelfPage()
        case .ports: PortsPage()
        case .cleanup: CleanupPage()
        case .mixer: MixerPage()
        case .tools: ToolsPage()
        }
    }
}

/// Short live summaries shared by all three home screens.
@MainActor
struct HomeFacts {
    let model: AppModel

    func on(_ f: FeatureID) -> Bool { model.settings.enabledFeatures.contains(f) }

    /// Whether a home widget shows: its feature is on, and fan moods only on Macs with fans.
    func shows(_ w: HomeWidget) -> Bool {
        guard w.feature.map(on) ?? true else { return false }
        if w == .fanMoods && model.fanHardware == .none { return false }
        return true
    }

    var keepAwakeSubtitle: String {
        guard model.keepAwakeActive else { return "Off" }
        if let left = model.keepAwakeRemaining { return "On · \(Format.countdown(seconds: left)) left" }
        return "On until you stop it"
    }

    func toggleKeepAwake() {
        if model.keepAwakeActive { model.stopKeepAwake() } else { model.startKeepAwake(.indefinite) }
    }

    var lastClip: String {
        if PreviewRenderer.isRendering { return "Last thing you copied" }
        guard let first = model.clipboard.items.first else { return "Nothing copied yet" }
        return first.preview.replacingOccurrences(of: "\n", with: " ")
    }

    var windowsSubtitle: String { model.accessibilityGranted ? "Snap the front window" : "Needs permission" }

    var noteSubtitle: String {
        if PreviewRenderer.isRendering { return "Your first line" }
        let text = model.scratchpad.selected.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let line = text.split(separator: "\n").first else { return "Empty" }
        return String(line)
    }

    var appsSubtitle: String {
        let n = model.runningApps.count
        return n == 0 ? "Quit apps, utilities" : "\(n) apps open"
    }

    var temperature: Double? { model.hottestCPU }
    var fanRPM: Double? { model.fans.isEmpty ? nil : model.fans.map(\.currentRPM).max() }
}

// MARK: - Control Center

/// Glass tiles laid out the way Control Center does it: features as pills beside live modules,
/// one-tap switches as a row of circles, details on tap. Editable like iOS: hold a tile (or
/// click the grid button by Settings) to make everything wiggle, then remove, add or drag.
struct ControlCenterHome: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var power = AppModel.shared.power
    @Environment(\.theme) private var theme
    @Environment(\.liquidLook) private var liquid
    var open: (PanelPage) -> Void
    private let gap: CGFloat = 10
    @State private var drag = HomeDragState()

    var body: some View {
        let f = HomeFacts(model: model)
        let shown = model.settings.controlCenterLayout.items.filter { w in f.shows(w) }
        let perRow = model.settings.showIconNames ? 4 : 6
        let rows = HomeLayout.controlCenterRows(for: shown, buttonsPerRow: perRow)
        // With more than one row of buttons they line up in a grid; a single row spreads out.
        let gridButtons = rows.filter { if case .tiles = $0 { return true } else { return false } }.count > 1
        VStack(spacing: gap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                rowView(row, f, gridButtons: gridButtons, perRow: perRow)
                    .liquidScrollEdge(liquid && !model.editingHome)
                    .zIndex(drag.dragging.map { row.widgets.contains($0) } == true ? 10 : 0)
            }
            if shown.isEmpty && !model.editingHome {
                Text("Nothing on Home. Click the grid button at the top to add controls.")
                    .font(theme.font(0.85)).foregroundStyle(QuietText())
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
            }
            if model.editingHome { HomeAddTray() }
        }
        .modifier(HomeEditing(drag: $drag))
        .onAppear { model.refreshRunningApps() }
    }

    // MARK: Layout

    private func editable<V: View>(_ w: HomeWidget, @ViewBuilder _ content: () -> V) -> some View {
        EditableWidget(widget: w, drag: drag) { content() }
    }

    @ViewBuilder
    private func rowView(_ row: HomeLayout.Row, _ f: HomeFacts, gridButtons: Bool, perRow: Int) -> some View {
        switch row {
        case .pillsBesideCard(let pills, let card):
            HStack(alignment: .top, spacing: gap) {
                if !pills.isEmpty {
                    VStack(spacing: gap) { ForEach(pills) { w in editable(w) { widget(w, f) } } }
                        .frame(maxWidth: .infinity)
                }
                editable(card) { widget(card, f) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .cardBesidePills(let card, let pills):
            HStack(alignment: .top, spacing: gap) {
                editable(card) { widget(card, f) }.frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: gap) { ForEach(pills) { w in editable(w) { widget(w, f) } } }
                    .frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .cards(let cards):
            HStack(alignment: .top, spacing: gap) {
                ForEach(cards) { w in editable(w) { widget(w, f) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .fixedSize(horizontal: false, vertical: true)
        case .pills(let pills):
            HStack(spacing: gap) {
                ForEach(pills) { w in editable(w) { widget(w, f) } }
                if pills.count == 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
            }
        case .wide(let w):
            editable(w) { widget(w, f) }
        case .tiles(let buttons):
            // Each button sits centered in an equal-width slot, edge to edge.
            HStack(spacing: 0) {
                ForEach(buttons) { w in editable(w) { roundButton(w).environment(\.iconName, model.settings.showIconNames ? w.title : nil) }.frame(maxWidth: .infinity) }
                if gridButtons {
                    ForEach(0..<(perRow - buttons.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
        }
    }

    @ViewBuilder
    private func widget(_ w: HomeWidget, _ f: HomeFacts) -> some View {
        switch w {
        case .keepAwake:
            FeaturePill(symbol: model.keepAwakeActive ? "cup.and.saucer.fill" : "cup.and.saucer",
                        title: "Keep Awake", subtitle: f.keepAwakeSubtitle, isOn: model.keepAwakeActive,
                        act: f.toggleKeepAwake, open: { open(.tools) })
        case .clipboard:
            FeaturePill(symbol: "doc.on.clipboard", title: "Clipboard", subtitle: f.lastClip, open: { open(.clipboard) })
        case .windows:
            FeaturePill(symbol: "rectangle.split.2x1", title: "Windows", subtitle: f.windowsSubtitle, open: { open(.windows) })
        case .notes:
            FeaturePill(symbol: "note.text", title: "Notes", subtitle: f.noteSubtitle, open: { open(.notes) })
        case .moreTools:
            FeaturePill(symbol: "square.grid.3x3", title: "More Tools", subtitle: f.appsSubtitle, open: { open(.tools) })
        case .system:
            InfoModule(title: "System", symbol: "cpu", open: { open(.system) }) { Live { systemGauges(f) } }
        case .fans:
            if model.fanHardware == .none {
                InfoModule(title: "Temperature", symbol: "thermometer.medium", open: { open(.fans) }) {
                    Live { bigNumber(f.temperature.map { "\(Int($0.rounded()))" } ?? "–", unit: "°C") }
                    Text("No fans").font(theme.font(0.78)).foregroundStyle(QuietText())
                }
            } else {
                InfoModule(title: "Fans", symbol: "fan", open: { open(.fans) }) {
                    Live { bigNumber(f.fanRPM.map { "\(Int($0))" } ?? "–", unit: "rpm") }
                    Text(model.settings.fanMode.name).font(theme.font(0.78)).foregroundStyle(QuietText())
                }
            }
        case .network:
            InfoModule(title: "Network", symbol: "network", open: { open(.system) }) {
                Live {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(Format.rate(model.network.inPerSecond), systemImage: "arrow.down")
                        Label(Format.rate(model.network.outPerSecond), systemImage: "arrow.up")
                            .foregroundStyle(QuietText())
                    }
                    .font(theme.font(0.85, weight: .medium)).monospacedDigit().lineLimit(1)
                }
            }
        case .nowPlaying: NowPlayingCard(controller: model.nowPlaying)
        case .sound: SoundRow()
        case .display: BrightnessRow()
        case .mixer: MixerRow(mixer: model.mixer) { open(.mixer) }
        case .fanMoods: FanMoodsRow { open(.fans) }
        default: roundButton(w)
        }
    }

    /// A one-tap action as a round Control Center button.
    @ViewBuilder
    private func roundButton(_ w: HomeWidget) -> some View {
        switch w {
        case .darkMode: quick(.toggleDarkMode)
        case .desktopIcons: quick(.toggleDesktopIcons)
        case .lock: quick(.lockScreen)
        case .sleepDisplay: quick(.sleepDisplay)
        case .colors: RoundButton(symbol: "eyedropper", help: "Pick a color") { model.pickColor() }
        case .cleanLink: RoundButton(symbol: "link", help: "Clean the link on the clipboard") { model.cleanClipboardLink() }
        case .timer:
            RoundButton(symbol: model.countdown.isActive ? "timer.circle.fill" : "timer", help: w.title,
                        isOn: model.countdown.isActive) { open(.timer) }
        case .quitApps: RoundButton(symbol: w.symbol, help: w.title) { open(.tools) }
        case .activity: RoundButton(symbol: w.symbol, help: w.title) { open(.activity) }
        case .screenshot: RoundButton(symbol: w.symbol, help: w.title) { model.capture(.screenshot) }
        case .copyText: RoundButton(symbol: w.symbol, help: w.title) { model.capture(.text) }
        case .scanQR: RoundButton(symbol: w.symbol, help: w.title) { model.capture(.qr) }
        case .snippets: RoundButton(symbol: w.symbol, help: w.title) { open(.snippets) }
        case .ports: RoundButton(symbol: w.symbol, help: w.title) { open(.ports) }
        case .cleanup: RoundButton(symbol: w.symbol, help: w.title) { open(.cleanup) }
        case .shelf:
            // Files can be dropped right on the button, without opening the shelf.
            let n = model.shelf.items.count
            RoundButton(symbol: n > 0 ? "tray.full.fill" : "tray", help: n > 0 ? "File shelf (\(n))" : w.title,
                        isOn: n > 0) { open(.shelf) }
                .modifier(ShelfDrop(targeted: .constant(false)))
        case .speedTest:
            // Opens the System page, where the test shows its progress and results.
            RoundButton(symbol: w.symbol, help: w.title) {
                model.net.startSpeedTest()
                open(.system)
            }
        case .ejectDisks: RoundButton(symbol: w.symbol, help: "Eject all disks") { model.net.ejectAll() }
        case .power: RoundButton(symbol: w.symbol, help: "Power & Battery") { open(.power) }
        case .lowPower:
            RoundButton(symbol: w.symbol, help: "Low Power Mode", isOn: power.lowPowerOn) { power.setLowPower(!power.lowPowerOn) }
        case .wifi: RoundButton(symbol: w.symbol, help: "Wi-Fi signal") { open(.wifi) }
        case .cleanKeyboard: RoundButton(symbol: w.symbol, help: "Clean the keyboard") { CleanModeController.shared.start() }
        default: RoundButton(symbol: w.symbol, help: w.title) {}
        }
    }

    private func quick(_ a: QuickAction) -> some View {
        RoundButton(symbol: a.symbol, help: a.title, isOn: a.isToggle && model.isOn(a)) { model.run(a) }
    }

    private func bigNumber(_ value: String, unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(theme.font(1.5, weight: .semibold)).monospacedDigit()
            Text(unit).font(theme.font(0.8)).foregroundStyle(QuietText())
        }
    }

    private func systemGauges(_ f: HomeFacts) -> some View {
        let cols = [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)]
        return LazyVGrid(columns: cols, spacing: 8) {
            MiniGauge(fraction: model.cpu.total, value: Format.percent(model.cpu.total), label: "CPU")
            MiniGauge(fraction: model.memory?.usedFraction ?? 0,
                      value: model.memory.map { Format.percent($0.usedFraction) } ?? "–", label: "Memory",
                      tint: (model.memory?.usedFraction ?? 0) > 0.85 ? .orange : nil)
            MiniGauge(fraction: (f.temperature ?? 0) / 100, value: f.temperature.map(Format.celsius) ?? "–",
                      label: "CPU temp", tint: (f.temperature ?? 0) >= 85 ? .red : nil)
            if let b = model.battery {
                MiniGauge(fraction: Double(b.percent) / 100, value: "\(b.percent)%",
                          label: b.isCharging ? "Charging" : "Battery",
                          tint: b.percent <= 15 && !b.isPluggedIn ? .red : .green)
            } else if let d = model.disk {
                MiniGauge(fraction: d.usedFraction, value: Format.percent(d.usedFraction), label: "Disk")
            }
        }
    }
}

// MARK: - Island

/// Black and compact, like a Dynamic Island: a row of tabs and one page at a time.
struct IslandHome: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @Binding var tab: PanelPage

    var body: some View {
        VStack(spacing: 10) {
            tabs
            if tab == .overview {
                overview
                    .transition(.opacity)
            } else {
                tab.content
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.2), value: tab)
    }

    private var tabs: some View {
        let f = HomeFacts(model: model)
        let pages = PanelPage.allCases.filter { $0.feature.map(f.on) ?? true }
        let crowded = pages.count > 11
        return HStack(spacing: crowded ? 1 : 4) {
            ForEach(pages) { p in
                Button { tab = p } label: {
                    Image(systemName: p.symbol)
                        .font(.system(size: crowded ? 11 : 13, weight: .semibold))
                        .foregroundStyle(tab == p ? .white : .secondary)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(Capsule().fill(tab == p ? theme.accentColor : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .help(p.title)
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.white.opacity(0.08)))
    }

    private var overview: some View {
        let f = HomeFacts(model: model)
        return VStack(spacing: 8) {
            Live {
                HStack(spacing: 6) {
                    stat("CPU", Format.percent(model.cpu.total))
                    stat("Memory", model.memory.map { Format.percent($0.usedFraction) } ?? "–")
                    stat("Temp", f.temperature.map(Format.celsius) ?? "–")
                    if let b = model.battery { stat(b.isCharging ? "Charging" : "Battery", "\(b.percent)%") }
                }
            }
            if f.on(.keepAwake) {
                FeaturePill(symbol: model.keepAwakeActive ? "cup.and.saucer.fill" : "cup.and.saucer",
                            title: "Keep Awake", subtitle: f.keepAwakeSubtitle, isOn: model.keepAwakeActive,
                            height: 50, act: f.toggleKeepAwake, open: { tab = .tools })
            }
            if f.on(.clipboard) {
                VStack(spacing: 4) {
                    ForEach(Array(model.clipboard.items.prefix(3).enumerated()), id: \.element.id) { i, item in
                        Button { model.copyClip(item, paste: false) } label: {
                            HStack {
                                Image(systemName: "doc.on.doc").foregroundStyle(QuietText())
                                Text(PreviewRenderer.isRendering ? "Copied item \(i + 1)"
                                     : item.preview.replacingOccurrences(of: "\n", with: " ")).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(theme.font(0.85))
                            .padding(.horizontal, 12).frame(height: 32)
                            .tileSurface(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                        .help("Copy again")
                    }
                }
            }
            if f.on(.toggles) {
                HStack {
                    ForEach([QuickAction.toggleDarkMode, .toggleDesktopIcons, .lockScreen, .sleepDisplay]) { a in
                        RoundButton(symbol: a.symbol, help: a.title, isOn: a.isToggle && model.isOn(a), size: 44) { model.run(a) }
                        if a != .sleepDisplay { Spacer(minLength: 0) }
                    }
                }
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(theme.font(1.15, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(theme.font(0.72)).foregroundStyle(QuietText())
        }
        .frame(maxWidth: .infinity).padding(.vertical, 9)
        .tileSurface(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Classic list

/// A grouped list like System Settings: status first, then features, then switches.
struct ClassicHome: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var power = AppModel.shared.power
    @Environment(\.theme) private var theme
    var open: (PanelPage) -> Void

    var body: some View {
        let f = HomeFacts(model: model)
        VStack(alignment: .leading, spacing: 14) {
            if f.on(.system) {
                group("Status") {
                    Live {
                        VStack(spacing: 0) {
                            row("cpu", .blue, "Processor", Format.percent(model.cpu.total)) { open(.system) }
                            if let m = model.memory {
                                row("memorychip", .green, "Memory", "\(Format.memory(m.used)) of \(Format.memory(m.total))") { open(.system) }
                            }
                            if let b = model.battery {
                                row(b.isCharging ? "battery.100.bolt" : "battery.75", .green, "Battery", "\(b.percent)%") { open(.system) }
                            }
                            if f.on(.fans) {
                                row("thermometer.medium", .orange, "Temperature", f.temperature.map(Format.celsius) ?? "–") { open(.fans) }
                            }
                        }
                    }
                    row("bolt.fill", .yellow, "Power", power.thermal.isThrottling ? "Hot, slowed down" : "Details") { open(.power) }
                    row("wifi", .blue, "Wi-Fi", "Signal") { open(.wifi) }
                }
            }
            group("Features") {
                if f.on(.clipboard) { row("doc.on.clipboard", .purple, "Clipboard", f.lastClip) { open(.clipboard) } }
                if f.on(.windows) { row("rectangle.split.2x1", .indigo, "Windows", f.windowsSubtitle) { open(.windows) } }
                if f.on(.scratchpad) { row("note.text", .yellow, "Notes", f.noteSubtitle) { open(.notes) } }
                if f.on(.fans) && model.fanHardware != .none {
                    Live { row("fan", .teal, "Fans", f.fanRPM.map { "\(Int($0)) rpm" } ?? "–") { open(.fans) } }
                }
                row("square.grid.3x3", .gray, "More Tools", f.appsSubtitle) { open(.tools) }
            }
            if f.on(.keepAwake) || f.on(.toggles) || f.on(.system) {
                group("Switches") {
                    if f.on(.keepAwake) {
                        switchRow("cup.and.saucer", .brown, "Keep Awake", isOn: model.keepAwakeActive) { _ in f.toggleKeepAwake() }
                    }
                    if f.on(.system) {
                        switchRow("leaf.fill", .green, "Low Power Mode", isOn: power.lowPowerOn) { power.setLowPower($0) }
                    }
                    if f.on(.toggles) {
                        ForEach([QuickAction.toggleDarkMode, .toggleDesktopIcons, .toggleHiddenFiles]) { a in
                            switchRow(a.symbol, .gray, a.title, isOn: model.isOn(a)) { _ in model.run(a) }
                        }
                    }
                }
            }
        }
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(theme.font(0.8, weight: .semibold)).foregroundStyle(QuietText()).padding(.leading, 8)
            VStack(spacing: 0) { rows() }
                .padding(.vertical, 2)
                .tileSurface(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func icon(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.gradient))
    }

    private func row(_ symbol: String, _ color: Color, _ title: String, _ value: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                icon(symbol, color)
                Text(title)
                Spacer(minLength: 8)
                Text(value).foregroundStyle(QuietText()).lineLimit(1).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10).frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
    }

    private func switchRow(_ symbol: String, _ color: Color, _ title: String, isOn: Bool,
                           set: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 10) {
            icon(symbol, color)
            Text(title)
            Spacer()
            if PreviewRenderer.isRendering {
                // Offscreen renders can't draw AppKit switches; draw a look-alike.
                Capsule().fill(isOn ? theme.accentColor : Color.primary.opacity(0.2))
                    .frame(width: 32, height: 18)
                    .overlay(alignment: isOn ? .trailing : .leading) { Circle().fill(.white).padding(2) }
            } else {
                Toggle("", isOn: Binding(get: { isOn }, set: set)).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
        }
        .padding(.horizontal, 10).frame(height: 36)
    }
}

/// List rows highlight while pressed, like a macOS list.
private struct RowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(configuration.isPressed ? 0.1 : 0)).padding(.horizontal, 3))
    }
}

// MARK: - Glass list (Control Center's look, the list's clarity)

/// The everyday layout, read top to bottom by how often you reach for things:
///  1. the two features you toggle or reach for most, next to the Mac's vitals;
///  2. window snapping (the three you use most, the rest one tap away);
///  3. one-tap tools, then system switches;
///  4. the fan, then battery and the panel's own controls at the very bottom.
/// White tiles on light glass in light mode, smoked tiles in dark mode, following the Mac.
struct GlassListHome: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var power = AppModel.shared.power
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.nativeLook) private var nativeLook
    @Environment(\.frostedLight) private var frostedLight
    @Environment(\.liquidLook) private var liquid
    var open: (PanelPage) -> Void
    private var gap: CGFloat { liquid ? LiquidTuning.gap : 10 }
    @State private var drag = HomeDragState()

    var body: some View {
        let f = HomeFacts(model: model)
        let shown = model.settings.homeLayout.items.filter { w in f.shows(w) }
        VStack(spacing: gap) {
            ForEach(Array(HomeLayout.rows(for: shown).enumerated()), id: \.offset) { _, row in
                rowView(row, f).zIndex(drag.dragging.map { row.widgets.contains($0) } == true ? 10 : 0)
                    .liquidScrollEdge(liquid && !model.editingHome)
            }
            if model.editingHome { HomeAddTray() }
            if liquid { liquidFooter } else { footer }
        }
        .frame(width: liquid ? LiquidTuning.homeWidth : nil)
        .modifier(HomeEditing(drag: $drag))
    }

    // MARK: Layout

    @ViewBuilder
    private func rowView(_ row: HomeLayout.Row, _ f: HomeFacts) -> some View {
        switch row {
        case .pillsBesideCard(let pills, let card):
            HStack(alignment: .top, spacing: gap) {
                if !pills.isEmpty {
                    // The pills share the card's height evenly, so there's no gap under them.
                    VStack(spacing: gap) { ForEach(pills) { w in editable(w) { widget(w, f) }.frame(maxHeight: .infinity) } }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                editable(card) { widget(card, f) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .cardBesidePills(let card, let pills):
            HStack(alignment: .top, spacing: gap) {
                editable(card) { widget(card, f) }.frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: gap) { ForEach(pills) { w in editable(w) { widget(w, f) }.frame(maxHeight: .infinity) } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .pills(let pills):
            HStack(spacing: gap) {
                ForEach(pills) { w in editable(w) { widget(w, f) } }
                if pills.count == 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
            }
            .fixedSize(horizontal: false, vertical: true)
        case .cards(let cards):
            HStack(alignment: .top, spacing: gap) {
                ForEach(cards) { w in editable(w) { widget(w, f) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .fixedSize(horizontal: false, vertical: true)
        case .wide(let w):
            editable(w) { widget(w, f) }
        case .tiles(let tiles):
            HStack(spacing: gap) {
                ForEach(tiles) { w in editable(w) { widget(w, f) } }
                // Short rows keep quarter-width tiles instead of stretching.
                ForEach(0..<(4 - tiles.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
            }
        }
    }

    @ViewBuilder
    private func widget(_ w: HomeWidget, _ f: HomeFacts) -> some View {
        switch w {
        case .keepAwake:
            pill(model.keepAwakeActive ? "cup.and.saucer.fill" : "cup.and.saucer", "Keep Awake",
                 f.keepAwakeSubtitle, isOn: model.keepAwakeActive, act: f.toggleKeepAwake, open: { open(.tools) })
        case .clipboard:
            pill("doc.on.clipboard", "Clipboard", f.lastClip, isOn: false, act: nil, open: { open(.clipboard) })
        case .system: systemCard(f)
        case .windows: windowsRow
        case .fans: fanCard(f)
        case .nowPlaying: NowPlayingCard(controller: model.nowPlaying)
        case .sound: SoundRow()
        case .display: BrightnessRow()
        case .mixer: MixerRow(mixer: model.mixer) { open(.mixer) }
        case .fanMoods: FanMoodsRow { open(.fans) }
        default: tile(w)
        }
    }

    private func tile(_ w: HomeWidget) -> some View {
        let t: Tool
        switch w {
        case .colors: t = Tool(w.symbol, w.title) { open(.colors) }
        case .notes: t = Tool(w.symbol, w.title) { open(.notes) }
        case .timer:
            t = Tool(model.countdown.isActive ? "timer.circle.fill" : "timer", w.title,
                     isOn: model.countdown.isActive) { open(.timer) }
        case .quitApps: t = Tool(w.symbol, w.title) { open(.tools) }
        case .cleanLink: t = Tool(w.symbol, w.title) { model.cleanClipboardLink() }
        case .darkMode: t = Tool(QuickAction.toggleDarkMode.symbol, w.title, isOn: model.isOn(.toggleDarkMode)) { model.run(.toggleDarkMode) }
        case .desktopIcons: t = Tool(w.symbol, w.title, isOn: model.isOn(.toggleDesktopIcons)) { model.run(.toggleDesktopIcons) }
        case .lock: t = Tool(w.symbol, w.title) { model.run(.lockScreen) }
        case .sleepDisplay: t = Tool(w.symbol, w.title) { model.run(.sleepDisplay) }
        case .activity: t = Tool(w.symbol, w.title) { open(.activity) }
        case .screenshot: t = Tool(w.symbol, w.title) { model.capture(.screenshot) }
        case .copyText: t = Tool(w.symbol, w.title) { model.capture(.text) }
        case .scanQR: t = Tool(w.symbol, w.title) { model.capture(.qr) }
        case .snippets: t = Tool(w.symbol, w.title) { open(.snippets) }
        case .ports: t = Tool(w.symbol, w.title) { open(.ports) }
        case .cleanup: t = Tool(w.symbol, w.title) { open(.cleanup) }
        case .power: t = Tool(w.symbol, w.title) { open(.power) }
        case .lowPower: t = Tool(w.symbol, w.title, isOn: power.lowPowerOn) { power.setLowPower(!power.lowPowerOn) }
        case .wifi: t = Tool(w.symbol, w.title) { open(.wifi) }
        case .cleanKeyboard: t = Tool(w.symbol, w.title) { CleanModeController.shared.start() }
        case .shelf:
            // Files can be dropped right on the tile, without opening the shelf.
            let n = model.shelf.items.count
            return AnyView(tileButton(Tool(n > 0 ? "tray.full.fill" : "tray", n > 0 ? "Shelf (\(n))" : w.title,
                                           isOn: n > 0) { open(.shelf) }, live: nil)
                .modifier(ShelfDrop(targeted: .constant(false))))
        case .speedTest:
            // Opens the System page, where the test shows its progress and results.
            return AnyView(tileButton(Tool(w.symbol, w.title) {
                model.net.startSpeedTest()
                open(.system)
            }, live: liquid && !model.net.isTesting && model.net.lastResult == nil ? nil : AnyView(NetTileLabel(net: model.net, kind: .speed))))
        case .ejectDisks:
            return AnyView(tileButton(Tool(w.symbol, w.title) { model.net.ejectAll() },
                                      live: liquid && !model.net.ejecting ? nil : AnyView(NetTileLabel(net: model.net, kind: .eject))))
        default: t = Tool(w.symbol, w.title) {}
        }
        return AnyView(tileButton(t, live: w == .timer && (!liquid || model.countdown.isActive) ? AnyView(TimerTileLabel()) : nil))
    }

    // MARK: Editing

    private func editable<V: View>(_ w: HomeWidget, @ViewBuilder _ content: () -> V) -> some View {
        EditableWidget(widget: w, drag: drag) { content() }
    }

    // MARK: Pieces

    private struct Tool: Identifiable {
        let symbol: String, title: String
        var isOn = false
        let action: () -> Void
        var id: String { title }
        init(_ symbol: String, _ title: String, isOn: Bool = false, action: @escaping () -> Void) {
            self.symbol = symbol; self.title = title; self.isOn = isOn; self.action = action
        }
    }

    private var accent: Color { theme.accentColor }

    /// Round glyph: accent with a white symbol when on, otherwise a plain disc with an accent symbol.
    @ViewBuilder
    private func glyph(_ symbol: String, isOn: Bool, size: CGFloat = 38) -> some View {
        if nativeLook {
            // Control Center: off is a frosted disc with a white symbol; on is solid white
            // with the symbol in the accent color.
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(isOn ? accent : Color.white)
                .frame(width: size, height: size)
                .background(Circle().fill(isOn ? Color.white : Color.white.opacity(0.16)))
                .contentTransition(.symbolEffect(.replace))
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isOn)
        } else {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(isOn ? Color.white : accent)
                .frame(width: size, height: size)
                .background(Circle().fill(isOn ? accent : (scheme == .dark ? Color.white.opacity(0.12) : Color.white)))
                .overlay(Circle().stroke(Color.primary.opacity(isOn || scheme == .dark ? 0 : (frostedLight ? 0.1 : 0.06)), lineWidth: 0.5))
                // On white frosted glass a white disc needs a hint of depth to stand out.
                .shadow(color: .black.opacity(frostedLight && scheme == .light ? 0.08 : 0), radius: 3, y: 1)
                .contentTransition(.symbolEffect(.replace))
        }
    }

    private func pill(_ symbol: String, _ title: String, _ subtitle: String, isOn: Bool,
                      act: (() -> Void)?, open: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: liquid ? 32 : 31, style: .continuous) // a capsule at its usual 62 pt; stays rounded when stretched
        return HStack(spacing: liquid ? 8 : 10) {
            if let act {
                Button(action: act) { glyph(symbol, isOn: isOn, size: liquid ? 36 : 38) }.buttonStyle(PressStyle()).help(title)
            } else {
                glyph(symbol, isOn: isOn, size: liquid ? 36 : 38)
            }
            Button(action: open) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(theme.font(1.0, weight: .semibold)).lineLimit(1)
                        .minimumScaleFactor(liquid ? 0.85 : 1)
                    Text(subtitle).font(theme.font(0.85)).foregroundStyle(QuietText()).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        }
        .padding(.leading, liquid ? 14 : 10).padding(.trailing, liquid ? 10 : 14)
        .frame(minHeight: liquid ? LiquidTuning.cell : 62, maxHeight: .infinity)
        .modifier(HoverChevron())
        .glassTile(shape)
    }

    /// Each line opens the apps behind that number; the title opens the full System page.
    private func systemCard(_ f: HomeFacts) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open(.system) } label: {
                HStack {
                    Text("System").font(theme.font(1.0, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("System details")
            Live {
                VStack(alignment: .leading, spacing: 6) {
                    meterButton("CPU", Format.percent(model.cpu.total), model.cpu.total, .cpu)
                    if let m = model.memory {
                        meterButton("Memory", Format.memory(m.used), m.usedFraction, .memory)
                    }
                    if let g = model.gpu {
                        meterButton("GPU", Format.percent(g), g, .gpu)
                    }
                    if let t = f.temperature {
                        Button { open(.fans) } label: {
                            meter("CPU temp", Format.celsius(t) + "C", t / 100, tint: t >= 85 ? .red : nil).contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle()).help("Temperatures and fans")
                    }
                }
            }
            // Only when it matters: macOS is warm or slowing the Mac down.
            if power.thermal != .nominal {
                Button { open(.power) } label: { ThermalBadge(level: power.thermal) }
                    .buttonStyle(PressStyle()).help(power.thermal.detail)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: liquid ? 2 * LiquidTuning.cell + gap : nil, maxHeight: .infinity, alignment: .topLeading)
        .glassTile(RoundedRectangle(cornerRadius: liquid ? 32 : 24, style: .continuous))
    }

    private func meterButton(_ label: String, _ value: String, _ fraction: Double, _ ranking: ProcessRanking) -> some View {
        Button {
            model.activityRanking = ranking
            open(.activity)
        } label: {
            meter(label, value, fraction).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help("See which apps use the \(label == "Memory" ? "memory" : label)")
    }

    private func meter(_ label: String, _ value: String, _ fraction: Double, tint: Color? = nil) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(label).font(theme.font(0.85))
                Spacer()
                Text(value).font(theme.font(0.85, weight: .semibold)).monospacedDigit()
            }
            bar(fraction, tint: tint)
        }
    }

    private func bar(_ fraction: Double, tint: Color? = nil) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(tint ?? Color.primary.opacity(0.85))
                    .frame(width: max(5, g.size.width * min(1, max(0, fraction.isFinite ? fraction : 0))))
            }
        }
        .frame(height: 5)
    }

    /// The three snaps people use most, plus the full set one tap away.
    private var windowsRow: some View {
        HStack(spacing: gap) {
            ForEach([SnapAction.leftHalf, .rightHalf, .maximize]) { a in
                Button { model.snap(a) } label: {
                    Image(systemName: a.symbol).font(.system(size: liquid ? 20 : 17, weight: .semibold))
                        .frame(width: liquid ? LiquidTuning.cell : 58, height: liquid ? LiquidTuning.cell : 58)
                        .glassTile(Circle())
                        .contentShape(Circle())
                        .iconName(iconName(a.title), width: LiquidTuning.cell + 10)
                }
                .buttonStyle(PressStyle())
                .help(a.title)
            }
            Button { open(.windows) } label: {
                Group {
                    if liquid { Image(systemName: "rectangle.3.group").font(.system(size: 20, weight: .semibold)) }
                    else { Text("More layouts").font(theme.font(1.0, weight: .semibold)) }
                }
                    .frame(maxWidth: .infinity).frame(height: liquid ? LiquidTuning.cell : 58)
                    .glassTile(Capsule(style: .continuous))
                    .contentShape(Capsule())
                    .iconName(iconName("More layouts"), width: LiquidTuning.cell + 10)
            }
            .buttonStyle(PressStyle())
            .help("More layouts")
        }
    }

    @ViewBuilder
    private func tileButton(_ t: Tool, live: AnyView? = nil) -> some View {
        if liquid { roundTile(t, live: live) } else { labeledTile(t, live: live) }
    }

    /// Names under the round icons, if the person turned them on.
    private func iconName(_ name: String) -> String? { liquid && model.settings.showIconNames ? name : nil }

    /// Control Center's one-tap control: a circle with a symbol. Its name shows on hover, or
    /// under it with "Names under icons" on; a caption appears only while there is something to report (a countdown, a speed).
    private func roundTile(_ t: Tool, live: AnyView?) -> some View {
        let ink = t.isOn ? accent : Color.white
        return Button(action: t.action) {
            VStack(spacing: 2) {
                Image(systemName: t.symbol).font(.system(size: live == nil ? 21 : 17, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                if let live { live.scaleEffect(0.85) }
            }
            .foregroundStyle(ink)
            .frame(width: LiquidTuning.cell, height: LiquidTuning.cell)
            .glassTile(Circle(), highlighted: t.isOn)
            .contentShape(Circle())
            .iconName(iconName(t.title), width: LiquidTuning.cell + 10)
        }
        .buttonStyle(PressStyle())
        .frame(maxWidth: .infinity)
        .help(t.title)
        .accessibilityLabel(t.title)
    }

    private func labeledTile(_ t: Tool, live: AnyView? = nil) -> some View {
        Button(action: t.action) {
            VStack(spacing: 6) {
                Image(systemName: t.symbol).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(t.isOn ? accent : Color.primary)
                    .contentTransition(.symbolEffect(.replace))
                if let live {
                    // The live countdown sits on the same white tile: dark text there too.
                    live.foregroundStyle(nativeLook && t.isOn ? Color.black.opacity(0.85) : Color.primary)
                } else {
                    Text(t.title).font(theme.font(0.8)).lineLimit(1).minimumScaleFactor(0.75)
                        // On a white (on) tile the label turns dark, like Control Center.
                        .foregroundStyle(nativeLook && t.isOn ? Color.black.opacity(0.85) : Color.primary)
                }
            }
            .frame(maxWidth: .infinity).frame(height: 64)
            .glassTile(RoundedRectangle(cornerRadius: 20, style: .continuous), highlighted: t.isOn)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(t.title)
    }

    @ViewBuilder
    private func fanCard(_ f: HomeFacts) -> some View {
        if model.fanHardware == .none {
            // No fans on this Mac: the card shows how warm the chip is instead.
            Button { open(.fans) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "thermometer.medium").font(.system(size: 15)).foregroundStyle(QuietText())
                    Text("Temperature").font(theme.font(1.0, weight: .semibold))
                    Spacer()
                    Live {
                        Text(f.temperature.map(Format.celsius) ?? "–").font(theme.font(0.9))
                            .foregroundStyle(QuietText()).monospacedDigit()
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .glassTile(RoundedRectangle(cornerRadius: 24, style: .continuous))
        } else {
            fanControlCard(f)
        }
    }

    private func fanControlCard(_ f: HomeFacts) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { open(.fans) } label: {
                    Text("Fan").font(theme.font(1.0, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Menu {
                    let current = model.settings.fanMode.profile
                    ForEach(FanMode.Profile.picker.filter { $0 != .manual }) { p in
                        Button { model.setFanProfile(p) } label: {
                            if p == current { Label(p.title, systemImage: "checkmark") } else { Text(p.title) }
                        }
                    }
                    Divider()
                    Button(current == .manual ? "Manual (open Fans page)…" : "Manual…") { open(.fans) }
                    Button("Fan details…") { open(.fans) }
                } label: {
                    // A chevron so the pill reads as a menu (it was easy to miss without one).
                    HStack(spacing: 4) {
                        Text(fanModeName).font(theme.font(0.85, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(QuietText())
                    }
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
                .help(model.fanHelperVersion == nil ? "Changing fan speed needs the fan helper" : "Fan mode")
            }
            Live {
                let fan = model.fans.max { $0.currentRPM < $1.currentRPM }
                HStack(spacing: 10) {
                    Image(systemName: "fan").font(.system(size: 13)).foregroundStyle(QuietText())
                    bar(fan?.fraction ?? 0, tint: liquid ? nil : accent)
                    Text(fan.flatMap { $0.currentRPM.isFinite ? "\(Int($0.currentRPM)) rpm" : nil } ?? "–").font(theme.font(0.85))
                        .foregroundStyle(QuietText()).monospacedDigit()
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .glassTile(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    /// Control Center's "Edit Controls" capsule in the middle, with Settings and Quit beside it.
    private var liquidFooter: some View {
        VStack(spacing: 10) {
            UpdatePill()
            HStack(alignment: .top, spacing: 10) {
                Button { SettingsWindowController.shared.show() } label: { smallGlyph("gearshape.fill").iconName(iconName("Settings"), width: 52) }
                    .buttonStyle(PressStyle()).help("Settings")
                Spacer(minLength: 0)
                Button { model.editingHome.toggle() } label: {
                    Text(model.editingHome ? "Done" : "Edit Controls").font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 12).frame(height: 26)
                        .glassTile(Capsule(style: .continuous))
                }
                .buttonStyle(PressStyle())
                .keyboardShortcut(model.editingHome ? .defaultAction : nil)
                .help(model.editingHome ? "Done editing" : "Add, remove and move controls")
                Spacer(minLength: 0)
                Button { NSApp.terminate(nil) } label: { smallGlyph("power").iconName(iconName("Quit"), width: 52) }
                    .buttonStyle(PressStyle()).help("Quit Mantle")
            }
        }
        .foregroundStyle(.white)
        .padding(.bottom, 4)
    }

    private func smallGlyph(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 11, weight: .bold))
            .frame(width: 26, height: 26)
            .glassTile(Circle())
            .contentShape(Circle())
    }

    private var fanModeName: String { model.settings.fanMode.name }

    /// Battery on the left; the panel's own controls bottom right, out of the way.
    private var footer: some View {
        HStack(spacing: 16) {
            Live {
                if let b = model.battery {
                    Text(batteryText(b)).font(theme.font(0.88)).foregroundStyle(QuietText()).monospacedDigit()
                }
            }
            UpdatePill()
            Spacer()
            if model.editingHome {
                Button { model.editingHome = false } label: {
                    Text("Done").font(theme.font(0.9, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 5)
                        .background(Capsule().fill(accent))
                }
                .buttonStyle(PressStyle())
                .keyboardShortcut(.defaultAction)
            } else {
                Button { model.editingHome = true } label: {
                    Image(systemName: "square.grid.2x2").font(.system(size: 14, weight: .medium))
                }
                .buttonStyle(PressStyle()).help("Edit Home: add, remove and move widgets")
            }
            Button { SettingsWindowController.shared.show() } label: {
                Image(systemName: "gearshape").font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(PressStyle()).help("Settings")
            Button { NSApp.terminate(nil) } label: {
                Image(systemName: "power").font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(PressStyle()).help("Quit Mantle")
        }
        .foregroundStyle(QuietText())
        .padding(.horizontal, 6).padding(.top, 2)
    }

    private func batteryText(_ b: BatteryInfo) -> String {
        var s = "Battery \(b.percent)%"
        if b.isCharging { s += " · Charging" }
        else if !b.isPluggedIn, let m = b.minutesRemaining { s += " · \(Format.duration(minutes: m))" }
        else if b.isPluggedIn { s += " · Plugged in" }
        return s
    }
}

extension View {
    /// Control Center module: near-white on light glass, smoked on dark glass.
    func glassTile<S: Shape>(_ shape: S, highlighted: Bool = false) -> some View {
        modifier(GlassTile(shape: shape, highlighted: highlighted))
    }
}

private struct GlassTile<S: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.theme) private var theme
    @Environment(\.nativeLook) private var native
    let shape: S
    let highlighted: Bool

    @Environment(\.frostedLight) private var frosted
    @Environment(\.liquidLook) private var liquid

    func body(content: Content) -> some View {
        if liquid { content.modifier(LiquidTile(shape: shape, highlighted: highlighted)) }
        else if native { nativeBody(content) } else if frosted && scheme == .light { frostedBody(content) } else { classicBody(content) }
    }

    /// Glass List on light frosted glass: a milky module with a glossy top sheen, a rim lit
    /// at the top-left that falls to a faint dark edge at the bottom-right, and a soft drop
    /// shadow, so each module reads as a raised piece of glass on the white panel.
    private func frostedBody(_ content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(Color.white.opacity(highlighted ? 0.8 : 0.5))
                    shape.fill(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0)],
                                              startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.55)))
                }
                .shadow(color: .black.opacity(0.10), radius: 5, y: 2)
            }
            .overlay(shape.stroke(LinearGradient(stops: [
                .init(color: .white, location: 0),
                .init(color: .white.opacity(0.35), location: 0.5),
                .init(color: .black.opacity(0.14), location: 1),
            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: highlighted)
    }

    /// Control Center module: a faint frosted layer and a bright rim that catches the light
    /// on the top-left and bottom-right edges. On: solid white.
    private func nativeBody(_ content: Content) -> some View {
        let rim = NativeLookTuning.rim
        return content
            .background {
                if highlighted {
                    shape.fill(Color.white.opacity(0.94))
                } else {
                    ZStack {
                        shape.fill(Color.black.opacity(NativeLookTuning.moduleShade))
                        shape.fill(Color.white.opacity(NativeLookTuning.moduleFill))
                    }
                }
            }
            .overlay(shape.stroke(LinearGradient(stops: [
                .init(color: .white.opacity(rim), location: 0),
                .init(color: .white.opacity(rim * 0.18), location: 0.45),
                .init(color: .white.opacity(rim * 0.12), location: 0.6),
                .init(color: .white.opacity(rim * 0.55), location: 1),
            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: highlighted)
    }

    private func classicBody(_ content: Content) -> some View {
        let dark = scheme == .dark
        return content
            // Light enough to let the glass behind show through, like Control Center's modules.
            .background(shape.fill(dark ? Color.white.opacity(highlighted ? 0.18 : 0.07) : Color.white.opacity(highlighted ? 0.7 : 0.38)))
            .overlay(shape.stroke(LinearGradient(colors: [Color.white.opacity(dark ? 0.16 : 0.75), Color.white.opacity(dark ? 0.04 : 0.25)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 0.6))
            .shadow(color: .black.opacity(dark ? 0 : 0.04), radius: 4, y: 1)
    }
}

/// Where each home widget sits, in the "home" coordinate space.
private struct HomeFrameKey: PreferenceKey {
    static var defaultValue: [HomeWidget: CGRect] = [:]
    static func reduce(value: inout [HomeWidget: CGRect], nextValue: () -> [HomeWidget: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

// MARK: - Editing the home screen (Glass List and Control Center)

/// Where the widgets are and which one is being dragged.
struct HomeDragState {
    var frames: [HomeWidget: CGRect] = [:]
    var dragging: HomeWidget?
    var pointer: CGPoint = .zero
    var grab: CGSize = .zero
    var lastSwap = Date.distantPast

    /// How far the dragged widget sits from its slot so it stays under the pointer.
    func liftOffset(_ w: HomeWidget) -> CGSize {
        guard let r = frames[w] else { return .zero }
        return CGSize(width: pointer.x - grab.width - r.midX, height: pointer.y - grab.height - r.midY)
    }
}

/// In edit mode a widget wiggles, shows a remove badge, and follows the pointer while it is
/// dragged (see `HomeEditing`). Its own buttons are switched off so a drag never fires them.
struct EditableWidget<Content: View>: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let widget: HomeWidget
    let drag: HomeDragState
    let content: Content

    init(widget: HomeWidget, drag: HomeDragState, @ViewBuilder content: () -> Content) {
        self.widget = widget
        self.drag = drag
        self.content = content()
    }

    var body: some View {
        if model.editingHome {
            let w = widget
            let lifted = drag.dragging == w
            let fresh = model.homeHighlight == w
            ZStack {
                content
                    .allowsHitTesting(false)
                    // A widget just added from the tray glows for a moment, so it's easy to spot.
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(theme.accentColor, lineWidth: 2.5)
                            .opacity(fresh ? 1 : 0)
                            .animation(.easeInOut(duration: 0.3), value: fresh)
                            .allowsHitTesting(false)
                    }
                    .overlay(alignment: .topLeading) {
                        Button { HomeEdit.remove(w, in: model) } label: {
                            Image(systemName: "minus").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(Color.red))
                                .overlay(Circle().stroke(Color.white.opacity(0.8), lineWidth: 1))
                        }
                        .buttonStyle(PressStyle())
                        .offset(x: -6, y: -6)
                        .help("Remove \(w.title)")
                        .accessibilityLabel("Remove \(w.title)")
                    }
                    .modifier(Wiggle(seed: w.rawValue.hashValue, paused: lifted))
                    .scaleEffect(lifted ? 1.06 : 1)
                    .shadow(color: .black.opacity(lifted ? 0.4 : 0), radius: lifted ? 14 : 0, y: lifted ? 8 : 0)
                    .offset(lifted ? drag.liftOffset(w) : .zero)
            }
            // Measured on the wrapper, so it is the widget's slot even while its content is dragged away.
            .background(GeometryReader { g in
                Color.clear.preference(key: HomeFrameKey.self, value: [w: g.frame(in: .named("home"))])
            })
            .id(w)
            .zIndex(lifted ? 10 : 0)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
        } else {
            content
        }
    }
}

/// Drag-to-reorder for an editable home screen, plus the springs that move everything.
/// Gesture-based, because system drag and drop needs the app to be active and Mantle's panel
/// never is. One gesture on the whole grid picks the widget under the first touch, so the drag
/// survives the widget's row being rebuilt when it changes places.
struct HomeEditing: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @Binding var drag: HomeDragState

    func body(content: Content) -> some View {
        let editing = model.editingHome
        content
            .contentShape(Rectangle())
            .gesture(reorderGesture, including: editing ? .all : .subviews)
            .coordinateSpace(name: "home")
            .onPreferenceChange(HomeFrameKey.self) { drag.frames = $0 }
            .onChange(of: editing) { _, on in
                if !on { drag.dragging = nil; return }
                // The notch panel never takes focus on its own, so Esc (leave editing) and
                // Return (Done) would go to the app in front. Take keys while editing.
                NSApp.windows.first { $0 is NotchWindow && $0.isVisible }?.makeKey()
            }
            .animation(.spring(response: 0.38, dampingFraction: 0.78), value: model.settings.activeHomeLayout)
            .animation(.spring(response: 0.38, dampingFraction: 0.78), value: editing)
    }

    private var reorderGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("home"))
            .onChanged { v in
                if drag.dragging == nil {
                    guard let (w, r) = drag.frames.first(where: { $0.value.contains(v.startLocation) }),
                          // Leave the remove badge alone.
                          !CGRect(x: r.minX - 8, y: r.minY - 8, width: 28, height: 28).contains(v.startLocation) else { return }
                    drag.dragging = w
                    drag.grab = CGSize(width: v.startLocation.x - r.midX, height: v.startLocation.y - r.midY)
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                guard let w = drag.dragging else { return }
                drag.pointer = v.location
                // Wait for the neighbours to finish sliding before reacting to them again.
                guard Date().timeIntervalSince(drag.lastSwap) > 0.22,
                      let target = drag.frames.first(where: { $0.key != w && $0.value.contains(v.location) })?.key,
                      let index = model.settings.activeHomeLayout.items.firstIndex(of: target) else { return }
                if HomeReorder.move(w, toIndex: index, in: model) { drag.lastSwap = Date() }
            }
            .onEnded { _ in
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { drag.dragging = nil }
            }
    }
}

/// Everything you could add to the home screen in use, one tap each.
struct HomeAddTray: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @Environment(\.panelStyle) private var style

    var body: some View {
        let f = HomeFacts(model: model)
        let layout = model.settings.activeHomeLayout
        let hidden = layout.hidden.filter { w in f.shows(w) }
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let tray = VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Add to Home").font(theme.font(0.95, weight: .semibold))
                Spacer()
                Button("Reset") { withAnimation { model.settings.activeHomeLayout = .standard(for: layout.kind) } }
                    .buttonStyle(.plain).font(theme.font(0.82)).foregroundStyle(QuietText())
                    .help("Go back to the standard layout")
            }
            if hidden.isEmpty {
                Text("Everything is on your home screen. Drag any widget to move it.")
                    .font(theme.font(0.82)).foregroundStyle(QuietText())
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(hidden) { w in
                        Button { HomeEdit.add(w, in: model) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus.circle.fill").foregroundStyle(.green)
                                Image(systemName: w.symbol).frame(width: 16)
                                Text(w.title).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(theme.font(0.85))
                            .padding(.horizontal, 10).frame(height: 32)
                            .modifier(HomeChipSurface(style: style))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(PressStyle())
                        .help("Add \(w.title)")
                        .transition(.scale.combined(with: .opacity))
                    }
                }
                Text("Drag any widget to move it. Press Esc or Done when you're finished.")
                    .font(theme.font(0.78)).foregroundStyle(QuietText())
            }
        }
        .padding(14)
        if style == .controlCenter {
            tray.tileSurface(shape)
        } else {
            tray.glassTile(shape)
        }
    }
}

private struct HomeChipSurface: ViewModifier {
    let style: PanelStyle
    func body(content: Content) -> some View {
        if style == .controlCenter {
            content.tileSurface(Capsule(style: .continuous))
        } else {
            content.glassTile(Capsule(style: .continuous))
        }
    }
}

/// Adding and removing widgets on the home screen in use.
@MainActor
enum HomeEdit {
    static func add(_ w: HomeWidget, in model: AppModel) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { model.settings.activeHomeLayout.add(w) }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        // It may land off screen (widgets return to their usual place): the panel scrolls to it
        // and it glows for a moment.
        model.homeHighlight = w
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if model.homeHighlight == w { model.homeHighlight = nil }
        }
    }

    static func remove(_ w: HomeWidget, in model: AppModel) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { model.settings.activeHomeLayout.remove(w) }
    }
}

/// The one place a drag-reorder lands, shared by the gesture and the `drag-sim` debug hook.
@MainActor
enum HomeReorder {
    @discardableResult
    static func move(_ w: HomeWidget, toIndex index: Int, in model: AppModel) -> Bool {
        var layout = model.settings.activeHomeLayout
        guard layout.move(w, toIndex: index) else { return false }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { model.settings.activeHomeLayout = layout }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        return true
    }
}
