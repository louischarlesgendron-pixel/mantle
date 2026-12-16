import SwiftUI
import MantleCore
import MantleSystem

/// The pages you can open from a home screen.
enum PanelPage: String, Hashable, CaseIterable, Identifiable {
    case overview, system, fans, clipboard, windows, notes, tools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .system: return "System"
        case .fans: return "Fans & Temperatures"
        case .clipboard: return "Clipboard"
        case .windows: return "Windows"
        case .notes: return "Notes"
        case .tools: return "More Tools"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2.fill"
        case .system: return "cpu"
        case .fans: return "fan"
        case .clipboard: return "doc.on.clipboard"
        case .windows: return "rectangle.split.2x1"
        case .notes: return "note.text"
        case .tools: return "wrench.and.screwdriver"
        }
    }

    /// The feature that has to be on for this page to exist.
    var feature: FeatureID? {
        switch self {
        case .overview, .tools: return nil
        case .system: return .system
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
        case .fans: FansPage()
        case .clipboard: ClipboardPage(compactRows: false)
        case .windows: WindowsPage()
        case .notes: ScratchpadPage()
        case .tools: ToolsPage()
        }
    }
}

/// Short live summaries shared by all three home screens.
@MainActor
struct HomeFacts {
    let model: AppModel

    func on(_ f: FeatureID) -> Bool { model.settings.enabledFeatures.contains(f) }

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

/// Glass tiles laid out the way Control Center does it: features as pills on the left,
/// live numbers on the right, one-tap switches in a row of circles, and details on tap.
struct ControlCenterHome: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    var open: (PanelPage) -> Void
    private let gap: CGFloat = 10

