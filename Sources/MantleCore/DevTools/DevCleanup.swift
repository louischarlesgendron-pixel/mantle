import Foundation

/// Caches developer tools leave behind. Every one of them is rebuilt or re-downloaded on demand,
/// so clearing one costs a slower next build, never your work.
public struct CleanupTarget: Identifiable, Hashable, Sendable {
    public enum ID: String, CaseIterable, Sendable {
        case derivedData, deviceSupport, simulators, simulatorCaches, swiftPM, cocoaPods
        case homebrew, npm, yarn, pip, gradle, cargo, goBuild, docker
    }

    /// How a target is cleared.
    public enum Method: Hashable, Sendable {
        /// Delete what's inside these folders (the folders themselves stay).
        case deleteContents
        /// Run a tool's own clean-up command. `fallbackToContents`: if the tool isn't installed,
        /// delete the folders' contents instead.
        case command(tool: String, arguments: [String], fallbackToContents: Bool)
    }

    public var id: ID
    public var title: String
    public var symbol: String
    /// What it is and what clearing it means, in one line.
    public var detail: String
    /// Folders under the home folder, written "~/…".
    public var paths: [String]
    public var method: Method

    public init(id: ID, title: String, symbol: String, detail: String, paths: [String], method: Method = .deleteContents) {
        self.id = id; self.title = title; self.symbol = symbol; self.detail = detail; self.paths = paths; self.method = method
    }

    /// The folders as absolute paths for this home folder.
    public func resolvedPaths(home: String) -> [String] {
        paths.map { DevCleanup.expand($0, home: home) }
    }
}

public enum DevCleanup {
    public static let catalog: [CleanupTarget] = [
        CleanupTarget(id: .derivedData, title: "Xcode DerivedData", symbol: "hammer",
                      detail: "Build products and indexes. Xcode rebuilds them on the next build.",
                      paths: ["~/Library/Developer/Xcode/DerivedData"]),
        CleanupTarget(id: .deviceSupport, title: "Device support files", symbol: "iphone",
                      detail: "Debug symbols copied from iPhones and Watches. Xcode copies them again when you plug a device in.",
                      paths: ["~/Library/Developer/Xcode/iOS DeviceSupport", "~/Library/Developer/Xcode/watchOS DeviceSupport",
                              "~/Library/Developer/Xcode/tvOS DeviceSupport", "~/Library/Developer/Xcode/visionOS DeviceSupport"]),
        // Sized from simctl's list of unavailable devices (see `unavailableSimulators`), not the whole folder.
        CleanupTarget(id: .simulators, title: "Old simulators", symbol: "ipad.and.iphone",
                      detail: "Simulators for iOS versions you no longer have installed. Your working simulators stay.",
                      paths: ["~/Library/Developer/CoreSimulator/Devices"],
                      method: .command(tool: "/usr/bin/xcrun", arguments: ["simctl", "delete", "unavailable"], fallbackToContents: false)),
        CleanupTarget(id: .simulatorCaches, title: "Simulator caches", symbol: "square.stack.3d.up",
                      detail: "Shader and dyld caches the simulators rebuild on their next launch.",
                      paths: ["~/Library/Developer/CoreSimulator/Caches"]),
        CleanupTarget(id: .swiftPM, title: "Swift packages cache", symbol: "swift",
                      detail: "Downloaded Swift packages. They download again when a project needs them.",
                      paths: ["~/Library/Caches/org.swift.swiftpm"]),
        CleanupTarget(id: .cocoaPods, title: "CocoaPods cache", symbol: "shippingbox",
                      detail: "Downloaded pods. `pod install` fetches them again.",
                      paths: ["~/Library/Caches/CocoaPods"]),
        CleanupTarget(id: .homebrew, title: "Homebrew", symbol: "mug",
                      detail: "Downloads and old versions of installed formulae (runs `brew cleanup`).",
                      paths: ["~/Library/Caches/Homebrew"],
                      method: .command(tool: "brew", arguments: ["cleanup", "-s", "--prune=all"], fallbackToContents: true)),
        CleanupTarget(id: .npm, title: "npm cache", symbol: "cube",
                      detail: "Packages npm downloaded. Your projects' node_modules are listed separately below.",
                      paths: ["~/.npm/_cacache"]),
        CleanupTarget(id: .yarn, title: "Yarn cache", symbol: "cube",
                      detail: "Packages Yarn downloaded.",
                      paths: ["~/Library/Caches/Yarn"]),
        CleanupTarget(id: .pip, title: "pip cache", symbol: "chevron.left.forwardslash.chevron.right",
                      detail: "Python wheels pip downloaded.",
                      paths: ["~/Library/Caches/pip"]),
        CleanupTarget(id: .gradle, title: "Gradle caches", symbol: "cup.and.saucer",
                      detail: "Dependencies and build caches for Android and Java projects.",
                      paths: ["~/.gradle/caches"]),
        CleanupTarget(id: .cargo, title: "Cargo downloads", symbol: "gearshape.2",
                      detail: "Downloaded Rust crates. Cargo fetches them again when needed.",
                      paths: ["~/.cargo/registry/cache"]),
        CleanupTarget(id: .goBuild, title: "Go build cache", symbol: "bolt",
                      detail: "Compiled Go packages, rebuilt on the next build.",
                      paths: ["~/Library/Caches/go-build"]),
        // Sized with `docker system df` (Docker must be running); cleared with Docker's own prune.
        CleanupTarget(id: .docker, title: "Docker", symbol: "shippingbox.fill",
                      detail: "Stopped containers, unused images and networks, and build cache (runs `docker system prune`). Volumes are kept.",
                      paths: [],
                      method: .command(tool: "docker", arguments: ["system", "prune", "-f"], fallbackToContents: false)),
    ]

