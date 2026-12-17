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
        XCTAssertTrue(rows.contains(.tiles([.cleanup])))
        XCTAssertTrue(rows.contains(.wide(.mixer)))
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
        XCTAssertEqual(l.items[l.items.firstIndex(of: .activity)! - 1], .cleanup)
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
        XCTAssertEqual(l.items, [.lock, .timer, .screenshot, .copyText, .scanQR, .snippets, .shelf, .speedTest, .ejectDisks, .ports, .cleanup, .mixer])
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
}
