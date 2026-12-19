import SwiftUI
import MantleCore

struct SystemPage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var live = AppModel.shared.live
    @ObservedObject private var power = AppModel.shared.power
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: theme.cardSpacing) {
            Card("Processor", symbol: "cpu", trailing: appsLink(.cpu)) {
                HStack(spacing: 14) {
                    Ring(fraction: model.cpu.total, label: Format.percent(model.cpu.total))
                    VStack(alignment: .leading, spacing: 4) {
                        StatRow(label: "User", value: Format.percent(model.cpu.user))
                        StatRow(label: "System", value: Format.percent(model.cpu.system))
                        if let hot = model.hottestCPU {
                            StatRow(label: "Temperature", value: Format.celsius(hot) + "C")
                        }
                        HStack {
                            Text("Thermal state").foregroundStyle(.secondary)
                            Spacer()
                            ThermalBadge(level: power.thermal)
                        }
                        .font(theme.font(0.95))
                        .help(power.thermal.detail)
                    }
                }
                Sparkline(values: model.cpuHistory.values, maxValue: 1).frame(height: 34)
            }

            if let mem = model.memory {
                Card("Memory", symbol: "memorychip", trailing: appsLink(.memory)) {
                    HStack {
                        Text("\(Format.memory(mem.used)) of \(Format.memory(mem.total))")
                        Spacer()
                        Text(Format.percent(mem.usedFraction)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    UsageBar(fraction: mem.usedFraction)
                    HStack(spacing: 12) {
                        legend("App", mem.app)
                        legend("Wired", mem.wired)
                        legend("Compressed", mem.compressed)
                    }
                }
            }

            if let g = model.gpu {
                Card("Graphics", symbol: "cpu.fill", trailing: appsLink(.gpu)) {
                    HStack {
                        Text("\(Format.percent(g)) busy")
                        Spacer()
                    }
                    Sparkline(values: model.gpuHistory.values, maxValue: 1).frame(height: 30)
                }
            }

            if let disk = model.disk {
                Card("Startup Disk", symbol: "internaldrive") {
                    HStack {
                        Text("\(Format.bytes(disk.available)) available")
                        Spacer()
                        Text("of \(Format.bytes(disk.total))").foregroundStyle(.secondary)
                    }
                    UsageBar(fraction: disk.usedFraction)
                }
            }

            Card("Network", symbol: "network", trailing: appsLink(.network)) {
                HStack {
                    Label(Format.rate(model.network.inPerSecond), systemImage: "arrow.down")
                    Spacer()
                    Label(Format.rate(model.network.outPerSecond), systemImage: "arrow.up")
                }
                .monospacedDigit()
                Sparkline(values: model.networkInHistory.values).frame(height: 28)
                if let ip = model.localIP {
                    HStack {
                        StatRow(label: "Local IP", value: ip)
                        Button {
                            model.pasteboard.write(text: ip)
                            model.showToast("Copied \(ip)", page: .system)
                        } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless)
                    }
                }
                pageLink("Wi-Fi signal and link", symbol: "wifi", page: .wifi)
                SpeedTestSection(net: model.net)
            }

            if let battery = model.battery {
                Card("Battery", symbol: batterySymbol(battery), trailing: AnyView(detailsLink)) {
                    HStack {
                        Text("\(battery.percent)%").font(theme.font(1.1, weight: .semibold))
                        Text(batteryStatus(battery)).foregroundStyle(.secondary)
                        Spacer()
                    }
                    UsageBar(fraction: Double(battery.percent) / 100,
                             tint: battery.percent <= 15 && !battery.isPluggedIn ? .red : .green)
                    if let cycles = battery.cycleCount { StatRow(label: "Cycles", value: "\(cycles)") }
                    if let health = battery.healthPercent { StatRow(label: "Capacity vs. new", value: "\(health)%") }
                    if let flow = power.flow { StatRow(label: "Power", value: flow.summary) }
                    pageLink("Power flow, Low Power Mode and sleep drain", symbol: "bolt.fill", page: .power)
                }
            }
        }
        .onAppear { power.watch(true) }
        .onDisappear { power.watch(false) }
    }

    private var detailsLink: some View {
        Button { NotificationCenter.default.post(name: .mantleOpenPage, object: PanelPage.power) } label: {
            HStack(spacing: 2) { Text("Details"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)) }
                .font(theme.font(0.8, weight: .semibold)).foregroundStyle(theme.accentColor)
        }
        .buttonStyle(.plain)
        .help("Power flow, Low Power Mode and battery drain while asleep")
    }

    /// A row that opens another page.
    private func pageLink(_ title: String, symbol: String, page: PanelPage) -> some View {
        Button { NotificationCenter.default.post(name: .mantleOpenPage, object: page) } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 16).foregroundStyle(theme.accentColor)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
            }
            .font(theme.font(0.85))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// "Apps ›" in a card's corner: opens the apps behind that number.
    private func appsLink(_ r: ProcessRanking) -> AnyView {
        AnyView(Button {
            model.activityRanking = r
            NotificationCenter.default.post(name: .mantleOpenPage, object: PanelPage.activity)
        } label: {
            HStack(spacing: 2) { Text("Apps"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)) }
                .font(theme.font(0.8, weight: .semibold)).foregroundStyle(theme.accentColor)
        }
        .buttonStyle(.plain)
        .help("See which apps use the \(r.title)"))
    }

    private func legend(_ name: String, _ bytes: UInt64) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(theme.font(0.78)).foregroundStyle(.secondary)
            Text(Format.memory(bytes)).font(theme.font(0.85)).monospacedDigit()
        }
    }

    private func batterySymbol(_ b: BatteryInfo) -> String {
        if b.isCharging { return "battery.100.bolt" }
        switch b.percent {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }

    private func batteryStatus(_ b: BatteryInfo) -> String {
        if b.isCharging {
            return b.minutesRemaining.map { "Charging, full in \(Format.duration(minutes: $0))" } ?? "Charging"
        }
        if b.isPluggedIn { return "Plugged in" }
        return b.minutesRemaining.map { "\(Format.duration(minutes: $0)) left" } ?? "On battery"
    }
}

