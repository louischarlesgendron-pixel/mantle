import AppKit
import SwiftUI
import MantleCore
import MantleSystem

// MARK: - Power & Battery

/// Where the power goes right now, Low Power Mode, how hot the Mac is, and what the battery
/// lost while asleep.
struct PowerPage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var live = AppModel.shared.live
    @ObservedObject private var power = AppModel.shared.power
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: theme.cardSpacing) {
            Card("Power right now", symbol: "bolt.fill") {
                if let flow = power.flow {
                    PowerFlowDiagram(flow: flow)
                    if let load = flow.adapterLoad, let rated = flow.adapterRatedWatts {
                        HStack {
                            Text("Charger load").foregroundStyle(QuietText())
                            Spacer()
                            Text("\(Int((load * 100).rounded()))% of \(PowerFlow.format(rated))").monospacedDigit()
                        }
                        .font(theme.font(0.85))
                        UsageBar(fraction: load, tint: load > 0.9 ? .orange : .green)
                    }
                } else {
                    Text(model.battery == nil ? "This Mac has no battery to measure." : "Measuring…")
                        .foregroundStyle(QuietText())
                }
            }

            LowPowerCard(power: power)

            Card("Temperature", symbol: power.thermal.symbol,
                 trailing: model.settings.enabledFeatures.contains(.fans) ? AnyView(fansLink) : nil) {
                HStack(spacing: 8) {
                    ThermalBadge(level: power.thermal)
                    if let t = model.hottestCPU {
                        Text("CPU \(Format.celsius(t))C").foregroundStyle(QuietText()).monospacedDigit()
                    }
                    Spacer()
                }
                Text(power.thermal.detail).font(theme.font(0.85)).foregroundStyle(QuietText())
            }

            SleepDrainCard(power: power)
        }
        .onAppear { power.watch(true); power.loadSleep() }
        .onDisappear { power.watch(false) }
    }

    private var fansLink: some View {
        Button { NotificationCenter.default.post(name: .mantleOpenPage, object: PanelPage.fans) } label: {
            HStack(spacing: 2) { Text("Fans"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)) }
                .font(theme.font(0.8, weight: .semibold)).foregroundStyle(theme.accentColor)
        }
        .buttonStyle(.plain)
    }
}

/// Charger → Mac → battery, with dots flowing the way the power goes.
struct PowerFlowDiagram: View {
    let flow: PowerFlow
    @Environment(\.theme) private var theme

    var body: some View {
        let input = flow.onAdapter && (flow.inputWatts ?? 0) > 0.3
        let direction = flow.batteryDirection
        HStack(spacing: 0) {
            node(symbol: flow.onAdapter ? "powerplug.fill" : "powerplug",
                 title: flow.onAdapter ? "Charger" : "Unplugged",
                 value: flow.onAdapter ? (flow.inputWatts.map(PowerFlow.format) ?? "–") : "",
                 tint: flow.onAdapter ? .green : .secondary, dim: !flow.onAdapter)
            FlowLine(active: input, forward: true, tint: .green)
            node(symbol: "laptopcomputer", title: "Mac", value: flow.systemWatts.map(PowerFlow.format) ?? "–",
                 tint: theme.accentColor, dim: false)
            FlowLine(active: direction != .idle, forward: direction == .charging,
                     tint: direction == .discharging ? .orange : .green)
            node(symbol: direction == .charging ? "battery.100.bolt" : "battery.75",
                 title: direction == .charging ? "Charging" : direction == .discharging ? "Battery" : "Battery idle",
                 value: flow.batteryWatts.map { abs($0) >= 0.3 ? PowerFlow.format($0) : "0 W" } ?? "–",
                 tint: direction == .discharging ? .orange : .green, dim: direction == .idle)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(flow.summary)
    }

    private func node(symbol: String, title: String, value: String, tint: Color, dim: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                .foregroundStyle(dim ? Color.secondary : tint)
                .frame(width: 42, height: 42)
                .background(Circle().fill((dim ? Color.primary : tint).opacity(0.12)))
            Text(value.isEmpty ? " " : value).font(theme.font(0.95, weight: .semibold)).monospacedDigit().lineLimit(1)
            Text(title).font(theme.font(0.72)).foregroundStyle(QuietText()).lineLimit(1)
        }
        .frame(width: 74)
    }
}

