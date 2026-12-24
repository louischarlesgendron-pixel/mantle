import Foundation

/// Fan "moods": pick what you're doing, and the fans follow a curve tuned for it.
///
/// Every mood leaves the fans to macOS while the chip is cool (Apple Silicon fans can stop
/// completely), takes over only above its own starting temperature, changes speed gradually
/// (no revving up and down), and hands the fans back to macOS once the chip has cooled
/// well below where it started. The safety rules in `FanGovernor` sit on top of every mood.
public enum FanMood: String, Codable, CaseIterable, Identifiable, Sendable {
    case everyday, videos, aiWork, heavyLoad

    public var id: String { rawValue }

    /// The phrase shown in the picker.
    public var title: String {
        switch self {
        case .everyday: return "Just working"
        case .videos: return "Watching videos"
        case .aiWork: return "Running AI, cool but quiet"
        case .heavyLoad: return "Gaming or exporting"
        }
    }

    /// For tiles and menus with little room.
    public var shortName: String {
        switch self {
        case .everyday: return "Working"
        case .videos: return "Videos"
        case .aiWork: return "AI"
        case .heavyLoad: return "Gaming"
        }
    }

    public var symbol: String {
        switch self {
        case .everyday: return "laptopcomputer"
        case .videos: return "play.tv"
        case .aiWork: return "sparkles"
        case .heavyLoad: return "flame"
        }
    }

    public var detail: String {
        switch self {
        case .everyday:
            return "Silent when cool. Starts cooling a little earlier than macOS once the chip passes 60 °C."
        case .videos:
            return "As quiet as it gets. Fans only come on past 75 °C and change very slowly, so a short spike never makes them rev."
        case .aiWork:
            return "For long, heavy jobs. Starts early with a low, steady hum instead of waiting and then roaring. Ignores short spikes."
        case .heavyLoad:
            return "Most cooling. Fans start at 50 °C and reach full speed by 78 °C. Loud under load, but the chip stays fast."
        }
    }

    var profile: FanMode.Profile {
        switch self {
        case .everyday: return .everyday
        case .videos: return .videos
        case .aiWork: return .aiWork
        case .heavyLoad: return .heavyLoad
        }
    }

    public var tuning: FanMoodTuning {
        switch self {
        case .everyday:
            return FanMoodTuning(curve: FanCurve(points: [
                .init(celsius: 60, percent: 0), .init(celsius: 70, percent: 20), .init(celsius: 80, percent: 45),
                .init(celsius: 88, percent: 75), .init(celsius: 94, percent: 100),
            ]), releaseGap: 6, rise: 0.5, fall: 0.15, rampUpPerSecond: 6, rampDownPerSecond: 2)
        case .videos:
            return FanMoodTuning(curve: FanCurve(points: [
                .init(celsius: 75, percent: 0), .init(celsius: 84, percent: 20), .init(celsius: 91, percent: 55),
                .init(celsius: 96, percent: 100),
            ]), releaseGap: 6, rise: 0.25, fall: 0.1, rampUpPerSecond: 3, rampDownPerSecond: 1.5)
        case .aiWork:
            return FanMoodTuning(curve: FanCurve(points: [
                .init(celsius: 55, percent: 0), .init(celsius: 65, percent: 25), .init(celsius: 78, percent: 40),
                .init(celsius: 86, percent: 55), .init(celsius: 92, percent: 80), .init(celsius: 96, percent: 100),
            ]), releaseGap: 8, rise: 0.15, fall: 0.05, rampUpPerSecond: 2, rampDownPerSecond: 1)
        case .heavyLoad:
            return FanMoodTuning(curve: FanCurve(points: [
                .init(celsius: 50, percent: 0), .init(celsius: 60, percent: 40), .init(celsius: 70, percent: 75),
                .init(celsius: 78, percent: 100),
            ]), releaseGap: 6, rise: 0.7, fall: 0.2, rampUpPerSecond: 15, rampDownPerSecond: 3)
        }
    }
}

