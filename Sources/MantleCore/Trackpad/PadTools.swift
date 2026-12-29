import CoreGraphics
import Foundation

/// Things the whole trackpad can become for a moment.
public enum PadTool: String, Codable, CaseIterable, Sendable, Identifiable {
    case appWheel, windowPlacer, timer, sketch, scale
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .appWheel: return "App Wheel"
        case .windowPlacer: return "Place Window"
        case .timer: return "Flick Timer"
        case .sketch: return "Quick Sketch"
        case .scale: return "Trackpad Scale"
        }
    }
    public var symbol: String {
        switch self {
        case .appWheel: return "circle.dotted.circle"
        case .windowPlacer: return "macwindow"
        case .timer: return "timer"
        case .sketch: return "signature"
        case .scale: return "scalemass"
        }
    }
}

/// What touching the middle of the trackpad does while the key is held.
public enum PadMiddle: String, Codable, CaseIterable, Sendable, Identifiable {
    case appWheel, windowPlacer, timer, off
    public var id: String { rawValue }
    public var tool: PadTool? { PadTool(rawValue: rawValue) }
}

/// Shortcuts sent to the app in front. A fixed list on purpose: a shared settings file can pick
/// from it, but can't bring keystrokes of its own.
public enum PadKey: String, Codable, CaseIterable, Sendable, Identifiable {
    case newTab, closeTab, reopenTab, nextTab, previousTab, back, forward, reload, undo, redo
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .newTab: return "New Tab"
        case .closeTab: return "Close Tab"
        case .reopenTab: return "Reopen Closed Tab"
        case .nextTab: return "Next Tab"
        case .previousTab: return "Previous Tab"
        case .back: return "Back"
        case .forward: return "Forward"
        case .reload: return "Reload"
        case .undo: return "Undo"
        case .redo: return "Redo"
        }
    }
    public var symbol: String {
        switch self {
        case .newTab: return "plus.square.on.square"
        case .closeTab: return "xmark.square"
        case .reopenTab: return "arrow.uturn.left.square"
        case .nextTab: return "arrow.right.square"
        case .previousTab: return "arrow.left.square"
        case .back: return "chevron.backward"
        case .forward: return "chevron.forward"
        case .reload: return "arrow.clockwise"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        }
    }
}

/// A ring of apps: slide out from where the finger landed toward one, lift to switch to it.
public enum AppWheel {
    public static let sizes = 4...12
    /// Closer to the start than this picks nothing, so sliding back cancels.
    static let deadZone = 0.09

    /// `dx` and `dy` are from where the finger landed, in trackpad heights. Item 0 is at the
    /// top and the rest follow clockwise. `current` sticks a little, so the pick doesn't
    /// flicker on the line between two apps.
    public static func pick(dx: Double, dy: Double, count: Int, current: Int?) -> Int? {
        guard count > 0, hypot(dx, dy) >= (current == nil ? deadZone : deadZone * 0.7) else { return nil }
        let slice = 2 * Double.pi / Double(count)
        let angle = atan2(dx, dy)
        if let current, current < count {
            let off = abs(remainder(angle - Double(current) * slice, 2 * .pi))
            if off < slice * 0.62 { return current }
        }
        return ((Int((angle / slice).rounded()) % count) + count) % count
    }

    /// Most recently used first, without the app in front; ones never used since Mantle opened
    /// come last. Or by name, so every app keeps its place.
    public static func order<ID: Hashable>(_ apps: [(id: ID, name: String)], recent: [ID], front: ID?, byName: Bool, limit: Int) -> [ID] {
        let rank = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        let named = apps.filter { $0.id != front }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        // The limit always keeps the recent ones, whatever order they're shown in.
        let used = named.enumerated().sorted { (rank[$0.element.id] ?? .max, $0.offset) < (rank[$1.element.id] ?? .max, $1.offset) }
            .prefix(limit).map(\.element.id)
        guard byName else { return Array(used) }
        let keep = Set(used)
        return named.map(\.id).filter(keep.contains)
    }
}

/// Drawing a window's place on the trackpad.
public enum PadGrid: String, Codable, CaseIterable, Sendable, Identifiable {
    case free, four, six, twelve
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .free: return "Free"
        case .four: return "4 × 2"
        case .six: return "6 × 4"
        case .twelve: return "12 × 8"
        }
    }
    public var cells: (columns: Int, rows: Int)? {
        switch self {
        case .free: return nil
        case .four: return (4, 2)
        case .six: return (6, 4)
        case .twelve: return (12, 8)
        }
    }

    /// The part of the screen, 0...1 from the bottom-left, for a finger dragged from `a` to `b`.
    public func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        func span(_ p: CGFloat, _ q: CGFloat, _ cells: Int?) -> (CGFloat, CGFloat) {
            let lo = min(max(min(p, q), 0), 1), hi = min(max(max(p, q), 0), 1)
            guard let cells else {
                // Never too small to grab.
                let size = max(hi - lo, 0.15)
                return (min(lo, 1 - size), size)
            }
            let n = CGFloat(cells)
            let first = min((lo * n).rounded(.down), n - 1), last = min((hi * n).rounded(.down), n - 1)
            return (first / n, (last - first + 1) / n)
        }
        let (x, w) = span(a.x, b.x, cells?.columns), (y, h) = span(a.y, b.y, cells?.rows)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