/// A track with dots moving along it while power flows. Core Animation moves the dots, so
/// Mantle itself does no work per frame (drawing them in SwiftUI took most of this page's CPU).
private struct FlowLine: View {
    var active: Bool
    var forward: Bool
    var tint: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if PreviewRenderer.isRendering {
                Capsule().fill(active ? tint : Color.primary.opacity(0.1)).frame(height: 3)
            } else {
                FlowDots(active: active, forward: forward, tint: NSColor(tint), dark: scheme == .dark)
            }
        }
        .frame(height: 12)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 30) // line up with the icons, not the labels
    }
}

private struct FlowDots: NSViewRepresentable {
    var active: Bool
    var forward: Bool
    var tint: NSColor
    var dark: Bool

    func makeNSView(context: Context) -> FlowDotsView { FlowDotsView() }

    func updateNSView(_ v: FlowDotsView, context: Context) {
        v.show(.init(active: active, forward: forward, tint: tint, dark: dark))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FlowDotsView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 40, height: 12))
    }
}

private final class FlowDotsView: NSView {
    struct Look: Equatable { var active = false, forward = true, tint = NSColor.green, dark = false }

    private let track = CALayer()
    private let dots = (0..<3).map { _ in CALayer() }
    private var look = Look()
    private var drawn: (look: Look, size: CGSize)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        track.cornerRadius = 1.5
        layer?.addSublayer(track)
        for d in dots {
            d.bounds = CGRect(x: 0, y: 0, width: 6, height: 6)
            d.cornerRadius = 3
            layer?.addSublayer(d)
        }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ new: Look) { look = new; rebuild() }
    override func layout() { super.layout(); rebuild() }

    /// Only when the look or size changed: a new reading each second must not restart the dots.
    private func rebuild() {
        let size = bounds.size
        guard size.width > 0, drawn?.look != look || drawn?.size != size else { return }
        drawn = (look, size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = CGRect(x: 0, y: size.height / 2 - 1.5, width: size.width, height: 3)
        track.backgroundColor = (look.dark ? NSColor.white : .black).withAlphaComponent(0.1).cgColor
        for (i, d) in dots.enumerated() {
            d.removeAllAnimations()
            d.isHidden = !look.active
            d.backgroundColor = look.tint.cgColor
            d.position = CGPoint(x: 0, y: size.height / 2)
            guard look.active else { continue }
            let a = CABasicAnimation(keyPath: "position.x")
            a.fromValue = look.forward ? 0 : size.width
            a.toValue = look.forward ? size.width : 0
            a.duration = 1.2
            a.timeOffset = 1.2 * Double(i) / 3
            a.repeatCount = .infinity
            // Slow dots look the same at 30 fps; full ProMotion rate makes the glass window recomposite 120 times a second.
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            d.add(a, forKey: "flow")
        }
        CATransaction.commit()
    }
}

struct ThermalBadge: View {
    let level: ThermalLevel
    @Environment(\.theme) private var theme

    var body: some View {
        let tint: Color = level == .nominal ? .green : level == .fair ? .yellow : level == .serious ? .orange : .red
        Text(level.isThrottling ? "\(level.title) · slowed down" : level.title)
            .font(theme.font(0.8, weight: .semibold))
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.2)))
            .foregroundStyle(level == .nominal ? Color.primary : tint)
    }
}

