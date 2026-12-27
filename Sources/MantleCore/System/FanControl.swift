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
    /// Percentage follows a temperature curve (custom curves, and saves from before moods).
    case curve(FanCurve)
    /// Each fan set on its own: left to macOS, or held at a speed (in % or rpm).
    case manual([Int: FanTarget])
    /// A mood: a tuned curve plus how fast the fans may change, picked by what you're doing.
    case mood(FanMood)

    /// Every fan as fast as it goes.
    public static let fullSpeed = FanMode.fixed(percent: 100)

    /// The choices offered on screen.
    public enum Profile: String, CaseIterable, Identifiable, Sendable {
        case automatic, everyday, videos, aiWork, heavyLoad, max, manual, custom
        public var id: String { rawValue }

        /// What the picker shows, in order. Custom only appears while it's in use.
        public static let picker: [Profile] = [.automatic, .everyday, .videos, .aiWork, .heavyLoad, .max, .manual]

        public var mood: FanMood? {
            switch self {
            case .everyday: return .everyday
            case .videos: return .videos
            case .aiWork: return .aiWork
            case .heavyLoad: return .heavyLoad
            default: return nil
            }
        }

        public var title: String {
            if let mood { return mood.title }
            switch self {
            case .automatic: return "Let macOS decide"
            case .max: return "Full blast"
            case .manual: return "Manual"
            default: return "Custom curve"
            }
        }
        public var symbol: String {
            if let mood { return mood.symbol }
            switch self {
            case .automatic: return "apple.logo"
            case .max: return "wind"
            case .manual: return "slider.horizontal.3"
            default: return "chart.xyaxis.line"
            }
        }
        public var detail: String {
            if let mood { return mood.detail }
            switch self {
            case .automatic: return "Apple's own fan control, exactly as it ships. Mantle doesn't touch the fans."
            case .max: return "Every fan at full speed. Loud. Use it for a quick cool-down."
            case .manual: return "Set each fan yourself, in rpm or %."
            default: return "A curve from imported settings."
            }
        }
    }

    /// Which choice this mode shows as. A fixed speed other than 100% counts as manual.
    public var profile: Profile {
        switch self {
        case .automatic: return .automatic
        case .fixed(let p): return p >= 100 ? .max : .manual
        case .manual: return .manual
        case .mood(let m): return m.profile
        case .curve: return .custom
        }
    }

    /// Saves from before moods used three preset curves; they become the matching mood.
    /// Custom curves stay as they are.
    public var migrated: FanMode {
        guard case .curve(let c) = self else { return self }
        switch c {
        case .quiet: return .mood(.videos)
        case .balanced: return .mood(.everyday)
        case .cool: return .mood(.heavyLoad)
        default: return self
        }
    }

    /// Percentages from a file brought back into 0...100 (an absurd one would crash the label).
    public var sanitized: FanMode {
        switch self {
        case .fixed(let p): return .fixed(percent: p.isFinite ? min(max(p, 0), 100) : 0)
        case .manual(let t): return .manual(t.mapValues(\.sanitized))
        default: return self
        }
    }

    /// Follows the temperature (a curve or a mood), so it needs fresh readings in the background.
    public var followsTemperature: Bool {
        switch self {
        case .curve, .mood: return true
        default: return false
        }
    }

    /// A steady speed is asked for (fixed, or a manual fan not left to macOS), so it must be
    /// re-sent until it's in force. Curves are re-planned every sample anyway.
    public var holdsSteadySpeed: Bool {
        switch self {
        case .fixed: return true
        case .manual(let t): return t.values.contains { $0 != .automatic }
        case .automatic, .curve, .mood: return false
        }
    }

    /// Short name for tiles and menus.
    public var name: String {
        switch self {
        case .automatic: return "Automatic"
        case .fixed(let p): return p >= 100 ? "Full blast" : "Fixed \(Int(p))%"
        case .curve(let c): return c.name
        case .manual(let t): return t.values.allSatisfy { $0 == .automatic } ? "Automatic" : "Manual"
        case .mood(let m): return m.shortName
        }
    }

    /// The per-fan settings this mode amounts to, for editing in manual mode.
    public func manualTargets(for fans: [FanInfo]) -> [Int: FanTarget] {
        switch self {
        case .manual(let t): return t
        case .fixed(let p): return Dictionary(uniqueKeysWithValues: fans.map { ($0.index, FanTarget.percent(p)) })
        default: return [:]
        }
    }
}

/// One fan's setting in manual mode.
public enum FanTarget: Codable, Hashable, Sendable {
    case automatic
    case percent(Double)
    case rpm(Double)

    var sanitized: FanTarget {
        switch self {
        case .percent(let p): return .percent(p.isFinite ? min(max(p, 0), 100) : 0)
        case .rpm(let r): return .rpm(r.isFinite ? min(max(r, 0), 100_000) : 0)
        case .automatic: return self
        }
    }