/// How a mood (or a plain curve) drives the fans.
public struct FanMoodTuning: Equatable, Sendable {
    public var curve: FanCurve
    /// Once Mantle has taken the fans, it keeps them until the chip is this many °C below the
    /// curve's starting point. Without this gap a chip sitting right at the start temperature
    /// would switch the fans on and off every few seconds.
    public var releaseGap: Double
    /// Temperature smoothing (see `TemperatureSmoother`).
    public var rise: Double
    public var fall: Double
    /// Most the fan speed may change per second, in % of its range, going up and down.
    public var rampUpPerSecond: Double
    public var rampDownPerSecond: Double

    public init(curve: FanCurve, releaseGap: Double = 6, rise: Double = 0.6, fall: Double = 0.2,
                rampUpPerSecond: Double = 10, rampDownPerSecond: Double = 3) {
        self.curve = curve
        self.releaseGap = max(0, releaseGap)
        self.rise = min(max(rise, 0.01), 1)
        self.fall = min(max(fall, 0.01), 1)
        self.rampUpPerSecond = max(0.1, rampUpPerSecond)
        self.rampDownPerSecond = max(0.1, rampDownPerSecond)
    }
}

public extension FanCurve {
    /// The hottest temperature at which this curve still asks for 0%: up to here, macOS keeps
    /// the fans. nil when the curve never asks for 0% (it always runs the fans).
    var restCelsius: Double? {
        var rest: Double?
        for p in points {
            guard p.percent <= 0 else { break }
            rest = p.celsius
        }
        return rest
    }
}

/// The rules that keep any forced fan speed safe, and what drives the fans each sample.
///
/// Stateful (smoothing, ramps, safety boost), so keep one and feed it every reading.
public struct FanGovernor: Sendable {
    /// Why the fans are where they are, for the status line.
    public enum Reason: Equatable, Sendable {
        /// Automatic: macOS has the fans.
        case macOS
        /// A mood is on but the chip is cool, so macOS has the fans.
        case resting
        /// A mood or curve holds the fans at this % of their range.
        case following(percent: Double)
        /// Manual or a fixed speed.
        case steady
        /// Running on battery with "macOS on battery" on: macOS has the fans.
        case batteryPause
        /// No temperature to go by: macOS has the fans.
        case noTemperature
        /// The fans haven't been read yet.
        case waiting
        /// Too hot, or macOS reports it is slowing the Mac down: every fan at full speed.
        case safetyBoost(why: String)
    }

    public struct Input: Sendable {
        public var mode: FanMode
        public var fans: [FanInfo]
        /// Hottest CPU sensor right now (unsmoothed).
        public var celsius: Double?
        public var thermal: ThermalLevel
        public var onBattery: Bool
        /// Moods and curves hand the fans to macOS while on battery.
        public var pauseOnBattery: Bool
        public var now: Date

        public init(mode: FanMode, fans: [FanInfo], celsius: Double?, thermal: ThermalLevel = .nominal,
                    onBattery: Bool = false, pauseOnBattery: Bool = true, now: Date = Date()) {
            self.mode = mode; self.fans = fans; self.celsius = celsius; self.thermal = thermal
            self.onBattery = onBattery; self.pauseOnBattery = pauseOnBattery; self.now = now
        }
    }

    public struct Output: Equatable, Sendable {
        /// RPM per fan to force; nil = hand every fan to macOS; empty = fans not read yet.
        public var targets: [Int: Double]?
        public var reason: Reason
    }

    /// Safety boost starts when the smoothed reading reaches this, or a raw reading reaches
    /// `boostRawCelsius` (one short spike alone doesn't trigger it).
    public static let boostCelsius: Double = 95
    public static let boostRawCelsius: Double = 97
    /// …and ends once the smoothed reading is back down here.
    public static let boostEndCelsius: Double = 88

    public private(set) var smoothed: Double?
    /// Fan % (of range) the mood holds right now, after ramping. nil while macOS has the fans.
    public private(set) var percent: Double?
    public private(set) var boosting = false
    private var lastTime: Date?
    private var smoother = TemperatureSmoother()
    /// The safety boost's own reading: always quick to rise, whatever the mood's smoothing,
    /// so a slow mood (AI, Videos) never delays it.
    private var guardSmoother = TemperatureSmoother(rise: 0.6, fall: 0.2)