private struct LowPowerCard: View {
    @ObservedObject var power: PowerModel
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        Card("Low Power Mode", symbol: "leaf.fill", trailing: AnyView(toggle)) {
            Text(power.lowPowerOn
                 ? "On: the Mac runs cooler and quieter and the battery lasts longer. Heavy work is a little slower."
                 : "Runs the Mac cooler and quieter and makes the battery last longer.")
                .font(theme.font(0.85)).foregroundStyle(QuietText())
                .fixedSize(horizontal: false, vertical: true)
            if !power.lowPowerAvailable {
                Button(helperTitle) {
                    SettingsTab.shared.selected = "fans"
                    SettingsWindowController.shared.show()
                }
                .buttonStyle(.link).font(theme.font(0.85))
            }
        }
    }

    private var helperTitle: String {
        switch model.fanHelperStatus {
        case .notInstalled: return "Install Mantle's helper to switch it here…"
        case .installedButRefusing: return "Reconnect Mantle's helper to switch it here…"
        case .running: return "Update the helper to switch it here…"
        }
    }

    private var toggle: some View {
        Group {
            if power.lowPowerBusy {
                ProgressView().controlSize(.small)
            } else if PreviewRenderer.isRendering {
                Capsule().fill(power.lowPowerOn ? theme.accentColor : Color.primary.opacity(0.2)).frame(width: 32, height: 18)
            } else {
                Toggle("", isOn: Binding(get: { power.lowPowerOn }, set: { power.setLowPower($0) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    // A white switch would look the same on and off.
                    .tint(theme.accentOnWhite)
            }
        }
        .help(power.lowPowerAvailable ? "Low Power Mode" : "Needs Mantle's helper (Settings > Fans)")
    }
}

/// What the battery lost on the last nights, and what kept waking the Mac.
private struct SleepDrainCard: View {
    @ObservedObject var power: PowerModel
    @Environment(\.theme) private var theme

    var body: some View {
        Card("Battery while asleep", symbol: "moon.zzz.fill", trailing: AnyView(refresh)) {
            if let sessions = power.sessions, !sessions.isEmpty {
                if let last = sessions.first(where: { $0.chargeLost != nil }) { headline(last) }
                VStack(spacing: 0) {
                    ForEach(sessions.prefix(7)) { s in
                        row(s)
                        if s.id != sessions.prefix(7).last?.id { Divider().opacity(0.4) }
                    }
                }
            } else if power.sleepLoading {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading the sleep log…").foregroundStyle(QuietText()) }
            } else if power.sleepFailed {
                Text("Couldn't read the sleep log.").foregroundStyle(QuietText())
            } else {
                Text("No sleeps longer than 15 minutes in the log yet.").foregroundStyle(QuietText())
            }
        }
    }

    private var refresh: some View {
        Button { power.loadSleep(force: true) } label: {
            Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
        }
        .buttonStyle(.plain).foregroundStyle(theme.accentColor)
        .disabled(power.sleepLoading)
        .help("Read the log again")
    }

    private func headline(_ s: SleepSession) -> some View {
        let reason = s.reasons.first(where: { !$0.name.hasPrefix("You") })?.name
        let text: String
        switch s.verdict {
        case .high: text = "High drain: \(s.darkWakes) wake-ups" + (reason.map { ", mostly \($0.lowercased())" } ?? "") + "."
        case .moderate: text = "A bit more drain than usual" + (reason.map { ", mostly from \($0.lowercased())" } ?? "") + "."
        default: text = "Normal: a recent MacBook loses about 1% an hour or less asleep."
        }
        return Text(text).font(theme.font(0.85)).foregroundStyle(QuietText()).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ s: SleepSession) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.day(s.start)).font(theme.font(0.88, weight: .medium))
                Text("\(Format.hoursMinutes(s.duration)) · woke \(s.darkWakes)×")
                    .font(theme.font(0.75)).foregroundStyle(QuietText())
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let lost = s.chargeLost {
                    Text("−\(lost)%").font(theme.font(0.9, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(s.verdict == .high ? .red : s.verdict == .moderate ? .orange : .primary)
                    Text(String(format: "%.1f%%/h", s.drainPerHour ?? 0)).font(theme.font(0.72)).foregroundStyle(QuietText())
                } else {
                    Text("Charging").font(theme.font(0.8)).foregroundStyle(QuietText())
                }
            }
        }
        .padding(.vertical, 6)
        .help(s.reasons.isEmpty ? "No dark wake-ups"
              : "Woke for: " + s.reasons.map { "\($0.name) (\($0.count))" }.joined(separator: ", "))
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE jmm")
        return f
    }()

    static func day(_ d: Date) -> String {
        let cal = Calendar.current
        let time = DateFormatter.localizedString(from: d, dateStyle: .none, timeStyle: .short)
        if cal.isDateInToday(d) { return "Today, \(time)" }
        if cal.isDateInYesterday(d) { return (cal.component(.hour, from: d) >= 18 ? "Last night, " : "Yesterday, ") + time }
        return dayFormatter.string(from: d)
    }
}

