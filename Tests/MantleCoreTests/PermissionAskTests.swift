import XCTest
@testable import MantleCore

final class PermissionAskTests: XCTestCase {
    let launch = Date(timeIntervalSince1970: 10_000)

    func testFirstAskOfABuildPrompts() {
        XCTAssertEqual(PermissionAsk.step(previous: nil, build: "1.2.0 (90)", launchedAt: launch, needsRelaunch: true), .prompt)
        // Asked by an older build: macOS sees this build as a new app, so its prompt can show.
        let old = PermissionAsk.Record(build: "1.1.3 (88)", askedAt: launch - 50)
        XCTAssertEqual(PermissionAsk.step(previous: old, build: "1.2.0 (90)", launchedAt: launch, needsRelaunch: false), .prompt)
    }

    func testScreenRecordingAskedThisLaunchOffersRelaunch() {
        let r = PermissionAsk.Record(build: "b", askedAt: launch + 5)
        XCTAssertEqual(PermissionAsk.step(previous: r, build: "b", launchedAt: launch, needsRelaunch: true), .relaunch)
    }

    func testStillRefusedAfterRelaunchRepairs() {
        let r = PermissionAsk.Record(build: "b", askedAt: launch - 5)
        XCTAssertEqual(PermissionAsk.step(previous: r, build: "b", launchedAt: launch, needsRelaunch: true), .repair)
        // Accessibility applies at once, so a second ask in the same launch already repairs.
        let now = PermissionAsk.Record(build: "b", askedAt: launch + 5)
        XCTAssertEqual(PermissionAsk.step(previous: now, build: "b", launchedAt: launch, needsRelaunch: false), .repair)
    }

    func testRecordRoundTrips() {
        let r = PermissionAsk.Record(build: "1.1.3 (88|x)", askedAt: Date(timeIntervalSince1970: 1234.5))
        XCTAssertEqual(PermissionAsk.Record(string: r.string), r)
        XCTAssertNil(PermissionAsk.Record(string: "garbage"))
        XCTAssertNil(PermissionAsk.Record(string: nil))
    }
}
