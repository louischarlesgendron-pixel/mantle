import Foundation

/// When to check for updates on its own.
public struct UpdateCheckPolicy: Equatable, Sendable {
    public var interval: TimeInterval

    public init(interval: TimeInterval = 24 * 3600) { self.interval = interval }

    public func shouldCheck(enabled: Bool, lastCheck: Date?, now: Date = Date()) -> Bool {
        guard enabled else { return false }
        guard let last = lastCheck else { return true }
        // A last check in the future means the clock moved; check rather than wait for ages.
        if last > now { return true }
        return now.timeIntervalSince(last) >= interval
    }

    /// Whether a release is worth telling the person about.
    public static func shouldOffer(latest: AppVersion, current: AppVersion, skipped: String?) -> Bool {
        guard latest > current else { return false }
        if let skipped, let s = AppVersion(skipped), s == latest { return false }
        return true
    }
}
