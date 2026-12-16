import Foundation

/// The thing that actually stops the Mac from sleeping (IOKit power assertions on macOS).
public protocol PowerAssertionProviding: AnyObject {
    /// Returns an opaque token, or throws if macOS refused.
    func acquire(preventDisplaySleep: Bool, reason: String) throws -> UInt32
    func release(_ token: UInt32)
}

public enum KeepAwakeDuration: Hashable, Codable, Sendable, Identifiable, CaseIterable {
    case indefinite
    case minutes(Int)

    public var id: String { title }

    public static var allCases: [KeepAwakeDuration] {
        [.minutes(15), .minutes(30), .minutes(60), .minutes(120), .minutes(240), .indefinite]
    }

    public var seconds: TimeInterval? {
        switch self {
        case .indefinite: return nil
        case .minutes(let m): return TimeInterval(max(1, m) * 60)
        }
    }

    public var title: String {
        switch self {
        case .indefinite: return "Until turned off"
        case .minutes(let m): return m >= 60 && m % 60 == 0 ? "\(m / 60) h" : "\(m) min"
        }
    }
}

/// Keep-awake state machine. The app calls `tick(now:)` about once a second; the
/// controller releases the power assertion as soon as the timer runs out.
public final class KeepAwakeController {
    public private(set) var isActive = false
    public private(set) var endsAt: Date?
    public private(set) var lastError: String?
    public var preventDisplaySleep: Bool

    private let provider: PowerAssertionProviding
    private var token: UInt32?

    public init(provider: PowerAssertionProviding, preventDisplaySleep: Bool = true) {
        self.provider = provider
        self.preventDisplaySleep = preventDisplaySleep
    }

    deinit { stop() }

    /// Starting while already active replaces the timer (and the assertion type).
    @discardableResult
    public func start(_ duration: KeepAwakeDuration, now: Date = Date()) -> Bool {
        stop()
        do {
            token = try provider.acquire(preventDisplaySleep: preventDisplaySleep,
                                         reason: "Mantle Keep Awake")
            isActive = true
            endsAt = duration.seconds.map { now.addingTimeInterval($0) }
            lastError = nil
            return true
        } catch {
            lastError = String(describing: error)
            return false
        }
    }

    public func stop() {
        if let token { provider.release(token) }
        token = nil
        isActive = false
        endsAt = nil
    }

    public func toggle(_ duration: KeepAwakeDuration = .indefinite, now: Date = Date()) {
        if isActive { stop() } else { start(duration, now: now) }
    }

    public func remaining(now: Date = Date()) -> TimeInterval? {
        guard isActive, let endsAt else { return nil }
        return max(0, endsAt.timeIntervalSince(now))
    }

    /// Returns true if this tick ended the session.
    @discardableResult
    public func tick(now: Date = Date()) -> Bool {
        guard isActive, let endsAt, now >= endsAt else { return false }
        stop()
        return true
    }
}
