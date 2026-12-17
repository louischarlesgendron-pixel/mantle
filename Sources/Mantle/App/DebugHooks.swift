import AppKit
import MantleCore
import MantleSystem

/// Lets a script drive the real app the way a person would, then read back what happened.
/// Off unless the app is started with MANTLE_DEBUG_HOOKS=1. Commands arrive as distributed
/// notifications named "app.mantle.debug" whose object is the command:
///   open | close | page:<name> | activity:<cpu|memory|gpu|energy> | pick:<RRGGBB>
///   copycolor:<index>:<format> | style:<style> | dump
/// `dump` writes the app's state as JSON to $MANTLE_DEBUG_OUT.
@MainActor
enum DebugHooks {
    static func installIfEnabled() {
        guard ProcessInfo.processInfo.environment["MANTLE_DEBUG_HOOKS"] == "1" else { return }
        DistributedNotificationCenter.default().addObserver(forName: .init("app.mantle.debug"), object: nil, queue: .main) { note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated { handle(command) }
        }
    }

    static func handle(_ command: String) {
        let model = AppModel.shared
        let parts = command.split(separator: ":", maxSplits: 2).map(String.init)
        switch parts.first ?? "" {
        case "open": NotchController.shared.open(pinned: true)
        case "close": NotchController.shared.close()
        case "page":
            if let p = parts.dropFirst().first.flatMap(PanelPage.init(rawValue:)) {
                NotificationCenter.default.post(name: .mantleOpenPage, object: p)
            }
        case "activity":
            if let r = parts.dropFirst().first.flatMap(ProcessRanking.init(rawValue:)) {
                model.activityRanking = r
                NotificationCenter.default.post(name: .mantleOpenPage, object: PanelPage.activity)
            }
        case "pick":
            if let hex = parts.dropFirst().first, let c = RGBA(hex: hex) { model.didPick(c) }
        case "copycolor":
            let items = model.settings.colorHistory.items
            if parts.count == 3, let i = Int(parts[1]), items.indices.contains(i), let f = ColorFormat(rawValue: parts[2]) {
                model.copyColor(items[i], as: f)
            }
        case "style":
            if let s = parts.dropFirst().first.flatMap(PanelStyle.init(rawValue:)) { model.settings.panelStyle = s }
        case "dump": dump()
        default: break
        }
    }

    private static func dump() {
        guard let path = ProcessInfo.processInfo.environment["MANTLE_DEBUG_OUT"] else { return }
        let model = AppModel.shared
        let top = model.activityRanking.top(model.processes, limit: 5)
        let state: [String: Any] = [
            "notchOpen": NotchController.shared.isOpen,
            "page": model.currentPage,
            "style": model.settings.panelStyle.rawValue,
            "clipboard": NSPasteboard.general.string(forType: .string) ?? "",
            "colorFormat": model.settings.colorFormat.rawValue,
            "colors": model.settings.colorHistory.items.map { $0.color.hexString },
            "hud": HUDController.shared.log.map { ["title": $0.title, "detail": $0.detail ?? "", "swatch": $0.swatch?.hexString ?? ""] },
            "hudVisible": HUDController.shared.visible,
            "ranking": model.activityRanking.rawValue,
            "processCount": model.processes.count,
            "top": top.map { ["name": $0.name, "value": model.activityRanking.label($0)] },
            "gpu": model.gpu ?? -1,
            "cpu": model.cpu.total,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}
