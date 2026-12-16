import XCTest
import CoreGraphics
@testable import MantleCore

final class WindowLayoutTests: XCTestCase {
    // A 1512x945 visible area starting above a Dock, like a 14" MacBook Pro.
    let visible = CGRect(x: 0, y: 70, width: 1512, height: 875)
    let current = CGRect(x: 100, y: 200, width: 800, height: 600)

    func f(_ a: SnapAction, gap: CGFloat = 0) -> CGRect? {
        WindowLayout.frame(for: a, in: visible, current: current, gap: gap)
    }

    func testHalves() {
        XCTAssertEqual(f(.leftHalf), CGRect(x: 0, y: 70, width: 756, height: 875))
        XCTAssertEqual(f(.rightHalf), CGRect(x: 756, y: 70, width: 756, height: 875))
        XCTAssertEqual(f(.bottomHalf)?.minY, 70)
        XCTAssertEqual(f(.topHalf)?.maxY, 945)
    }

    func testQuartersTileTheScreen() {
        let parts = [SnapAction.topLeft, .topRight, .bottomLeft, .bottomRight].compactMap { f($0) }
        let area = parts.reduce(0) { $0 + $1.width * $1.height }
        XCTAssertEqual(area, visible.width * visible.height, accuracy: 4 * 875)
        for (i, a) in parts.enumerated() {
            for b in parts[(i + 1)...] { XCTAssertTrue(a.intersection(b).isEmpty || a.intersection(b).width * a.intersection(b).height < 1) }
        }
    }

    func testThirdsCoverWidth() {
        let l = f(.leftThird)!, c = f(.centerThird)!, r = f(.rightThird)!
        XCTAssertEqual(l.minX, visible.minX)
        XCTAssertEqual(r.maxX, visible.maxX, accuracy: 1)
        XCTAssertEqual(c.minX, l.maxX, accuracy: 1)
        XCTAssertEqual(f(.leftTwoThirds)!.width, visible.width * 2 / 3, accuracy: 1)
    }

    func testEveryFrameStaysOnScreen() {
        for action in SnapAction.allCases {
            guard let r = f(action, gap: 12) else { continue }
            XCTAssertTrue(visible.contains(r), "\(action) leaves the screen: \(r)")
            XCTAssertGreaterThan(r.width, 0)
        }
    }

    func testCenterKeepsSizeAndShrinksIfTooBig() {
        let c = f(.center)!
        XCTAssertEqual(c.size, current.size)
        XCTAssertEqual(c.midX, visible.midX, accuracy: 1)
        let huge = WindowLayout.frame(for: .center, in: visible, current: CGRect(x: 0, y: 0, width: 5000, height: 5000))!
        XCTAssertEqual(huge.size, visible.size)
    }

    func testGapInsets() {
        XCTAssertEqual(f(.leftHalf, gap: 10), CGRect(x: 5, y: 75, width: 746, height: 865))
    }

    func testMultiScreenActionsReturnNil() {
        XCTAssertNil(f(.nextDisplay))
        XCTAssertNil(f(.restore))
    }

    func testScreenIndexByOverlapThenDistance() {
        let screens = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: 0, width: 2560, height: 1440)]
        XCTAssertEqual(WindowLayout.screenIndex(for: CGRect(x: 1400, y: 100, width: 800, height: 600), screens: screens), 1)
        XCTAssertEqual(WindowLayout.screenIndex(for: CGRect(x: 100, y: 100, width: 300, height: 300), screens: screens), 0)
        XCTAssertEqual(WindowLayout.screenIndex(for: CGRect(x: 9000, y: 100, width: 10, height: 10), screens: screens), 1)
        XCTAssertNil(WindowLayout.screenIndex(for: .zero, screens: []))
    }

    func testMoveBetweenScreensKeepsRelativePlacement() {
        let a = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let b = CGRect(x: 1000, y: 0, width: 2000, height: 1000)
        let moved = WindowLayout.move(CGRect(x: 0, y: 0, width: 500, height: 500), from: a, to: b)
        XCTAssertEqual(moved, CGRect(x: 1000, y: 0, width: 1000, height: 500))
        XCTAssertTrue(b.contains(WindowLayout.move(CGRect(x: 900, y: 900, width: 900, height: 900), from: a, to: b)))
    }

    func testFlipIsItsOwnInverse() {
        let r = CGRect(x: 10, y: 20, width: 300, height: 400)
        XCTAssertEqual(WindowLayout.flip(r, primaryHeight: 982), CGRect(x: 10, y: 562, width: 300, height: 400))
        XCTAssertEqual(WindowLayout.flip(WindowLayout.flip(r, primaryHeight: 982), primaryHeight: 982), r)
    }
}
