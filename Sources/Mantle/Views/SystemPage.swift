import SwiftUI
import MantleCore

struct SystemPage: View {
    @EnvironmentObject private var model: AppModel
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

            Card("Network", symbol: "network") {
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
                            model.showToast("Copied \(ip)")
                        } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless)
                    }
                }
            }

            if let battery = model.battery {
                Card("Battery", symbol: batterySymbol(battery)) {
                    HStack {
                        Text("\(battery.percent)%").font(theme.font(1.1, weight: .semibold))
                        Text(batteryStatus(battery)).foregroundStyle(.secondary)
                        Spacer()
                    }
                    UsageBar(fraction: Double(battery.percent) / 100,
                             tint: battery.percent <= 15 && !battery.isPluggedIn ? .red : .green)
                    if let cycles = battery.cycleCount { StatRow(label: "Cycles", value: "\(cycles)") }
                    if let health = battery.healthPercent { StatRow(label: "Capacity vs. new", value: "\(health)%") }
                }
            }
        }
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
    @Environment(\.theme) private var theme
    @State private var fixedPercent: Double = 50

    var body: some View {
        VStack(spacing: theme.cardSpacing) {
            if !model.smcAvailable {
                Card("Sensors unavailable", symbol: "exclamationmark.triangle") {
                    Text("Mantle couldn't open the SMC on this Mac, so temperatures and fans can't be read.")
                        .foregroundStyle(.secondary)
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

            Card("Fans", symbol: "fan") {
                if model.fans.isEmpty {
                    Text(model.smcAvailable ? "No fans found." : "—").foregroundStyle(.secondary)
                }
                ForEach(model.fans) { fan in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Fan \(fan.index + 1)")
                            if fan.isManual {
                                Text("Manual").font(theme.font(0.75, weight: .semibold))
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(theme.accentColor.opacity(0.2), in: Capsule())
                            }
                            Spacer()
                            Text("\(Int(fan.currentRPM)) rpm").monospacedDigit()
                        }
                        UsageBar(fraction: fan.fraction)
                    }
                }
            }

            Card("Fan Control", symbol: "slider.horizontal.3") {
                Picker("Mode", selection: modeBinding) {
                    Text("Automatic").tag(0)
                    Text("Fixed").tag(1)
                    Text("Quiet curve").tag(2)
                    Text("Balanced curve").tag(3)
                    Text("Cool curve").tag(4)
                }
                .labelsHidden()
                .pickerStyle(.menu)

                if case .fixed(let p) = model.settings.fanMode {
                    HStack {
                        Slider(value: Binding(get: { p }, set: { model.settings.fanMode = .fixed(percent: $0.rounded()) }),
                               in: 0...100)
                        Text("\(Int(p))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
                if model.fanHelperVersion == nil {
                    Text("Changing fan speed needs the fan helper. See Settings > Fans.")
                        .font(theme.font(0.85)).foregroundStyle(.secondary)
                }
                if let err = model.fanError {
                    Text(err).font(theme.font(0.85)).foregroundStyle(.red)
                }
            }
        }
    }

    private var modeBinding: Binding<Int> {
        Binding(
            get: {
                switch model.settings.fanMode {
                case .automatic: return 0
                case .fixed: return 1
                case .curve(let c) where c == .quiet: return 2
                case .curve(let c) where c == .cool: return 4
                case .curve: return 3
                }
            },
            set: { tag in
                switch tag {
                case 1: model.settings.fanMode = .fixed(percent: fixedPercent)
                case 2: model.settings.fanMode = .curve(.quiet)
                case 3: model.settings.fanMode = .curve(.balanced)
                case 4: model.settings.fanMode = .curve(.cool)
                default: model.settings.fanMode = .automatic
                }
            }
        )
    }
}
