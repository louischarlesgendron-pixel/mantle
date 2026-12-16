import XCTest
@testable import MantleCore

final class NotchTests: XCTestCase {
    // 14" MacBook Pro: 1512 x 982 points, notch about 185 pt wide and 32 pt tall.
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

    func testHardwareNotchIsBetweenTheTwoMenuBarAreas() {
        let g = NotchGeometry.make(screen: screen, safeAreaTop: 32, leftAreaWidth: 663, rightAreaWidth: 664)
        XCTAssertTrue(g.isHardware)
        XCTAssertEqual(g.notch, CGRect(x: 663, y: 950, width: 185, height: 32))
    }

    func testNotchOnASecondScreenUsesThatScreensOrigin() {
        let s = CGRect(x: -1512, y: 200, width: 1512, height: 982)
        let g = NotchGeometry.make(screen: s, safeAreaTop: 32, leftAreaWidth: 663, rightAreaWidth: 664)
        XCTAssertEqual(g.notch.minX, -849)
        XCTAssertEqual(g.notch.maxY, 1182)
    }

    func testNoNotchGivesACentredStandIn() {
        let g = NotchGeometry.make(screen: screen, safeAreaTop: 0, leftAreaWidth: nil, rightAreaWidth: nil)
        XCTAssertFalse(g.isHardware)
        XCTAssertEqual(g.notch.midX, screen.midX)
        XCTAssertEqual(g.notch.maxY, screen.maxY)
        XCTAssertEqual(g.notch.size, NotchGeometry.standInSize)
    }

    func testNonsenseAreasFallBackToStandIn() {
        let g = NotchGeometry.make(screen: screen, safeAreaTop: 32, leftAreaWidth: 10, rightAreaWidth: 10)
        XCTAssertFalse(g.isHardware)
    }

    func testExpandedFrameHangsFromTheTopAndStaysOnScreen() {
        let g = NotchGeometry.make(screen: screen, safeAreaTop: 32, leftAreaWidth: 663, rightAreaWidth: 664)
        let f = g.expandedFrame(size: CGSize(width: 440, height: 600))
        XCTAssertEqual(f.maxY, screen.maxY)
        XCTAssertEqual(f.midX, g.notch.midX, accuracy: 0.001)
        let huge = g.expandedFrame(size: CGSize(width: 5000, height: 5000))
        XCTAssertTrue(screen.contains(huge))
    }

    func testHoverZoneCoversTheNotch() {
        let g = NotchGeometry.make(screen: screen, safeAreaTop: 32, leftAreaWidth: 663, rightAreaWidth: 664)
        XCTAssertTrue(g.hoverZone().contains(g.notch))
        XCTAssertTrue(g.hoverZone().contains(CGPoint(x: g.notch.minX - 5, y: g.notch.midY)))
    }

    func testOpensOnlyAfterRestingOnTheNotch() {
        var t = NotchHoverTracker(openDelay: 0.15, closeDelay: 0.35)
        XCTAssertEqual(t.update(inHoverZone: true, inPanel: false, now: 0), .closed)
        XCTAssertEqual(t.update(inHoverZone: true, inPanel: false, now: 0.1), .closed)
        XCTAssertEqual(t.update(inHoverZone: true, inPanel: false, now: 0.16), .open)
    }

    func testFlickingPastTheNotchDoesNotOpen() {
        var t = NotchHoverTracker(openDelay: 0.15, closeDelay: 0.35)
        t.update(inHoverZone: true, inPanel: false, now: 0)
        t.update(inHoverZone: false, inPanel: false, now: 0.05)
        XCTAssertEqual(t.update(inHoverZone: true, inPanel: false, now: 0.1), .closed)
        XCTAssertEqual(t.update(inHoverZone: true, inPanel: false, now: 0.2), .closed)
        XCTAssertEqual(t.update(inHoverZone: true, inPanel: false, now: 0.26), .open)
    }

    func testStaysOpenWhileInThePanelAndClosesAfterLeaving() {
        var t = NotchHoverTracker(openDelay: 0, closeDelay: 0.35)
        t.update(inHoverZone: true, inPanel: false, now: 0)
        XCTAssertEqual(t.state, .open)
        XCTAssertEqual(t.update(inHoverZone: false, inPanel: true, now: 5), .open)
        XCTAssertEqual(t.update(inHoverZone: false, inPanel: false, now: 6), .open)
        XCTAssertEqual(t.update(inHoverZone: false, inPanel: true, now: 6.2), .open, "coming back cancels the close")
        XCTAssertEqual(t.update(inHoverZone: false, inPanel: false, now: 7), .open)
        XCTAssertEqual(t.update(inHoverZone: false, inPanel: false, now: 7.4), .closed)
    }

    func testForce() {
        var t = NotchHoverTracker()
        t.force(.open)
        XCTAssertEqual(t.state, .open)
        t.force(.closed)
        XCTAssertEqual(t.update(inHoverZone: false, inPanel: false, now: 1), .closed)
    }

    func testNotchSettingsDecodeWithDefaultsAndClamp() {
        let old = AppSettings.decode(Data("{}".utf8))
        XCTAssertTrue(old.notchPanelEnabled)
        XCTAssertEqual(old.notchOpenDelay, 0.15)
        let wild = AppSettings.decode(Data(#"{"notchOpenDelay": 9, "notchPanelEnabled": false}"#.utf8))
        XCTAssertFalse(wild.notchPanelEnabled)
        XCTAssertEqual(wild.notchOpenDelay, 1)
    }

    func testLiquidGlassIsTheDefaultLookAndOldThemesStillDecode() {
        XCTAssertEqual(Theme.standard.material, .liquidGlass)
        XCTAssertEqual(MaterialStyle(rawValue: "ultraThin"), .ultraThin)
        XCTAssertEqual(MaterialStyle.liquidGlass.rawValue, "liquidGlass")
    }
}