    public static func target(_ id: CleanupTarget.ID) -> CleanupTarget { catalog.first { $0.id == id }! }

    public static func expand(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return (home as NSString).appendingPathComponent(String(path.dropFirst(2))) }
        return path
    }

    // MARK: Safety

    /// Folders Mantle must never delete, even if something asks it to (a bad symlink, a bug).
    static func protectedFolders(home: String) -> Set<String> {
        let names = ["", "Library", "Library/Developer", "Library/Developer/Xcode", "Library/Developer/CoreSimulator",
                     "Library/Caches", "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music",
                     "Applications", "Public", ".ssh", ".gnupg", ".config", ".cargo", ".gradle", ".npm"]
        return Set(names.map { ($0.isEmpty ? home : (home as NSString).appendingPathComponent($0)) })
    }

    /// Whether a cache folder really is where the catalog says: inside the home folder, with no
    /// link on the way. Clearing a folder that is a link would empty the place it points to.
    /// (The home folder itself may be reached through one.)
    public static func isInPlace(_ path: String, home: String, isLink: (String) -> Bool) -> Bool {
        guard path.hasPrefix(home + "/") else { return false }
        var current = home
        for part in path.dropFirst(home.count).split(separator: "/") {
            if part == ".." { return false }
            current += "/" + part
            if isLink(current) { return false }
        }
        return true
    }

    /// Whether `path` (already resolved: no symlinks, no "..") may be deleted: inside the home
    /// folder, at least two levels down, and not one of the folders above.
    public static func isSafeToDelete(_ path: String, home: String) -> Bool {
        let p = (path as NSString).standardizingPath
        let h = (home as NSString).standardizingPath
        guard p.hasPrefix("/"), h.count > 1, p.hasPrefix(h + "/") else { return false }
        if p.split(separator: "/").contains("..") { return false }
        if protectedFolders(home: h).contains(p) { return false }
        // ~/x alone is too broad to ever delete wholesale.
        return p.dropFirst(h.count + 1).split(separator: "/").count >= 2
    }

    /// A node_modules folder Mantle may offer to delete: named exactly that, not nested in
    /// another node_modules (those go with their parent), and safe by `isSafeToDelete`.
    public static func isDeletableNodeModules(_ path: String, home: String) -> Bool {
        let parts = (path as NSString).standardizingPath.split(separator: "/")
        guard parts.last == "node_modules", parts.dropLast().allSatisfy({ $0 != "node_modules" }) else { return false }
        return isSafeToDelete(path, home: home)
    }

    // MARK: node_modules

    /// Where Mantle looks for projects unless you pick other folders.
    public static let defaultProjectFolders = ["~/Developer", "~/Projects", "~/Code", "~/code", "~/Coding Projects",
                                               "~/src", "~/dev", "~/repos", "~/GitHub", "~/Sites", "~/workspace"]

    /// Folder names never worth walking into while looking for projects.
    public static func skipWhileScanning(_ name: String) -> Bool {
        name.hasPrefix(".") || name == "node_modules" || name == "Library" || name == "Pods"
            || name == "DerivedData" || name == "build" || name == ".build" || name == "vendor" || name == "target"
    }

    /// A project's node_modules is "stale" when the project hasn't changed in `days`.
    public static func isStale(lastUsed: Date, now: Date = Date(), days: Int = 30) -> Bool {
        now.timeIntervalSince(lastUsed) > Double(days) * 86_400
    }

    // MARK: Parsing tool output

    /// UDIDs and data folders of simulators whose iOS version is gone, from
    /// `xcrun simctl list devices -j`.
    public static func unavailableSimulators(json: Data) -> [(udid: String, name: String, dataPath: String?)] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let runtimes = root["devices"] as? [String: Any] else { return [] }
        var out: [(udid: String, name: String, dataPath: String?)] = []
        for (_, list) in runtimes.sorted(by: { $0.key < $1.key }) {
            for case let d as [String: Any] in (list as? [Any]) ?? [] {
                guard (d["isAvailable"] as? Bool) == false, let udid = d["udid"] as? String else { continue }
                out.append((udid: udid, name: d["name"] as? String ?? "Simulator", dataPath: d["dataPath"] as? String))
            }
        }
        return out
    }

    /// Bytes Docker could free, from `docker system df --format '{{.Type}}\t{{.Size}}\t{{.Reclaimable}}'`:
    /// (total size, reclaimable). Local volumes are left out: prune keeps them.
    public static func dockerUsage(_ output: String) -> (total: Int64, reclaimable: Int64)? {
        var total: Int64 = 0, reclaimable: Int64 = 0, rows = 0
        for line in output.split(whereSeparator: \.isNewline) {
            let cols = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count >= 3, let size = parseDockerSize(cols[1]) else { continue }
            rows += 1
            total += size
            if cols[0].lowercased().contains("volume") { continue }
            reclaimable += parseDockerSize(String(cols[2].split(separator: " ").first ?? "")) ?? 0
        }
        return rows > 0 ? (total, reclaimable) : nil
    }

    /// Docker prints sizes in decimal units: "0B", "512kB", "1.25GB", "3.4TB".
    public static func parseDockerSize(_ s: String) -> Int64? {
        let t = s.trimmingCharacters(in: .whitespaces)
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("KB", 1e3), ("B", 1)]
        for (u, m) in units where t.hasSuffix(u) {
            guard let v = Double(t.dropLast(u.count)) else { return nil }
            return Int64((v * m).rounded())
        }
        return nil
    }

    /// "Total reclaimed space: 1.2GB" from `docker system prune`.
    public static func dockerReclaimed(_ output: String) -> Int64? {
        guard let line = output.split(whereSeparator: \.isNewline).last(where: { $0.contains("reclaimed space") }),
              let value = line.split(separator: ":").last else { return nil }
        return parseDockerSize(String(value))
    }
}