    public init() {}

    public mutating func plan(_ input: Input) -> Output {
        let raw = input.celsius.flatMap { $0.isFinite ? $0 : nil }
        // Keep smoothed readings going in every mode, so the safety boost and a newly picked
        // mood start from a settled value instead of a single sample.
        let t = Self.tuning(for: input.mode) ?? FanMoodTuning(curve: .balanced)
        smoother.rise = t.rise
        smoother.fall = t.fall
        smoothed = smoother.add(raw)
        let hot = guardSmoother.add(raw)
        let dt = lastTime.map { min(max(input.now.timeIntervalSince($0), 0), 10) } ?? 1
        lastTime = input.now

        if input.mode.leavesFansToMacOS {
            percent = nil; boosting = false
            return Output(targets: nil, reason: .macOS)
        }

        // Battery pause comes first: on battery a mood never forces anything.
        if input.mode.followsTemperature, input.onBattery, input.pauseOnBattery {
            percent = nil; boosting = false
            return Output(targets: nil, reason: .batteryPause)
        }

        if input.fans.isEmpty { return Output(targets: [:], reason: .waiting) }

        // Safety boost, over every forced mode (moods, curves, manual, fixed).
        if boosting {
            // An unreadable temperature also ends it: then macOS (and the helper) take over.
            let cooled: Bool
            if let raw, let hot { cooled = hot <= Self.boostEndCelsius && raw < Self.boostRawCelsius }
            else { cooled = true }
            if cooled && input.thermal < .serious { boosting = false }
        } else if (raw != nil && (hot ?? 0) >= Self.boostCelsius) || (raw ?? 0) >= Self.boostRawCelsius
                    || input.thermal >= .serious {
            boosting = true
        }
        if boosting {
            percent = 100
            let why: String
            if input.thermal >= .serious { why = "macOS says the Mac is \(input.thermal.title.lowercased())" }
            else { why = "the chip is at \(Int((hot ?? raw ?? 0).rounded())) °C" }
            return Output(targets: Self.all(input.fans, percent: 100), reason: .safetyBoost(why: why))
        }

        switch input.mode {
        case .automatic:
            return Output(targets: nil, reason: .macOS)
        case .fixed, .manual:
            percent = nil
            let targets = FanPlanner.targets(mode: input.mode, fans: input.fans, hottestCelsius: raw)
            return Output(targets: targets, reason: targets == nil ? .macOS : .steady)
        case .curve, .mood:
            // A stale reading isn't good enough to hold the fans on.
            guard raw != nil, let s = smoothed else {
                percent = nil
                return Output(targets: nil, reason: .noTemperature)
            }
            let desired = t.curve.percent(at: s)
            let rest = t.curve.restCelsius
            if percent == nil {
                // Take over only above the curve's starting point.
                guard rest.map({ s > $0 }) ?? true else { return Output(targets: nil, reason: .resting) }
                percent = 0
            }
            var p = percent ?? 0
            if desired > p { p = min(desired, p + t.rampUpPerSecond * dt) }
            else { p = max(desired, p - t.rampDownPerSecond * dt) }
            percent = p
            // Hand back to macOS once well below the start and the fans have wound down.
            if let rest, s < rest - t.releaseGap, p <= 0 {
                percent = nil
                return Output(targets: nil, reason: .resting)
            }
            return Output(targets: Self.all(input.fans, percent: p), reason: .following(percent: p))
        }
    }

    /// The tuning a mode follows, or nil for modes that don't follow temperature.
    public static func tuning(for mode: FanMode) -> FanMoodTuning? {
        switch mode {
        case .mood(let m): return m.tuning
        case .curve(let c): return FanMoodTuning(curve: c)
        default: return nil
        }
    }

    private static func all(_ fans: [FanInfo], percent: Double) -> [Int: Double] {
        Dictionary(uniqueKeysWithValues: fans.map { ($0.index, $0.rpm(forPercent: percent)) })
    }
}

