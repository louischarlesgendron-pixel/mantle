import XCTest
@testable import MantleCore

final class QuitHoldTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000)

    func testHoldLongEnoughQuitsOnce() {
        var g = QuitHold(holdDuration: 0.8)
        XCTAssertEqual(g.keyDown(isRepeat: false, now: t0), .started)
        XCTAssertEqual(g.tick(now: t0 + 0.5), .none)
        XCTAssertEqual(g.progress(now: t0 + 0.4), 0.5, accuracy: 0.001)
        XCTAssertEqual(g.keyDown(isRepeat: true, now: t0 + 0.81), .quit)
        XCTAssertEqual(g.tick(now: t0 + 1.5), .none, "only one quit per press")
        XCTAssertEqual(g.release(now: t0 + 2), .none)
        XCTAssertFalse(g.isHolding)
    }

    func testLettingGoEarlyCancels() {
        var g = QuitHold(holdDuration: 0.8)
        _ = g.keyDown(isRepeat: false, now: t0)
        XCTAssertEqual(g.release(now: t0 + 0.3), .cancelled)
        XCTAssertEqual(g.progress(now: t0 + 0.5), 0)
        XCTAssertEqual(g.release(now: t0 + 0.4), .none, "nothing to release twice")
    }

    func testReleaseAfterDeadlineWithoutTickStillQuits() {
        var g = QuitHold(holdDuration: 0.5)
        _ = g.keyDown(isRepeat: false, now: t0)
        XCTAssertEqual(g.release(now: t0 + 0.6), .quit)
    }

    func testNewPressRestartsCountdown() {
        var g = QuitHold(holdDuration: 0.5)
        _ = g.keyDown(isRepeat: false, now: t0)
        _ = g.release(now: t0 + 0.2)
        XCTAssertEqual(g.keyDown(isRepeat: false, now: t0 + 1), .started)
        XCTAssertEqual(g.tick(now: t0 + 1.3), .none)
        XCTAssertEqual(g.tick(now: t0 + 1.5), .quit)
    }

    func testHoldDurationIsClamped() {
        XCTAssertEqual(QuitHold(holdDuration: 0).holdDuration, QuitHold.holdRange.lowerBound)
        XCTAssertEqual(QuitHold(holdDuration: 99).holdDuration, QuitHold.holdRange.upperBound)
    }

    func testWhichAppsAreGuarded() {
        XCTAssertTrue(QuitHold.guards(bundleID: "com.apple.Safari", excluded: []))
        XCTAssertFalse(QuitHold.guards(bundleID: "com.apple.Safari", excluded: ["com.apple.Safari"]))
        XCTAssertFalse(QuitHold.guards(bundleID: "com.apple.finder", excluded: []))
        XCTAssertFalse(QuitHold.guards(bundleID: nil, excluded: []))
    }
}
