// Debug builds only (CONFIG=debug ./scripts/build-app.sh): releases must not take commands from other apps.
#if DEBUG
import AppKit
import MantleCore
import MantleSystem

/// Lets a script drive the real app the way a person would, then read back what happened.
/// Off unless the app is started with MANTLE_DEBUG_HOOKS=1. Commands arrive as distributed
/// notifications named "app.mantle.debug" whose object is the command:
///   open | close | page:<name> | activity:<cpu|memory|gpu|energy> | pick:<RRGGBB>
///   copycolor:<index>:<format> | style:<style> | update-check | update-install | dump
/// `dump` writes the app's state as JSON to $MANTLE_DEBUG_OUT.
@MainActor
enum DebugHooks {
    static var debugActionRuns = 0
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
        case "back": NotificationCenter.default.post(name: .mantleGoBack, object: nil)
        // What a real click can do that the hooks above don't: make Mantle the active app
        // and the panel the key window.
        case "activate":
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0 is NotchWindow }?.makeKey()
        case "deactivate": NSApp.hide(nil); NSApp.unhide(nil)
        case "activate-app": NSApp.activate(ignoringOtherApps: true)
        case "make-key": NSApp.windows.first { $0 is NotchWindow }?.makeKey()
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
        case "edit": model.editingHome = parts.dropFirst().first == "on"
        case "home-remove": if let w = parts.dropFirst().first.flatMap(HomeWidget.init(rawValue:)) { model.settings.activeHomeLayout.remove(w) }
        case "home-add": if let w = parts.dropFirst().first.flatMap(HomeWidget.init(rawValue:)) { HomeEdit.add(w, in: model) }
        case "home-move":
            if parts.count == 3, let w = HomeWidget(rawValue: parts[1]) { model.settings.activeHomeLayout.move(w, before: HomeWidget(rawValue: parts[2])) }
        case "drag-sim":
            // drag-sim:<widget>:<index> finishes a drag the way the gesture does (spring, haptic, saved).
            if parts.count == 3, let w = HomeWidget(rawValue: parts[1]), let i = Int(parts[2]) {
                HomeReorder.move(w, toIndex: i, in: model)
            }
        case "home-reset": model.settings.activeHomeLayout = .standard(for: model.settings.activeHomeLayout.kind)
        case "timer": if let s = parts.dropFirst().first.flatMap(Double.init) { model.startTimer(s) }
        case "timer-cancel": model.cancelTimer()
        case "capture":
            // capture:<text|qr|screenshot>:<image path> runs everything after the selection.
            if parts.count == 3 {
                let kind: AppModel.CaptureKind = parts[1] == "text" ? .text : parts[1] == "qr" ? .qr : .screenshot
                let url = URL(fileURLWithPath: parts[2])
                Task { await model.processCapture(kind, file: url) }
            }
        case "settings":
            // settings[:tab] opens Settings on that tab.
            if parts.count > 1 { SettingsTab.shared.selected = parts[1] }
            SettingsWindowController.shared.show()
        case "lens": if let v = parts.dropFirst().first.flatMap(Double.init) { LiquidTuning.lens = v }
        case "names": model.settings.showIconNames = parts.dropFirst().first == "on"
        case "theme": if parts.count > 1 { model.settings.themeName = parts[1] }
        case "layout": if parts.count > 1, let s = PanelStyle(rawValue: parts[1]) { model.settings.panelStyle = s }
        case "settings-shot":
            // settings-shot:<png path> draws the Settings window's own contents (no screen capture).
            if parts.count > 1, let view = SettingsWindowController.shared.window?.contentView,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: parts[1]))
            }
        case "snippet-add": if parts.count > 1 { model.mutateSnippets { $0.add(title: parts.count > 2 ? parts[1] : "", text: parts.last!) } }
        case "snippet-copy": if let i = parts.dropFirst().first.flatMap(Int.init), model.snippets.items.indices.contains(i) { model.copySnippet(model.snippets.items[i]) }
        case "snippet-remove": if let i = parts.dropFirst().first.flatMap(Int.init), model.snippets.items.indices.contains(i) { let id = model.snippets.items[i].id; model.mutateSnippets { $0.remove(id) } }
        case "shelf-add": if parts.count > 1 { model.addToShelf([URL(fileURLWithPath: parts[1])]) }
        case "shelf-clear": model.mutateShelf { $0.clear() }
        case "filedrag": NotchController.shared.openForFileDrop()
        case "forceclick": NotchController.shared.forceClick()
        // What a long press ends in (the hold itself needs a real mouse; see NotchController.trackHold).
        case "longpress": HoldToEdit.startEditing()
        case "openmode": if parts.count > 1, let m = NotchOpenMode(rawValue: parts[1]) { model.settings.notchOpenMode = m }
        // Shows a notification without side effects (ask-permission also triggers macOS's prompt).
        case "toast": model.showToast(parts.dropFirst().joined(separator: ":"))
        case "toast-action":
            // The action only records that it ran (debugActionRuns in dump).
            HUDController.shared.show(HUDMessage(title: parts.dropFirst().joined(separator: ":"), symbol: "lock.fill",
                                                 tint: .orange, action: { Self.debugActionRuns += 1 },
                                                 actionHint: "Click to allow Mantle in System Settings"))
        case "toast-page":
            // toast-page:<page>:<text>, or toast-page:settings-<section>:<text>
            if parts.count > 2 {
                let text = parts.dropFirst(2).joined(separator: ":")
                if parts[1].hasPrefix("settings-") { model.showToast(text, settings: String(parts[1].dropFirst(9))) }
                else { model.showToast(text, page: PanelPage(rawValue: parts[1])) }
            }
        case "hud-hover": HUDController.shared.setHovered(parts.dropFirst().first == "on")
        case "hud-click": HUDController.shared.activate()
        case "hud-sendclick": HUDController.shared.simulateClick()
        case "ask-permission": model.askPermission(.accessibility, for: "Window layouts")
        case "appearance":
            // appearance:<system|light|dark> on a copy of the current theme.
            if parts.count > 1, let a = AppearancePreference(rawValue: parts[1]) {
                var t = model.settings.theme
                if Theme.preset(named: t.name) != nil { t.name = "Custom" }
                t.appearance = a
                model.settings.customTheme = t
                model.settings.themeName = t.name
            }
        case "look":
            // look:<lightDim>,<darkDim>,<clear 0|1>,<moduleFill>,<rim> to compare variants.
            if parts.count > 1 {
                let v = parts[1].split(separator: ",").compactMap { Double($0) }
                if v.count >= 5 {
                    NativeLookTuning.dim = (v[0], v[1])  // v[2] (clear glass) is gone: see mantleGlass
                    NativeLookTuning.moduleFill = v[3]; NativeLookTuning.rim = v[4]
                    if v.count > 5 { NativeLookTuning.moduleShade = v[5] }
                    if v.count > 6 { NativeLookTuning.glassScheme = Int(v[6]) }
                    NotchController.shared.close()
                }
            }
        case "light-look":
            // light-look:<frosted 0|1>,<whiteTint>,<rim> for Glass List in light mode.
            if parts.count > 1 {
                let v = parts[1].split(separator: ",").compactMap { Double($0) }
                if v.count >= 1 { LightLook.frosted = v[0] != 0 }
                if v.count >= 2 { LightLook.whiteTint = v[1] }
                if v.count >= 3 { LightLook.rim = v[2] }
                if v.count >= 5 { LightLook.featherReach = v[3]; LightLook.featherStrength = v[4] }
                NotchController.shared.close()
            }
        case "panel-frame":
            // Writes where the open panel is on screen, for cropping captures.
            if parts.count > 1, let g = NotchController.shared.geometry {
                let f = g.expandedFrame(size: NotchController.shared.openSize)
                let top = g.screen.maxY - f.maxY
                try? "\(Int(f.minX - g.screen.minX)) \(Int(top)) \(Int(f.width)) \(Int(f.height))".write(toFile: parts[1], atomically: true, encoding: .utf8)
            }
        case "hud-frame":
            // Where the notice is on screen (top-left origin, points), padded for its growth.
            if parts.count > 1, let scr = NSScreen.main {
                let f = HUDController.shared.capsuleFrame.insetBy(dx: -40, dy: -24)
                try? "\(Int(f.minX - scr.frame.minX)) \(Int(scr.frame.maxY - f.maxY)) \(Int(f.width)) \(Int(f.height))".write(toFile: parts[1], atomically: true, encoding: .utf8)
            }
        case "ask-permission-screen": model.askPermission(.screenRecording, for: "Copy text")
        case "outside":
            // outside:<dx>,<dy> from the panel's top-left corner, in points: would a click there close it?
            if parts.count > 1, let g = NotchController.shared.geometry {
                let v = parts[1].split(separator: ",").compactMap { Double($0) }
                let f = g.expandedFrame(size: NotchController.shared.openSize)
                let p = CGPoint(x: f.minX + v[0], y: f.maxY - v[1])
                try? "\(NotchController.shared.isOutsidePanel(p))".write(toFile: (ProcessInfo.processInfo.environment["MANTLE_DEBUG_OUT"] ?? "/dev/null") + ".outside", atomically: true, encoding: .utf8)
            }
        case "emptypanel": OpenMotion.emptyPanel = parts.dropFirst().first == "on"
        case "slowmo": if let f = parts.dropFirst().first.flatMap(Double.init) { OpenMotion.slowMotion = f }
        case "blend": if let b = parts.dropFirst().first.flatMap({ NotchBlend(rawValue: String($0)) }) { NotchBlend.current = b }
        case "motion": if let m = parts.dropFirst().first.flatMap({ OpenMotion.variants[$0] }) { OpenMotion.current = m }
        case "update-check": model.checkForUpdates(userInitiated: true)
        case "update-install":
            if case .available(let release) = model.updateState { model.installUpdate(release) }
        case "speed-start": model.net.startSpeedTest()
        case "speed-stop": model.net.cancelSpeedTest()
        case "eject": model.net.ejectAll()
        case "mixer-watch": model.mixer.watching = parts.dropFirst().first == "on"
        case "mixer-set":
            if parts.count > 2, let v = Double(parts[2]), let a = model.mixer.apps.first(where: { $0.id == parts[1] }) { model.mixer.setLevel(v, for: a) }
        // privacy:<mic app names, comma-separated, or "-" for none>:<camera 0|1>, or privacy:real
        case "privacy":
            if parts.count > 1, parts[1] == "real" {
                PrivacyController.shared.simulate(nil)
            } else if parts.count > 2 {
                let names = parts[1] == "-" ? [] : parts[1].split(separator: ",").map(String.init)
                PrivacyController.shared.simulate(PrivacyState(micInUse: !names.isEmpty,
                    micUsers: names.map { SensorUser(id: $0, name: $0) }, cameraInUse: parts[2] == "1"))
            }
        case "power-watch": model.power.watch(parts.dropFirst().first == "on")
        case "sleep-load": model.power.loadSleep(force: true)
        case "lowpower": model.power.setLowPower(parts.dropFirst().first == "on")
        case "wifi-watch": model.wifi.watch(parts.dropFirst().first == "on")
        // fans-hardware:none pretends this Mac has no fans (to check the fanless screens);
        // fans-hardware:real goes back to what the SMC says.
        case "fans-hardware": model.debugFanHardware(parts.dropFirst().first == "none" ? FanHardware.none : nil)
        // fan-mood:<everyday|videos|aiWork|heavyLoad|automatic|max>
        case "fan-mood":
            if let p = parts.dropFirst().first.flatMap(FanMode.Profile.init(rawValue:)) { model.setFanProfile(p) }
        // clean:start | clean:stop | clean:key:<code>:<down|up>
        case "clean":
            switch parts.dropFirst().first ?? "" {
            case "start": CleanModeController.shared.start()
            case "stop": CleanModeController.shared.stop()
            case let rest where rest.hasPrefix("key"):
                let bits = command.split(separator: ":").map(String.init)
                if bits.count == 4, let code = Int64(bits[2]) { CleanModeController.shared.simulateKey(code, down: bits[3] == "down") }
            default: break
            }
        // trackpad:on|off | trackpad:down | trackpad:up | trackpad:touch:<x>,<y>[,<id>] | trackpad:lift
        // trackpad:sketch | trackpad:scale open those windows; trackpad:press:<x>,<y>,<force> touches them;
        // trackpad:copy | zero | set | undo | close are their keys. trackpad:middle:<tool> picks the middle's.
        // Fingers from a script, through the same path real ones take. The pointer isn't frozen.
        case "trackpad":
            let pad = TrackpadController.shared
            switch parts.dropFirst().first ?? "" {
            case "on": model.settings.trackpad.enabled = true
            case "off": model.settings.trackpad.enabled = false
            case "down": pad.end(); pad.simulating = true; pad.keyDown(); pad.feed([])
            case "up": pad.end(commit: true); pad.simulating = false
            case "lift": pad.feed([]); PadPanelController.shared.feed([])
            case "sketch", "scale":
                PadPanelController.shared.simulating = true
                PadPanelController.shared.open(parts[1] == "sketch" ? .sketch : .scale)
            case "press":
                let v = (parts.count > 2 ? parts[2] : "").split(separator: ",").compactMap { Double($0) }
                if v.count >= 2 { PadPanelController.shared.feed([PadContact(id: 1, x: v[0], y: v[1], force: v.count > 2 ? v[2] : 0)]) }
            case "copy": PadPanelController.shared.copySketch()
            case "zero": PadPanelController.shared.zeroScale()
            case "set": PadPanelController.shared.setScale()
            case "undo": PadPanelController.shared.undoInk()
            case "close": PadPanelController.shared.close(); PadPanelController.shared.simulating = false
            // trackpad:app:<bundle ID>:<bundle ID whose suggested layout to use>
            case "app":
                let bits = command.split(separator: ":").map(String.init)
                if bits.count == 4 { model.settings.trackpad.appLayouts = [PadAppLayout(bundleID: bits[2], layout: PadLayout().suggested(for: bits[3]))] }
            case "middle": if parts.count > 2, let m = PadMiddle(rawValue: String(parts[2])) { model.settings.trackpad.layout.middle = m }
            case "touch":
                let v = (parts.count > 2 ? parts[2] : "").split(separator: ",").compactMap { Double($0) }
                if v.count >= 2 { pad.feed([PadContact(id: v.count > 2 ? Int32(v[2]) : 1, x: v[0], y: v[1])]) }
            default: break
            }
        case "dump": dump()
        default: DevToolsDebug.handle(command)
        }
    }

    private static func dump() {
        guard let path = ProcessInfo.processInfo.environment["MANTLE_DEBUG_OUT"] else { return }
        let model = AppModel.shared
        let top = model.activityRanking.top(model.processes, limit: 5)
        var state: [String: Any] = [
            "notchOpen": NotchController.shared.isOpen,
            "mounted": NotchController.shared.contentMounted,
            "polling": NotchController.shared.isPolling,
            "panelVisible": model.panelVisible,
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
            "menuBarText": MenuBarLabelModel.shared.text,
            "menuBarSymbol": MenuBarLabelModel.shared.symbol,
            "home": model.settings.activeHomeLayout.items.map(\.rawValue),
            "fanMode": model.settings.fanMode.name,
            "fanReason": model.fanReason.summary,
            "fanHardware": String(describing: model.fanHardware),
            "fans": model.fans.map { ["rpm": $0.currentRPM, "manual": $0.isManual, "target": $0.targetRPM ?? -1] },
            "hottestCPU": model.hottestCPU ?? -1,
            "homeHighlight": model.homeHighlight?.rawValue ?? "",
            "editing": model.editingHome,
            "fileDragOpen": NotchController.shared.fileDragOpen,
            "hudHovered": HUDController.shared.hovered,
            "hudHasAction": HUDController.shared.message?.action != nil,
            "debugActionRuns": Self.debugActionRuns,
            "settingsTab": SettingsTab.shared.selected,
            "settingsOpen": NSApp.windows.contains { $0.isVisible && $0.title.contains("Settings") },
            "openMode": model.settings.notchOpenMode.rawValue,
            "settingsFrame": SettingsWindowController.shared.window.map { NSStringFromRect($0.frame) } ?? "",
            "timerActive": model.countdown.isActive,
            "snippets": model.snippets.items.map(\.label),
            "shelf": model.shelf.items.map(\.name),
            "timerRemaining": model.countdown.remaining().map { Int($0.rounded()) } ?? -1,
            "volume": model.volume ?? -1,
            "outputs": model.outputs.map(\.name),
            "brightness": model.brightness ?? -1,
            "speed": String(describing: model.net.speed),
            "ejectPlan": EjectPlanner.ejectable(DiskEjector.mountedVolumes()).map(\.path),
            "mixerApps": model.mixer.apps.map { ["id": $0.id, "name": $0.name, "playing": $0.isPlaying, "level": model.mixer.level($0.id)] as [String: Any] },
            "mixerProblem": model.mixer.problem ?? "",
            "appVolumes": model.settings.appVolumes,
            "updateState": String(describing: model.updateState),
            "privacy": ["mic": PrivacyController.shared.state.micInUse, "camera": PrivacyController.shared.state.cameraInUse,
                        "apps": PrivacyController.shared.state.micUsers.map(\.name),
                        "lightShown": NSApp.windows.contains { $0.title == "Mantle Privacy Light" && $0.isVisible }] as [String: Any],
            "power": ["summary": model.power.flow?.summary ?? "", "input": model.power.flow?.inputWatts ?? -1,
                      "system": model.power.flow?.systemWatts ?? -1, "battery": model.power.flow?.batteryWatts ?? -999,
                      "rated": model.power.flow?.adapterRatedWatts ?? -1, "thermal": model.power.thermal.title,
                      "lowPower": model.power.lowPowerOn, "lowPowerAvailable": model.power.lowPowerAvailable,
                      "sleepSessions": (model.power.sessions ?? []).prefix(5).map {
                          ["start": "\($0.start)", "hours": $0.duration / 3600, "lost": $0.chargeLost ?? -1,
                           "darkWakes": $0.darkWakes, "top": $0.reasons.first?.name ?? ""] as [String: Any] },
                      "sleepLoading": model.power.sleepLoading] as [String: Any],
            "wifi": model.wifi.reading.map { ["rssi": $0.rssi, "noise": $0.noise, "quality": $0.quality.title,
                                               "rate": $0.transmitRate, "band": $0.band?.rawValue ?? "",
                                               "channel": $0.channel ?? -1, "standard": $0.standard ?? ""] as [String: Any] } ?? [:],
            "netTopFailed": model.netTopFailed,
            "padTools": ["tool": TrackpadController.shared.tool?.rawValue ?? "", "wheel": TrackpadController.shared.wheel.map(\.name),
                         "picked": TrackpadController.shared.picked ?? -1, "placing": TrackpadController.shared.placing.map { "\($0)" } ?? "",
                         "layoutApp": TrackpadController.shared.layoutApp ?? "", "timerTab": TimerTabController.shared.isShown,
                         "countdown": model.countdown.remaining() ?? -1,
                         "panel": PadPanelController.shared.tool?.rawValue ?? "", "capturing": PadPanelController.shared.isCapturing,
                         "strokes": PadPanelController.shared.ink.strokes.count, "scale": "\(PadPanelController.shared.scale.status)",
                         "grams": PadPanelController.shared.scale.grams(model.settings.trackpad.scaleGramsPerUnit) ?? -1] as [String: Any],
            "trackpad": ["listening": TrackpadController.shared.isListening, "reading": TrackpadController.shared.isReading,
                         "holding": TrackpadController.shared.isHolding, "live": TrackpadController.shared.isLive,
                         "sliding": TrackpadController.shared.sliding?.rawValue ?? "",
                         "levels": Dictionary(uniqueKeysWithValues: TrackpadController.shared.levels.map { ($0.key.rawValue, $0.value) }),
                         "problem": TrackpadController.shared.problem ?? "",
                         "map": NSStringFromRect(TrackpadMapWindow.shared.frame), "mapVisible": TrackpadMapWindow.shared.visible] as [String: Any],
            "clean": ["active": CleanModeController.shared.isActive,
                      "remaining": CleanModeController.shared.session?.remaining(at: Date()) ?? -1,
                      "unlock": CleanModeController.shared.session?.unlockProgress(at: Date()) ?? -1] as [String: Any],
        ]
        state.merge(DevToolsDebug.state()) { a, _ in a }
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}
#endif
