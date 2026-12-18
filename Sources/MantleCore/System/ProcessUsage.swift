import Foundation

/// Cumulative counters for one process at one moment. Times are nanoseconds, energy nanojoules.
public struct ProcessSample: Equatable, Sendable {
    public var pid: Int32
    public var name: String
    public var cpuTime: UInt64
    public var memory: UInt64
    public var energy: UInt64
    public var gpuTime: UInt64

    public init(pid: Int32, name: String, cpuTime: UInt64, memory: UInt64, energy: UInt64 = 0, gpuTime: UInt64 = 0) {
        self.pid = pid; self.name = name; self.cpuTime = cpuTime
        self.memory = memory; self.energy = energy; self.gpuTime = gpuTime
    }
}

/// What one process used between two samples.
public struct ProcessUsage: Identifiable, Equatable, Sendable {
    public var id: Int32 { pid }
    public var pid: Int32
    public var name: String
    /// Share of one CPU core (1.0 = one full core), like Activity Monitor's % CPU / 100.
    public var cpu: Double
    public var memory: UInt64
    /// Share of the GPU's time, 0...1.
    public var gpu: Double
    /// Watts.
    public var power: Double
    /// Bytes per second downloaded and uploaded (only measured while the Network list is shown).
    public var netIn: Double
    public var netOut: Double

    public init(pid: Int32, name: String, cpu: Double, memory: UInt64, gpu: Double, power: Double,
                netIn: Double = 0, netOut: Double = 0) {
        self.pid = pid; self.name = name; self.cpu = cpu; self.memory = memory; self.gpu = gpu; self.power = power
        self.netIn = netIn; self.netOut = netOut
    }

    /// Adds network rates to the list. Processes nettop sees but the list doesn't (system
    /// services Mantle can't read the CPU of) join it as rows of their own.
    public static func merging(_ list: [ProcessUsage], network: [AppNetRate]) -> [ProcessUsage] {
        var out = list.map { p -> ProcessUsage in var p = p; p.netIn = 0; p.netOut = 0; return p }
        let index = Dictionary(out.enumerated().map { ($1.pid, $0) }, uniquingKeysWith: { a, _ in a })
        for r in network {
            if let i = index[r.pid] {
                out[i].netIn += r.inPerSecond
                out[i].netOut += r.outPerSecond
            } else {
                out.append(ProcessUsage(pid: r.pid, name: r.name, cpu: 0, memory: 0, gpu: 0, power: 0,
                                        netIn: r.inPerSecond, netOut: r.outPerSecond))
            }
        }
        return out
    }

    /// Compares two snapshots. Processes that are new in `current` show memory but no rates yet;
    /// counters that went backwards (a reused pid) count as zero.
    public static func between(_ previous: [ProcessSample], _ current: [ProcessSample],
                               interval: TimeInterval) -> [ProcessUsage] {
        let old = Dictionary(previous.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let ns = max(interval, 0.001) * 1_000_000_000
        func rate(_ now: UInt64, _ then: UInt64?) -> Double {
            guard let then, now >= then else { return 0 }
            return Double(now - then) / ns
        }
        return current.map { s in
            let p = old[s.pid].flatMap { $0.name == s.name ? $0 : nil }
            return ProcessUsage(pid: s.pid, name: s.name,
                                cpu: rate(s.cpuTime, p?.cpuTime),
                                memory: s.memory,
                                gpu: min(1, rate(s.gpuTime, p?.gpuTime)),
                                power: rate(s.energy, p?.energy))
        }
    }
}

/// How a process list is ranked.
public enum ProcessRanking: String, CaseIterable, Identifiable, Sendable {
    case cpu, memory, gpu, energy, network

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return "Memory"
        case .gpu: return "GPU"
        case .energy: return "Energy"
        case .network: return "Network"
        }
    }

    public func value(_ p: ProcessUsage) -> Double {
        switch self {
        case .cpu: return p.cpu
        case .memory: return Double(p.memory)
        case .gpu: return p.gpu
        case .energy: return p.power
        case .network: return p.netIn + p.netOut
        }
    }

    /// Highest first; ties broken by name so the list doesn't shuffle. Rows with nothing to
    /// show for this ranking are left out (except memory, which every process has).
    public func top(_ list: [ProcessUsage], limit: Int = 12) -> [ProcessUsage] {
        // Network rates are bytes per second: under 100 B/s is background chatter.
        list.filter { self == .memory || value($0) > (self == .network ? 100 : 0.0005) }
            .sorted { value($0) != value($1) ? value($0) > value($1)
                      : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .prefix(limit).map { $0 }
    }

    public func label(_ p: ProcessUsage) -> String {
        switch self {
        // A share of one core: an app on 2.5 cores is 250%, as in Activity Monitor
        // (Format.percent caps at 100%, which made every busy app read 100%).
        case .cpu: return p.cpu < 0.01 ? "<1%" : "\(Int((p.cpu * 100).rounded()))%"
        case .memory: return Format.memory(p.memory)
        case .gpu: return p.gpu < 0.01 ? "<1%" : Format.percent(p.gpu)
        case .energy: return p.power < 0.1 ? "<0.1 W" : String(format: "%.1f W", p.power)
        case .network: return "↓" + Format.rate(p.netIn) + "  ↑" + Format.rate(p.netOut)
        }
    }
}
