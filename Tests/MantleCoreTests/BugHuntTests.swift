import XCTest
@testable import MantleCore

/// Regression tests for the bugs found in the December bug hunt.
final class BugHuntTests: XCTestCase {
    func testBytesRollOverToTheNextUnit() {
        XCTAssertEqual(Format.bytes(999_600.0), "1.0 MB")
        XCTAssertEqual(Format.bytes(999_400.0), "999 KB")
        XCTAssertEqual(Format.bytes(999.0), "999 B")
    }

    func testBadNumbersDontCrashFormatting() {
        XCTAssertEqual(Format.countdown(seconds: .nan), "–")
        XCTAssertEqual(Format.celsius(.infinity), "–")
    }

    func testAClearedShortcutStaysCleared() throws {
        var s = AppSettings()
        let key = s.shortcuts.keys.sorted().first!
        s.shortcuts[key] = nil
        s.clearedShortcuts.insert(key)
        let back = AppSettings.decode(s.encoded())
        XCTAssertNil(back.shortcuts[key])
    }

    func testImportRejectsFilesThatArentSettings() {
        XCTAssertNil(AppSettings.decodeExport(Data("[1,2,3]".utf8)))
        XCTAssertNil(AppSettings.decodeExport(Data(#"{"name":"something else"}"#.utf8)))
        XCTAssertNotNil(AppSettings.decodeExport(AppSettings().encoded()))
    }

    func testAChosenOpenDelayOf150msSurvivesARelaunch() {
        var s = AppSettings()
        s.notchOpenDelay = 0.15
        XCTAssertEqual(AppSettings.decode(s.encoded()).notchOpenDelay, 0.15)
    }

    func testRemovedSystemCardComesBackNearTheTop() {
        var l = HomeLayout.standard
        l.remove(.system)
        l.add(.system)
        XCTAssertEqual(l.items.firstIndex(of: .system), HomeLayout.standard.items.firstIndex(of: .system))
    }

    func testPausingAtZeroDoesNothing() {
        var t = CountdownTimer()
        let start = Date()
        t.start(5, at: start)
        t.pause(at: start.addingTimeInterval(5.5))
        XCTAssertFalse(t.isPaused)
    }

    func testLowAlertThresholdsCanReArm() {
        let cpu = AlertRule(metric: .cpu, enabled: true, threshold: 5, sustain: 0, cooldown: 0)
        XCTAssertTrue(cpu.isRecovered(1))
        let battery = AlertRule(metric: .battery, enabled: true, threshold: 99, sustain: 0, cooldown: 0)
        XCTAssertTrue(battery.isRecovered(100))
    }
}
