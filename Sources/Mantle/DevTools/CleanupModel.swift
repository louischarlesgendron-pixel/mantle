import AppKit
import MantleCore
import MantleSystem

/// Sizes of developer caches and old node_modules, and clearing them (after a confirm in the page).
@MainActor
final class CleanupModel: ObservableObject {
    static let shared = CleanupModel()

    enum RowState: Equatable {
        case measuring
        /// Only measured when asked: it runs a tool from a folder other programs can change.
        case notMeasured
        case size(Int64)
        /// macOS wouldn't let Mantle read it.
        case denied
        /// Can't be measured right now (Docker not running...).
        case unavailable(String)
        case clearing
        case failed(String)

        var bytes: Int64? { if case .size(let b) = self { return b }; return nil }
    }

    @Published private(set) var present: [CleanupTarget] = []
    @Published private(set) var states: [CleanupTarget.ID: RowState] = [:]
    @Published private(set) var nodeModules: [DevCleaner.NodeModules] = []
    @Published private(set) var scanningProjects = false
    @Published var selectedNodeModules: Set<String> = []
    @Published private(set) var deletingNodeModules = false
    @Published private(set) var lastScan: Date?
    /// Bytes freed since the page was opened, for the summary line.
    @Published private(set) var freed: Int64 = 0

    private static let foldersKey = "cleanupProjectFolders"

    /// Folders searched for node_modules. Starts with the usual project folders that exist.
    var projectFolders: [String] {
        get {
            if let saved = UserDefaults.standard.stringArray(forKey: Self.foldersKey) { return saved }
            return DevCleanup.defaultProjectFolders.map { DevCleanup.expand($0, home: NSHomeDirectory()) }
                .filter { FileManager.default.fileExists(atPath: $0) }
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.foldersKey)
            objectWillChange.send()
        }
    }

    var totalCaches: Int64 { present.compactMap { states[$0.id]?.bytes }.reduce(0, +) }
    var totalSelectedNodeModules: Int64 {
        nodeModules.filter { selectedNodeModules.contains($0.path) }.reduce(0) { $0 + $1.bytes }
    }
    var anyDenied: Bool { states.values.contains(.denied) }
    var measuring: Bool { states.values.contains(.measuring) || scanningProjects }

    /// Measures everything. Skips if a scan finished under a minute ago, unless `force`.
    func scan(force: Bool = false) {
        if !force, let last = lastScan, Date().timeIntervalSince(last) < 60 { return }
        guard !measuring else { return }
        lastScan = Date()
        Task.detached(priority: .utility) {
            let present = DevCleanup.catalog.filter(DevCleaner.isPresent)
            await MainActor.run {
                let m = CleanupModel.shared
                m.present = present
                for t in present where m.states[t.id] != .clearing {
                    m.states[t.id] = Self.needsClick(t) ? .notMeasured : .measuring
                }
            }
            await withTaskGroup(of: Void.self) { group in
                for t in present where !Self.needsClick(t) { group.addTask { await Self.measureOne(t) } }
            }
        }
        scanProjects()
    }

    /// Docker's tool usually lives in Homebrew's folder, which any program can write to, so
    /// just opening the page must not run it.
    nonisolated private static func needsClick(_ t: CleanupTarget) -> Bool { t.id == .docker }

    func measure(_ t: CleanupTarget) {
        guard states[t.id] == .notMeasured else { return }
        states[t.id] = .measuring
        Task.detached(priority: .userInitiated) { await Self.measureOne(t) }
    }

    nonisolated private static func measureOne(_ t: CleanupTarget) async {
        let state: RowState
        do { state = .size(try DevCleaner.measure(t)) }
        catch is DevCleaner.AccessDenied { state = .denied }
        catch { state = .unavailable(error.localizedDescription) }
        await MainActor.run { CleanupModel.shared.states[t.id] = state }
    }

    func scanProjects() {
        guard !scanningProjects else { return }
        scanningProjects = true
        let roots = projectFolders
        Task.detached(priority: .utility) {
            let found = DevCleaner.findNodeModules(in: roots)
            await MainActor.run {
                let m = CleanupModel.shared
                m.nodeModules = found
                // Pre-select projects untouched for a month; keep the user's own picks.
                let stale = Set(found.filter { DevCleanup.isStale(lastUsed: $0.lastUsed) }.map(\.path))
                m.selectedNodeModules = m.selectedNodeModules.intersection(found.map(\.path)).union(stale)
                m.scanningProjects = false
            }
        }
    }

    func clear(_ t: CleanupTarget) {
        guard states[t.id] != .clearing else { return }
        let before = states[t.id]?.bytes ?? 0
        states[t.id] = .clearing
        Task.detached(priority: .userInitiated) {
            let outcome: Result<String?, Error> = Result { try DevCleaner.clear(t) }
            let after = (try? DevCleaner.measure(t)) ?? 0
            await MainActor.run {
                let m = CleanupModel.shared
                switch outcome {
                case .success(let note):
                    let gained = max(0, before - after)
                    m.freed += gained
                    m.states[t.id] = .size(after)
                    AppModel.shared.showToast("Cleared \(t.title)", detail: note ?? "Freed \(Format.bytes(gained))",
                                              symbol: "sparkles", page: .cleanup)
                case .failure(let e as DevCleaner.AccessDenied):
                    m.states[t.id] = .denied
                    AppModel.shared.showToast("Couldn't clear \(t.title)", detail: e.localizedDescription, warning: true, page: .cleanup)
                case .failure(let e):
                    m.states[t.id] = .failed(e.localizedDescription)
                    AppModel.shared.showToast("Couldn't clear \(t.title)", detail: e.localizedDescription, warning: true, page: .cleanup)
                }
            }
        }
    }

    func deleteSelectedNodeModules() {
        let targets = nodeModules.filter { selectedNodeModules.contains($0.path) }
        guard !targets.isEmpty, !deletingNodeModules else { return }
        deletingNodeModules = true
        Task.detached(priority: .userInitiated) {
            var removed: [String] = []
            var bytes: Int64 = 0
            var failure: String?
            for t in targets {
                do { try DevCleaner.deleteNodeModules(t.path); removed.append(t.path); bytes += t.bytes }
                catch { failure = failure ?? error.localizedDescription }
            }
            await MainActor.run {
                let m = CleanupModel.shared
                m.deletingNodeModules = false
                m.nodeModules.removeAll { removed.contains($0.path) }
                m.selectedNodeModules.subtract(removed)
                m.freed += bytes
                let n = removed.count
                if let failure {
                    AppModel.shared.showToast("Deleted \(n) of \(targets.count) node_modules", detail: failure, warning: true, page: .cleanup)
                } else {
                    AppModel.shared.showToast(n == 1 ? "Deleted 1 node_modules" : "Deleted \(n) node_modules",
                                              detail: "Freed \(Format.bytes(bytes)). Run npm install to get one back",
                                              symbol: "sparkles", page: .cleanup)
                }
            }
        }
    }

    /// Lets the user add a folder to search (the open panel also grants access to it).
    func addProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Search This Folder"
        panel.message = "Pick folders that hold your code projects."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        var folders = projectFolders
        for url in panel.urls where !folders.contains(url.path) { folders.append(url.path) }
        projectFolders = folders
        scanProjects()
    }

    func removeProjectFolder(_ path: String) {
        projectFolders = projectFolders.filter { $0 != path }
        nodeModules.removeAll { $0.path.hasPrefix(path + "/") }
    }

    func openFullDiskAccess() { NSWorkspace.shared.open(DevCleaner.fullDiskAccessURL) }
}
