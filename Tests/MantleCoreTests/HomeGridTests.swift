import XCTest
@testable import MantleCore

/// The same "random" layouts on every run, so a failure can be repeated (SplitMix64).
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

final class HomeGridTests: XCTestCase {
    private let width: CGFloat = 292, gap: CGFloat = 12

    private func slot(_ w: HomeWidget, in g: HomeGrid) -> HomeGrid.Slot? { g.slots.first { $0.widget == w } }
    private func row(_ r: Int, of g: HomeGrid) -> [HomeWidget] {
        g.slots.filter { $0.row == r }.sorted { $0.column < $1.column }.map(\.widget)
    }
    private func frames(_ order: [HomeWidget]) -> [HomeWidget: CGRect] {
        HomeGrid(order).frames(width: width, gap: gap, heights: [:]).frames
    }
    private func move(_ w: HomeWidget, to p: CGPoint, in order: [HomeWidget], current: [HomeWidget]? = nil) -> [HomeWidget] {
        HomeGrid.order(moving: w, near: p, from: order, current: current ?? order, width: width, gap: gap, heights: [:])
    }
    private func middle(_ r: CGRect?) -> CGPoint { r.map { CGPoint(x: $0.midX, y: $0.midY) } ?? .zero }

    func testStandardHome() {
        let g = HomeGrid(HomeLayout.standard.items)
        XCTAssertEqual(slot(.keepAwake, in: g), .init(widget: .keepAwake, row: 0, column: 0, width: 2, height: 1))
        XCTAssertEqual(slot(.clipboard, in: g), .init(widget: .clipboard, row: 1, column: 0, width: 2, height: 1))
        XCTAssertEqual(slot(.system, in: g), .init(widget: .system, row: 0, column: 2, width: 2, height: 2))
    }

    func testSmallControlsMoveUpToCloseGaps() {
        // Three buttons can't fill a row before a wide control: the next buttons do.
        let g = HomeGrid([.colors, .notes, .timer, .sound, .lock, .activity])
        XCTAssertEqual(row(0, of: g), [.colors, .notes, .timer, .lock])
        XCTAssertEqual(row(1, of: g), [.sound])
        XCTAssertEqual(row(2, of: g), [.activity])
        // A pill doesn't fit in the one place left, a button does.
        XCTAssertEqual(row(0, of: HomeGrid([.colors, .notes, .timer, .keepAwake, .lock])), [.colors, .notes, .timer, .lock])
        // Buttons fill the space beside the card too.
        let card = HomeGrid([.system, .colors, .notes, .timer, .lock, .activity])
        XCTAssertEqual(row(0, of: card), [.system, .colors, .notes])
        XCTAssertEqual(row(1, of: card), [.timer, .lock])
        XCTAssertEqual(row(2, of: card), [.activity])
    }

    func testCardAloneIsFullWidthAndAPillAloneBesideItStretches() {
        XCTAssertEqual(HomeGrid([.system]).slots, [.init(widget: .system, row: 0, column: 0, width: 4, height: 2)])
        XCTAssertEqual(slot(.clipboard, in: HomeGrid([.system, .clipboard]))?.height, 2)
        XCTAssertEqual(slot(.clipboard, in: HomeGrid([.clipboard, .system, .sound, .keepAwake, .display]))?.height, 2)
    }

    /// Whatever the order: each control once, nothing overlaps or sticks out, and no gap is left
    /// that a later small control could have filled.
    func testAnyArrangementIsTidy() {
        var random = Seeded(state: 1)
        for _ in 0..<400 {
            let all = HomeWidget.allCases.shuffled(using: &random)
            let order = Array(all.prefix(Int.random(in: 0...all.count, using: &random)))
            let g = HomeGrid(order)
            XCTAssertEqual(Set(g.slots.map(\.widget)), Set(order))
            XCTAssertEqual(g.slots.count, order.count)
            var taken = Set<Int>()
            for s in g.slots {
                XCTAssertLessThanOrEqual(s.column + s.width, 4)
                XCTAssertLessThanOrEqual(s.row + s.height, g.rowCount)
                for r in s.row..<(s.row + s.height) { for c in s.column..<(s.column + s.width) {
                    XCTAssertTrue(taken.insert(r * 4 + c).inserted, "two controls share a place in \(order)")
                } }
            }
            let holes = (0..<(g.rowCount * 4)).filter { !taken.contains($0) }
            if let hole = holes.first {
                let later = g.slots.filter { $0.row > hole / 4 && $0.widget.size == .tile }
                XCTAssertTrue(later.isEmpty, "a gap in row \(hole / 4) while \(later.map(\.widget)) come later in \(order)")
            }
            let (f, height) = g.frames(width: width, gap: gap, heights: [:])
            for r in f.values {
                XCTAssertGreaterThanOrEqual(r.minX, -0.01); XCTAssertLessThanOrEqual(r.maxX, width + 0.01)
                XCTAssertGreaterThanOrEqual(r.minY, -0.01); XCTAssertLessThanOrEqual(r.maxY, height + 0.01)
            }
        }
    }

