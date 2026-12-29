import Foundation

/// One finger on the trackpad. x and y go 0...1 from the bottom-left corner.
public struct PadContact: Equatable, Sendable {
    public var id: Int32
    public var x: Double
    public var y: Double
    /// How hard it presses, in the trackpad's own unit. Only the scale uses it.
    public var force: Double
    public init(id: Int32, x: Double, y: Double, force: Double = 0) { self.id = id; self.x = x; self.y = y; self.force = force }
}

/// Turns fingers into slides, taps and tool strokes. Pure logic: it's told the time and the
/// fingers, and keeps only the finger it's following.
public struct PadGesture: Sendable {
    public enum Event: Equatable, Sendable {
        case slideBegan(PadEdge)
        /// How far the finger moved since the last event, as a share of the trackpad. Less than
        /// it really moved when the slide is in its fine range.
        case slideMoved(PadEdge, Double)
        case slideEnded(PadEdge)
        case tapped(PadEdge, Int)
        /// A finger in the middle, or anywhere with `wholePad`.
        case toolBegan(Double, Double)
        case toolMoved(Double, Double)
        case toolEnded(Double, Double)
    }

    /// How deep each edge's zone reaches in.
    public static let sideDepth = 0.15, endDepth = 0.2
    /// A trackpad's width compared to its height.
    public static let aspect = 1.6
    static let slideThreshold = 0.03, tapWobble = 0.025, tapTime = 0.4
    /// How fine a slide gets with the finger in the middle.
    static let finest = 0.12

    private struct Track {
        var id: Int32; var x0: Double; var y0: Double; var x: Double; var y: Double; var start: Double
        var strayed = false, tool = false, toolLive = false
    }

    private let layout: PadLayout
    private let precision: Bool
    private var track: Track?
    private var sliding: PadEdge?
    /// Fingers that don't count until lifted (down before the key, or a second finger).
    private var ignored: Set<Int32> = []
    private var primed = false
    /// A tool has the whole trackpad: the edges do nothing.
    public var wholePad = false

    /// When reading began. Fingers already resting report at once, so one first heard of later
    /// than `restingWindow` is new, even if the trackpad never sent an empty frame before it.
    private let startedAt: Double?
    public static let restingWindow = 0.25

    public init(layout: PadLayout, precision: Bool = true, startedAt: Double? = nil) {
        self.layout = layout; self.precision = precision; self.startedAt = startedAt
    }

    public var activeSlide: PadEdge? { sliding }

    public static func edges(x: Double, y: Double) -> [PadEdge] {
        var out: [PadEdge] = []
        if y >= 1 - endDepth { out.append(.top) }
        if y <= endDepth { out.append(.bottom) }
        if x <= sideDepth { out.append(.left) }
        if x >= 1 - sideDepth { out.append(.right) }
        return out
    }

    /// Which button a spot on an edge belongs to. Left to right, or top to bottom.
    public static func buttonIndex(edge: PadEdge, x: Double, y: Double, count: Int) -> Int {
        let along = edge.isVertical ? 1 - y : x
        return min(max(Int(along * Double(count)), 0), count - 1)
    }

    /// 1 within the edge's zone, down to `finest` with the finger in the middle.
    public static func rate(edge: PadEdge, x: Double, y: Double) -> Double {
        let depth: Double, zone: Double
        switch edge {
        case .left: depth = x; zone = sideDepth
        case .right: depth = 1 - x; zone = sideDepth
        case .top: depth = 1 - y; zone = endDepth
        case .bottom: depth = y; zone = endDepth
        }
        let t = min(max((depth - zone) / (0.5 - zone), 0), 1)
        return 1 - t * (1 - finest)
    }

    /// The middle zone stretched to 0...1, so a tool that starts there can reach every corner.
    public static func middle(x: Double, y: Double) -> (x: Double, y: Double) {
        (min(max((x - sideDepth) / (1 - 2 * sideDepth), 0), 1), min(max((y - endDepth) / (1 - 2 * endDepth), 0), 1))
    }

    /// `live` is false while the key hasn't been held long enough yet: nothing starts then.
    public mutating func feed(_ contacts: [PadContact], at now: Double, live: Bool) -> [Event] {
        let ids = Set(contacts.map(\.id))
        defer { ignored.formIntersection(ids); primed = true }
        // Fingers already resting when the key went down were moving the pointer.
        if !primed, !(startedAt.map { now - $0 > Self.restingWindow } ?? false) { ignored = ids; return [] }

        if var t = track {
            if let c = contacts.first(where: { $0.id == t.id }) {
                let last = t
                t.x = c.x; t.y = c.y
                if hypot(t.x - t.x0, t.y - t.y0) > Self.tapWobble { t.strayed = true }
                track = t
                ignored.formUnion(ids.subtracting([t.id]))
                return live ? follow(t, from: last) : []
            }
            // Lifted.
            track = nil
            ignored.formUnion(ids)
            if let s = sliding { sliding = nil; return [.slideEnded(s)] }
            if t.tool { return t.toolLive ? [.toolEnded(t.x, t.y)] : [] }
            if live, !t.strayed, now - t.start <= Self.tapTime, let hit = button(at: t) { return [hit] }
            return []
        }

        let fresh = contacts.filter { !ignored.contains($0.id) }
        // Two at once is a scroll or a resting palm, not a control.
        guard fresh.count == 1, let c = fresh.first else { ignored.formUnion(ids); return [] }
        let tool = wholePad || (Self.edges(x: c.x, y: c.y).isEmpty && layout.middle != .off)
        guard tool || !Self.edges(x: c.x, y: c.y).isEmpty else { ignored.insert(c.id); return [] }
        track = Track(id: c.id, x0: c.x, y0: c.y, x: c.x, y: c.y, start: now, tool: tool)
        return tool && live ? follow(track!, from: track!) : []
    }

    /// The key was let go: finish what the finger was doing. Without `commit` (the Mac is going
    /// to sleep, or it was a shortcut after all) drop it instead.
    public mutating func cancel(commit: Bool = true) -> [Event] {
        defer { track = nil; sliding = nil; ignored = []; primed = false; wholePad = false }
        guard commit else { return [] }
        if let t = track, t.toolLive { return [.toolEnded(t.x, t.y)] }
        return sliding.map { [.slideEnded($0)] } ?? []
    }

    private mutating func follow(_ t: Track, from last: Track) -> [Event] {
        if t.tool {
            if t.toolLive { return [.toolMoved(t.x, t.y)] }
            track?.toolLive = true
            return [.toolBegan(t.x, t.y)]
        }
        if let s = sliding {
            let d = s.isVertical ? t.y - last.y : t.x - last.x
            return [.slideMoved(s, d * (precision ? Self.rate(edge: s, x: t.x, y: t.y) : 1))]
        }
        let dx = t.x - t.x0, dy = t.y - t.y0
        guard max(abs(dx), abs(dy)) >= Self.slideThreshold else { return [] }
        // In a corner, the direction says which edge is meant.
        let vertical = abs(dy) > abs(dx)
        guard let e = Self.edges(x: t.x0, y: t.y0).first(where: { layout[$0].kind == .slide && $0.isVertical == vertical }) else { return [] }
        // Counted from here, so the value doesn't jump by the threshold.
        sliding = e
        return [.slideBegan(e)]
    }

    private func button(at t: Track) -> Event? {
        guard let e = Self.edges(x: t.x0, y: t.y0).first(where: { layout[$0].kind == .buttons }) else { return nil }
        return .tapped(e, Self.buttonIndex(edge: e, x: t.x0, y: t.y0, count: layout[e].buttons.count))
    }
}
