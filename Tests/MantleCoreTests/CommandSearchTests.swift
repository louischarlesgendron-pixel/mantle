import XCTest
@testable import MantleCore

final class CommandSearchTests: XCTestCase {
    let items = [
        CommandItem(id: "left", title: "Left Third", symbol: "x", keywords: ["window", "snap"]),
        CommandItem(id: "lock", title: "Lock Screen", symbol: "x", keywords: ["secure"]),
        CommandItem(id: "keep", title: "Keep Awake", subtitle: "Stop the Mac from sleeping", symbol: "x", keywords: ["caffeine"]),
        CommandItem(id: "dark", title: "Dark Mode", symbol: "x"),
        CommandItem(id: "clip", title: "Show Clipboard History", symbol: "x"),
    ]

    func ids(_ q: String) -> [String] { CommandSearch.rank(items, query: q).map(\.id) }

    func testEmptyQueryReturnsAllInOrder() {
        XCTAssertEqual(ids(""), items.map(\.id))
        XCTAssertEqual(ids("   "), items.map(\.id))
    }

    func testPrefixBeatsWordPrefixBeatsSubstring() {
        XCTAssertEqual(ids("lo").first, "lock")
        XCTAssertEqual(ids("clip").first, "clip")
        XCTAssertEqual(ids("history"), ["clip"])
    }

    func testInitialsAndSubsequence() {
        XCTAssertEqual(ids("lt").first, "left")
        XCTAssertEqual(ids("lthrd").first, "left")
        XCTAssertEqual(ids("sch"), ["clip"]) // S-how C-lipboard H-istory
    }

    func testKeywordsAndSubtitleMatch() {
        XCTAssertEqual(ids("caffeine"), ["keep"])
        XCTAssertEqual(ids("secure"), ["lock"])
        XCTAssertEqual(ids("sleeping"), ["keep"])
    }

    func testCaseAndAccentsIgnoredAndNoMatchIsEmpty() {
        XCTAssertEqual(ids("DARK").first, "dark")
        XCTAssertEqual(ids("dárk").first, "dark")
        XCTAssertEqual(ids("zzz"), [])
    }
}
