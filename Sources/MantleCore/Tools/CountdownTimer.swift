import Foundation

/// A kitchen timer: start, pause, resume, add time. Works from timestamps, so it stays
/// right however often it's checked.
public struct CountdownTimer: Equatable, Sendable {
    public private(set) var duration: TimeInterval = 0
    /// When it ends, while running.
    public private(set) var endsAt: Date?
    /// Time left, while paused.
    public private(set) var pausedRemaining: TimeInterval?

    public static let presets: [TimeInterval] = [60, 5 * 60, 10 * 60, 15 * 60, 25 * 60, 60 * 60]

    public init() {}

    public var isRunning: Bool { endsAt != nil }
    public var isPaused: Bool { pausedRemaining != nil }
    public var isActive: Bool { isRunning || isPaused }

    public func remaining(at now: Date = Date()) -> TimeInterval? {
        if let p = pausedRemaining { return p }
        guard let endsAt else { return nil }
        return max(0, endsAt.timeIntervalSince(now))
    }

    /// 1 when just started, 0 when done.
    public func fraction(at now: Date = Date()) -> Double {
        guard duration > 0, let r = remaining(at: now) else { return 0 }
        return r / duration
    }

    public mutating func start(_ seconds: TimeInterval, at now: Date = Date()) {
        duration = max(1, seconds)
        endsAt = now.addingTimeInterval(duration)
        pausedRemaining = nil
    }

    public mutating func pause(at now: Date = Date()) {
        // Already at zero (the Mac slept through the end, say): leave it running so the next
        // check reports it finished, instead of parking it at "Paused 0:00" forever.
        guard let r = remaining(at: now), isRunning, r > 0 else { return }
        pausedRemaining = r
        endsAt = nil
    }

    public mutating func resume(at now: Date = Date()) {
        guard let p = pausedRemaining else { return }
        endsAt = now.addingTimeInterval(p)
        pausedRemaining = nil
    }

    public mutating func add(_ seconds: TimeInterval, at now: Date = Date()) {
        if let p = pausedRemaining { pausedRemaining = max(0, p + seconds); duration = max(1, duration + seconds) }
        else if let e = endsAt { endsAt = e.addingTimeInterval(seconds); duration = max(duration, e.addingTimeInterval(seconds).timeIntervalSince(now)) }
    }

    public mutating func cancel() { self = CountdownTimer() }

    /// True once, the first time it's checked after reaching zero (then it resets).
    public mutating func finished(at now: Date = Date()) -> Bool {
        guard let endsAt, now >= endsAt else { return false }
        cancel()
        return true
    }
}