public extension FanGovernor.Reason {
    /// One line for under the picker, saying who has the fans and why.
    var summary: String {
        switch self {
        case .macOS: return "macOS is controlling the fans."
        case .resting: return "Chip is cool, so macOS has the fans (they can stop completely)."
        case .following(let p): return "Mantle holds the fans at \(Int(p.rounded()))% of their range."
        case .steady: return "Mantle holds the speed you set."
        case .batteryPause: return "On battery, so macOS has the fans. Change this in Settings > Fans."
        case .noTemperature: return "Can't read the chip temperature, so macOS has the fans."
        case .waiting: return "Reading the fans…"
        case .safetyBoost(let why): return "Safety boost: full speed because \(why)."
        }
    }
}

public extension FanMode {
    /// Asks Mantle to force nothing at all: Automatic, or Manual with every fan on automatic.
    var leavesFansToMacOS: Bool {
        switch self {
        case .automatic: return true
        case .manual(let t): return t.values.allSatisfy { $0 == .automatic }
        default: return false
        }
    }
}

/// Checks that what the SMC reports matches what Mantle asked for. If a fan Mantle is
/// forcing shows as automatic (the helper's watchdog released it after sleep, or another
/// app changed it), the target must be sent again; otherwise the app would believe the
/// fans are held while macOS has them.
public enum FanDrift {
    public static func needsReapply(expected: [Int: Double]?, fans: [FanInfo]) -> Bool {
        guard let expected, !expected.isEmpty else { return false }
        for fan in fans where expected[fan.index] != nil {
            if !fan.isManual { return true }
            if let want = expected[fan.index], let target = fan.targetRPM, abs(target - want) > 150 { return true }
        }
        return false
    }
}

/// "Keep this mood for…": hands the fans back to macOS after a while.
public enum FanModeDuration: String, Codable, CaseIterable, Identifiable, Sendable {
    case untilChanged, oneHour, threeHours, eightHours
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .untilChanged: return "Until I change it"
        case .oneHour: return "For 1 hour"
        case .threeHours: return "For 3 hours"
        case .eightHours: return "For 8 hours"
        }
    }
    public var seconds: TimeInterval? {
        switch self {
        case .untilChanged: return nil
        case .oneHour: return 3600
        case .threeHours: return 3 * 3600
        case .eightHours: return 8 * 3600
        }
    }
    public func endDate(from now: Date) -> Date? { seconds.map { now.addingTimeInterval($0) } }

    /// A mode that isn't Automatic, whose end time has passed.
    public static func hasExpired(mode: FanMode, until: Date?, now: Date) -> Bool {
        guard mode != .automatic, let until else { return false }
        return now >= until
    }
}

/// Whether this Mac has fans, once known.
public enum FanHardware: Equatable, Sendable {
    case unknown
    case none
    case fans(Int)

    /// Reads the SMC's fan count: nil (SMC unreadable) stays unknown.
    public init(fanCount: Int?) {
        guard let n = fanCount else { self = .unknown; return }
        self = n > 0 ? .fans(n) : .none
    }

    /// What the SMC's keys say. A fanless MacBook Air has no `FNum` key at all (it isn't
    /// "0", it's missing), and no `F0Ac` (fan 0's speed) either: that means no fans. A
    /// present `FNum` that can't be read stays unknown, so a read error never hides controls.
    public init(fnumExists: Bool, fnum: Double?, firstFanExists: Bool) {
        if fnumExists {
            self.init(fanCount: fnum.flatMap { $0.isFinite && $0 >= 0 ? Int($0) : nil })
        } else {
            self = firstFanExists ? .unknown : .none
        }
    }

    /// The fan count to remember between launches (nil while unknown).
    public var savedCount: Int? {
        switch self {
        case .unknown: return nil
        case .none: return 0
        case .fans(let n): return n
        }
    }

    /// Fan controls show unless the Mac is known to have none.
    public var showsControls: Bool { self != .none }
}
