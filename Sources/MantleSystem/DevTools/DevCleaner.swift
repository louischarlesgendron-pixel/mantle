import Foundation
import MantleCore

/// Measures and clears developer caches (see `DevCleanup.catalog`) and old node_modules.
/// Everything here blocks: call it off the main thread.
public enum DevCleaner {
    public static var home: String { NSHomeDirectory() }

    /// macOS refused to let Mantle read a folder (Full Disk Access, or a protected folder
    /// such as Documents that the user hasn't allowed).
    public struct AccessDenied: Error, LocalizedError {
        public var path: String
        public var errorDescription: String? { "Mantle isn't allowed to read \((path as NSString).abbreviatingWithTildeInPath)." }
    }

    public struct Failure: Error, LocalizedError {
        public var message: String
        public var errorDescription: String? { message }
    }

    // MARK: Sizes

    /// Bytes a folder takes on disk (allocated size, so sparse and compressed files count
    /// what they really use). A folder that doesn't exist is 0. `isCancelled` stops early.
    public static func size(of path: String, isCancelled: () -> Bool = { false }) throws -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else { return 0 }
        let url = URL(fileURLWithPath: path)
        if !isDir.boolValue {
            let v = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
            return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
        }
        // Reading the top folder tells us whether we're allowed in at all.
        do { _ = try fm.contentsOfDirectory(atPath: path) } catch {
            if isPermissionError(error) { throw AccessDenied(path: path) }
            throw error
        }
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        var n = 0
        for case let file as URL in e {
            n += 1
            if n % 2000 == 0 && isCancelled() { break }
            guard let v = try? file.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        return total
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoPermissionError { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain,
           underlying.code == Int(EPERM) || underlying.code == Int(EACCES) { return true }
        return ns.domain == NSPOSIXErrorDomain && (ns.code == Int(EPERM) || ns.code == Int(EACCES))
    }

    /// What a catalog entry takes now. Docker is asked (it must be running); old simulators are
    /// the unavailable ones only.
    public static func measure(_ target: CleanupTarget, isCancelled: () -> Bool = { false }) throws -> Int64 {
        switch target.id {
        case .docker:
            let r = try ToolRunner.run("docker", ["system", "df", "--format", "{{.Type}}\t{{.Size}}\t{{.Reclaimable}}"], timeout: 20)
            guard r.status == 0, let usage = DevCleanup.dockerUsage(r.output) else {
                throw Failure(message: "Docker isn't running. Start it to see what can be cleared.")
            }
            return usage.reclaimable
        case .simulators:
            return try unavailableSimulators().reduce(0) { sum, sim in
                guard let dir = sim.dataPath.map({ ($0 as NSString).deletingLastPathComponent }) else { return sum }
                return sum + ((try? size(of: dir, isCancelled: isCancelled)) ?? 0)
            }
        default:
            var total: Int64 = 0
            for p in target.resolvedPaths(home: home) { total += try size(of: p, isCancelled: isCancelled) }
            return total
        }
    }

    static func unavailableSimulators() throws -> [(udid: String, name: String, dataPath: String?)] {
        let r = try ToolRunner.run("/usr/bin/xcrun", ["simctl", "list", "devices", "-j"], timeout: 30)
        guard r.status == 0 else { return [] }
        return DevCleanup.unavailableSimulators(json: Data(r.output.utf8))
    }

    /// Whether this Mac has the thing at all (no Docker, no Gradle → the row is hidden).
    public static func isPresent(_ target: CleanupTarget) -> Bool {
        switch target.id {
        case .docker: return ToolRunner.locate("docker") != nil
        case .simulators: return ToolRunner.locate("/usr/bin/xcrun") != nil
            && FileManager.default.fileExists(atPath: target.resolvedPaths(home: home)[0])
        default: return target.resolvedPaths(home: home).contains { FileManager.default.fileExists(atPath: $0) }
        }
    }

    // MARK: Clearing

    /// Clears a catalog entry. Returns a line to show (the tool's own summary when it has one).
    @discardableResult
    public static func clear(_ target: CleanupTarget) throws -> String? {
        switch target.method {
        case .deleteContents:
            for p in target.resolvedPaths(home: home) { try deleteContents(of: p) }
            return nil
        case let .command(tool, arguments, fallback):
            guard ToolRunner.locate(tool) != nil else {
                if fallback {
                    for p in target.resolvedPaths(home: home) { try deleteContents(of: p) }
                    return nil
                }
                throw ToolRunner.NotFound(tool: tool)
            }
            let r = try ToolRunner.run(tool, arguments, timeout: 600)
            if r.timedOut { throw Failure(message: "\(tool) took too long and was stopped.") }
            guard r.status == 0 else {
                let last = r.output.split(whereSeparator: \.isNewline).last.map(String.init)
                throw Failure(message: last ?? "\(tool) failed (\(r.status)).")
            }
            if target.id == .docker, let freed = DevCleanup.dockerReclaimed(r.output) {
                return "Docker freed \(Format.bytes(freed))"
            }
            return nil
        }
    }

    /// Deletes everything inside `path` (which stays). Each item is checked again right before
    /// it goes, after resolving symlinks, so a link can't lead outside the cache.
    /// A cache folder that is itself a link, or sits behind one, is refused.
    static func deleteContents(of path: String) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return }
        let dir = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let isLink = { (p: String) in (try? fm.destinationOfSymbolicLink(atPath: p)) != nil }
        guard DevCleanup.isInPlace(path, home: home, isLink: isLink) else {
            throw Failure(message: "\((path as NSString).lastPathComponent) is a link to another folder, so Mantle left it alone.")
        }
        guard DevCleanup.isSafeToDelete(dir, home: home) else {
            throw Failure(message: "Refused to clear \(path).")
        }
        let children: [String]
        do { children = try fm.contentsOfDirectory(atPath: dir) } catch {
            if isPermissionError(error) { throw AccessDenied(path: path) }
            throw error
        }
        var firstError: Error?
        for name in children {
            let child = (dir as NSString).appendingPathComponent(name)
            // Don't resolve the child itself: deleting a symlink removes the link, not its target.
            guard DevCleanup.isSafeToDelete(child, home: home) else { continue }
            do { try fm.removeItem(atPath: child) } catch { if firstError == nil { firstError = error } }
        }
        if let firstError {
            if isPermissionError(firstError) { throw AccessDenied(path: path) }
            throw firstError
        }
    }

    // MARK: node_modules

    public struct NodeModules: Identifiable, Hashable, Sendable {
        public var path: String
        public var bytes: Int64
        /// When the project last changed (its package.json, or the folder itself).
        public var lastUsed: Date
        public var id: String { path }
        public var projectPath: String { (path as NSString).deletingLastPathComponent }
        public var projectName: String { (projectPath as NSString).lastPathComponent }
    }

    /// Finds node_modules folders under `roots` (at most `maxDepth` folders down), measuring each.
    public static func findNodeModules(in roots: [String], maxDepth: Int = 6,
                                       isCancelled: () -> Bool = { false }) -> [NodeModules] {
        let fm = FileManager.default
        var found: [NodeModules] = []
        var seen = Set<String>()
        func walk(_ dir: String, _ depth: Int) {
            guard depth <= maxDepth, !isCancelled(), let names = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for name in names {
                let child = (dir as NSString).appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: child, isDirectory: &isDir), isDir.boolValue else { continue }
                // Symlinked folders could loop or lead elsewhere.
                if (try? fm.destinationOfSymbolicLink(atPath: child)) != nil { continue }
                if name == "node_modules" {
                    guard DevCleanup.isDeletableNodeModules(child, home: home), seen.insert(child).inserted else { continue }
                    let pkg = (dir as NSString).appendingPathComponent("package.json")
                    let date = (try? fm.attributesOfItem(atPath: pkg)[.modificationDate] as? Date)
                        ?? (try? fm.attributesOfItem(atPath: dir)[.modificationDate] as? Date) ?? Date()
                    let bytes = (try? size(of: child, isCancelled: isCancelled)) ?? 0
                    found.append(NodeModules(path: child, bytes: bytes, lastUsed: date))
                    continue
                }
                if DevCleanup.skipWhileScanning(name) { continue }
                walk(child, depth + 1)
            }
        }
        for root in roots { walk(URL(fileURLWithPath: root).resolvingSymlinksInPath().path, 0) }
        return found.sorted { $0.bytes > $1.bytes }
    }

    /// Deletes one node_modules folder (after the same checks as the scan).
    public static func deleteNodeModules(_ path: String) throws {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard resolved == path, DevCleanup.isDeletableNodeModules(path, home: home) else {
            throw Failure(message: "Refused to delete \(path).")
        }
        do { try FileManager.default.removeItem(atPath: path) } catch {
            if isPermissionError(error) { throw AccessDenied(path: path) }
            throw error
        }
    }

    /// Opens System Settings at Privacy & Security > Full Disk Access.
    public static let fullDiskAccessURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
}
