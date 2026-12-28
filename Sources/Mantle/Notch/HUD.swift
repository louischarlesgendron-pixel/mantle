import AppKit
import SwiftUI
import MantleCore

/// A short confirmation ("Copied #3A7BD5") that bubbles out of the notch, like the system's
/// own volume and AirPods HUDs. It is a separate window, so it shows even when the panel
/// has closed (the color picker closes it, for example).
struct HUDMessage: Equatable, Identifiable {
    let id = UUID()
    var title: String
    var detail: String?
    var symbol: String?
    /// Shown as a round swatch instead of a symbol.
    var swatch: RGBA?
    var tint: Color?
    /// What a click does (open the right Settings pane, copy again...). A notice with an
    /// action grows a little under the pointer and stays while it's hovered.
    var action: (() -> Void)?
    /// Shown under the title when there's an action, e.g. "Click to open Settings".
    var actionHint: String?
    /// The panel page this notice is about. With no other action, a click opens it.
    var page: PanelPage?
    /// Or the Settings section it's about (updates, login item).
    var settingsSection: String?
    /// A ring around the symbol that fills over `progressDuration` seconds (Hold ⌘Q to quit).
    var progressStart: Date?
    var progressDuration: Double = 1

    static func == (a: HUDMessage, b: HUDMessage) -> Bool { a.id == b.id }
}

/// The macOS permissions Mantle's features can need, and where each one is in System Settings.
enum Permission: String {
    case accessibility, screenRecording, automation

    var name: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .screenRecording: return "Screen Recording"
        case .automation: return "Automation"
        }
    }

    var settingsURL: URL {
        let anchor: String
        switch self {
        case .accessibility: anchor = "Privacy_Accessibility"
        case .screenRecording: anchor = "Privacy_ScreenCapture"
        case .automation: anchor = "Privacy_Automation"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }

    func openSettings() { NSWorkspace.shared.open(settingsURL) }
}

@MainActor
final class HUDController: ObservableObject {
    static let shared = HUDController()
    @Published private(set) var message: HUDMessage?
    @Published private(set) var visible = false
    /// The pointer is over a notice that has an action.
    @Published private(set) var hovered = false
    private var hoverTimer: Timer?
    private var shownFor: Double = 2.2
    private var window: NSPanel?
    private var hideTask: Task<Void, Never>?

    /// The last messages, newest first. Used by checks to prove a HUD was really shown.
    private(set) var log: [HUDMessage] = []

