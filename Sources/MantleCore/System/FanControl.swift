import Foundation

public struct FanInfo: Hashable, Sendable, Identifiable, Codable {
    public var id: Int { index }
    public let index: Int
    public let currentRPM: Double
    public let minRPM: Double
    public let maxRPM: Double
    public let targetRPM: Double?
    public let isManual: Bool

    public init(index: Int, currentRPM: Double, minRPM: Double, maxRPM: Double,
                targetRPM: Double? = nil, isManual: Bool = false) {
        self.index = index
        self.currentRPM = currentRPM
        self.minRPM = minRPM
        self.maxRPM = maxRPM
        self.targetRPM = targetRPM
        self.isManual = isManual
    }

    /// 0...1 of the fan's own range.
    public var fraction: Double {
        guard maxRPM > minRPM else { return 0 }
        return min(max((currentRPM - minRPM) / (maxRPM - minRPM), 0), 1)
    }

    /// Turns a 0...100 percentage into an RPM the fan accepts.
    public func rpm(forPercent percent: Double) -> Double {
        let p = min(max(percent.isFinite ? percent : 0, 0), 100) / 100
        return (minRPM + (maxRPM - minRPM) * p).rounded()
    }

    /// Clamps any requested RPM to the fan's real limits.
    public func clampedRPM(_ rpm: Double) -> Double {
        guard rpm.isFinite else { return minRPM }
        return min(max(rpm, minRPM), maxRPM)
    }
}

/// What the user wants the fans to do.
public enum FanMode: Codable, Hashable, Sendable {
    /// macOS decides. This is always the safe fallback.
    case automatic
    /// A fixed percentage of each fan's range.
    case fixed(percent: Double)
    /// Percentage follows a temperature curve.
    case curve(FanCurve)
}

/// A temperature-to-speed curve: straight lines between points.
public struct FanCurve: Codable, Hashable, Sendable {
    public struct Point: Codable, Hashable, Sendable {
        public var celsius: Double
        public var percent: Double
        public init(celsius: Double, percent: Double) {
            self.celsius = celsius
            self.percent = percent
        }
    }

    public private(set) var points: [Point]

    public init(points: [Point]) {
        let cleaned = points
            .filter { $0.celsius.isFinite && $0.percent.isFinite }
            .map { Point(celsius: min(max($0.celsius, 0), 110), percent: min(max($0.percent, 0), 100)) }
            .sorted { $0.celsius < $1.celsius }
        // Fan curves must never go down as heat goes up.
        var monotonic: [Point] = []
        for p in cleaned {
            let floor = monotonic.last?.percent ?? 0
            monotonic.append(Point(celsius: p.celsius, percent: max(p.percent, floor)))
        }
        self.points = monotonic.isEmpty ? FanCurve.balanced.points : monotonic
    }

    public static let balanced = FanCurve(uncheckedPoints: [
        .init(celsius: 45, percent: 0), .init(celsius: 65, percent: 30),
        .init(celsius: 80, percent: 70), .init(celsius: 90, percent: 100),
    ])

    public static let quiet = FanCurve(uncheckedPoints: [
        .init(celsius: 55, percent: 0), .init(celsius: 75, percent: 25),
        .init(celsius: 88, percent: 70), .init(celsius: 95, percent: 100),
    ])

    public static let cool = FanCurve(uncheckedPoints: [
        .init(celsius: 40, percent: 20), .init(celsius: 60, percent: 50),
        .init(celsius: 75, percent: 85), .init(celsius: 85, percent: 100),
    ])

    private init(uncheckedPoints: [Point]) { self.points = uncheckedPoints }

    /// What to call this curve on screen: a preset's name, otherwise "Custom".
    /// (Never its debug description: that printed every point and broke the layout.)
    public var name: String {
        switch self {
        case .quiet: return "Quiet"
        case .balanced: return "Balanced"
        case .cool: return "Cool"
        default: return "Custom"
        }
    }

    public func percent(at celsius: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 100 }
        guard celsius.isFinite else { return 100 }  // Unknown temperature: be safe.
        if celsius <= first.celsius { return first.percent }
        if celsius >= last.celsius { return last.percent }
        for (a, b) in zip(points, points.dropFirst()) where celsius >= a.celsius && celsius <= b.celsius {
            let span = b.celsius - a.celsius
            guard span > 0 else { return b.percent }
            return a.percent + (b.percent - a.percent) * (celsius - a.celsius) / span
        }
        return last.percent
    }
}

/// Rules the privileged helper follows no matter what the app asks for.
public struct FanSafetyPolicy: Sendable, Equatable {
    /// If the app hasn't checked in for this long, fans go back to automatic.
    public var heartbeatTimeout: TimeInterval
    /// Above this temperature, fans go back to automatic (macOS will spin them up).
    public var emergencyCelsius: Double

    public init(heartbeatTimeout: TimeInterval = 15, emergencyCelsius: Double = 98) {
        self.heartbeatTimeout = heartbeatTimeout
        self.emergencyCelsius = emergencyCelsius
    }

    public enum Decision: Equatable, Sendable {
        case keep
        case revertToAutomatic(reason: String)
    }

    public func evaluate(lastHeartbeat: Date?, now: Date, hottestCelsius: Double?) -> Decision {
        guard let lastHeartbeat else { return .revertToAutomatic(reason: "no client") }
        if now.timeIntervalSince(lastHeartbeat) > heartbeatTimeout {
            return .revertToAutomatic(reason: "client stopped responding")
        }
        if let hot = hottestCelsius, hot >= emergencyCelsius {
            return .revertToAutomatic(reason: "temperature \(Int(hot))°C")
        }
        if hottestCelsius == nil {
            return .revertToAutomatic(reason: "temperature unreadable")
        }
        return .keep
    }
}

/// Computes the RPM to request for each fan for a given mode and temperature.
public enum FanPlanner {
    /// nil means "hand control back to macOS".
    public static func targets(mode: FanMode, fans: [FanInfo], hottestCelsius: Double?) -> [Int: Double]? {
        switch mode {
        case .automatic:
            return nil
        case .fixed(let percent):
            return Dictionary(uniqueKeysWithValues: fans.map { ($0.index, $0.rpm(forPercent: percent)) })
        case .curve(let curve):
            guard let hot = hottestCelsius else { return nil }
            let percent = curve.percent(at: hot)
            // Apple Silicon fans idle at 0 rpm. Forcing "minimum RPM" would spin up a fan
            // macOS had switched off, so the bottom of the curve means automatic.
            if percent <= 0 { return nil }
            return Dictionary(uniqueKeysWithValues: fans.map { ($0.index, $0.rpm(forPercent: percent)) })
        }
    }
}
