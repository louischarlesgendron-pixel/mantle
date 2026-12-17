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

    static func == (a: HUDMessage, b: HUDMessage) -> Bool { a.id == b.id }
}

@MainActor
final class HUDController: ObservableObject {
    static let shared = HUDController()
    @Published private(set) var message: HUDMessage?
    @Published private(set) var visible = false
    private var window: NSPanel?
    private var hideTask: Task<Void, Never>?

    /// The last messages, newest first. Used by checks to prove a HUD was really shown.
    private(set) var log: [HUDMessage] = []

    func show(_ m: HUDMessage, for seconds: Double = 2.2) {
        log.insert(m, at: 0)
        if log.count > 20 { log.removeLast() }
        ensureWindow()
        message = m
        position()
        window?.orderFrontRegardless()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.58)) { visible = true }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { self.visible = false }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self.window?.orderOut(nil)
        }
    }

    private static let size = CGSize(width: 420, height: 120)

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
                            Text(d).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .padding(.leading, 8).padding(.trailing, 18).padding(.vertical, 8)
                .background { Color.clear.mantleGlass(in: Capsule(style: .continuous)) }
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                .scaleEffect(hud.visible ? 1 : 0.4, anchor: .top)
                .offset(y: hud.visible ? 0 : -30)
                .opacity(hud.visible ? 1 : 0)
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
        }
    }
}
