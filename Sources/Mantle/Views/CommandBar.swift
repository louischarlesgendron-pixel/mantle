import SwiftUI
import AppKit
import MantleCore
import MantleSystem

// MARK: Commands

/// A command bar entry plus what it does.
struct CommandEntry: Identifiable {
    var item: CommandItem
    var run: @MainActor () -> Void
    var id: String { item.id }
}

extension AppModel {
    /// Everything the command bar can do right now (only features that are turned on).
    func commandEntries() -> [CommandEntry] {
        let on = settings.enabledFeatures
        var list: [CommandEntry] = []
        func add(_ id: String, _ title: String, _ symbol: String, subtitle: String = "", keywords: [String] = [],
                 _ run: @escaping @MainActor () -> Void) {
            list.append(CommandEntry(item: CommandItem(id: id, title: title, subtitle: subtitle, symbol: symbol, keywords: keywords), run: run))
        }

        if on.contains(.keepAwake) {
            if keepAwakeActive {
                add("keepAwake.stop", "Stop Keep Awake", "cup.and.saucer.fill", keywords: ["caffeine", "sleep"]) { [weak self] in self?.stopKeepAwake() }
            } else {
                add("keepAwake.start", "Keep Awake", "cup.and.saucer", subtitle: "Until you turn it off",
                    keywords: ["caffeine", "sleep", "awake"]) { [weak self] in self?.startKeepAwake(.indefinite) }
            }
        }
        if on.contains(.clipboard) {
            add("clipboard", "Show Clipboard History", "doc.on.clipboard", keywords: ["paste", "copy"]) { ClipboardPanelController.shared.show() }
            add("plainText", "Paste as Plain Text", "textformat", keywords: ["clipboard"]) { [weak self] in self?.pasteAsPlainText() }
        }
        if on.contains(.cleanURL) {
            add("cleanLink", "Clean Link on Clipboard", "link", keywords: ["url", "tracking"]) { [weak self] in self?.cleanClipboardLink() }
        }
        if on.contains(.colorPicker) {
            add("pickColor", "Pick Color", "eyedropper", keywords: ["color", "hex"]) { [weak self] in self?.pickColor() }
        }
        add("screenshot", "Screenshot", "camera.viewfinder", keywords: ["capture"]) { [weak self] in self?.capture(.screenshot) }
        add("copyText", "Copy Text from Screen", "text.viewfinder", keywords: ["ocr", "capture"]) { [weak self] in self?.capture(.text) }
        add("scanQR", "Scan QR Code", "qrcode.viewfinder", keywords: ["capture", "barcode"]) { [weak self] in self?.capture(.qr) }

        if on.contains(.toggles) {
            for a in QuickAction.allCases {
                add("toggle." + a.rawValue, a.title, a.symbol, keywords: ["toggle"]) { [weak self] in
                    // Empty Trash can't be undone: ask first, as the Tools page does.
                    if a.needsConfirmation {
                        NSApp.activate()
                        let alert = NSAlert()
                        alert.messageText = "Empty the Trash?"
                        alert.informativeText = "This permanently deletes everything in the Trash. You can't undo it."
                        alert.addButton(withTitle: "Empty Trash")
                        alert.addButton(withTitle: "Cancel")
                        alert.buttons.first?.hasDestructiveAction = true
                        guard alert.runModal() == .alertFirstButtonReturn else { return }
                    }
                    self?.run(a)
                }
            }
            for minutes in [5, 10, 25, 60] {
                add("timer.\(minutes)", "Timer for \(minutes) min", "timer", keywords: ["countdown", "pomodoro"]) { [weak self] in
                    self?.startTimer(TimeInterval(minutes * 60))
                }
            }
        }
        if on.contains(.windows) {
            for s in SnapAction.allCases {
                add("snap." + s.rawValue, s.title, s.symbol, subtitle: "Front window", keywords: ["window", "snap", "move"]) { [weak self] in self?.snap(s) }
            }
        }
        add("speedTest", "Test Internet Speed", "speedometer", keywords: ["network", "wifi", "bandwidth"]) { [weak self] in
            self?.net.startSpeedTest()
            self?.openPage(.system)
        }
        if on.contains(.system) {
            let lp = power.lowPowerOn
            add("lowPower", lp ? "Turn Off Low Power Mode" : "Turn On Low Power Mode", "leaf.fill",
                keywords: ["battery", "energy", "saver", "power"]) { [weak self] in self?.power.setLowPower(!lp) }
            add("networkApps", "Apps Using the Network", "network", keywords: ["bandwidth", "traffic", "download", "upload"]) { [weak self] in
                self?.activityRanking = .network
                self?.openPage(.activity)
            }
        }
        if on.contains(.toggles) {
            add("cleanKeyboard", "Clean Keyboard", "keyboard", subtitle: "Blocks keys and trackpad for a while",
                keywords: ["wipe", "lock keys", "disable"]) { CleanModeController.shared.start() }
        }
        add("ejectDisks", "Eject All Disks", "eject.fill", keywords: ["unmount", "drive", "usb"]) { [weak self] in self?.net.ejectAll() }
        add("mixer", "Volume Mixer", "slider.vertical.3", keywords: ["sound", "audio", "per app", "volume"]) { [weak self] in self?.openPage(.mixer) }
        for s in snippets.items {
            let title = s.label
            add("snippet." + s.id.uuidString, title, "text.quote", subtitle: "Copy snippet", keywords: ["snippet", s.text]) { [weak self] in
                self?.copySnippet(s)
            }
        }
        let notchAvailable = NotchController.shared.isAvailable
        for p in PanelPage.allCases where notchAvailable && p != .overview && (p.feature.map(on.contains) ?? true) {
            add("page." + p.rawValue, "Open " + p.title, p.symbol, subtitle: "In the notch panel", keywords: ["page", "show"]) {
                AppModel.shared.openPage(p)
            }
        }
        add("settings", "Open Settings", "gearshape", keywords: ["preferences"]) { SettingsWindowController.shared.show() }
        return list
    }
}

