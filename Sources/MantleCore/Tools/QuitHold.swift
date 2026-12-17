import Foundation

/// "Hold ⌘Q to quit": the first press of ⌘Q only starts a countdown; the app quits once the
/// keys have been held for `holdDuration`. Letting go early does nothing, so a stray ⌘Q
/// (aimed at ⌘W or ⌘A) never loses your windows. Pure logic; the key tap feeds it.
public struct QuitHold: Equatable, Sendable {
    public enum Output: Equatable, Sendable {
        case none
        /// Keys went down: show "Hold ⌘Q to quit …" with a progress ring.
        case started
        /// Held long enough: quit the app now (once per press).
        case quit
        /// Let go too early: hide the prompt.
        case cancelled
    }

    public var holdDuration: TimeInterval
    public private(set) var pressStart: Date?
    public private(set) var fired = false

    public static let defaultHold: TimeInterval = 0.8
    public static let holdRange: ClosedRange<TimeInterval> = 0.3...2.5

    public init(holdDuration: TimeInterval = QuitHold.defaultHold) {
        self.holdDuration = min(max(holdDuration, Self.holdRange.lowerBound), Self.holdRange.upperBound)
    }

    public var isHolding: Bool { pressStart != nil }

    /// ⌘Q went down. Auto-repeats (the key held) keep the same press going.
    public mutating func keyDown(isRepeat: Bool, now: Date) -> Output {
        if pressStart == nil || !isRepeat {
            if pressStart != nil, !isRepeat, !fired {
                // A second, separate press while already counting: keep counting.
                return tick(now: now)
            }
            pressStart = now
            fired = false
            return .started
        }
        return tick(now: now)
    }

    /// Called often while held (and on each repeat).
    public mutating func tick(now: Date) -> Output {
        guard let start = pressStart, !fired else { return .none }
        if now.timeIntervalSince(start) >= holdDuration {
            fired = true
            return .quit
        }
        return .none
    }

    /// Q or ⌘ came up.
    public mutating func release(now: Date) -> Output {
        guard pressStart != nil else { return .none }
        // A tick may not have run right at the deadline: honour a hold that was long enough.
        let out = tick(now: now)
        let wasFired = fired
        pressStart = nil
        fired = false
        if out == .quit { return .quit }
        return wasFired ? .none : .cancelled
    }

    /// 0...1 for the ring.
    public func progress(now: Date) -> Double {
        guard let start = pressStart else { return 0 }
        return min(1, max(0, now.timeIntervalSince(start) / holdDuration))
    }

    /// Apps where ⌘Q passes straight through: Finder can't quit, and a few apps people
    /// commonly list themselves. `excluded` comes from Settings.
    public static func guards(bundleID: String?, excluded: Set<String>) -> Bool {
        guard let id = bundleID else { return false }
        if id == "com.apple.finder" { return false }
        return !excluded.contains(id)
    }
}
