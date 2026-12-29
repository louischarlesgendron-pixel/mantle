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

    let layout: PadLayout
    var levels: [PadSlide: Double] = [:]
    var sliding: PadEdge?
    var pressed: TrackpadController.PadButton?
    var text: String?
    var selected: PadEdge?
    var middleSelected = false

    var body: some View {
        ZStack {
            ForEach(PadEdge.allCases) { edge in
                zone(edge)
                    .padding(5)
                    .frame(width: edge.isVertical ? Self.sideWidth : inner.width,
                           height: edge.isVertical ? inner.height : Self.endHeight)
                    .position(center(edge))
            }
            if let sliding {
                VStack(spacing: 4) {
                    Image(systemName: layout[sliding].slide.symbol).font(.system(size: 20, weight: .medium))
                    Text(text ?? layout[sliding].slide.title).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                }
                .transition(.opacity)
            } else if let t = layout.middle.tool {
                VStack(spacing: 5) {
                    Image(systemName: t.symbol).font(.system(size: 20, weight: .medium))
                    Text(t.title).font(.system(size: 11, weight: .medium))
                }
                .opacity(0.75)
                .transition(.opacity)
            }
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.accentColor, lineWidth: middleSelected ? 2 : 0)
                .frame(width: Self.size.width - 2 * Self.sideWidth - 10, height: inner.height - 10)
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
        let c = layout[e]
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
                            .opacity(!levels.isEmpty && level == nil && c.slide.stepSize == nil ? 0.35 : 1)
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
        Group {
            if pad.tool == .appWheel { AppWheelView(apps: pad.wheel, picked: pad.picked) } else { map }
        }
        .opacity(window.visible ? 1 : 0)
        .scaleEffect(window.visible ? 1 : 0.96)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .accessibilityHidden(true)
    }

    private var map: some View {
        Group {
            switch pad.tool {
            case .windowPlacer: PlacerView(grid: pad.settings.grid, part: pad.placing)
            case .timer: TimerDialView(level: pad.levels[.timer] ?? 0, text: pad.levelText(.timer) ?? "", max: pad.settings.timerMax)
            default:
                PadDrawing(layout: pad.layout, levels: pad.levels, sliding: pad.sliding, pressed: pad.pressed,
                           text: pad.sliding.flatMap { pad.levelText(pad.layout[$0].slide) })
                    .overlay {
                        if let f = pad.finger {
                            Circle().fill(.primary.opacity(0.35)).frame(width: 26, height: 26)
                                .position(x: f.x * PadDrawing.size.width, y: (1 - f.y) * PadDrawing.size.height)
                        }
                    }
            }
        }
        .frame(width: PadDrawing.size.width, height: PadDrawing.size.height)
        .padding(8)
        .mantleGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

/// Open apps in a circle. The one the finger points at grows, and its name is in the middle.
struct AppWheelView: View {
    static let diameter: CGFloat = 340
    let apps: [TrackpadController.WheelApp]
    let picked: Int?

    var body: some View {
        let icon: CGFloat = apps.count > 9 ? 46 : 54
        let radius = Self.diameter / 2 - 44
        ZStack {
            ForEach(Array(apps.enumerated()), id: \.element.id) { i, app in
                let angle = 2 * Double.pi * Double(i) / Double(max(apps.count, 1))
                let on = picked == i
                Image(nsImage: app.icon).resizable().frame(width: icon, height: icon)
                    .padding(7)
                    .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(.primary.opacity(on ? 0.22 : 0)))
                    .scaleEffect(on ? 1.18 : 1)
                    .opacity(picked == nil || on ? 1 : 0.75)
                    .offset(x: sin(angle) * radius, y: -cos(angle) * radius)
            }
            VStack(spacing: 4) {
                if apps.isEmpty {
                    Text("No other apps are open")
                } else if let picked, apps.indices.contains(picked) {
                    Text(apps[picked].name).fontWeight(.semibold)
                } else {
                    Text("Slide to an app, then lift").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 14, weight: .medium)).multilineTextAlignment(.center).lineLimit(2)
            .frame(width: 130)
        }
        .frame(width: Self.diameter, height: Self.diameter)
        .mantleGlass(in: Circle())
        .animation(.spring(response: 0.22, dampingFraction: 0.8), value: picked)
    }
}

/// The trackpad as a small screen, with the place drawn so far.
struct PlacerView: View {
    let grid: PadGrid
    let part: CGRect?

    var body: some View {
        GeometryReader { g in
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            ZStack {
                shape.fill(.primary.opacity(0.08))
                if let c = grid.cells {
                    Path { p in
                        for i in 1..<c.columns { let x = g.size.width * CGFloat(i) / CGFloat(c.columns); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: g.size.height)) }
                        for i in 1..<c.rows { let y = g.size.height * CGFloat(i) / CGFloat(c.rows); p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y)) }
                    }
                    .stroke(.primary.opacity(0.13), lineWidth: 1)
                }
                if let part {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.accentColor.opacity(0.55))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.5), lineWidth: 1))
                        .padding(2)
                        .frame(width: part.width * g.size.width, height: part.height * g.size.height)
                        .position(x: part.midX * g.size.width, y: (1 - part.midY) * g.size.height)
                } else {
                    Label("Draw where the window goes", systemImage: "macwindow").font(.system(size: 13, weight: .medium))
                }
            }
            .clipShape(shape)
            .animation(.easeOut(duration: 0.1), value: part)
        }
    }
}

struct TimerDialView: View {
    let level: Double
    let text: String
    let max: Int

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "timer").font(.system(size: 22, weight: .medium))
            Text(text).font(.system(size: 40, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.12))
                    Capsule().fill(Color.accentColor).frame(width: Swift.max(8, g.size.width * level))
                }
            }
            .frame(width: 250, height: 8)
            Text("Slide sideways, then lift").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor
final class TrackpadMapWindow: ObservableObject {
    static let shared = TrackpadMapWindow()
    @Published private(set) var visible = false
    private var window: NSPanel?
    private var hideTask: Task<Void, Never>?
    private static let size = CGSize(width: AppWheelView.diameter + 72, height: AppWheelView.diameter + 56)

    var frame: CGRect { window?.frame ?? .zero }

    func show() {
        hideTask?.cancel()
        if visible { return }
        let w = window ?? make()
        window = w
        // Light or dark like the rest of Mantle (nil follows the Mac).
        let scheme = AppModel.shared.theme.colorScheme
        w.appearance = scheme.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
        // The screen being used, a little above its bottom edge, where macOS put its own volume display.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let f = screen?.visibleFrame { w.setFrameOrigin(CGPoint(x: f.midX - Self.size.width / 2, y: f.minY + 50)) }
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
