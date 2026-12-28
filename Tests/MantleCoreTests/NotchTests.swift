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

    /// Pushing the pointer against the top edge parks it exactly on the screen's top line.
    /// The notch has no pixels: the mic and camera light must sit beside it, not inside.
    func testLightSitsBesideTheNotch() {
        let g = NotchGeometry.make(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                                   leftAreaWidth: 663.5, rightAreaWidth: 663.5)
        let f = g.lightFrame(visibleWidth: 38)
        XCTAssertEqual(f.maxX - g.notch.maxX, 38, "all of the visible part is past the notch")
        XCTAssertEqual(f.minX, g.notch.maxX - NotchGeometry.lightOverlap)
        XCTAssertEqual(f.height, g.notch.height)
    }

    func testPointerPinnedToTheTopEdgeCounts() {
        let g = NotchGeometry.make(screen: screen, safeAreaTop: 32, leftAreaWidth: 663, rightAreaWidth: 664)
        XCTAssertTrue(g.hoverZone().contains(CGPoint(x: g.notch.midX, y: screen.maxY)))
        XCTAssertTrue(g.hoverZone().contains(CGPoint(x: g.notch.minX - 12, y: screen.maxY)))
        XCTAssertFalse(g.hoverZone().contains(CGPoint(x: g.notch.midX, y: screen.maxY - 60)))
        XCTAssertFalse(g.hoverZone().contains(CGPoint(x: 100, y: screen.maxY)))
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
        XCTAssertEqual(old.notchOpenDelay, 0.06)
        XCTAssertEqual(AppSettings.decode(Data(#"{"notchOpenDelay": 0.15}"#.utf8)).notchOpenDelay, 0.06,
                       "the old sluggish default is upgraded")
        XCTAssertEqual(AppSettings.decode(Data(#"{"notchOpenDelay": 0.4}"#.utf8)).notchOpenDelay, 0.4)
        XCTAssertEqual(old.panelStyle, .glassList)
        XCTAssertEqual(AppSettings.decode(Data(#"{"panelStyle": "island"}"#.utf8)).panelStyle, .island)
        XCTAssertEqual(AppSettings.decode(Data(#"{"panelStyle": "bogus"}"#.utf8)).panelStyle, .glassList)
        XCTAssertEqual(AppSettings.decode(Data(#"{"panelStyle": "controlCenter"}"#.utf8)).panelStyle, .controlCenter)
        let wild = AppSettings.decode(Data(#"{"notchOpenDelay": 9, "notchPanelEnabled": false}"#.utf8))
        XCTAssertFalse(wild.notchPanelEnabled)
        XCTAssertEqual(wild.notchOpenDelay, 1)
    }

    func testLiquidGlassIsTheDefaultLookAndOldThemesStillDecode() {
        XCTAssertEqual(Theme.standard.material, .liquidGlass)
        XCTAssertEqual(MaterialStyle(rawValue: "ultraThin"), .ultraThin)
        XCTAssertEqual(MaterialStyle.liquidGlass.rawValue, "liquidGlass")
    }

    /// Frosted keeps the look Liquid Glass had before it was matched to Control Center.
    func testFrostedKeepsTheOldLookBesideLiquidGlass() throws {
        let frosted = try XCTUnwrap(Theme.presets.first { $0.name == "Frosted" })
        XCTAssertEqual(frosted.material, .frosted)
        XCTAssertEqual(frosted.panelCornerRadius, Theme.standard.panelCornerRadius)
        XCTAssertEqual(frosted.cardCornerRadius, Theme.standard.cardCornerRadius)
        XCTAssertTrue(MaterialStyle.frosted.isGlass && MaterialStyle.liquidGlass.isGlass)
        XCTAssertFalse(MaterialStyle.ultraThin.isGlass)
    }

    func testIconNamesAreOffUntilAskedForAndAreSaved() {
        XCTAssertFalse(AppSettings().showIconNames)
        XCTAssertFalse(AppSettings.decode(Data(#"{"panelStyle":"glassList"}"#.utf8)).showIconNames)
        var s = AppSettings()
        s.showIconNames = true
        XCTAssertTrue(AppSettings.decode(s.encoded()).showIconNames)
    }

    func testOnlyLiquidGlassOnSeparateControlsGetsTheControlCenterLook() {
        var s = AppSettings()
        s.customTheme = .standard; s.themeName = "Custom"
        for (style, expected) in [(PanelStyle.glassList, true), (.controlCenter, true), (.island, false), (.classic, false)] {
            s.panelStyle = style
            XCTAssertEqual(s.wantsLiquidLook, expected, "\(style)")
        }
        s.panelStyle = .glassList
        for m in MaterialStyle.allCases where m != .liquidGlass {
            s.customTheme?.material = m
            XCTAssertFalse(s.wantsLiquidLook, "\(m)")
        }
    }
}