/// Ink from a finger. Points are 0...1 across and up the trackpad.
public struct PadInk: Equatable, Sendable {
    public private(set) var strokes: [[CGPoint]] = []
    private var drawing = false
    /// Far more than any signature, and a limit on memory.
    static let maxPoints = 20_000

    public init() {}
    public var isEmpty: Bool { strokes.isEmpty }

    public mutating func add(_ p: CGPoint) {
        guard strokes.reduce(0, { $0 + $1.count }) < Self.maxPoints else { return }
        guard drawing, let last = strokes.last?.last else {
            drawing = true
            strokes.append([p])
            return
        }
        // Average out the sensor's jitter; skip moves too small to see.
        let q = CGPoint(x: last.x + (p.x - last.x) * 0.6, y: last.y + (p.y - last.y) * 0.6)
        guard hypot(q.x - last.x, q.y - last.y) > 0.0015 else { return }
        strokes[strokes.count - 1].append(q)
    }

    public mutating func lift() { drawing = false }
    public mutating func undo() { drawing = false; if !strokes.isEmpty { strokes.removeLast() } }
    public mutating func clear() { self = PadInk() }

    /// Smooth curves through the points, in a box of this size. `flipped` puts y = 0 at the top.
    public func path(in size: CGSize, flipped: Bool) -> CGPath {
        let path = CGMutablePath()
        func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: (flipped ? 1 - p.y : p.y) * size.height) }
        for s in strokes {
            let pts = s.map(at)
            guard let first = pts.first, let last = pts.last else { continue }
            path.move(to: first)
            // A tap is a dot: round line caps draw it.
            if pts.count < 3 { path.addLine(to: last); continue }
            for i in 1..<(pts.count - 1) {
                path.addQuadCurve(to: CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2), control: pts[i])
            }
            path.addLine(to: last)
        }
        return path
    }
}

/// Turns the trackpad's pressure into a weight. Apple documents neither the reading nor its
/// unit, so nothing is shown in grams until it has been set with something of known weight, and
/// a reading that won't hold still is reported as that.
public struct PadScale: Equatable, Sendable {
    public enum Status: Equatable, Sendable { case noTouch, settling, steady, climbing }

    private struct Sample: Equatable, Sendable { var t: Double; var v: Double }
    private var samples: [Sample] = []
    private var since: Double?
    private var zeroed = 0.0
    public private(set) var status: Status = .noTouch

    static let window = 3.0

    public init() {}

    /// The average of the last 0.4 s.
    public var raw: Double {
        guard let end = samples.last?.t else { return 0 }
        let recent = samples.filter { end - $0.t <= 0.4 }
        return recent.reduce(0) { $0 + $1.v } / Double(recent.count)
    }

    /// What was added since `zero()`.
    public var load: Double { max(0, raw - zeroed) }

    /// `pressure` is every contact's added up; nil when nothing touches.
    public mutating func feed(_ pressure: Double?, at now: Double) {
        guard let pressure, pressure.isFinite else {
            // Readings start over with each touch, and so does the zero.
            self = PadScale()
            return
        }
        since = since ?? now
        samples.append(Sample(t: now, v: pressure))
        samples.removeAll { now - $0.t > Self.window }
        let last = samples.filter { now - $0.t <= 0.8 }.map(\.v)
        let spread = last.max()! - last.min()!
        if now - since! >= Self.window - 0.1, climbs(now) {
            status = .climbing
        } else if now - since! >= 0.8, spread <= max(1.5, abs(raw) * 0.03) {
            status = .steady
        } else { status = .settling }
    }

    /// Higher in every half second of the window: a counter, not a weight.
    private func climbs(_ now: Double) -> Bool {
        let parts = (0..<6).map { i -> Double? in
            let v = samples.filter { let age = now - $0.t; return age >= Double(i) * 0.5 && age < Double(i + 1) * 0.5 }.map(\.v)
            return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
        }
        let known = parts.compactMap { $0 }
        guard known.count == 6 else { return false }
        return zip(known, known.dropFirst()).allSatisfy { $0 > $1 + max(0.2, abs($1) * 0.01) }
    }

    public mutating func zero() { if status != .noTouch { zeroed = raw } }

    /// Grams per unit of pressure, from something of known weight lying there now.
    public func calibration(knownGrams: Double) -> Double? {
        guard status == .steady, knownGrams > 0, load > 1 else { return nil }
        return knownGrams / load
    }

    public func grams(_ perUnit: Double?) -> Double? {
        guard let perUnit, status == .steady || status == .settling else { return nil }
        return load * perUnit
    }
}
