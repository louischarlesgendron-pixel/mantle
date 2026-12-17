import XCTest
@testable import MantleCore

final class MixerTests: XCTestCase {
    typealias P = AudioProcessInfo
    typealias A = MixerGrouping.RunningApp

    func testGroupsHelpersUnderTheirApp() {
        let apps = [A(bundleID: "com.google.Chrome", name: "Google Chrome", pid: 100),
                    A(bundleID: "com.spotify.client", name: "Spotify", pid: 200),
                    A(bundleID: "app.mantle", name: "Mantle", pid: 300)]
        let procs = [
            P(objectID: 1, pid: 101, bundleID: "com.google.Chrome.helper", isPlaying: true),
            P(objectID: 2, pid: 102, bundleID: "com.google.Chrome.helper.Renderer", isPlaying: false),
            P(objectID: 3, pid: 200, bundleID: "com.spotify.client", isPlaying: false),
            P(objectID: 4, pid: 400, bundleID: "com.apple.WebKit.GPU", isPlaying: true),
            P(objectID: 5, pid: 401, bundleID: "com.apple.WebKit.WebContent", isPlaying: false),
            P(objectID: 6, pid: 300, bundleID: "app.mantle", isPlaying: true),
            P(objectID: 7, pid: 500, bundleID: nil, isPlaying: true),
            P(objectID: 8, pid: 600, bundleID: "org.mozilla.firefox", isPlaying: false),
        ]
        let rows = MixerGrouping.group(procs, apps: apps, ownBundleID: "app.mantle")
        XCTAssertEqual(rows.map(\.name), ["Google Chrome", "Web pages", "Firefox", "Spotify"])
        let chrome = rows[0]
        XCTAssertEqual(chrome.processObjectIDs, [1, 2])
        XCTAssertEqual(chrome.appPID, 100)
        XCTAssertTrue(chrome.isPlaying)
        XCTAssertEqual(rows[1].processObjectIDs, [4, 5])
        XCTAssertNil(rows[1].appPID)
    }

    func testPrefixMatchNeedsADot() {
        let apps = [A(bundleID: "com.foo", name: "Foo", pid: 1)]
        let rows = MixerGrouping.group([P(objectID: 1, pid: 9, bundleID: "com.foobar", isPlaying: false)],
                                       apps: apps, ownBundleID: nil)
        XCTAssertEqual(rows.first?.id, "com.foobar")
    }

    func testLevels() {
        XCTAssertTrue(MixerLevel.isNeutral(1.001))
        XCTAssertFalse(MixerLevel.isNeutral(0.9))
        XCTAssertEqual(MixerLevel.label(1.5), "150%")
        XCTAssertEqual(MixerLevel.label(3), "200%")
        XCTAssertEqual(MixerLevel.snapped(0.97), 1)
        XCTAssertEqual(MixerLevel.snapped(0.5), 0.5)
        XCTAssertEqual(MixerLevel.snapped(-1), 0)
    }

    func testGainRampsAndLimits() {
        var s: [Float] = [0.5, 0.5, 0.5, 0.5]
        s.withUnsafeMutableBufferPointer { MixerLevel.apply($0, from: 1, to: 1) }
        XCTAssertEqual(s, [0.5, 0.5, 0.5, 0.5])
        var ramp: [Float] = [1, 1, 1, 1]
        ramp.withUnsafeMutableBufferPointer { MixerLevel.apply($0, from: 0, to: 0.4) }
        for (got, want) in zip(ramp, [Float(0.1), 0.2, 0.3, 0.4]) {
            XCTAssertEqual(got, want, accuracy: 0.0001, "ramps toward the new level")
        }
        var loud: [Float] = [0.9, -0.9]
        loud.withUnsafeMutableBufferPointer { MixerLevel.apply($0, from: 2, to: 2) }
        XCTAssertLessThan(loud[0], 1)
        XCTAssertGreaterThan(loud[0], 0.9)
        XCTAssertEqual(loud[1], -loud[0])
        XCTAssertEqual(MixerLevel.softLimit(0.5), 0.5)
        XCTAssertLessThan(MixerLevel.softLimit(100), 1)
    }
}
