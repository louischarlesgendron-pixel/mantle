import Foundation

public enum AlertMetric: String, Codable, CaseIterable, Sendable {
    case cpu, memory, disk, battery, temperature

    public var title: String {
        switch self {
        case .cpu: return "High CPU load"
        case .memory: return "High memory use"
        case .disk: return "Low disk space"
        case .battery: return "Low battery"
        case .temperature: return "High temperature"
        }
    }

    /// Battery and disk alert when the value falls; the rest when it rises.
    public var firesBelow: Bool { self == .battery }
}

public struct AlertRule: Codable, Hashable, Sendable, Identifiable {
    public var id: AlertMetric { metric }
    public var metric: AlertMetric
    public var enabled: Bool
    /// Percent for cpu, memory, disk-used and battery; °C for temperature.
    public var threshold: Double
    /// How long the condition must hold before the alert fires.
    public var sustain: TimeInterval
    /// Minimum time between two alerts of this kind.
    public var cooldown: TimeInterval

    public init(metric: AlertMetric, enabled: Bool, threshold: Double, sustain: TimeInterval, cooldown: TimeInterval) {
        self.metric = metric
        self.enabled = enabled
        self.threshold = threshold
        self.sustain = sustain
        self.cooldown = cooldown
    }

    public static let defaults: [AlertRule] = [
        AlertRule(metric: .cpu, enabled: false, threshold: 90, sustain: 120, cooldown: 1800),
        AlertRule(metric: .memory, enabled: false, threshold: 92, sustain: 120, cooldown: 1800),
        AlertRule(metric: .disk, enabled: true, threshold: 95, sustain: 0, cooldown: 6 * 3600),
        AlertRule(metric: .battery, enabled: true, threshold: 15, sustain: 0, cooldown: 3600),
        AlertRule(metric: .temperature, enabled: false, threshold: 95, sustain: 60, cooldown: 1800),
    ]

    func isBreached(_ value: Double) -> Bool {
        metric.firesBelow ? value <= threshold : value >= threshold
    }

    /// The value has to come back this far past the threshold before the alert re-arms,
    /// so a reading hovering on the line doesn't spam notifications.
    func isRecovered(_ value: Double) -> Bool {
        // Normally 5, but never so wide that recovering is impossible (a 5% CPU alert
        // could never fall below 0%, so it fired only once per launch).
        if metric.firesBelow {
            let margin = min(5.0, max(0.5, (100 - threshold) / 2))
            return value > threshold + margin
        }
        let margin = metric == .temperature ? 5.0 : min(5.0, max(0.5, threshold / 2))
        return value < threshold - margin
    }
}

/// Feeds samples through rules and says when to notify.
public struct AlertEvaluator: Sendable {
    private struct State: Sendable {
        var breachStart: Date?
        var lastFired: Date?
        var armed = true
    }

    private var states: [AlertMetric: State] = [:]

    public init() {}

    /// Returns true when a notification should go out for this sample.
    /// For battery, pass `isCharging` so a plugged-in Mac doesn't warn.
    public mutating func feed(_ rule: AlertRule, value: Double, at now: Date, suppressed: Bool = false) -> Bool {
        var s = states[rule.metric] ?? State()
        defer { states[rule.metric] = s }
        guard rule.enabled, value.isFinite, !suppressed else {
            s.breachStart = nil
            if suppressed { s.armed = true }
            return false
        }
        if rule.isRecovered(value) { s.armed = true }
        guard rule.isBreached(value) else {
            s.breachStart = nil
            return false
        }
        let start = s.breachStart ?? now
        s.breachStart = start
        guard s.armed, now.timeIntervalSince(start) >= rule.sustain else { return false }
        if let last = s.lastFired, now.timeIntervalSince(last) < rule.cooldown { return false }
        s.lastFired = now
        s.armed = false
        return true
    }
}
