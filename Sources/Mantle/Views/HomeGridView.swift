import AppKit
import SwiftUI
import MantleCore

// The home screen of Liquid Glass and Frost: one flat grid (see `HomeGrid` for how it packs).
// Every control stays the same view wherever it goes, so moving one never rebuilds another:
// the neighbours simply slide to their new places.

/// What the grid last measured. The drag gesture reads it to know where every control would
/// land; nothing redraws because of it.
final class HomeGridMetrics {
    var heights: [HomeWidget: CGFloat] = [:]
    var width: CGFloat = 0
}

private struct HomeWidgetKey: LayoutValueKey { static let defaultValue: HomeWidget? = nil }

/// Places the controls. The one being carried sits under the pointer instead of in its slot.
struct HomeGridLayout: Layout {
    let order: [HomeWidget]
    let gap: CGFloat
    var carried: HomeWidget?
    var middle: CGPoint = .zero
    let metrics: HomeGridMetrics

    private func measure(_ subviews: Subviews, _ grid: HomeGrid, width: CGFloat) -> (frames: [HomeWidget: CGRect], height: CGFloat) {
        let widths = grid.frames(width: width, gap: gap, heights: [:]).frames.mapValues(\.width)
        var heights: [HomeWidget: CGFloat] = [:]
        for v in subviews {
            guard let w = v[HomeWidgetKey.self], let slot = widths[w] else { continue }
            heights[w] = v.sizeThatFits(ProposedViewSize(width: slot, height: nil)).height
        }
        metrics.heights = heights
        metrics.width = width
        return grid.frames(width: width, gap: gap, heights: heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.map { $0.isFinite ? $0 : LiquidTuning.homeWidth } ?? LiquidTuning.homeWidth
        return CGSize(width: width, height: measure(subviews, HomeGrid(order), width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = measure(subviews, HomeGrid(order), width: bounds.width).frames
        for v in subviews {
            guard let w = v[HomeWidgetKey.self], let r = frames[w] else { continue }
            let at = w == carried ? middle : CGPoint(x: r.midX, y: r.midY)
            v.place(at: CGPoint(x: bounds.minX + at.x, y: bounds.minY + at.y), anchor: .center,
                    proposal: ProposedViewSize(r.size))
        }
    }
}

/// A control being carried to a new place.
private struct Carry {
    var widget: HomeWidget
    /// The order when it was picked up, and the order on screen now.
    var original: [HomeWidget]
    var order: [HomeWidget]
    /// Where its middle is, and where on it the pointer took hold.
    var middle: CGPoint
    var grab: CGSize
}

/// The grid with everything editing needs: wiggling, removing, carrying, scrolling at the edges.
struct HomeGridView<Item: View>: View {
    @EnvironmentObject private var model: AppModel
    let shown: [HomeWidget]
    let gap: CGFloat
    /// Fades rows in and out at the ends of the scrolling area while not editing.
    let fadesAtEdges: Bool
    @ViewBuilder let item: (HomeWidget) -> Item

    @State private var carry: Carry?
    /// Still gliding to its slot after being let go: stays above the others until it's there.
    @State private var landing: HomeWidget?
    @State private var metrics = HomeGridMetrics()
    @State private var scroller = EdgeScroller()
    @GestureState private var pressing = false

    static var slide: Animation { .spring(response: 0.36, dampingFraction: 0.82) }

    /// The order on screen. A control that vanished mid-drag (its feature turned off) ends the drag.
    private var order: [HomeWidget] {
        guard let carry, Set(carry.order) == Set(shown) else { return shown }
        return carry.order
    }

    var body: some View {
        let editing = model.editingHome
        let carried = carry?.widget
        HomeGridLayout(order: order, gap: gap, carried: carried, middle: carry?.middle ?? .zero, metrics: metrics) {
            ForEach(order) { w in
                EditableWidget(widget: w, lifted: carried == w) { item(w) }
                    .liquidScrollEdge(fadesAtEdges && !editing)
                    .id(w)
                    .layoutValue(key: HomeWidgetKey.self, value: w)
                    .zIndex(carried == w ? 10 : landing == w ? 9 : 0)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .background(EdgeScroller.Finder(scroller: scroller))
        .contentShape(Rectangle())
        .gesture(moving, including: editing ? .all : .subviews)
        .coordinateSpace(name: "homeGrid")
        // The press can end without the gesture saying so (the panel closed, editing ended).
        .onChange(of: pressing) { _, on in if !on { drop() } }
        .onChange(of: editing) { _, on in
            if on {
                // The notch panel never takes focus on its own, so Esc (leave editing) and
                // Return (Done) would go to the app in front. Take keys while editing.
                NSApp.windows.first { $0 is NotchWindow && $0.isVisible }?.makeKey()
            } else {
                drop()
            }
        }
        .onDisappear { drop() }
        .animation(Self.slide, value: shown)
        .animation(Self.slide, value: editing)
    }

    // MARK: Carrying

    // Gesture-based, because system drag and drop needs the app to be active and Mantle's panel
    // never is. One gesture on the whole grid picks the control under the first touch.
    private var moving: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("homeGrid"))
            .updating($pressing) { _, on, _ in on = true }
            .onChanged { v in
                if carry == nil { pickUp(at: v.startLocation) }
                guard let c = carry else { return }
                move(to: CGPoint(x: v.location.x - c.grab.width, y: v.location.y - c.grab.height))
                scroller.start { dy in
                    guard let c = carry else { return }
                    move(to: CGPoint(x: c.middle.x, y: c.middle.y + dy))
                }
            }
            .onEnded { _ in drop() }
    }

    private func pickUp(at p: CGPoint) {
        let frames = HomeGrid(shown).frames(width: metrics.width, gap: gap, heights: metrics.heights).frames
        guard let (w, r) = frames.first(where: { $0.value.contains(p) }),
              // Leave the remove badge alone.
              !CGRect(x: r.minX - 8, y: r.minY - 8, width: 28, height: 28).contains(p) else { return }
        // It starts exactly where it is, so nothing jumps as it lifts.
        carry = Carry(widget: w, original: shown, order: shown, middle: CGPoint(x: r.midX, y: r.midY),
                      grab: CGSize(width: p.x - r.midX, height: p.y - r.midY))
        landing = nil
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func move(to middle: CGPoint) {
        guard var c = carry else { return }
        let order = HomeGrid.order(moving: c.widget, near: middle, from: c.original, current: c.order,
                                   width: metrics.width, gap: gap, heights: metrics.heights)
        c.middle = middle
        guard order != c.order else { carry = c; return }
        // Follow the pointer first, without animating, then slide the neighbours.
        carry = c
        c.order = order
        withAnimation(Self.slide) { carry = c }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// Lets go: the control glides into its slot, and the new order is saved.
    private func drop() {
        scroller.stop()
        guard let c = carry else { return }
        landing = c.widget
        withAnimation(Self.slide) {
            carry = nil
            if c.order != c.original { HomeEdit.reorder(c.widget, to: c.order, in: model) }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if landing == c.widget { landing = nil }
        }
    }
}

/// Scrolls the home screen while a control is held near the top or bottom of what's visible,
/// so it can be carried to a place that isn't on screen.
@MainActor
final class EdgeScroller {
    fileprivate weak var view: NSView?
    private var timer: Timer?
    private var moved: ((CGFloat) -> Void)?
    /// How close to the edge scrolling starts, and its top speed in points per frame.
    private static let reach: CGFloat = 44, speed: CGFloat = 9

    func start(_ moved: @escaping (CGFloat) -> Void) {
        self.moved = moved
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in self?.step() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        moved = nil
    }

    private func step() {
        guard let scroll = view?.enclosingScrollView, let window = scroll.window, let page = scroll.documentView else { return }
        let clip = scroll.contentView
        let p = clip.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let fromTop = clip.isFlipped ? p.y - clip.bounds.minY : clip.bounds.maxY - p.y
        let fromBottom = clip.bounds.height - fromTop
        var dy: CGFloat = 0
        if fromTop < Self.reach { dy = -Self.speed * min(1, 1 - fromTop / Self.reach) }
        else if fromBottom < Self.reach { dy = Self.speed * min(1, 1 - fromBottom / Self.reach) }
        guard dy != 0, clip.isFlipped else { return }
        let y = min(max(clip.bounds.minY + dy, 0), max(0, page.frame.height - clip.bounds.height))
        let real = y - clip.bounds.minY
        guard abs(real) > 0.1 else { return }
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: y))
        scroll.reflectScrolledClipView(clip)
        moved?(real)
    }

    /// Finds the scroll view the grid is in.
    struct Finder: NSViewRepresentable {
        let scroller: EdgeScroller
        func makeNSView(context: Context) -> NSView {
            let v = NSView()
            scroller.view = v
            return v
        }
        func updateNSView(_ view: NSView, context: Context) { scroller.view = view }
    }
}