    /// The RPM to ask for, or nil to leave the fan to macOS.
    public func rpm(for fan: FanInfo) -> Double? {
        switch self {
        case .automatic: return nil
        case .percent(let p): return fan.rpm(forPercent: p)
        case .rpm(let r): return fan.clampedRPM(r).rounded()
        }
    }

    /// 0...100 of the fan's range, for drawing (nil when automatic).
    public func percent(for fan: FanInfo) -> Double? {
        switch self {
        case .automatic: return nil
        case .percent(let p): return min(max(p.isFinite ? p : 0, 0), 100)
        case .rpm(let r):
            guard fan.maxRPM > fan.minRPM else { return 0 }
            return (fan.clampedRPM(r) - fan.minRPM) / (fan.maxRPM - fan.minRPM) * 100
        }
    }
}

/// How fan speeds are shown.
public enum FanUnit: String, Codable, CaseIterable, Sendable {
    case rpm, percent
    public var title: String { self == .rpm ? "RPM" : "%" }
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

    // Cool used to hold 20% even at 40 °C, so fans never stopped at idle. Now it rests
    // with macOS below 50 °C and only starts earlier and climbs faster than Balanced.
    public static let cool = FanCurve(uncheckedPoints: [
        .init(celsius: 50, percent: 0), .init(celsius: 60, percent: 35),
        .init(celsius: 72, percent: 75), .init(celsius: 82, percent: 100),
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
    /// At or above this temperature, every forced fan goes to full speed, whatever was asked.
    /// (It used to hand the fans back to macOS, but on Apple Silicon macOS then ran the fan at
    /// ~2,500 rpm with the chip at 102 °C: slower than Mantle's own full-speed boost.)
    public var emergencyCelsius: Double

    public init(heartbeatTimeout: TimeInterval = 15, emergencyCelsius: Double = 98) {
        self.heartbeatTimeout = heartbeatTimeout
        self.emergencyCelsius = emergencyCelsius
    }

    public enum Decision: Equatable, Sendable {
        case keep
        case revertToAutomatic(reason: String)
        /// Too hot: hold every fan at its maximum. Only while the app is alive and the
        /// temperature can be read; otherwise macOS takes over.
        case fullSpeed(reason: String)
    }

    public func evaluate(lastHeartbeat: Date?, now: Date, hottestCelsius: Double?) -> Decision {
        guard let lastHeartbeat else { return .revertToAutomatic(reason: "no client") }
        if now.timeIntervalSince(lastHeartbeat) > heartbeatTimeout {
            return .revertToAutomatic(reason: "client stopped responding")
        }
        guard let hot = hottestCelsius, hot.isFinite else {
            return .revertToAutomatic(reason: "temperature unreadable")
        }
        if hot >= emergencyCelsius {
            return .fullSpeed(reason: "temperature \(Int(hot))°C")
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
        case .mood(let mood):
            return targets(mode: .curve(mood.tuning.curve), fans: fans, hottestCelsius: hottestCelsius)
        case .manual(let perFan):
            // Fans left out (or set to automatic) stay with macOS.
            var out: [Int: Double] = [:]
            for fan in fans {
                if let rpm = perFan[fan.index]?.rpm(for: fan) { out[fan.index] = rpm }
            }
            return out.isEmpty ? nil : out
        }
    }
}

/// Evens out the hottest-sensor reading so one spiky sample doesn't rev the fans up and down.
/// Rises quickly (heat matters), falls slowly (no fan "breathing" after a burst).
public struct TemperatureSmoother: Sendable, Equatable {
    public private(set) var value: Double?
    public var rise: Double
    public var fall: Double

    public init(rise: Double = 0.6, fall: Double = 0.2) {
        self.rise = rise
        self.fall = fall
    }

    @discardableResult
    public mutating func add(_ sample: Double?) -> Double? {
        guard let sample, sample.isFinite else { return value }
        guard let v = value else { value = sample; return sample }
        let k = sample > v ? rise : fall
        value = v + (sample - v) * k
        return value
    }
}

/// Who may talk to the root fan helper: only Mantle itself, signed by the same developer team
/// as the helper. Without this any local process could drive the fans through the root helper.
public enum FanHelperAccess {
    public static let appIdentifier = "app.mantle.Mantle"

    /// A code-signing requirement for the connecting app, or nil when the helper has no team
    /// (ad-hoc signed): then nobody is trusted and the helper refuses every connection.
    public static func requirement(teamID: String?, appIdentifier: String = appIdentifier) -> String? {
        guard let teamID, isValidTeamID(teamID) else { return nil }
        return "identifier \"\(appIdentifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
    }

    /// Apple team IDs are 10 upper-case letters or digits. Anything else is refused, so the
    /// requirement string can't be bent by an odd value.
    public static func isValidTeamID(_ s: String) -> Bool {
        s.count == 10 && s.allSatisfy { ($0.isASCII && $0.isUppercase && $0.isLetter) || ($0.isASCII && $0.isNumber) }
    }
}
