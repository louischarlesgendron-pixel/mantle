import Foundation

/// Keyboard cleaning: keys, clicks and the trackpad do nothing for a while, so you can wipe
/// them. It ends by itself, or early when you hold Esc and Return together for a few seconds
/// (two keys at opposite corners, which a cloth doesn't press together by accident).
public struct CleanSession: Equatable, Sendable {
    /// Esc, Return and the keypad's Enter.
    public static let escape: Int64 = 53
    public static let returnKeys: Set<Int64> = [36, 76]
    public static let durations: [TimeInterval] = [15, 30, 60, 120]
    public static let defaultDuration: TimeInterval = 30
    public static let unlockHold: TimeInterval = 3

    public var startedAt: Date
    public var duration: TimeInterval
    public private(set) var keysDown: Set<Int64> = []
    /// When Esc and Return started being held together (and nothing else).
    public private(set) var holdStart: Date?

    public init(startedAt: Date, duration: TimeInterval = defaultDuration) {
        self.startedAt = startedAt
        self.duration = min(max(duration, 5), 600)
    }

    public mutating func keyDown(_ code: Int64, at now: Date) {
        keysDown.insert(code)
        updateHold(now)
    }

    public mutating func keyUp(_ code: Int64, at now: Date) {
        keysDown.remove(code)
        updateHold(now)
    }

    private mutating func updateHold(_ now: Date) {
        let others = keysDown.subtracting([Self.escape]).subtracting(Self.returnKeys)
        let combo = keysDown.contains(Self.escape) && !keysDown.isDisjoint(with: Self.returnKeys) && others.isEmpty
        if combo {
            if holdStart == nil { holdStart = now }
        } else {
            holdStart = nil
        }
    }

    public func remaining(at now: Date) -> TimeInterval {
        max(0, duration - now.timeIntervalSince(startedAt))
    }

    /// 0...1 while Esc and Return are held.
    public func unlockProgress(at now: Date) -> Double {
        guard let h = holdStart else { return 0 }
        return min(1, max(0, now.timeIntervalSince(h) / Self.unlockHold))
    }

    public enum End: Equatable, Sendable { case timeUp, unlocked }

    public func end(at now: Date) -> End? {
        if unlockProgress(at: now) >= 1 { return .unlocked }
        if remaining(at: now) <= 0 { return .timeUp }
        return nil
    }
}
