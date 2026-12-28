import XCTest
@testable import MantleCore

final class HomeLayoutTests: XCTestCase {
    func testStandardLayoutRows() {
        let rows = HomeLayout.rows(for: HomeLayout.standard.items)
        XCTAssertEqual(rows.first, .pillsBesideCard(pills: [.keepAwake, .clipboard], card: .system))
        XCTAssertEqual(rows[1], .wide(.nowPlaying))
        XCTAssertTrue(rows.contains(.tiles([.colors, .notes, .timer, .quitApps])))
        XCTAssertTrue(rows.contains(.tiles([.darkMode, .lock, .sleepDisplay, .cleanLink])))
        XCTAssertTrue(rows.contains(.tiles([.screenshot, .copyText, .scanQR, .snippets])))
        XCTAssertTrue(rows.contains(.tiles([.shelf, .speedTest, .ejectDisks, .ports])))
        XCTAssertTrue(rows.contains(.tiles([.cleanup, .power, .lowPower, .wifi])))
        XCTAssertTrue(rows.contains(.tiles([.cleanKeyboard])))
        XCTAssertTrue(rows.contains(.wide(.mixer)))
        XCTAssertEqual(rows[4], .wide(.fanMoods))  // near the top, under the media rows
        XCTAssertEqual(rows.last, .wide(.fans))
    }

    func testTilesWrapByFourAndPillsPair() {
        let rows = HomeLayout.rows(for: [.colors, .notes, .timer, .lock, .activity, .keepAwake, .clipboard])
        XCTAssertEqual(rows, [.tiles([.colors, .notes, .timer, .lock]), .tiles([.activity]), .pills([.keepAwake, .clipboard])])
        XCTAssertEqual(HomeLayout.rows(for: [.system]), [.pillsBesideCard(pills: [], card: .system)])
    }

    func testAddRemoveMove() {
        var l = HomeLayout.standard
        l.remove(.timer)
        XCTAssertFalse(l.contains(.timer))
        XCTAssertTrue(l.hidden.contains(.timer))
        l.add(.activity) // joins the other tiles, not the end
        XCTAssertEqual(l.items[l.items.firstIndex(of: .activity)! + 1], .mixer)
        XCTAssertEqual(l.items[l.items.firstIndex(of: .activity)! - 1], .cleanKeyboard)
        l.move(.fans, before: .keepAwake)
        XCTAssertEqual(l.items.first, .fans)
        l.move(.fans, before: nil)
        XCTAssertEqual(l.items.last, .fans)
        l.add(.fans)
        XCTAssertEqual(l.items.filter { $0 == .fans }.count, 1)
    }

    func testMoveToIndex() {
        var l = HomeLayout(items: [.colors, .notes, .timer, .lock])
        XCTAssertTrue(l.move(.colors, toIndex: 2))
        XCTAssertEqual(l.items, [.notes, .timer, .colors, .lock])
        XCTAssertTrue(l.move(.lock, toIndex: 0))
        XCTAssertEqual(l.items, [.lock, .notes, .timer, .colors])
        XCTAssertFalse(l.move(.lock, toIndex: 0))
        XCTAssertTrue(l.move(.lock, toIndex: 99)) // clamped to the end
        XCTAssertEqual(l.items.last, .lock)
        XCTAssertTrue(l.move(.lock, toIndex: -5)) // clamped to the start
        XCTAssertEqual(l.items.first, .lock)
        XCTAssertFalse(l.move(.shelf, toIndex: 0)) // not in the layout
        XCTAssertEqual(l.items.count, 4)
    }

    func testListMoveMatchesSwiftUISemantics() {
        var l = HomeLayout(items: [.colors, .notes, .timer])
        l.move(fromOffsets: [0], toOffset: 3)
        XCTAssertEqual(l.items, [.notes, .timer, .colors])
        l.move(fromOffsets: [2], toOffset: 0)
        XCTAssertEqual(l.items, [.colors, .notes, .timer])
    }

