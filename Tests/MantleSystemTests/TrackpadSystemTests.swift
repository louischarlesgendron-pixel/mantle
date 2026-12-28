import XCTest
import CoreGraphics
@testable import MantleSystem

@MainActor
final class TrackpadSystemTests: XCTestCase {
    /// The privacy promise in Settings and the README: no typed key can reach these taps.
    func testTapsNeverAskForTypedKeys() {
        XCTAssertEqual(HoldKeyTap.mask, CGEventMask(1) << CGEventMask(CGEventType.flagsChanged.rawValue))
        for t in [CGEventType.keyDown, .keyUp, .flagsChanged] { XCTAssertFalse(PointerFreeze.types.contains(t.rawValue)) }
    }

    func testReadsOnlyBetweenStartAndStop() throws {
        let touches = TrackpadTouches()
        XCTAssertFalse(touches.isRunning)
        for _ in 0..<20 {
            guard touches.start(onFrames: { _ in }, onProblem: { XCTFail("\($0)") }) else { throw XCTSkip("No trackpad here") }
            XCTAssertTrue(touches.isRunning)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            touches.stop()
            XCTAssertFalse(touches.isRunning)
        }
    }
}
