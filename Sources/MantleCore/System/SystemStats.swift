import Foundation

/// Raw CPU tick counters, summed over all cores.
public struct CPUTicks: Equatable, Sendable {
    public var user: UInt64
    public var system: UInt64
    public var idle: UInt64
    public var nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    public var total: UInt64 { user &+ system &+ idle &+ nice }
}

public struct CPUUsage: Equatable, Sendable {
    public var user: Double
    public var system: Double
    public var total: Double { min(user + system, 1) }

    public init(user: Double, system: Double) {
        self.user = user
        self.system = system
    }

    public static let zero = CPUUsage(user: 0, system: 0)

    /// Usage between two samples. Counters that went backwards (a reset) give zero
    /// instead of a nonsense spike.
    public static func between(_ old: CPUTicks, _ new: CPUTicks) -> CPUUsage {
        func delta(_ a: UInt64, _ b: UInt64) -> Double { b >= a ? Double(b - a) : 0 }
        let user = delta(old.user, new.user) + delta(old.nice, new.nice)
        let system = delta(old.system, new.system)
        let idle = delta(old.idle, new.idle)
        let total = user + system + idle
        guard total > 0 else { return .zero }
        return CPUUsage(user: user / total, system: system / total)
    }
}

/// Memory figures in bytes, calculated the way Activity Monitor presents them.
public struct MemoryStats: Equatable, Sendable {
    public var total: UInt64
    public var wired: UInt64
    public var compressed: UInt64
    /// "App memory": anonymous pages minus purgeable ones.
    public var app: UInt64
    public var cached: UInt64
    public var free: UInt64

    public init(total: UInt64, wired: UInt64, compressed: UInt64, app: UInt64, cached: UInt64, free: UInt64) {
        self.total = total
        self.wired = wired
        self.compressed = compressed
        self.app = app
        self.cached = cached
        self.free = free
    }

    public var used: UInt64 { min(total, wired &+ compressed &+ app) }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    /// Builds stats from vm_statistics64 page counts.
    public static func fromPages(pageSize: UInt64, total: UInt64, free: UInt64, wired: UInt64,
                                 compressed: UInt64, internal anonymous: UInt64, purgeable: UInt64,
                                 external: UInt64) -> MemoryStats {
        let app = anonymous > purgeable ? anonymous - purgeable : 0
        return MemoryStats(
            total: total,
            wired: wired &* pageSize,
            compressed: compressed &* pageSize,
            app: app &* pageSize,
            cached: (external &+ purgeable) &* pageSize,
            free: free &* pageSize
        )
    }
}

public struct DiskStats: Equatable, Sendable {
    public var total: Int64
    public var available: Int64

    public init(total: Int64, available: Int64) {
        self.total = total
        self.available = available
    }

    public var used: Int64 { max(0, total - available) }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

public struct NetworkCounters: Equatable, Sendable {
    public var bytesIn: UInt64
    public var bytesOut: UInt64
    public var time: TimeInterval

    public init(bytesIn: UInt64, bytesOut: UInt64, time: TimeInterval) {
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.time = time
    }
}

public struct NetworkRate: Equatable, Sendable {
    public var inPerSecond: Double
    public var outPerSecond: Double

    public init(inPerSecond: Double, outPerSecond: Double) {
        self.inPerSecond = inPerSecond
        self.outPerSecond = outPerSecond
    }

    public static let zero = NetworkRate(inPerSecond: 0, outPerSecond: 0)

    public static func between(_ old: NetworkCounters, _ new: NetworkCounters) -> NetworkRate {
        let dt = new.time - old.time
        guard dt > 0 else { return .zero }
        // An interface going away makes counters drop; treat that as zero, not negative.
        let dIn = new.bytesIn >= old.bytesIn ? Double(new.bytesIn - old.bytesIn) : 0
        let dOut = new.bytesOut >= old.bytesOut ? Double(new.bytesOut - old.bytesOut) : 0
        return NetworkRate(inPerSecond: dIn / dt, outPerSecond: dOut / dt)
    }
}

public struct BatteryInfo: Equatable, Sendable {
    public var percent: Int
    public var isCharging: Bool
    public var isPluggedIn: Bool
    /// Minutes to empty (on battery) or to full (charging). nil while macOS is still estimating.
    public var minutesRemaining: Int?
    public var cycleCount: Int?
    public var healthPercent: Int?