    func testDecodingSkipsUnknownWidgetsAndOldSettingsGetTheStandardLayout() throws {
        let l = try JSONDecoder().decode(HomeLayout.self, from: Data(#"{"items":["lock","gone","lock","timer"]}"#.utf8))
        // An old save (no "known") gets the widgets added since, and keeps its own order.
        XCTAssertEqual(l.items, [.lock, .timer, .screenshot, .copyText, .scanQR, .snippets, .shelf, .speedTest, .ejectDisks, .ports, .cleanup,
                                 .power, .lowPower, .wifi, .cleanKeyboard, .fanMoods, .mixer])
        let removedByUser = try JSONDecoder().decode(HomeLayout.self, from: JSONEncoder().encode(HomeLayout(items: [.lock])))
        XCTAssertEqual(removedByUser.items, [.lock], "a widget you removed stays removed")
        XCTAssertEqual(AppSettings.decode(Data("{}".utf8)).homeLayout, .standard)
        var s = AppSettings()
        s.homeLayout.remove(.fans)
        XCTAssertEqual(AppSettings.decode(s.encoded()).homeLayout, s.homeLayout)
    }

    func testPillAndCardRowsKeepSavedOrder() {
        XCTAssertEqual(HomeLayout.rows(for: [.system, .keepAwake, .clipboard]),
                       [.cardBesidePills(card: .system, pills: [.keepAwake, .clipboard])])
        XCTAssertEqual(HomeLayout.rows(for: [.keepAwake, .system, .clipboard]),
                       [.pillsBesideCard(pills: [.keepAwake], card: .system), .pills([.clipboard])])
        XCTAssertEqual(HomeLayout.rows(for: [.keepAwake, .clipboard, .system]),
                       [.pillsBesideCard(pills: [.keepAwake, .clipboard], card: .system)])
        // Every widget shows exactly once, in order.
        for order in [[HomeWidget.system, .keepAwake, .clipboard], [.clipboard, .system, .keepAwake]] {
            XCTAssertEqual(HomeLayout.rows(for: order).flatMap(\.widgets), order)
        }
    }

    // MARK: Control Center style

    func testControlCenterStandardMatchesTheOldFixedLayout() {
        XCTAssertEqual(HomeLayout.controlCenterRows(for: HomeLayout.controlCenterStandard.items), [
            .pillsBesideCard(pills: [.keepAwake, .clipboard, .windows], card: .system),
            .tiles([.darkMode, .desktopIcons, .lock, .sleepDisplay, .colors, .cleanLink]),
            .cards([.fans, .network]),
            .wide(.fanMoods),
            .pills([.notes, .moreTools]),
        ])
    }

    func testControlCenterRowsKeepOrderAndWrapButtonsBySix() {
        let order: [HomeWidget] = [.lock, .colors, .timer, .activity, .screenshot, .copyText, .scanQR,
                                   .system, .keepAwake, .sound, .fans]
        let rows = HomeLayout.controlCenterRows(for: order)
        XCTAssertEqual(rows, [
            .tiles([.lock, .colors, .timer, .activity, .screenshot, .copyText]),
            .tiles([.scanQR]),
            .cardBesidePills(card: .system, pills: [.keepAwake]),
            .wide(.sound),
            .cards([.fans]),
        ])
        XCTAssertEqual(rows.flatMap(\.widgets), order)
        // With names under the icons, four to a row, in the same order.
        let named = HomeLayout.controlCenterRows(for: order, buttonsPerRow: 4)
        XCTAssertEqual(named.flatMap(\.widgets), order)
        for case .tiles(let t) in named { XCTAssertLessThanOrEqual(t.count, 4) }
        // Four pills before a module: three sit beside it, the first gets its own row.
        XCTAssertEqual(HomeLayout.controlCenterRows(for: [.notes, .keepAwake, .clipboard, .windows, .system]),
                       [.pills([.notes]), .pillsBesideCard(pills: [.keepAwake, .clipboard, .windows], card: .system)])
        for _ in 0..<50 {
            let shuffled = Array(HomeWidget.allCases.shuffled().prefix(Int.random(in: 0...HomeWidget.allCases.count)))
            XCTAssertEqual(HomeLayout.controlCenterRows(for: shuffled).flatMap(\.widgets), shuffled)
        }
    }

    func testControlCenterAddRemove() {
        var l = HomeLayout.controlCenterStandard
        XCTAssertEqual(l.kind, .controlCenter)
        XCTAssertTrue(l.hidden.contains(.screenshot))
        XCTAssertFalse(l.hidden.contains(.network))
        l.remove(.system)
        l.add(.system) // back beside the pills, where it was
        XCTAssertEqual(l, .controlCenterStandard)
        l.add(.screenshot) // a button joins the other buttons
        XCTAssertEqual(l.items[l.items.firstIndex(of: .screenshot)! - 1], .cleanLink)
        l.add(.sound) // joins the other wide row (Fan Moods)
        XCTAssertEqual(l.items[l.items.firstIndex(of: .sound)! - 1], .fanMoods)
    }

    func testGlassListNeverShowsControlCenterOnlyWidgets() {
        var l = HomeLayout.standard
        XCTAssertFalse(l.hidden.contains(.network))
        XCTAssertFalse(l.hidden.contains(.moreTools))
        l.add(.network)
        XCTAssertFalse(l.contains(.network))
        XCTAssertFalse(HomeLayout(items: [.moreTools, .lock]).contains(.moreTools))
    }

    func testControlCenterLayoutIsSavedSeparately() throws {
        var s = AppSettings()
        XCTAssertEqual(s.controlCenterLayout, .controlCenterStandard)
        s.controlCenterLayout.remove(.network)
        s.controlCenterLayout.move(.lock, toIndex: 0)
        let back = AppSettings.decode(s.encoded())
        XCTAssertEqual(back.controlCenterLayout, s.controlCenterLayout)
        XCTAssertEqual(back.controlCenterLayout.kind, .controlCenter)
        XCTAssertEqual(back.homeLayout, .standard)
        // Older saves have no Control Center layout yet: they get the standard one.
        XCTAssertEqual(AppSettings.decode(Data("{}".utf8)).controlCenterLayout, .controlCenterStandard)
        // An old Glass List save (no kind) still decodes as Glass List.
        let old = try JSONDecoder().decode(HomeLayout.self, from: Data(#"{"items":["lock"],"known":["lock"]}"#.utf8))
        XCTAssertEqual(old.kind, .glassList)
    }

    func testActiveLayoutFollowsTheStyle() {
        var s = AppSettings()
        s.panelStyle = .controlCenter
        s.activeHomeLayout.remove(.lock)
        XCTAssertFalse(s.controlCenterLayout.contains(.lock))
        XCTAssertTrue(s.homeLayout.contains(.lock))
        s.panelStyle = .glassList
        XCTAssertEqual(s.activeHomeLayout, s.homeLayout)
        XCTAssertTrue(AppSettings.homeIsEditable(.controlCenter))
        XCTAssertFalse(AppSettings.homeIsEditable(.island))
    }
}
