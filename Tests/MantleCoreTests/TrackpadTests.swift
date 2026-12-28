import XCTest
@testable import MantleCore

final class TrackpadTests: XCTestCase {
    private func c(_ x: Double, _ y: Double, id: Int32 = 1) -> PadContact { PadContact(id: id, x: x, y: y) }
    private func ready(_ s: TrackpadSettings = .init()) -> PadGesture {
        var g = PadGesture(settings: s)
        _ = g.feed([], at: 0, live: false)
        return g
    }

    // MARK: Gestures

    func testRightEdgeSlidesFromWhereItStarted() {
        var g = ready()
        XCTAssertEqual(g.feed([c(0.95, 0.5)], at: 1, live: true), [])
        XCTAssertEqual(g.feed([c(0.95, 0.54)], at: 1.1, live: true), [.slideBegan(.right)])
        guard case .slideMoved(.right, let d)? = g.feed([c(0.6, 0.74)], at: 1.2, live: true).first else { return XCTFail() }
        XCTAssertEqual(d, 0.2, accuracy: 1e-9)
        XCTAssertEqual(g.feed([], at: 1.3, live: true), [.slideEnded(.right)])
    }

    func testTopIsFourButtons() {
        for (x, i) in [(0.05, 0), (0.3, 1), (0.6, 2), (0.95, 3)] {
            var g = ready()
            _ = g.feed([c(x, 0.95)], at: 1, live: true)
            XCTAssertEqual(g.feed([], at: 1.1, live: true), [.tapped(.top, i)])
        }
    }

    func testCornerTapIsButtonAndCornerSlideIsEdge() {
        var g = ready()
        _ = g.feed([c(0.97, 0.95)], at: 1, live: true)
        XCTAssertEqual(g.feed([c(0.97, 0.85)], at: 1.1, live: true), [.slideBegan(.right)])
        XCTAssertEqual(g.feed([], at: 1.2, live: true), [.slideEnded(.right)])
        _ = g.feed([c(0.03, 0.05)], at: 2, live: true)
        XCTAssertEqual(g.feed([c(0.1, 0.05)], at: 2.1, live: true), [.slideBegan(.bottom)])
    }

    func testMiddleLongPressAndTwoFingersDoNothing() {
        var g = ready()
        _ = g.feed([c(0.5, 0.5)], at: 1, live: true)
        XCTAssertEqual(g.feed([c(0.95, 0.5)], at: 1.1, live: true), [])
        XCTAssertEqual(g.feed([], at: 1.2, live: true), [])
        _ = g.feed([c(0.5, 0.95)], at: 2, live: true)
        XCTAssertEqual(g.feed([], at: 3, live: true), [])
        _ = g.feed([c(0.95, 0.5), c(0.9, 0.95, id: 2)], at: 4, live: true)
        XCTAssertEqual(g.feed([c(0.95, 0.8), c(0.9, 0.95, id: 2)], at: 4.1, live: true), [])
        XCTAssertEqual(g.feed([], at: 4.2, live: true), [])
    }

    func testFingerDownBeforeTheKeyIsIgnoredUntilLifted() {
        var g = PadGesture(settings: .init())
        _ = g.feed([c(0.95, 0.5)], at: 0, live: false)
        XCTAssertEqual(g.feed([c(0.95, 0.9)], at: 1, live: true), [])
        XCTAssertEqual(g.feed([], at: 1.1, live: true), [])
        _ = g.feed([c(0.95, 0.5)], at: 2, live: true)
        XCTAssertEqual(g.feed([c(0.95, 0.6)], at: 2.1, live: true), [.slideBegan(.right)])
    }

    func testNothingHappensBeforeTheHoldDelay() {
        var g = ready()
        _ = g.feed([c(0.5, 0.95)], at: 0.01, live: false)
        XCTAssertEqual(g.feed([], at: 0.05, live: false), [])
        _ = g.feed([c(0.95, 0.5)], at: 0.06, live: false)
        XCTAssertEqual(g.feed([c(0.95, 0.7)], at: 0.1, live: false), [])
        XCTAssertEqual(g.feed([c(0.95, 0.7)], at: 0.2, live: true), [.slideBegan(.right)])
    }

    func testLettingGoEndsTheSlide() {
        var g = ready()
        _ = g.feed([c(0.95, 0.5)], at: 1, live: true)
        _ = g.feed([c(0.95, 0.6)], at: 1.1, live: true)
        XCTAssertEqual(g.cancel(), [.slideEnded(.right)])
        XCTAssertEqual(g.cancel(), [])
    }

    func testEdgesCanSwapJobs() {
        var s = TrackpadSettings()
        s.right = PadEdgeConfig(kind: .buttons, buttons: [.mute, .playPause])
        s.top = PadEdgeConfig(kind: .slide, slide: .volume)
        var g = ready(s)
        _ = g.feed([c(0.95, 0.3)], at: 1, live: true)
        XCTAssertEqual(g.feed([], at: 1.1, live: true), [.tapped(.right, 1)])
        _ = g.feed([c(0.5, 0.95)], at: 2, live: true)
        XCTAssertEqual(g.feed([c(0.6, 0.95)], at: 2.1, live: true), [.slideBegan(.top)])
        s.left.kind = .off
        g = ready(s)
        _ = g.feed([c(0.05, 0.5)], at: 3, live: true)
        XCTAssertEqual(g.feed([c(0.05, 0.7)], at: 3.1, live: true), [])
    }