    public init(percent: Int, isCharging: Bool, isPluggedIn: Bool, minutesRemaining: Int? = nil,
                cycleCount: Int? = nil, healthPercent: Int? = nil) {
        self.percent = percent
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.minutesRemaining = minutesRemaining
        self.cycleCount = cycleCount
        self.healthPercent = healthPercent
    }

    /// Parses an IOPowerSources description dictionary (the keys are the documented
    /// kIOPSxxxKey string values). Returns nil for anything that isn't an internal battery.
    public static func parse(_ d: [String: Any]) -> BatteryInfo? {
        guard (d["Type"] as? String) == "InternalBattery" else { return nil }
        guard let current = (d["Current Capacity"] as? NSNumber)?.doubleValue,
              let max = (d["Max Capacity"] as? NSNumber)?.doubleValue, max > 0 else { return nil }
        let percent = Int((current / max * 100).rounded())
        let charging = (d["Is Charging"] as? NSNumber)?.boolValue ?? false
        let plugged = (d["Power Source State"] as? String) == "AC Power"
        let key = charging ? "Time to Full Charge" : "Time to Empty"
        var minutes = (d[key] as? NSNumber)?.intValue
        if let m = minutes, m < 0 || m > 60 * 48 { minutes = nil }  // -1 means "calculating"
        if plugged && !charging { minutes = nil }
        return BatteryInfo(percent: Swift.max(0, Swift.min(100, percent)), isCharging: charging,
                           isPluggedIn: plugged, minutesRemaining: minutes)
    }
}

/// Fixed-size history for graphs. Oldest values drop off the front.
public struct RingBuffer<Element>: Sendable where Element: Sendable {
    public private(set) var values: [Element] = []
    public let capacity: Int

    public init(capacity: Int) { self.capacity = max(1, capacity) }

    public mutating func append(_ value: Element) {
        values.append(value)
        if values.count > capacity { values.removeFirst(values.count - capacity) }
    }
}

/// Deterministic formatting (decimal units, like Finder and Activity Monitor),
/// so tests don't depend on the machine's locale.
public enum Format {
    public static func bytes(_ value: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var v = max(0, value.isFinite ? value : 0)
        var i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        // 999.6 KB would print as "1000 KB": carry it to "1.0 MB" instead.
        if i > 0, v >= 999.5, i < units.count - 1 { v /= 1000; i += 1 }
        if i == 0 { return "\(Int(v)) B" }
        return v >= 100 ? String(format: "%.0f %@", v, units[i]) : String(format: "%.1f %@", v, units[i])
    }

    public static func bytes(_ value: UInt64) -> String { bytes(Double(value)) }
    public static func bytes(_ value: Int64) -> String { bytes(Double(value)) }

    /// RAM is sold and shown by macOS in binary units: 32 GiB displays as "32 GB".
    public static func memory(_ value: UInt64) -> String {
        let gib = Double(value) / 1_073_741_824
        if gib >= 1 { return gib >= 100 ? String(format: "%.0f GB", gib) : String(format: "%.1f GB", gib) }
        return String(format: "%.0f MB", Double(value) / 1_048_576)
    }

    public static func rate(_ bytesPerSecond: Double) -> String { bytes(bytesPerSecond) + "/s" }

    public static func percent(_ fraction: Double) -> String {
        let f = fraction.isFinite ? fraction : 0
        return "\(Int((min(max(f, 0), 1) * 100).rounded()))%"
    }

    public static func duration(minutes: Int) -> String {
        let m = max(0, minutes)
        return m >= 60 ? "\(m / 60)h \(String(format: "%02d", m % 60))m" : "\(m)m"
    }

    public static func countdown(seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "–" }   // Int(nan) would crash
        let s = max(0, Int(min(seconds, 359_999).rounded(.up)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    public static func celsius(_ value: Double) -> String {
        value.isFinite ? "\(Int(value.rounded()))°" : "–"
    }
}


extension NetworkCounters {
    /// Only the links traffic really leaves by: Ethernet/Wi-Fi (en*) and cellular (pdp_ip*).
    /// A VPN tunnel (utun, ipsec) carries the same bytes as the en* link under it, so adding
    /// both doubled the rate; AirDrop (awdl, llw), bridges and 6to4 aren't internet traffic.
    public static func countsTowardThroughput(interface name: String) -> Bool {
        name.hasPrefix("en") || name.hasPrefix("pdp_ip")
    }
}
