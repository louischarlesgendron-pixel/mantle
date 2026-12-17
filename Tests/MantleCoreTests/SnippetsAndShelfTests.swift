import XCTest
@testable import MantleCore

final class SnippetsAndShelfTests: XCTestCase {
    func testSnippetsAddUpdateRemoveMove() {
        var list = SnippetList()
        let a = list.add(title: "Address", text: "1 Main St")!
        XCTAssertNil(list.add(text: "1 Main St"), "no duplicates")
        XCTAssertNil(list.add(text: "   "), "no empty snippets")
        let b = list.add(text: "Thanks!\nLouis")!
        XCTAssertEqual(list.items.map(\.id), [b.id, a.id], "newest first")
        XCTAssertEqual(b.label, "Thanks!", "untitled snippets use their first line")
        list.update(a.id, title: "Home", text: "2 Main St")
        XCTAssertEqual(list.items[1].label, "Home")
        list.move(fromOffsets: [1], toOffset: 0)
        XCTAssertEqual(list.items.map(\.id), [a.id, b.id])
        list.remove(a.id)
        XCTAssertEqual(list.items.map(\.id), [b.id])
        let round = try! JSONDecoder().decode(SnippetList.self, from: JSONEncoder().encode(list))
        XCTAssertEqual(round, list)
    }

    func testShelfAddsOnceAndPrunes() {
        var shelf = FileShelf()
        let a = URL(fileURLWithPath: "/tmp/a.pdf"), b = URL(fileURLWithPath: "/tmp/b.png")
        XCTAssertEqual(shelf.add([a, b, a]), 2)
        XCTAssertEqual(shelf.add([URL(string: "https://example.com")!]), 0, "only files")
        XCTAssertEqual(shelf.items.map(\.name), ["a.pdf", "b.png"])
        shelf.pruneMissing { $0.hasSuffix("b.png") }
        XCTAssertEqual(shelf.items.map(\.name), ["b.png"])
        shelf.clear()
        XCTAssertTrue(shelf.items.isEmpty)
    }
}