    var body: some View {
        let f = HomeFacts(model: model)
        VStack(spacing: gap) {
            HStack(alignment: .top, spacing: gap) {
                VStack(spacing: gap) {
                    if f.on(.keepAwake) {
                        FeaturePill(symbol: model.keepAwakeActive ? "cup.and.saucer.fill" : "cup.and.saucer",
                                    title: "Keep Awake", subtitle: f.keepAwakeSubtitle, isOn: model.keepAwakeActive,
                                    act: f.toggleKeepAwake, open: { open(.tools) })
                    }
                    if f.on(.clipboard) {
                        FeaturePill(symbol: "doc.on.clipboard", title: "Clipboard", subtitle: f.lastClip,
                                    open: { open(.clipboard) })
                    }
                    if f.on(.windows) {
                        FeaturePill(symbol: "rectangle.split.2x1", title: "Windows", subtitle: f.windowsSubtitle,
                                    open: { open(.windows) })
                    }
                }
                if f.on(.system) {
                    InfoModule(title: "System", symbol: "cpu", open: { open(.system) }) {
                        systemGauges(f)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            switchesRow(f)

            HStack(alignment: .top, spacing: gap) {
                if f.on(.fans) {
                    InfoModule(title: "Fans", symbol: "fan", open: { open(.fans) }) {
                        bigNumber(f.fanRPM.map { "\(Int($0))" } ?? "–", unit: "rpm")
                        Text(fanModeName).font(theme.font(0.78)).foregroundStyle(.secondary)
                    }
                }
                if f.on(.system) {
                    InfoModule(title: "Network", symbol: "network", open: { open(.system) }) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(Format.rate(model.network.inPerSecond), systemImage: "arrow.down")
                            Label(Format.rate(model.network.outPerSecond), systemImage: "arrow.up")
                                .foregroundStyle(.secondary)
                        }
                        .font(theme.font(0.85, weight: .medium)).monospacedDigit().lineLimit(1)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: gap) {
                if f.on(.scratchpad) {
                    FeaturePill(symbol: "note.text", title: "Notes", subtitle: f.noteSubtitle, open: { open(.notes) })
                }
                FeaturePill(symbol: "square.grid.3x3", title: "More Tools", subtitle: f.appsSubtitle,
                            open: { open(.tools) })
            }
        }
        .onAppear { model.refreshRunningApps() }
    }

    private var fanModeName: String {
        switch model.settings.fanMode {
        case .automatic: return "Automatic"
        case .fixed(let p): return "Fixed \(Int(p))%"
        case .curve(let c): return "\(String(describing: c).capitalized) curve"
        }
    }

    private func bigNumber(_ value: String, unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(theme.font(1.5, weight: .semibold)).monospacedDigit()
            Text(unit).font(theme.font(0.8)).foregroundStyle(.secondary)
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

    @ViewBuilder
    private func switchesRow(_ f: HomeFacts) -> some View {
        let actions: [QuickAction] = f.on(.toggles) ? [.toggleDarkMode, .toggleDesktopIcons, .lockScreen, .sleepDisplay] : []
        if !actions.isEmpty || f.on(.colorPicker) || f.on(.cleanURL) {
            HStack(spacing: 0) {
                ForEach(actions) { a in
                    RoundButton(symbol: a.symbol, help: a.title, isOn: a.isToggle && model.isOn(a)) { model.run(a) }
                    Spacer(minLength: 0)
                }
                if f.on(.colorPicker) {
                    RoundButton(symbol: "eyedropper", help: "Pick a color") { model.pickColor() }
                    Spacer(minLength: 0)
                }
                if f.on(.cleanURL) {
                    RoundButton(symbol: "link", help: "Clean the link on the clipboard") { model.cleanClipboardLink() }
                }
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
        return HStack(spacing: 4) {
            ForEach(pages) { p in
                Button { tab = p } label: {
                    Image(systemName: p.symbol)
                        .font(.system(size: 13, weight: .semibold))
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
            HStack(spacing: 6) {
                stat("CPU", Format.percent(model.cpu.total))
                stat("Memory", model.memory.map { Format.percent($0.usedFraction) } ?? "–")
                stat("Temp", f.temperature.map(Format.celsius) ?? "–")
                if let b = model.battery { stat(b.isCharging ? "Charging" : "Battery", "\(b.percent)%") }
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
                                Image(systemName: "doc.on.doc").foregroundStyle(.secondary)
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
            Text(label).font(theme.font(0.72)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 9)
        .tileSurface(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Classic list

/// A grouped list like System Settings: status first, then features, then switches.
struct ClassicHome: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    var open: (PanelPage) -> Void

    var body: some View {
        let f = HomeFacts(model: model)
        VStack(alignment: .leading, spacing: 14) {
            if f.on(.system) {
                group("Status") {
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
            group("Features") {
                if f.on(.clipboard) { row("doc.on.clipboard", .purple, "Clipboard", f.lastClip) { open(.clipboard) } }
                if f.on(.windows) { row("rectangle.split.2x1", .indigo, "Windows", f.windowsSubtitle) { open(.windows) } }
                if f.on(.scratchpad) { row("note.text", .yellow, "Notes", f.noteSubtitle) { open(.notes) } }
                if f.on(.fans) {
                    row("fan", .teal, "Fans", f.fanRPM.map { "\(Int($0)) rpm" } ?? "–") { open(.fans) }
                }
                row("square.grid.3x3", .gray, "More Tools", f.appsSubtitle) { open(.tools) }
            }
            if f.on(.keepAwake) || f.on(.toggles) {
                group("Switches") {
                    if f.on(.keepAwake) {
                        switchRow("cup.and.saucer", .brown, "Keep Awake", isOn: model.keepAwakeActive) { _ in f.toggleKeepAwake() }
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
            Text(title).font(theme.font(0.8, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 8)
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
                Text(value).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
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

/// Reads top to bottom like the Classic list, so everything has an obvious place:
/// how the Mac is doing, what you can open, what you can switch, one-tap actions.
/// Each group is a Control Center glass tile; icons are Control Center's round glyphs,
/// and a switch row's glyph turns white when it's on.
struct GlassListHome: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    var open: (PanelPage) -> Void

    var body: some View {
        let f = HomeFacts(model: model)
        VStack(spacing: 12) {
            if f.on(.system) { statusTile(f) }

            section {
                if f.on(.clipboard) { row("doc.on.clipboard", "Clipboard", f.lastClip) { open(.clipboard) } }
                if f.on(.windows) { row("rectangle.split.2x1", "Windows", f.windowsSubtitle) { open(.windows) } }
                if f.on(.scratchpad) { row("note.text", "Notes", f.noteSubtitle) { open(.notes) } }
                if f.on(.fans) { row("fan", "Fans", f.fanRPM.map { "\(Int($0)) rpm" } ?? "–") { open(.fans) } }
                row("square.grid.3x3", "More Tools", f.appsSubtitle, divider: false) { open(.tools) }
            }

            if f.on(.keepAwake) || f.on(.toggles) {
                section {
                    if f.on(.keepAwake) {
                        switchRow(model.keepAwakeActive ? "cup.and.saucer.fill" : "cup.and.saucer", "Keep Awake",
                                  detail: model.keepAwakeActive ? f.keepAwakeSubtitle : nil,
                                  isOn: model.keepAwakeActive, divider: f.on(.toggles)) { f.toggleKeepAwake() }
                    }
                    if f.on(.toggles) {
                        let toggles: [QuickAction] = [.toggleDarkMode, .toggleDesktopIcons, .toggleHiddenFiles]
                        ForEach(toggles) { a in
                            switchRow(a.symbol, a.title, isOn: model.isOn(a), divider: a != toggles.last) { model.run(a) }
                        }
                    }
                }
            }

            actionsRow(f)
        }
    }

    // How the Mac is doing, at a glance. Tap for the details.
    private func statusTile(_ f: HomeFacts) -> some View {
        Button { open(.system) } label: {
            HStack(spacing: 0) {
                MiniGauge(fraction: model.cpu.total, value: Format.percent(model.cpu.total), label: "CPU")
                MiniGauge(fraction: model.memory?.usedFraction ?? 0,
                          value: model.memory.map { Format.percent($0.usedFraction) } ?? "–", label: "Memory",
                          tint: (model.memory?.usedFraction ?? 0) > 0.85 ? .orange : nil)
                MiniGauge(fraction: (f.temperature ?? 0) / 100, value: f.temperature.map(Format.celsius) ?? "–",
                          label: "Temp", tint: (f.temperature ?? 0) >= 85 ? .red : nil)
                if let b = model.battery {
                    MiniGauge(fraction: Double(b.percent) / 100, value: "\(b.percent)%",
                              label: b.isCharging ? "Charging" : "Battery",
                              tint: b.percent <= 15 && !b.isPluggedIn ? .red : .green)
                }
            }
            .padding(.vertical, 12).padding(.horizontal, 6)
            .tileSurface(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help("System details")
    }

    private func section<C: View>(@ViewBuilder _ rows: () -> C) -> some View {
        VStack(spacing: 0) { rows() }
            .padding(.vertical, 4)
            .tileSurface(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func rowLayout<T: View>(_ symbol: String, _ title: String, isOn: Bool = false, divider: Bool,
                                    @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 11) {
            ToggleGlyph(symbol: symbol, isOn: isOn, size: 30)
            Text(title).font(theme.font(0.95, weight: .semibold))
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 10).frame(height: 42)
        .overlay(alignment: .bottom) {
            if divider { Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5).padding(.leading, 51).padding(.trailing, 12) }
        }
        .contentShape(Rectangle())
    }

    private func row(_ symbol: String, _ title: String, _ value: String, divider: Bool = true,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            rowLayout(symbol, title, divider: divider) {
                Text(value).font(theme.font(0.88)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(PressStyle())
    }

    /// The whole row flips the switch; the glyph lights up like Control Center's.
    private func switchRow(_ symbol: String, _ title: String, detail: String? = nil, isOn: Bool, divider: Bool,
                           toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            rowLayout(symbol, title, isOn: isOn, divider: divider) {
                if let detail { Text(detail).font(theme.font(0.8)).foregroundStyle(.secondary).lineLimit(1) }
                Capsule().fill(isOn ? theme.accentColor : Color.primary.opacity(0.18))
                    .frame(width: 34, height: 20)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(.white).shadow(color: .black.opacity(0.2), radius: 1, y: 0.5).padding(2)
                    }
                    .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isOn)
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // One-tap actions that aren't on/off, last because they're used least.
    @ViewBuilder
    private func actionsRow(_ f: HomeFacts) -> some View {
        let actions: [(String, String, () -> Void)] =
            (f.on(.toggles) ? [("lock.fill", "Lock Screen", { model.run(.lockScreen) }),
                               ("moon.fill", "Sleep Display", { model.run(.sleepDisplay) })] : [])
            + (f.on(.colorPicker) ? [("eyedropper", "Pick a Color", { model.pickColor() })] : [])
            + (f.on(.cleanURL) ? [("link", "Clean Link", { model.cleanClipboardLink() })] : [])
        if !actions.isEmpty {
            HStack(spacing: 10) {
                ForEach(actions, id: \.1) { a in
                    Button(action: a.2) {
                        VStack(spacing: 5) {
                            Image(systemName: a.0).font(.system(size: 15, weight: .semibold))
                            Text(a.1).font(theme.font(0.7)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity).frame(height: 58)
                        .tileSurface(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .help(a.1)
                }
            }
        }
    }
}
