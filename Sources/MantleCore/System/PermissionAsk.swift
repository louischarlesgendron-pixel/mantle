import Foundation

/// What to do when a feature finds a macOS privacy permission missing.
///
/// macOS ties each permission to the exact copy of the app it was granted to. A build that
/// is ad-hoc signed is a "new app" to macOS after every update, yet System Settings keeps
/// showing the old copy's switch turned on. Asking again would do nothing, so after the
/// first ask Mantle offers to clear its old entry and ask fresh instead.
public enum PermissionAsk {
    public enum Step: Equatable, Sendable {
        /// Never asked by this build: show macOS's own prompt.
        case prompt
        /// Asked during this launch, and the permission only takes effect after a relaunch
        /// (Screen Recording): offer to relaunch.
        case relaunch
        /// Asked before and still refused: the switch in System Settings is probably an old
        /// copy's. Offer to reset Mantle's entry and ask again.
        case repair
    }

    /// When and by which build Mantle last asked for a permission. Stored as "build|seconds".
    public struct Record: Equatable, Sendable {
        public var build: String
        public var askedAt: Date
        public init(build: String, askedAt: Date) { self.build = build; self.askedAt = askedAt }

        public init?(string: String?) {
            guard let string, let bar = string.lastIndex(of: "|"),
                  let seconds = Double(string[string.index(after: bar)...]) else { return nil }
            build = String(string[..<bar])
            askedAt = Date(timeIntervalSince1970: seconds)
        }

        public var string: String { "\(build)|\(askedAt.timeIntervalSince1970)" }
    }

    public static func step(previous: Record?, build: String, launchedAt: Date,
                            needsRelaunch: Bool) -> Step {
        guard let previous, previous.build == build else { return .prompt }
        if needsRelaunch, previous.askedAt >= launchedAt { return .relaunch }
        return .repair
    }
}
