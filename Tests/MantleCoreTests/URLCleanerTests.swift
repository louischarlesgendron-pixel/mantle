import XCTest
@testable import MantleCore

final class URLCleanerTests: XCTestCase {
    let cleaner = URLCleaner()

    func testRemovesUTMAndClickIDs() {
        let r = cleaner.clean("https://example.com/page?utm_source=x&utm_medium=y&id=42&fbclid=abc")
        XCTAssertEqual(r?.cleaned, "https://example.com/page?id=42")
        XCTAssertEqual(Set(r?.removed ?? []), ["utm_source", "utm_medium", "fbclid"])
    }

    func testRemovesQuestionMarkWhenNothingLeft() {
        XCTAssertEqual(cleaner.clean("https://example.com/?gclid=1&utm_campaign=z")?.cleaned, "https://example.com/")
    }

    func testKeepsFragmentAndEncoding() {
        let r = cleaner.clean("https://example.com/a?q=hello%20world&utm_source=x#section-2")
        XCTAssertEqual(r?.cleaned, "https://example.com/a?q=hello%20world#section-2")
    }

    func testUnchangedLinkIsReturnedExactly() {
        let link = "https://example.com/search?q=a+b&page=2"
        let r = cleaner.clean(link)
        XCTAssertEqual(r?.cleaned, link)
        XCTAssertFalse(r?.changed ?? true)
    }

    func testHostSpecificParametersOnlyOnThatHost() {
        XCTAssertEqual(cleaner.clean("https://www.youtube.com/watch?v=abc&si=TRACK")?.cleaned,
                       "https://www.youtube.com/watch?v=abc")
        // "si" means something real elsewhere, so it stays.
        XCTAssertEqual(cleaner.clean("https://example.com/?si=1")?.cleaned, "https://example.com/?si=1")
    }

    func testRegionalAmazon() {
        XCTAssertEqual(cleaner.clean("https://www.amazon.ca/dp/B0?ref_=abc&psc=1")?.cleaned,
                       "https://www.amazon.ca/dp/B0")
    }

    func testCaseInsensitiveGlobalNames() {
        XCTAssertEqual(cleaner.clean("https://example.com/?UTM_Source=x&a=1")?.cleaned, "https://example.com/?a=1")
    }

    func testIgnoresNonLinks() {
        XCTAssertNil(cleaner.clean("hello world"))
        XCTAssertNil(cleaner.clean("ftp://example.com/?utm_source=x"))
        XCTAssertNil(cleaner.clean("mailto:someone@example.com"))
        XCTAssertNil(cleaner.clean(""))
        XCTAssertNil(cleaner.clean("see https://example.com/?utm_source=x now"))
    }

    func testClipboardTextOnlyWhenChanged() {
        XCTAssertEqual(cleaner.cleanedClipboardText("  https://a.com/?utm_source=x \n"), "https://a.com/")
        XCTAssertNil(cleaner.cleanedClipboardText("https://a.com/?b=1"))
        XCTAssertNil(cleaner.cleanedClipboardText("not a link"))
    }

    func testRepeatedParametersAllRemoved() {
        XCTAssertEqual(cleaner.clean("https://a.com/?utm_source=1&x=2&utm_source=3")?.cleaned, "https://a.com/?x=2")
    }
}
