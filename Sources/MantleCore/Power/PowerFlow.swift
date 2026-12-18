import Foundation

/// Where the Mac's power is going right now: from the charger, into the Mac, in or out of
/// the battery. Every number is in watts and may be missing when macOS doesn't report it.
public struct PowerFlow: Equatable, Sendable {
    /// What the charger is rated for ("96 W USB-C Power Adapter").
    public var adapterRatedWatts: Double?
    public var adapterName: String?
    /// Drawn from the charger right now (nil on battery).
    public var inputWatts: Double?
    /// What the Mac itself is using: screen, chips, everything.
    public var systemWatts: Double?
    /// Positive while the battery charges, negative while it powers the Mac.
    public var batteryWatts: Double?
    public var onAdapter: Bool

    public init(adapterRatedWatts: Double? = nil, adapterName: String? = nil, inputWatts: Double? = nil,
                systemWatts: Double? = nil, batteryWatts: Double? = nil, onAdapter: Bool) {
        self.adapterRatedWatts = adapterRatedWatts; self.adapterName = adapterName
        self.inputWatts = inputWatts; self.systemWatts = systemWatts
        self.batteryWatts = batteryWatts; self.onAdapter = onAdapter
    }

    /// Anything above this is a bad reading, not a laptop.
    static let plausible: ClosedRange<Double> = 0...400

    /// Builds the flow from what macOS reports.
    /// - Parameters:
    ///   - telemetry: AppleSmartBattery's "PowerTelemetryData" (Apple silicon laptops), in milliwatts.
    ///   - amperageMA / voltageMV: the battery's signed current (negative while discharging) and voltage.
    ///   - adapter: `IOPSCopyExternalPowerAdapterDetails` ("Watts", "Name").
    ///   - onAdapter: plugged into power.
    public static func make(telemetry: [String: Any]?, amperageMA: Int64?, voltageMV: Int64?,
                            adapter: [String: Any]?, onAdapter: Bool) -> PowerFlow {
        func watts(_ key: String) -> Double? {
            guard let mw = (telemetry?[key] as? NSNumber)?.doubleValue else { return nil }
            let w = abs(mw) / 1000  // "BatteryPower" is negative while discharging
            return plausible.contains(w) ? w : nil
        }
        var flow = PowerFlow(onAdapter: onAdapter)
        if onAdapter {
            flow.adapterRatedWatts = (adapter?["Watts"] as? NSNumber).map(\.doubleValue).flatMap { $0 > 0 ? $0 : nil }
            flow.adapterName = (adapter?["Name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }

        // The battery: current times voltage, signed by the current's direction.
        if let a = amperageMA, let v = voltageMV, v > 0 {
            let w = Double(a) * Double(v) / 1_000_000
            if abs(w) <= plausible.upperBound { flow.batteryWatts = abs(w) < 0.05 ? 0 : w }
        }
        // macOS refreshes its telemetry only now and then. Just after plugging in it still says
        // nothing comes from the charger, while the battery's current has already changed.
        let telemetryBehind = onAdapter && (watts("SystemPowerIn") ?? 0) < 0.3
        // Telemetry's own battery figure is more precise; keep the current's direction.
        if !telemetryBehind, let b = watts("BatteryPower"), let sign = flow.batteryWatts.map({ $0 < 0 ? -1.0 : 1.0 }) {
            flow.batteryWatts = b < 0.05 ? 0 : b * sign
        }

        flow.inputWatts = onAdapter && !telemetryBehind ? watts("SystemPowerIn") : nil
        flow.systemWatts = watts("SystemLoad")
        if flow.systemWatts == nil {
            if onAdapter, let input = flow.inputWatts, let battery = flow.batteryWatts {
                flow.systemWatts = max(0, input - battery)
            } else if !onAdapter, let battery = flow.batteryWatts, battery <= 0 {
                flow.systemWatts = -battery
            }
        }
        if onAdapter, flow.inputWatts == nil, let system = flow.systemWatts {
            // What the battery doesn't cover (or takes) comes from the charger.
            flow.inputWatts = max(0, system + (flow.batteryWatts ?? 0))
        }
        return flow
    }

    public enum BatteryDirection: Equatable, Sendable { case charging, discharging, idle }

    public var batteryDirection: BatteryDirection {
        guard let b = batteryWatts else { return onAdapter ? .idle : .discharging }
        if b > 0.3 { return .charging }
        if b < -0.3 { return .discharging }
        return .idle
    }

    /// How much of the charger's rating is in use, 0...1.
    public var adapterLoad: Double? {
        guard let rated = adapterRatedWatts, rated > 0, let input = inputWatts else { return nil }
        return min(1, max(0, input / rated))
    }

    /// One line for a card: "Charger 96 W · Mac 22 W · Battery +38 W".
    public var summary: String {
        var parts: [String] = []
        if onAdapter {
            parts.append("Charger " + (inputWatts.map(Self.format) ?? (adapterRatedWatts.map(Self.format) ?? "on")))
        }
        if let s = systemWatts { parts.append("Mac " + Self.format(s)) }
        if let b = batteryWatts, abs(b) >= 0.3 {
            parts.append("Battery " + (b > 0 ? "+" : "−") + Self.format(abs(b)))
        }
        return parts.isEmpty ? "Measuring…" : parts.joined(separator: " · ")
    }

    /// "22 W", "8.4 W", "0.6 W".
    public static func format(_ w: Double) -> String {
        guard w.isFinite else { return "–" }
        let v = abs(w)
        if v >= 20 { return "\(Int(v.rounded())) W" }
        return String(format: "%.1f W", v)
    }
}

/// How hot macOS thinks the Mac is (ProcessInfo.thermalState).
public enum ThermalLevel: Int, Equatable, Sendable, CaseIterable {
    case nominal = 0, fair, serious, critical

    public init(raw: Int) { self = ThermalLevel(rawValue: raw) ?? .nominal }

    public var title: String {
        switch self {
        case .nominal: return "Normal"
        case .fair: return "Warm"
        case .serious: return "Hot"
        case .critical: return "Critical"
        }
    }

    /// What it means for you.
    public var detail: String {
        switch self {
        case .nominal: return "Running at full speed."
        case .fair: return "A little warm. Full speed for now."
        case .serious: return "macOS is slowing the Mac down to cool it."
        case .critical: return "Very hot. macOS is slowing the Mac down a lot."
        }
    }

    /// macOS is holding performance back.
    public var isThrottling: Bool { self >= .serious }

    public var symbol: String {
        switch self {
        case .nominal: return "thermometer.low"
        case .fair: return "thermometer.medium"
        case .serious, .critical: return "thermometer.high"
        }
    }
}

extension ThermalLevel: Comparable {
    public static func < (a: ThermalLevel, b: ThermalLevel) -> Bool { a.rawValue < b.rawValue }
}
