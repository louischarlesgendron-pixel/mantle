import Foundation

public struct RunningAppInfo: Hashable, Sendable, Identifiable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let bundleID: String?
    public let name: String
    public let isFrontmost: Bool

    public init(pid: Int32, bundleID: String?, name: String, isFrontmost: Bool) {
        self.pid = pid
        self.bundleID = bundleID
        self.name = name
        self.isFrontmost = isFrontmost
    }
}

public enum QuitPlanner {
    /// Apps that "quit all" must never touch.
    public static let neverQuit: Set<String> = ["com.apple.finder", "com.apple.dock", "com.apple.loginwindow",
                                                "com.apple.systemuiserver", "com.apple.controlcenter"]

    public enum Mode: Sendable { case all, allButFrontmost }

    public static func targets(_ apps: [RunningAppInfo], mode: Mode, ownBundleID: String?,
                               protected: Set<String> = []) -> [RunningAppInfo] {
        apps.filter { app in
            if mode == .allButFrontmost && app.isFrontmost { return false }
            guard let id = app.bundleID else { return true }
            if id == ownBundleID { return false }
            if neverQuit.contains(id) || protected.contains(id) { return false }
            return true
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
