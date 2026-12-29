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

    // MARK: Liquid Glass and Frost

    func testANewMacStartsWithLiquidGlass() {
        XCTAssertEqual(AppSettings().panelStyle, .liquidGlass)
        XCTAssertEqual(AppSettings.decode(AppSettings().encoded()).panelStyle, .liquidGlass)
        XCTAssertEqual(PanelStyle.liquidGlass.title, "Liquid Glass")
        XCTAssertEqual(PanelStyle.glassList.title, "Frost")
        XCTAssertNil(Theme.preset(named: "Frosted"), "it's a panel style now, not a theme")
    }

    /// Everyone keeps the look they had before Liquid Glass became a panel style.
    func testUpdatingKeepsTheLookYouHad() {
        func style(_ json: String) -> PanelStyle { AppSettings.decode(Data(json.utf8)).panelStyle }
        // 1.1.12 and earlier: "Liquid Glass" was the background of what is now Frost.
        XCTAssertEqual(style(#"{"panelStyle":"glassList","themeName":"Standard"}"#), .glassList)
        XCTAssertEqual(style(#"{"themeName":"Standard"}"#), .glassList)
        for other in ["controlCenter", "island", "classic"] {
            XCTAssertEqual(style(#"{"panelStyle":"\#(other)","themeName":"Standard","showIconNames":false}"#).rawValue, other)
        }
        // The first builds with the new look, where it was still a background.
        XCTAssertEqual(style(#"{"panelStyle":"glassList","themeName":"Standard","showIconNames":true}"#), .liquidGlass)
        XCTAssertEqual(style(#"{"panelStyle":"glassList","themeName":"Graphite","showIconNames":false}"#), .glassList)
        let frosted = AppSettings.decode(Data(#"{"panelStyle":"glassList","themeName":"Frosted","showIconNames":false}"#.utf8))
        XCTAssertEqual(frosted.panelStyle, .glassList)
        XCTAssertEqual(frosted.theme.material, .liquidGlass)
        XCTAssertEqual(frosted.themeName, Theme.standard.name)
    }

    func testUpdatingKeepsTheLookOfACustomTheme() throws {
        func updated(material: String) throws -> AppSettings {
            var s = AppSettings()
            s.customTheme = .standard
            s.customTheme?.name = "Custom"
            s.themeName = "Custom"
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: s.encoded()) as? [String: Any])
            json["knowsLiquidGlassStyle"] = nil
            json["panelStyle"] = "glassList"
            var theme = try XCTUnwrap(json["customTheme"] as? [String: Any])
            theme["material"] = material
            json["customTheme"] = theme
            return AppSettings.decode(try JSONSerialization.data(withJSONObject: json))
        }
        XCTAssertEqual(try updated(material: "liquidGlass").panelStyle, .liquidGlass)
        XCTAssertEqual(try updated(material: "frosted").panelStyle, .glassList)
        XCTAssertEqual(try updated(material: "frosted").theme.material, .liquidGlass)
        XCTAssertEqual(try updated(material: "ultraThin").panelStyle, .glassList)
        XCTAssertEqual(try updated(material: "ultraThin").theme.material, .ultraThin)
    }

    func testChoosingFrostAfterUpdatingSticks() {
        var s = AppSettings.decode(Data(#"{"panelStyle":"glassList","themeName":"Standard","showIconNames":true}"#.utf8))
        s.panelStyle = .glassList
        XCTAssertEqual(AppSettings.decode(s.encoded()).panelStyle, .glassList)
    }

    func testIconNamesAreOffUntilAskedForAndAreSaved() {
        XCTAssertFalse(AppSettings().showIconNames)
        XCTAssertFalse(AppSettings.decode(Data(#"{"panelStyle":"glassList"}"#.utf8)).showIconNames)
        var s = AppSettings()
        s.showIconNames = true
        XCTAssertTrue(AppSettings.decode(s.encoded()).showIconNames)
    }
}