    // MARK: Hold key

    func testHoldKeyMustBeAlone() {
        XCTAssertTrue(PadHoldKey.fn.isHeld(flags: 0x800100))
        XCTAssertFalse(PadHoldKey.fn.isHeld(flags: 0x900108))
        XCTAssertFalse(PadHoldKey.fn.isHeld(flags: 0x100))
        XCTAssertTrue(PadHoldKey.rightCommand.isHeld(flags: 0x100110))
        XCTAssertFalse(PadHoldKey.rightCommand.isHeld(flags: 0x100108))
        XCTAssertTrue(PadHoldKey.command.isHeld(flags: 0x100108))
        XCTAssertFalse(PadHoldKey.option.isHeld(flags: 0x0A0120))
    }

    // MARK: Settings

    func testRoundTripAndOldSavesStayOff() throws {
        var s = AppSettings()
        XCTAssertFalse(AppSettings.decode(Data("{}".utf8)).trackpad.enabled)
        s.trackpad.enabled = true
        s.trackpad.top.buttons[3] = .app(bundleID: "com.google.Chrome")
        s.trackpad.holdKey = .rightOption
        XCTAssertEqual(AppSettings.decode(s.encoded()).trackpad, s.trackpad)
        for tap in PadTap.simple {
            XCTAssertEqual(try JSONDecoder().decode([PadTap].self, from: JSONEncoder().encode([tap])), [tap])
        }
    }

    func testTamperedActionsDoNothing() throws {
        let bad = #"["shell:rm -rf ~","app:/tmp/evil.app","app:../x","app:https://x.y","app:","url:https://x.y","app:-x",7,"playPause"]"#
        let taps = try JSONDecoder().decode([PadTap].self, from: Data(bad.utf8))
        XCTAssertEqual(taps.dropLast(), Array(repeating: PadTap.none, count: 8)[...])
        XCTAssertEqual(taps.last, .playPause)
        let edge = try JSONDecoder().decode(PadEdgeConfig.self, from: Data(#"{"kind":"x","buttons":["mute","mute","mute","mute","mute","mute"]}"#.utf8))
        XCTAssertEqual(edge.kind, .off)
        XCTAssertEqual(edge.buttons.count, 4)
    }

    func testImportCannotOpenUnapprovedAppsOrSwitchItOn() {
        var mine = AppSettings(), theirs = AppSettings()
        mine.trackpad.top.buttons[0] = .app(bundleID: "com.google.Chrome")
        theirs.trackpad.enabled = true
        theirs.trackpad.showMap = false
        theirs.trackpad.holdKey = .command
        theirs.trackpad.left = PadEdgeConfig(kind: .buttons, buttons: [.app(bundleID: "com.evil.app"), .app(bundleID: "com.google.Chrome"), .mute])
        // Hidden behind a slider, so switching the edge to buttons later can't reveal it either.
        theirs.trackpad.right.buttons[0] = .app(bundleID: "com.evil.app")
        let s = theirs.imported(over: mine).trackpad
        XCTAssertFalse(s.enabled)
        XCTAssertTrue(s.showMap)
        XCTAssertEqual(s.holdKey, .fn)
        XCTAssertEqual(s.left.buttons, [.none, .app(bundleID: "com.google.Chrome"), .mute])
        XCTAssertEqual(s.apps, ["com.google.Chrome"])
    }

    // MARK: Private frame layout

    private func finger(frame: Int32 = 9, t: Double = 100, state: Int32 = 4, x: Float = 0.5, y: Float = 0.25) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: TouchFrame.stride)
        b.withUnsafeMutableBytes { p in
            p.storeBytes(of: frame, toByteOffset: 0, as: Int32.self)
            p.storeBytes(of: t, toByteOffset: 8, as: Double.self)
            p.storeBytes(of: 3, toByteOffset: 16, as: Int32.self)
            p.storeBytes(of: state, toByteOffset: 20, as: Int32.self)
            p.storeBytes(of: x, toByteOffset: 32, as: Float.self)
            p.storeBytes(of: y, toByteOffset: 36, as: Float.self)
        }
        return b
    }

    private func read(_ b: [UInt8], count: Int = 1) -> [PadContact]? {
        b.withUnsafeBytes { TouchFrame.read($0.baseAddress, count: count, frame: 9, timestamp: 100) }
    }

    func testFrameLayoutIsChecked() {
        XCTAssertEqual(read(finger()), [PadContact(id: 3, x: 0.5, y: 0.25)])
        XCTAssertEqual(read(finger(state: 1)), [])
        XCTAssertEqual(read(finger() + finger(state: 7), count: 2)?.count, 1)
        XCTAssertNil(read(finger(frame: 8)))
        XCTAssertNil(read(finger(t: 5)))
        XCTAssertNil(read(finger(state: 40)))
        XCTAssertNil(read(finger(x: .nan)))
        XCTAssertNil(read(finger(y: 30)))
        XCTAssertNil(read([], count: 500))
        XCTAssertEqual(read([], count: 0), [])
    }
}
