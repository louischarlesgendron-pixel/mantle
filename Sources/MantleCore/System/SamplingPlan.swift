import Foundation

/// What to measure on a given one-second tick. Mantle measures everything while you can
/// see it, and almost nothing while the panel is closed: only what the menu bar shows,
/// what alerts watch and what a fan curve needs, and less often.
public struct SamplingPlan: Equatable, Sendable {
    /// CPU, memory, disk, network, battery.
    public var stats = false
    public var gpu = false
    /// Temperatures and fans (the SMC).
    public var smc = false
    /// Every app's CPU, memory, GPU and energy (the Activity page).
    public var processes = false
    /// Keep the graphs' history (only drawn while visible).
    public var histories = false

    public static let nothing = SamplingPlan()

    public struct Needs: Sendable {
        public var systemFeature = true
        public var fansFeature = true
        public var readouts: Set<MenuBarReadout> = []
        public var alertsOn = false
        public var alertsWatchTemperature = false
        public var fanCurve = false
        public var watchingProcesses = false
        public init() {}
    }

    /// Seconds between background checks for alerts and fan curves while the panel is closed.
    public static let alertEvery = 5
    public static let fanCurveEvery = 3

    public static func at(tick: Int, panelVisible: Bool, refreshEvery: Int, needs n: Needs) -> SamplingPlan {
        let refresh = max(1, refreshEvery)
        var plan = SamplingPlan()
        if panelVisible {
            guard tick % refresh == 0 else { return .nothing }
            plan.stats = n.systemFeature || n.alertsOn || !n.readouts.isEmpty
            plan.gpu = n.systemFeature
            plan.smc = n.fansFeature || n.readouts.contains(.temperature) || n.alertsWatchTemperature || n.fanCurve
            plan.processes = n.watchingProcesses
            plan.histories = true
            return plan
        }
        let readoutTick = !n.readouts.isEmpty && tick % refresh == 0
        let alertTick = n.alertsOn && tick % alertEvery == 0
        if readoutTick || alertTick { plan.stats = true }
        if readoutTick && n.readouts.contains(.temperature) { plan.smc = true }
        if alertTick && n.alertsWatchTemperature { plan.smc = true }
        if n.fanCurve && tick % fanCurveEvery == 0 { plan.smc = true }
        return plan
    }
}
