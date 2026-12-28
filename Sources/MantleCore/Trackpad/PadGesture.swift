import Foundation

/// One finger on the trackpad. x and y go 0...1 from the bottom-left corner.
public struct PadContact: Equatable, Sendable {
    public var id: Int32
    public var x: Double
    public var y: Double
    public init(id: Int32, x: Double, y: Double) { self.id = id; self.x = x; self.y = y }
}

/// Turns fingers into slides and taps. Pure logic: it's told the time and the fingers, and
/// keeps only the finger it's following.
public struct PadGesture: Sendable {
    public enum Event: Equatable, Sendable {
        case slideBegan(PadEdge)
        /// How far the finger is from where the slide began, as a share of the trackpad.
        case slideMoved(PadEdge, Double)
        case slideEnded(PadEdge)
        case tapped(PadEdge, Int)
    }

    /// How deep each edge's zone reaches in.
    public static let sideDepth = 0.15, endDepth = 0.2
    static let slideThreshold = 0.03, tapWobble = 0.025, tapTime = 0.4

    private struct Track { var id: Int32; var x0: Double; var y0: Double; var x: Double; var y: Double; var start: Double; var strayed = false }

    private let settings: TrackpadSettings
    private var track: Track?
    private var sliding: PadEdge?
    /// Fingers that don't count until lifted (down before the key, or a second finger).
    private var ignored: Set<Int32> = []
    private var primed = false

    public init(settings: TrackpadSettings) { self.settings = settings }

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

    /// `live` is false while the key hasn't been held long enough yet: nothing starts then.
    public mutating func feed(_ contacts: [PadContact], at now: Double, live: Bool) -> [Event] {
        let ids = Set(contacts.map(\.id))
        defer { ignored.formIntersection(ids); primed = true }
        // Fingers already resting when the key went down were moving the pointer.
        if !primed { ignored = ids; return [] }

        if var t = track {
            if let c = contacts.first(where: { $0.id == t.id }) {
                t.x = c.x; t.y = c.y
                if hypot(t.x - t.x0, t.y - t.y0) > Self.tapWobble { t.strayed = true }
                track = t
                ignored.formUnion(ids.subtracting([t.id]))
                return live ? follow(t) : []
            }
            // Lifted.
            track = nil
            ignored.formUnion(ids)
            if let s = sliding { sliding = nil; return [.slideEnded(s)] }
            if live, !t.strayed, now - t.start <= Self.tapTime, let hit = button(at: t) { return [hit] }
            return []
        }

        let fresh = contacts.filter { !ignored.contains($0.id) }
        // Two at once is a scroll or a resting palm, not a control.
        guard fresh.count == 1, let c = fresh.first else { ignored.formUnion(ids); return [] }
        guard !Self.edges(x: c.x, y: c.y).isEmpty else { ignored.insert(c.id); return [] }
        track = Track(id: c.id, x0: c.x, y0: c.y, x: c.x, y: c.y, start: now)
        return []
    }

    /// The key was let go: finish a slide, drop everything else.
    public mutating func cancel() -> [Event] {
        defer { track = nil; sliding = nil; ignored = []; primed = false }
        return sliding.map { [.slideEnded($0)] } ?? []
    }

    private mutating func follow(_ t: Track) -> [Event] {
        let dx = t.x - t.x0, dy = t.y - t.y0
        if let s = sliding { return [.slideMoved(s, s.isVertical ? dy : dx)] }
        guard max(abs(dx), abs(dy)) >= Self.slideThreshold else { return [] }
        // In a corner, the direction says which edge is meant.
        let vertical = abs(dy) > abs(dx)
        guard let e = Self.edges(x: t.x0, y: t.y0).first(where: { settings[$0].kind == .slide && $0.isVertical == vertical }) else { return [] }
        sliding = e
        // Start from here, so the value doesn't jump by the threshold.
        track?.x0 = t.x; track?.y0 = t.y
        return [.slideBegan(e)]
    }

    private func button(at t: Track) -> Event? {
        guard let e = Self.edges(x: t.x0, y: t.y0).first(where: { settings[$0].kind == .buttons }) else { return nil }
        return .tapped(e, Self.buttonIndex(edge: e, x: t.x0, y: t.y0, count: settings[e].buttons.count))
    }
}