    func testRowsMakeRoomForTallControls() {
        let h: [HomeWidget: CGFloat] = [.system: 200, .sound: 90]
        let (f, height) = HomeGrid([.keepAwake, .clipboard, .system, .sound]).frames(width: width, gap: gap, heights: h)
        XCTAssertEqual(f[.system]?.height, 200)
        XCTAssertEqual(f[.keepAwake]?.height, 94)
        XCTAssertEqual(f[.clipboard]?.maxY, 200)
        XCTAssertEqual(f[.sound], CGRect(x: 0, y: 212, width: 292, height: 90))
        XCTAssertEqual(height, 302)
    }

    // MARK: Carrying

    func testHoldingAControlOverAnotherTakesItsPlace() {
        let order: [HomeWidget] = [.colors, .notes, .timer, .lock, .activity, .screenshot, .copyText, .scanQR]
        let now = move(.colors, to: middle(frames(order)[.screenshot]), in: order)
        XCTAssertEqual(now, [.notes, .timer, .lock, .activity, .screenshot, .colors, .copyText, .scanQR])
    }

    func testCarryingAControlAwayAndBackChangesNothing() {
        let order = HomeLayout.standard.items
        let start = middle(frames(order)[.timer])
        var current = order
        for step in stride(from: 0.0, through: 700, by: 9) { current = move(.timer, to: CGPoint(x: start.x, y: start.y + step), in: order, current: current) }
        XCTAssertNotEqual(current, order)
        for step in stride(from: 700.0, through: 0, by: -9) { current = move(.timer, to: CGPoint(x: start.x, y: start.y + step), in: order, current: current) }
        XCTAssertEqual(HomeGrid(current), HomeGrid(order))
    }

    func testHoldingStillNeverFlickers() {
        var random = Seeded(state: 2)
        for n in 0..<1500 {
            let order = Array(HomeWidget.allCases.shuffled(using: &random).prefix(20))
            let p = CGPoint(x: .random(in: 0...width, using: &random), y: .random(in: 0...800, using: &random))
            var current = move(order[5], to: p, in: order)
            XCTAssertEqual(move(order[5], to: p, in: order, current: current), current)
            // A shaking hand may tip the controls into a better place once, but never back again.
            let near = CGPoint(x: p.x + 2, y: p.y - 2)
            var changes = 0
            for step in 0..<8 {
                let next = move(order[5], to: step.isMultiple(of: 2) ? near : p, in: order, current: current)
                if next != current { changes += 1 }
                //PROBE
                current = next
            }
            XCTAssertLessThanOrEqual(changes, 1, "layout \(n): \(order[5]) jumps back and forth at \(p) in \(order)")
        }
    }

    /// Every control can be dropped on every other one, wide on small and small on wide.
    func testEveryControlCanGoNearEveryOther() {
        let order = HomeLayout.standard.items
        let f = frames(order)
        for w in order {
            for target in order where target != w {
                let now = move(w, to: middle(f[target]), in: order)
                XCTAssertEqual(Set(now), Set(order))
                let landed = middle(frames(now)[w])
                XCTAssertLessThan(abs(landed.y - middle(f[target]).y), 240, "\(w) held over \(target)")
            }
        }
    }

    func testSavedOrderKeepsHiddenControlsInPlace() {
        // The mixer isn't showing: it stays right after the timer.
        var l = HomeLayout(items: [.colors, .timer, .mixer, .lock, .notes])
        l.place(.notes, after: .colors, before: .timer)
        XCTAssertEqual(l.items, [.colors, .notes, .timer, .mixer, .lock])
        l.place(.colors, after: .lock, before: nil)
        XCTAssertEqual(l.items, [.notes, .timer, .mixer, .lock, .colors])
        l.place(.shelf, after: .lock, before: nil)
        XCTAssertFalse(l.contains(.shelf))
    }
}
