import AppKit
import SwiftUI
import MantleCore

/// App icons and names for "open app" buttons, looked up once.
@MainActor
enum PadApps {
    private static var cache: [String: (name: String, icon: NSImage)] = [:]
    static func info(_ id: String) -> (name: String, icon: NSImage)? {
        if let c = cache[id] { return c }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let v = (FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
                 NSWorkspace.shared.icon(forFile: url.path))
        cache[id] = v
        return v
    }
    static func title(_ a: PadTap) -> String {
        if case .app(let id) = a { return info(id)?.name ?? "Missing app" }
        return a.title
    }
}

struct PadTapIcon: View {
    let action: PadTap
    var size: CGFloat = 17
    var body: some View {
        if case .app(let id) = action, let icon = PadApps.info(id)?.icon {
            Image(nsImage: icon).resizable().frame(width: size * 1.6, height: size * 1.6)
        } else {
            Image(systemName: action.symbol).font(.system(size: size, weight: .medium)).opacity(action == .none ? 0.3 : 1)
        }
    }
}

/// The trackpad's edges, drawn the same way on the map and in Settings.
struct PadDrawing: View {
    static let size = CGSize(width: 340, height: 212)
    static let sideWidth = size.width * PadGesture.sideDepth, endHeight = size.height * PadGesture.endDepth

    let settings: TrackpadSettings
    var levels: [PadSlide: Double] = [:]
    var sliding: PadEdge?
    var pressed: TrackpadController.PadButton?
    var mediaText: String?
    var selected: PadEdge?

    var body: some View {
        ZStack {
            ForEach(PadEdge.allCases) { edge in
                zone(edge)
                    .padding(5)
                    .frame(width: edge.isVertical ? Self.sideWidth : inner.width,
                           height: edge.isVertical ? inner.height : Self.endHeight)
                    .position(center(edge))
            }
            if let sliding, let v = levels[settings[sliding].slide] {
                VStack(spacing: 4) {
                    Image(systemName: settings[sliding].slide.symbol).font(.system(size: 20, weight: .medium))
                    Text(settings[sliding].slide == .media ? mediaText ?? "" : "\(Int((v * 100).rounded()))%")
                        .font(.system(size: 20, weight: .semibold)).monospacedDigit()
                }
                .transition(.opacity)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .animation(.easeOut(duration: 0.15), value: sliding)
    }

    /// The sides stop where the top and bottom begin, so the drawing stays readable. (Real
    /// slides may also start in the corners.)
    private var inner: CGSize { CGSize(width: Self.size.width, height: Self.size.height - 2 * Self.endHeight) }

    private func center(_ e: PadEdge) -> CGPoint {
        switch e {
        case .left: return CGPoint(x: Self.sideWidth / 2, y: Self.size.height / 2)
        case .right: return CGPoint(x: Self.size.width - Self.sideWidth / 2, y: Self.size.height / 2)
        case .top: return CGPoint(x: Self.size.width / 2, y: Self.endHeight / 2)
        case .bottom: return CGPoint(x: Self.size.width / 2, y: Self.size.height - Self.endHeight / 2)
        }
    }

    @ViewBuilder private func zone(_ e: PadEdge) -> some View {
        let c = settings[e]
        switch c.kind {
        case .off: plate(e, on: false) { Color.clear }
        case .slide:
            let level = levels[c.slide]
            plate(e, on: sliding == e) {
                GeometryReader { g in
                    ZStack(alignment: e.isVertical ? .bottom : .leading) {
                        Color.clear
                        if let level {
                            Rectangle().fill(.primary.opacity(sliding == e ? 0.55 : 0.28))
                                .frame(width: e.isVertical ? nil : g.size.width * level,
                                       height: e.isVertical ? g.size.height * level : nil)
                        }
                        Image(systemName: c.slide.symbol).font(.system(size: 15, weight: .medium))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .opacity(!levels.isEmpty && level == nil ? 0.35 : 1)
                    }
                }
            }
        case .buttons:
            let layout = e.isVertical ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(spacing: 5))
            layout {
                ForEach(Array(c.buttons.enumerated()), id: \.offset) { i, a in
                    let on = pressed == .init(edge: e, index: i)
                    plate(e, on: on) {
                        PadTapIcon(action: a, size: e.isVertical ? 12 : 15).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .scaleEffect(on ? 1.05 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.7), value: on)
                }
            }
        }
    }

    private func plate<C: View>(_ e: PadEdge, on: Bool, @ViewBuilder _ content: () -> C) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return content()
            .background(shape.fill(.primary.opacity(on ? 0.3 : 0.1)))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.accentColor, lineWidth: selected == e ? 2 : 0))
    }
}

/// The glass picture of the trackpad shown while the key is held.
struct TrackpadMapView: View {
    @ObservedObject var pad: TrackpadController
    @ObservedObject var window: TrackpadMapWindow

    var body: some View {
        PadDrawing(settings: pad.settings, levels: pad.levels, sliding: pad.sliding, pressed: pad.pressed, mediaText: pad.mediaText)
            .overlay {
                if let f = pad.finger {
                    Circle().fill(.primary.opacity(0.35)).frame(width: 26, height: 26)
                        .position(x: f.x * PadDrawing.size.width, y: (1 - f.y) * PadDrawing.size.height)
                }
            }
            .padding(8)
            .mantleGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .opacity(window.visible ? 1 : 0)
            .scaleEffect(window.visible ? 1 : 0.96)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
    }
}

@MainActor
final class TrackpadMapWindow: ObservableObject {
    static let shared = TrackpadMapWindow()
    @Published private(set) var visible = false
    private var window: NSPanel?
    private var hideTask: Task<Void, Never>?
    private static let size = CGSize(width: PadDrawing.size.width + 56, height: PadDrawing.size.height + 56)

    var frame: CGRect { window?.frame ?? .zero }

    func show() {
        hideTask?.cancel()
        let w = window ?? make()
        window = w
        // Light or dark like the rest of Mantle (nil follows the Mac).
        let scheme = AppModel.shared.theme.colorScheme
        w.appearance = scheme.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
        // The screen being used, a little above its bottom edge, where macOS put its own volume display.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let f = screen?.visibleFrame { w.setFrameOrigin(CGPoint(x: f.midX - Self.size.width / 2, y: f.minY + 60)) }
        w.orderFrontRegardless()
        withAnimation(.easeOut(duration: 0.18)) { visible = true }
    }

    func hide() {
        guard visible else { return }
        withAnimation(.easeOut(duration: 0.18)) { visible = false }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, let self else { return }
            // Let the window go: it costs memory and is quick to make again.
            self.window?.orderOut(nil)
            self.window = nil
        }
    }

    private func make() -> NSPanel {
        let w = NSPanel(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.ignoresMouseEvents = true
        w.title = "Mantle Trackpad"
        w.contentView = NSHostingView(rootView: TrackpadMapView(pad: .shared, window: self))
        return w
    }
}