// MARK: - Wi-Fi

struct WiFiPage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var live = AppModel.shared.live
    @ObservedObject private var wifi = AppModel.shared.wifi
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: theme.cardSpacing) {
            if let r = wifi.reading {
                Card("Signal", symbol: "wifi") {
                    HStack(spacing: 14) {
                        SignalBars(bars: r.quality.bars, tint: tint(r.quality))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.quality.title).font(theme.font(1.3, weight: .bold))
                            Text(r.networkName ?? "Wi-Fi").font(theme.font(0.85)).foregroundStyle(QuietText())
                        }
                        Spacer()
                    }
                    Text(r.quality.advice).font(theme.font(0.85)).foregroundStyle(QuietText())
                        .fixedSize(horizontal: false, vertical: true)
                    // dBm from -100 (nothing) to -30 (superb).
                    Sparkline(values: wifi.rssiHistory.values.map { $0 + 100 }, maxValue: 70).frame(height: 30)
                }
                Card("Connection", symbol: "antenna.radiowaves.left.and.right") {
                    StatRow(label: "Signal", value: "\(r.rssi) dBm")
                    if r.noise < 0 {
                        StatRow(label: "Noise", value: "\(r.noise) dBm")
                        StatRow(label: "Signal above noise", value: "\(r.snr) dB")
                    }
                    StatRow(label: "Link speed", value: "\(Int(r.transmitRate.rounded())) Mbps")
                    if let band = r.band {
                        StatRow(label: "Band", value: [band.rawValue, r.channel.map { "ch \($0)" },
                                                       r.channelWidth.map { "\($0) MHz" }].compactMap { $0 }.joined(separator: " · "))
                    }
                    if let std = r.standard { StatRow(label: "Standard", value: std) }
                    if let sec = r.security { StatRow(label: "Security", value: sec) }
                    if let ip = model.localIP { StatRow(label: "Local IP", value: ip) }
                }
                PageButton(title: "Test internet speed", symbol: "speedometer") {
                    model.net.startSpeedTest()
                    NotificationCenter.default.post(name: .mantleOpenPage, object: PanelPage.system)
                }
            } else {
                Card("Wi-Fi", symbol: "wifi.slash") {
                    Text(wifi.measured ? "Not connected to a Wi-Fi network." : "Measuring…").foregroundStyle(QuietText())
                }
            }
        }
        .onAppear { wifi.watch(true) }
        .onDisappear { wifi.watch(false) }
    }

    private func tint(_ q: WiFiQuality) -> Color {
        switch q {
        case .excellent, .good: return .green
        case .fair: return .orange
        case .poor: return .red
        }
    }
}

struct SignalBars: View {
    var bars: Int
    var tint: Color
    var height: CGFloat = 34

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(1...4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(i <= bars ? tint : Color.primary.opacity(0.12))
                    .frame(width: height / 5, height: height * CGFloat(i) / 4)
            }
        }
        .frame(height: height, alignment: .bottom)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: bars)
        .accessibilityLabel("\(bars) of 4 bars")
    }
}
