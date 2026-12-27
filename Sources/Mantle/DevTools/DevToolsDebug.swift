// Debug builds only (CONFIG=debug ./scripts/build-app.sh): releases must not take commands from other apps.
#if DEBUG
import AppKit
import MantleCore
import MantleSystem

/// Debug-hook commands for Ports, Disk Cleanup and Convert (see DebugHooks):
///   ports-refresh | port-stop:<port> | port-open:<port>
///   cleanup-scan | cleanup-clear:<target id> | cleanup-folders:<path,path>
///   convert:<target>:<file path> | convert-begin:<file path> | convert-start | convert-cancel
@MainActor
enum DevToolsDebug {
    static func handle(_ command: String) {
        let parts = command.split(separator: ":", maxSplits: 2).map(String.init)
        let arg = parts.count > 1 ? parts[1] : ""
        switch parts.first ?? "" {
        case "ports-refresh": PortsModel.shared.refresh()
        case "port-stop":
            if let e = PortsModel.shared.entries.first(where: { "\($0.port.port)" == arg }) { PortsModel.shared.stop(e) }
        case "port-open":
            if let e = PortsModel.shared.entries.first(where: { "\($0.port.port)" == arg }) { PortsModel.shared.open(e) }
        case "cleanup-scan": CleanupModel.shared.scan(force: true)
        case "cleanup-clear":
            if let id = CleanupTarget.ID(rawValue: arg) { CleanupModel.shared.clear(DevCleanup.target(id)) }
        case "cleanup-folders":
            CleanupModel.shared.projectFolders = arg.split(separator: ",").map(String.init)
            CleanupModel.shared.scanProjects()
        case "cleanup-node-delete": CleanupModel.shared.deleteSelectedNodeModules()
        case "convert":
            // convert:<target>:<path> converts right away with the default size.
            if parts.count == 3, let t = ConvertTarget(rawValue: parts[1]) { ConvertModel.shared.quick(URL(fileURLWithPath: parts[2]), to: t) }
        case "convert-begin": ConvertModel.shared.begin([URL(fileURLWithPath: parts.dropFirst().joined(separator: ":"))])
        case "convert-target": if let t = ConvertTarget(rawValue: arg) { ConvertModel.shared.choose(t) }
        case "convert-start": ConvertModel.shared.start()
        case "convert-cancel": ConvertModel.shared.cancel()
        default: break
        }
    }

    static func state() -> [String: Any] {
        let ports = PortsModel.shared, cleanup = CleanupModel.shared, convert = ConvertModel.shared
        return [
            "ports": ports.entries.map { ["port": $0.port.port, "command": $0.port.command, "pid": Int($0.port.pid),
                                          "folder": $0.folder ?? "", "system": $0.isSystem, "kind": $0.port.kind.rawValue] },
            "portsError": ports.error ?? "",
            "cleanup": Dictionary(uniqueKeysWithValues: cleanup.present.map { t in
                (t.id.rawValue, String(describing: cleanup.states[t.id] ?? .measuring))
            }),
            "cleanupFreed": cleanup.freed,
            "nodeModules": cleanup.nodeModules.map { ["path": $0.path, "bytes": $0.bytes, "selected": cleanup.selectedNodeModules.contains($0.path)] },
            "convertPending": convert.pending.map(\.lastPathComponent),
            "convertOptions": convert.options.map(\.rawValue),
            "convertJobs": convert.jobs.map { ["input": $0.input.lastPathComponent, "target": $0.target.rawValue, "state": String(describing: $0.state)] },
            "writableImageTypes": Array(FileConverter.writableImageTypes).sorted(),
        ]
    }
}
#endif
