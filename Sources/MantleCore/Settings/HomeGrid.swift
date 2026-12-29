import CoreGraphics

/// How the home screen of Liquid Glass and Frost is packed: a grid of four columns where small
/// buttons take one, pills two, the System card two by two, and wide controls a whole row.
///
/// The saved order decides who comes first; the grid then closes gaps on its own. When a row
/// can't be filled by the next control (it's too big), the next one that fits moves up, the way
/// iOS keeps a home screen tidy whatever sizes are on it. Pure, so it's easy to test.
public struct HomeGrid: Equatable, Sendable {
    public static let columns = 4

    /// Where one control sits, in columns and rows.
    public struct Slot: Equatable, Sendable {
        public let widget: HomeWidget
        public let row: Int, column: Int
        public let width: Int, height: Int
    }

    public private(set) var slots: [Slot] = []
    public private(set) var rowCount = 0

    /// Columns a small control takes; nil for the ones that need rows of their own.
    private static func span(_ w: HomeWidget) -> Int? {
        switch w.size {
        case .tile: return 1
        case .pill: return 2
        case .card, .wide: return nil
        }
    }

    public init(_ widgets: [HomeWidget]) {
        var queue = widgets
        while let first = queue.first {
            if first.size == .wide {
                queue.removeFirst()
                put(first, row: rowCount, column: 0, width: 4)
                rowCount += 1
            } else if first.size == .card {
                queue.removeFirst()
                addCard(first, onTheRight: false, from: &queue)
            } else {
                // Up to four columns' worth of small controls right before a card sit beside it.
                let run = queue.prefix { Self.span($0) != nil }
                let next = queue.dropFirst(run.count).first
                if let next, next.size == .card, run.reduce(0, { $0 + Self.span($1)! }) <= 4 {
                    queue.remove(at: run.count)
                    addCard(next, onTheRight: true, from: &queue)
                } else {
                    fill(row: rowCount, columns: 0..<4, from: &queue)
                    rowCount += 1
                }
            }
        }
    }

    /// A card, two rows tall, with small controls filling the square next to it.
    private mutating func addCard(_ card: HomeWidget, onTheRight: Bool, from queue: inout [HomeWidget]) {
        let row = rowCount
        rowCount += 2
        guard queue.contains(where: { Self.span($0) != nil }) else {
            put(card, row: row, column: 0, width: 4, height: 2)
            return
        }
        put(card, row: row, column: onTheRight ? 2 : 0, width: 2, height: 2)
        let beside = onTheRight ? 0..<2 : 2..<4
        fill(row: row, columns: beside, from: &queue)
        // A pill with no small control right after it stretches to the card's height. (Fetching one
        // from further down would pull back the very pill someone is carrying away.)
        if let i = slots.lastIndex(where: { $0.row == row && $0.column == beside.lowerBound }), slots[i].widget.size == .pill,
           queue.first.flatMap(Self.span) == nil {
            slots[i] = Slot(widget: slots[i].widget, row: row, column: beside.lowerBound, width: 2, height: 2)
        } else {
            fill(row: row + 1, columns: beside, from: &queue)
        }
    }

    /// Puts small controls side by side, always the first in the order that still fits.
    private mutating func fill(row: Int, columns: Range<Int>, from queue: inout [HomeWidget]) {
        var column = columns.lowerBound
        while column < columns.upperBound,
              let i = queue.firstIndex(where: { Self.span($0).map { column + $0 <= columns.upperBound } ?? false }) {
            let w = queue.remove(at: i)
            put(w, row: row, column: column, width: Self.span(w)!)
            column += Self.span(w)!
        }
    }

    private mutating func put(_ w: HomeWidget, row: Int, column: Int, width: Int, height: Int = 1) {
        slots.append(Slot(widget: w, row: row, column: column, width: width, height: height))
    }

    // MARK: Points

    /// Each control's frame and the grid's full height. `heights` are the controls' own heights.
    public func frames(width: CGFloat, gap: CGFloat, heights: [HomeWidget: CGFloat]) -> (frames: [HomeWidget: CGRect], height: CGFloat) {
        let own = { (w: HomeWidget) in heights[w] ?? 64 }
        var rows = [CGFloat](repeating: 0, count: rowCount)
        for s in slots where s.height == 1 { rows[s.row] = max(rows[s.row], own(s.widget)) }
        // A card taller than the two rows beside it makes both of them taller.
        for s in slots where s.height == 2 {
            let missing = own(s.widget) - (rows[s.row] + gap + rows[s.row + 1])
            if missing > 0 { rows[s.row] += missing / 2; rows[s.row + 1] += missing / 2 }
        }
        var tops: [CGFloat] = []
        var y: CGFloat = 0
        for h in rows { tops.append(y); y += h + gap }
        let column = (width - gap * CGFloat(Self.columns - 1)) / CGFloat(Self.columns)
        var frames: [HomeWidget: CGRect] = [:]
        for s in slots {
            var height = s.height == 2 ? rows[s.row] + gap + rows[s.row + 1] : rows[s.row]
            // In a row shared with buttons a pill keeps its own height (buttons may carry a name below).
            if s.height == 1, s.widget.size == .pill, slots.contains(where: { $0.row == s.row && $0.widget.size == .tile }) {
                height = min(height, own(s.widget))
            }
            frames[s.widget] = CGRect(x: CGFloat(s.column) * (column + gap), y: tops[s.row],
                                      width: CGFloat(s.width) * column + CGFloat(s.width - 1) * gap, height: height)
        }
        return (frames, max(0, y - gap))
    }

    // MARK: Moving

    /// The order that brings `w` closest to `point` (where its middle is being held), starting
    /// from `original`, the order when it was picked up. Always worked out from that order, so
    /// carrying a control across the screen and back leaves everything where it was. The order
    /// on screen now (`current`) wins near-ties, so nothing flickers between two places.
    public static func order(moving w: HomeWidget, near point: CGPoint, from original: [HomeWidget], current: [HomeWidget],
                             width: CGFloat, gap: CGFloat, heights: [HomeWidget: CGFloat]) -> [HomeWidget] {
        guard let home = original.firstIndex(of: w) else { return current }
        func distance(_ order: [HomeWidget]) -> CGFloat {
            guard let r = HomeGrid(order).frames(width: width, gap: gap, heights: heights).frames[w] else { return .infinity }
            return hypot(r.midX - point.x, r.midY - point.y)
        }
        let rest = original.filter { $0 != w }
        var best = current
        var bestScore = distance(current) - 10
        for i in 0...rest.count {
            var order = rest
            order.insert(w, at: i)
            // Among orders that put it in the same place, take the one that disturbs the least.
            let score = distance(order) + CGFloat(abs(i - home)) * 0.01
            if score < bestScore { best = order; bestScore = score }
        }
        return best
    }
}
