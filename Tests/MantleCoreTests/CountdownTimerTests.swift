import XCTest
@testable import MantleCore

final class CountdownTimerTests: XCTestCase {
    func testRunsPausesResumesAndFinishesOnce() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var t = CountdownTimer()
        XCTAssertNil(t.remaining(at: t0))
        t.start(300, at: t0)
        XCTAssertEqual(t.remaining(at: t0.addingTimeInterval(100)), 200)
        XCTAssertEqual(t.fraction(at: t0.addingTimeInterval(150)), 0.5, accuracy: 0.001)
        t.pause(at: t0.addingTimeInterval(100))
        XCTAssertEqual(t.remaining(at: t0.addingTimeInterval(1000)), 200, "paused time doesn't run")
        t.resume(at: t0.addingTimeInterval(1000))
        t.add(60, at: t0.addingTimeInterval(1000))
        XCTAssertEqual(t.remaining(at: t0.addingTimeInterval(1000)), 260)
        XCTAssertFalse(t.finished(at: t0.addingTimeInterval(1259)))
        XCTAssertTrue(t.finished(at: t0.addingTimeInterval(1260)))
        XCTAssertFalse(t.finished(at: t0.addingTimeInterval(1261)), "reports done only once")
        XCTAssertFalse(t.isActive)
    }
}