struct FansPage: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var live = AppModel.shared.live
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: theme.cardSpacing) {
            if !model.smcAvailable {
                Card("Sensors unavailable", symbol: "exclamationmark.triangle") {
                    Text("Mantle couldn't open the SMC on this Mac, so temperatures and fans can't be read.")
                        .foregroundStyle(.secondary)
                }
            }

            if model.fanHardware == .none {
                Card("No Fans", symbol: "thermometer.medium") {
                    Text(FanCopy.noFans).font(theme.font(0.85)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Card("Fan Mood", symbol: "slider.horizontal.3", trailing: AnyView(FanUnitToggle())) {
                    FanProfilePicker()
                }

                Card("Fans", symbol: "fan") {
                    if model.fans.isEmpty {
                        Text(model.smcAvailable ? "Reading fans…" : "—").foregroundStyle(.secondary)
                    }
                    ForEach(model.fans) { fan in
                        FanRow(fan: fan)
                        if fan.index != model.fans.last?.index { Divider().opacity(0.4) }
                    }
                    Text(FanCopy.safetyShort)
                        .font(theme.font(0.75)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Card("Temperatures", symbol: "thermometer.medium") {
                let summary = TemperatureSensors.summarize(model.temperatures)
                if summary.isEmpty {
                    Text("Reading sensors…").foregroundStyle(.secondary)
                }
                ForEach(summary, id: \.group) { s in
                    HStack {
                        Text(s.group.rawValue)
                        Spacer()
                        Text("avg \(Format.celsius(s.average))").foregroundStyle(.secondary)
                        Text("max \(Format.celsius(s.maximum))").monospacedDigit()
                            .foregroundStyle(s.maximum >= 90 ? .red : s.maximum >= 75 ? .orange : .primary)
                    }
                    .font(theme.font(0.95))
                }
            }
        }
        .onAppear { model.watchSensors(true) }
        .onDisappear { model.watchSensors(false) }
    }
}

/// Wording shared by the Fans page and Settings > Fans.
enum FanCopy {
    static let noFans = "This Mac has no fans. It cools itself silently and slows down a little when it gets very hot, so there's nothing to control. Temperatures still show below."
    static let safetyShort = "Mantle goes to full speed if the chip passes 95 °C or macOS starts slowing the Mac down, and hands the fans back to macOS if it quits, stops responding, or a sensor reaches 98 °C."
    static let safety = """
    Whatever you pick, Mantle only ever sets speeds inside each fan's own limits. It switches every fan to full speed if the chip passes 95 °C or macOS reports it's slowing the Mac down to cool it, and the helper hands the fans back to macOS if Mantle quits, stops responding for 15 seconds, the temperature can't be read, or a sensor reaches 98 °C. After sleep, Mantle checks the fans and puts your mood back. Apple Silicon also protects itself: it slows down before it can overheat, whatever the fans do.
    """
}