    func show(_ message: HUDMessage, for seconds: Double? = nil) {
        var m = message
        // Every notice can be clicked: to the Settings section or panel page it's about, or
        // else to the panel's home (quietly: no hint line, so short notices stay short).
        var linksToPage = false
        if m.action == nil {
            if let section = m.settingsSection {
                m.action = {
                    SettingsTab.shared.selected = section
                    SettingsWindowController.shared.show()
                }
                if m.actionHint == nil { m.actionHint = "Click to open Settings" }
                linksToPage = true
            } else if NotchController.shared.isAvailable {
                let page = m.page ?? .overview
                m.action = { AppModel.shared.openPage(page) }
                if m.page != nil, m.actionHint == nil { m.actionHint = "Click to open \(page.title)" }
                linksToPage = m.page != nil
            }
        }
        log.insert(m, at: 0)
        if log.count > 20 { log.removeLast() }
        ensureWindow()
        self.message = m
        hovered = false
        position()
        // Clicks pass through until the pointer is over the notice itself (see setHovered),
        // so the see-through margin around it never blocks the menu bar.
        window?.ignoresMouseEvents = true
        window?.orderFrontRegardless()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.58)) { visible = true }
        shownFor = seconds ?? (m.action == nil || (m.actionHint == nil && !linksToPage) ? 2.2 : linksToPage ? 3.5 : 5)
        scheduleHide()
        updateHoverTimer()
    }

    /// Clicked: run the action (show() gave every notice one), then get out of the way.
    func activate() {
        guard let m = message, visible, let action = m.action else { return }
        hide()
        action()   // may show its own follow-up notice ("Copied again"), so it runs last
    }

    /// Clicks are read here rather than with a SwiftUI tap: Mantle is never the active app,
    /// and in this non-activating window a tap gesture didn't reliably fire.
    private var clickMonitor: Any?
    private func installClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { () -> NSEvent? in
                guard let self, let w = self.window, event.window === w else { return event }
                if self.capsuleFrame.contains(w.convertPoint(toScreen: event.locationInWindow)) { self.activate() }
                return nil
            }
        }
    }

    func hide() {
        hideTask?.cancel()
        hoverTimer?.invalidate(); hoverTimer = nil
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { visible = false; hovered = false }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            self.window?.orderOut(nil)
            self.window?.ignoresMouseEvents = true
        }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(self.shownFor))
            guard !Task.isCancelled else { return }
            // Never vanish from under the pointer.
            if self.hovered { return }
            self.hide()
        }
    }

    /// Mantle is never the active app, so SwiftUI's hover doesn't fire reliably in this
    /// window. While a notice is up, watch the pointer ourselves (only then).
    private func updateHoverTimer() {
        hoverTimer?.invalidate(); hoverTimer = nil
        guard message != nil else { return }
        let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.trackHover() }
        }
        RunLoop.main.add(t, forMode: .common)
        hoverTimer = t
    }

    /// Where the notice's capsule is on screen (roughly: the middle of the window, under the notch).
    var capsuleFrame: CGRect {
        guard let w = window else { return .zero }
        let f = w.frame
        let s = noticeSize
        return CGRect(x: f.midX - s.width / 2, y: f.maxY - notchHeight - 8 - s.height, width: s.width, height: s.height)
    }

    /// Checks only: a real mouse down + up on the notice's middle, sent through AppKit the way
    /// a click arrives (posting system-wide events would need Accessibility).
    func simulateClick() {
        guard let w = window else { return }
        let c = capsuleFrame
        let p = w.convertPoint(fromScreen: CGPoint(x: c.midX, y: c.midY))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.sendEvent(e)
            }
        }
    }

    private func trackHover() {
        let over = visible && capsuleFrame.contains(NSEvent.mouseLocation)
        setHovered(over)
    }

    func setHovered(_ over: Bool) {
        guard over != hovered else { return }
        window?.ignoresMouseEvents = !over
        withAnimation(.spring(response: 0.32, dampingFraction: 0.6)) { hovered = over }
        if !over { scheduleHide() } // the countdown starts again once the pointer leaves
    }

    // Roomy on purpose: the capsule grows 8% on hover and casts a soft shadow. In a tighter
    // window both were cut off at the window's straight edges, which showed as a glossy
    // rectangle around the notice.
    private static let size = CGSize(width: 560, height: 180)
    /// Very long notices are capped (and truncated) so they always fit the window above.
    static let maxNoticeWidth: CGFloat = 440

    /// The notice's measured size, so hover tracking matches what's drawn.
    var noticeSize = CGSize(width: 380, height: 56)

    private func ensureWindow() {
        guard window == nil else { return }
        let w = NSPanel(contentRect: CGRect(origin: .zero, size: Self.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.ignoresMouseEvents = true
        w.title = "Mantle HUD"
        w.contentView = FirstClickHostingView(rootView: HUDView(hud: self).environmentObject(AppModel.shared))
        window = w
        installClickMonitor()
    }

    private func position() {
        guard let window else { return }
        let screen = NotchController.shared.geometry?.screen
            ?? (NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main)?.frame
            ?? .zero
        let frame = CGRect(x: screen.midX - Self.size.width / 2, y: screen.maxY - Self.size.height,
                           width: Self.size.width, height: Self.size.height)
        window.setFrame(frame, display: false)
    }

    var notchHeight: CGFloat {
        NotchController.shared.geometry?.notch.height
            ?? NSScreen.main?.safeAreaInsets.top ?? 0
    }
}

private struct HUDView: View {
    @ObservedObject var hud: HUDController
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let theme = model.theme
        ZStack(alignment: .top) {
            if let m = hud.message {
                HStack(spacing: 10) {
                    leading(m, theme)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(m.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        if let d = m.detail {
                            // Monospaced for color codes; plain text reads better elsewhere.
                            Text(d).font(.system(size: 12, design: m.swatch != nil ? .monospaced : .default)).foregroundStyle(QuietText()).lineLimit(1)
                        }
                        if let hint = m.actionHint {
                            // Readable on any glass: plain text, brighter and underlined while hovered.
                            Text(hint).font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.primary.opacity(hud.hovered ? 0.95 : 0.7))
                                .underline(hud.hovered)
                                .lineLimit(1)
                        }
                    }
                    // Every notice opens something; plain ones show the chevron on hover only.
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(QuietText())
                        .offset(x: hud.hovered ? 3 : 0)
                        .opacity(m.actionHint != nil || hud.hovered ? 1 : 0)
                }
                .padding(.leading, 8).padding(.trailing, 18).padding(.vertical, 8)
                .background {
                    GeometryReader { g in
                        Color.clear.onAppear { hud.noticeSize = g.size }
                            .onChange(of: g.size) { _, s in hud.noticeSize = s }
                    }
                }
                .background { Color.clear.mantleGlass(in: Capsule(style: .continuous)) }
                .overlay {
                    if hud.hovered { Capsule(style: .continuous).stroke((m.tint ?? theme.accentColor).opacity(0.55), lineWidth: 1.2) }
                }
                .contentShape(Capsule(style: .continuous))
                .modifier(HUDShadow(hovered: hud.hovered))
                .scaleEffect(hud.hovered ? 1.08 : 1, anchor: .top)
                .scaleEffect(hud.visible ? 1 : 0.4, anchor: .top)
                .offset(y: hud.visible ? 0 : -30)
                .opacity(hud.visible ? 1 : 0)
                // Caps very long notices (their text truncates) while short ones still hug
                // their text: the cap only limits the width offered to the capsule.
                .frame(maxWidth: HUDController.maxNoticeWidth)
                .padding(.top, hud.notchHeight + 8)
                .id(m.id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(ForcedScheme(scheme: theme.colorScheme))
    }

    @ViewBuilder
    private func leading(_ m: HUDMessage, _ theme: Theme) -> some View {
        if let c = m.swatch {
            Circle().fill(c.color)
                .overlay(Circle().stroke(Color.primary.opacity(0.2), lineWidth: 0.5))
                .frame(width: 30, height: 30)
        } else {
            Image(systemName: m.symbol ?? "checkmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(m.tint ?? theme.accentColor))
                .overlay {
                    if let start = m.progressStart {
                        TimelineView(.animation) { ctx in
                            let p = min(1, max(0, ctx.date.timeIntervalSince(start) / max(0.05, m.progressDuration)))
                            ZStack {
                                Circle().stroke(Color.primary.opacity(0.15), lineWidth: 3)
                                Circle().trim(from: 0, to: p)
                                    .stroke(m.tint ?? theme.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                            }
                            .frame(width: 38, height: 38)
                        }
                    }
                }
                .padding(m.progressStart == nil ? 0 : 4)
        }
    }
}

/// A drop shadow for the notice, only where it helps. Liquid Glass (macOS 26) draws its own
/// depth, and a SwiftUI shadow on a glass view is computed from the glass's rectangular
/// backing layer: it showed as a glossy rectangle around the capsule.
private struct HUDShadow: ViewModifier {
    var hovered: Bool

    func body(content: Content) -> some View {
        if usesNativeGlass {
            content
        } else {
            content.shadow(color: .black.opacity(hovered ? 0.28 : 0.18), radius: hovered ? 20 : 14, y: hovered ? 9 : 6)
        }
    }

    private var usesNativeGlass: Bool {
        #if compiler(>=6.2)
        if PreviewRenderer.isRendering { return false }
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }
}
