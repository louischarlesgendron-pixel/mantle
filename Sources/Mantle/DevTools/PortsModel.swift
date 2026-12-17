import AppKit
import MantleCore
import MantleSystem

/// What's listening on this Mac's ports. Scans only while the Ports page is open.
@MainActor
final class PortsModel: ObservableObject {
    static let shared = PortsModel()

    struct Entry: Identifiable, Equatable {
        var port: ListeningPort
        /// The folder the process was started in (which project a `node` belongs to).
        var folder: String?
        var isSystem: Bool
        var id: String { port.id }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var scanning = false
    @Published private(set) var scannedOnce = false
    @Published private(set) var error: String?
    @Published private(set) var stopping: Set<String> = []

    private var watchers = 0
    private var timer: Timer?

    /// The page calls this on appear/disappear; it refreshes every few seconds while shown.
    func watch(_ on: Bool) {
        watchers = max(0, watchers + (on ? 1 : -1))
        if watchers > 0 && timer == nil {
            refresh()
            timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { _ in
                MainActor.assumeIsolated { PortsModel.shared.refresh() }
            }
        } else if watchers == 0 {
            timer?.invalidate(); timer = nil
        }
    }

    func refresh() {
        guard !scanning else { return }
        scanning = true
        Task.detached(priority: .utility) {
            let result: Result<[Entry], Error> = Result {
                try PortScanner.scan().map { p in
                    Entry(port: p, folder: PortScanner.workingDirectory(p.pid), isSystem: PortScanner.isSystemProcess(p.pid))
                }
            }
            await MainActor.run {
                let m = PortsModel.shared
                m.scanning = false
                m.scannedOnce = true
                switch result {
                case .success(let list):
                    if list != m.entries { m.entries = list }
                    m.error = nil
                case .failure(let e):
                    m.error = e.localizedDescription
                }
            }
        }
    }

    func open(_ e: Entry) { NSWorkspace.shared.open(e.port.browserURL) }

    func copyURL(_ e: Entry) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(e.port.browserURL.absoluteString, forType: .string)
        AppModel.shared.showToast("Copied localhost:\(e.port.port)", symbol: "link", page: .ports)
    }

    func revealFolder(_ e: Entry) {
        guard let f = e.folder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f)])
    }

    /// Stops the process behind a port: politely first, forced after 3 s.
    func stop(_ e: Entry) {
        guard !e.isSystem, !stopping.contains(e.id) else { return }
        stopping.insert(e.id)
        let pid = e.port.pid, name = e.port.command, port = e.port.port
        Task.detached(priority: .userInitiated) {
            let r = PortScanner.stop(pid)
            await MainActor.run {
                let m = PortsModel.shared
                m.stopping.remove(e.id)
                switch r {
                case .stopped, .notRunning:
                    AppModel.shared.showToast("Stopped \(name)", detail: "Port \(port) is free", symbol: "stop.fill", page: .ports)
                case .forced:
                    AppModel.shared.showToast("Force-quit \(name)", detail: "It didn't stop when asked. Port \(port) is free",
                                              symbol: "bolt.fill", page: .ports)
                case .refused:
                    AppModel.shared.showToast("Couldn't stop \(name)", detail: "It belongs to macOS or another user",
                                              warning: true, page: .ports)
                }
                m.refresh()
            }
        }
    }
}