// MARK: View

struct CommandBarView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let entries: [CommandEntry]
    let close: () -> Void
    @State private var query = ""
    @State private var selection = 0
    @FocusState private var focused: Bool

    private var results: [CommandEntry] {
        let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        return CommandSearch.rank(entries.map(\.item), query: query, limit: 40).compactMap { byID[$0.id] }
    }

    var body: some View {
        let results = results
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "command").font(.system(size: 18, weight: .medium)).foregroundStyle(.secondary)
                TextField("Type a command…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($focused)
                    .onSubmit { runSelected(results) }
            }
            .padding(.horizontal, 16).frame(height: 54)
            Divider().opacity(0.5)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if results.isEmpty {
                            Text("No matching command").foregroundStyle(.secondary).padding(.vertical, 18)
                        }
                        ForEach(Array(results.enumerated()), id: \.element.id) { i, e in
                            row(e, selected: i == selection)
                                .id(i)
                                .onTapGesture { selection = i; runSelected(results) }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: selection) { _, i in withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(i) } }
            }
        }
        .frame(width: 600, height: 400)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selection = 0 }
        .onKeyPress(.downArrow) { selection = min(selection + 1, max(0, results.count - 1)); return .handled }
        .onKeyPress(.upArrow) { selection = max(selection - 1, 0); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
    }

    private func row(_ e: CommandEntry, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: e.item.symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.08)))
            VStack(alignment: .leading, spacing: 1) {
                Text(e.item.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                if !e.item.subtitle.isEmpty {
                    Text(e.item.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if selected { Image(systemName: "return").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(selected ? theme.accentColor.opacity(0.22) : Color.clear))
        .contentShape(Rectangle())
    }

    private func runSelected(_ results: [CommandEntry]) {
        guard results.indices.contains(selection) else { return }
        let entry = results[selection]
        close()
        // Let the bar disappear first, so a snap or a capture acts on what's underneath.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            MainActor.assumeIsolated { entry.run() }
        }
    }
}

// MARK: Window

/// A Spotlight-style bar in the upper middle of the screen (⌃⌥⇧Space by default).
@MainActor
final class CommandBarController: NSObject, NSWindowDelegate {
    static let shared = CommandBarController()
    private var panel: NSPanel?

    func toggle() {
        if let panel, panel.isVisible { close() } else { show() }
    }

    func show() {
        let model = AppModel.shared
        let theme = model.theme
        NotchController.shared.close()
        let root = CommandBarView(entries: model.commandEntries(), close: { [weak self] in self?.close() })
            .panelSurface(theme)
            .environmentObject(model)
            .environment(\.theme, theme)
            .preferredColorScheme(theme.colorScheme)
            .tint(theme.accentColor)

        let size = NSSize(width: 600, height: 400)
        let panel = KeyablePanel(contentRect: NSRect(origin: .zero, size: size),
                                 styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
                                 backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.contentView = NSHostingView(rootView: root)
        panel.delegate = self

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: vf.midX - size.width / 2, y: vf.minY + vf.height * 0.68 - size.height / 2))
        }
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }

    func windowDidResignKey(_ notification: Notification) { close() }
}
