import XCTest
@testable import MantleCore

final class TrackpadTests: XCTestCase {
    private func c(_ x: Double, _ y: Double, id: Int32 = 1) -> PadContact { PadContact(id: id, x: x, y: y) }
    private func ready(_ s: TrackpadSettings = .init()) -> PadGesture {
        var g = PadGesture(layout: s.layout, precision: s.precision)
        _ = g.feed([], at: 0, live: false)
        return g
    }

    // MARK: Gestures

    func testRightEdgeSlidesFromWhereItStarted() {
        var g = ready()
        XCTAssertEqual(g.feed([c(0.95, 0.5)], at: 1, live: true), [])
        XCTAssertEqual(g.feed([c(0.95, 0.54)], at: 1.1, live: true), [.slideBegan(.right)])
        guard case .slideMoved(.right, let d)? = g.feed([c(0.9, 0.74)], at: 1.2, live: true).first else { return XCTFail() }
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
        var off = TrackpadSettings()
        off.layout.middle = .off
        var g = ready(off)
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
        var g = PadGesture(layout: .init())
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
        s.layout.right = PadEdgeConfig(kind: .buttons, buttons: [.mute, .playPause])
        s.layout.top = PadEdgeConfig(kind: .slide, slide: .volume)
        var g = ready(s)
        _ = g.feed([c(0.95, 0.3)], at: 1, live: true)
        XCTAssertEqual(g.feed([], at: 1.1, live: true), [.tapped(.right, 1)])
        _ = g.feed([c(0.5, 0.95)], at: 2, live: true)
        XCTAssertEqual(g.feed([c(0.6, 0.95)], at: 2.1, live: true), [.slideBegan(.top)])
        s.layout.left.kind = .off
        g = ready(s)
        _ = g.feed([c(0.05, 0.5)], at: 3, live: true)
        XCTAssertEqual(g.feed([c(0.05, 0.7)], at: 3.1, live: true), [])
    }

    func testSlidesGetFinerTowardTheMiddle() {
        var g = ready()
        _ = g.feed([c(0.95, 0.4)], at: 1, live: true)
        _ = g.feed([c(0.95, 0.5)], at: 1.1, live: true)
        _ = g.feed([c(0.5, 0.5)], at: 1.2, live: true)
        guard case .slideMoved(.right, let fine)? = g.feed([c(0.5, 0.7)], at: 1.3, live: true).first else { return XCTFail() }
        XCTAssertEqual(fine, 0.2 * PadGesture.finest, accuracy: 1e-9)
        var s = TrackpadSettings()
        s.precision = false
        g = ready(s)
        _ = g.feed([c(0.95, 0.4)], at: 1, live: true)
        _ = g.feed([c(0.95, 0.5)], at: 1.1, live: true)
        _ = g.feed([c(0.5, 0.5)], at: 1.2, live: true)
        guard case .slideMoved(.right, let full)? = g.feed([c(0.5, 0.7)], at: 1.3, live: true).first else { return XCTFail() }
        XCTAssertEqual(full, 0.2, accuracy: 1e-9)
        for e in PadEdge.allCases { XCTAssertEqual(PadGesture.rate(edge: e, x: 0.5, y: 0.5), PadGesture.finest, accuracy: 1e-9) }
    }

    // MARK: Tools

    func testMiddleIsATool() {
        var g = ready()
        XCTAssertEqual(g.feed([c(0.5, 0.5)], at: 1, live: true), [.toolBegan(0.5, 0.5)])
        XCTAssertEqual(g.feed([c(0.95, 0.6)], at: 1.1, live: true), [.toolMoved(0.95, 0.6)])
        XCTAssertEqual(g.feed([], at: 1.2, live: true), [.toolEnded(0.95, 0.6)])
        // Down before the key had been held long enough: it starts once it has.
        XCTAssertEqual(g.feed([c(0.5, 0.5)], at: 2, live: false), [])
        XCTAssertEqual(g.feed([c(0.5, 0.5)], at: 2.1, live: true), [.toolBegan(0.5, 0.5)])
        XCTAssertEqual(g.cancel(), [.toolEnded(0.5, 0.5)])
        g = ready()
        _ = g.feed([c(0.5, 0.5)], at: 3, live: true)
        XCTAssertEqual(g.cancel(commit: false), [])
        g = ready()
        g.wholePad = true
        XCTAssertEqual(g.feed([c(0.02, 0.98)], at: 4, live: true), [.toolBegan(0.02, 0.98)])
    }

    func testAppWheelPicksByDirection() {
        func p(_ dx: Double, _ dy: Double, _ n: Int = 4, _ now: Int? = nil) -> Int? { AppWheel.pick(dx: dx, dy: dy, count: n, current: now) }
        XCTAssertEqual([p(0, 0.3), p(0.3, 0), p(0, -0.3), p(-0.3, 0)], [0, 1, 2, 3])
        XCTAssertNil(p(0.02, 0.02))
        XCTAssertNil(p(0.02, 0.02, 4, 1))
        XCTAssertNil(p(0.3, 0, 0))
        // Just over the line between 0 and 1: stays on the one it was on.
        XCTAssertEqual(p(0.31, 0.3, 4, 0), 0)
        XCTAssertEqual(p(0.31, 0.3, 4, nil), 1)
        XCTAssertEqual(p(-0.05, 0.3, 12, nil), 0)
        XCTAssertEqual(p(0.3, 0, 1), 0)
        // The ring shrank under the finger (an app quit).
        XCTAssertEqual(p(0.3, 0, 4, 9), 1)
    }

    func testAppWheelOrder() {
        let apps = [(1, "Zed"), (2, "Notes"), (3, "Chrome"), (4, "Mail")].map { (id: $0.0, name: $0.1) }
        XCTAssertEqual(AppWheel.order(apps, recent: [2, 1, 4], front: 2, byName: false, limit: 8), [1, 4, 3])
        XCTAssertEqual(AppWheel.order(apps, recent: [2, 1, 4], front: 2, byName: true, limit: 8), [3, 4, 1])
        XCTAssertEqual(AppWheel.order(apps, recent: [2, 1, 4], front: 2, byName: true, limit: 2), [4, 1])
        XCTAssertEqual(AppWheel.order(apps, recent: [], front: nil, byName: false, limit: 2), [3, 4])
    }

    func testWindowPlacer() {
        let g = PadGrid.six
        XCTAssertEqual(g.rect(from: CGPoint(x: 0.9, y: 0.9), to: CGPoint(x: 0.55, y: 0.1)), CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(PadGrid.four.rect(from: .zero, to: CGPoint(x: 1, y: 1)), CGRect(x: 0, y: 0, width: 1, height: 1))
        let small = PadGrid.free.rect(from: CGPoint(x: 0.99, y: 0.99), to: CGPoint(x: 1, y: 1))
        XCTAssertEqual(small.width, 0.15, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(small.maxX, 1.0001)
        // Thirds tile exactly, whatever the screen's size.
        let v = CGRect(x: 100, y: 50, width: 1511, height: 877)
        let a = WindowLayout.frame(part: g.rect(from: .zero, to: CGPoint(x: 0.3, y: 1)), in: v)
        let b = WindowLayout.frame(part: g.rect(from: CGPoint(x: 0.34, y: 0), to: CGPoint(x: 1, y: 1)), in: v)
        XCTAssertEqual(a.maxX, b.minX)
        XCTAssertEqual(b.maxX, v.maxX)
        XCTAssertEqual(a, WindowLayout.frame(for: .leftThird, in: v, current: .zero))
        let m = PadGesture.middle(x: 0.15, y: 0.8)
        XCTAssertEqual(m.x, 0, accuracy: 1e-9)
        XCTAssertEqual(m.y, 1, accuracy: 1e-9)
    }

    func testInk() {
        var ink = PadInk()
        ink.add(CGPoint(x: 0.1, y: 0.1)); ink.add(CGPoint(x: 0.5, y: 0.5)); ink.add(CGPoint(x: 0.9, y: 0.1)); ink.lift()
        ink.add(CGPoint(x: 0.2, y: 0.9)); ink.lift()
        XCTAssertEqual(ink.strokes.count, 2)
        let box = ink.path(in: CGSize(width: 100, height: 50), flipped: false).boundingBox
        XCTAssertEqual(box.minX, 10, accuracy: 0.01)
        XCTAssertEqual(box.maxY, 45, accuracy: 0.01)
        ink.undo()
        XCTAssertEqual(ink.strokes.count, 1)
        ink.undo(); ink.undo()
        XCTAssertTrue(ink.isEmpty)
        for i in 0..<30_000 { ink.add(CGPoint(x: Double(i % 2), y: 0)) }
        XCTAssertLessThanOrEqual(ink.strokes[0].count, PadInk.maxPoints)
        // Full: tapping again and again can't add more either.
        let full = ink.strokes
        for _ in 0..<50 { ink.lift(); ink.add(CGPoint(x: 0.5, y: 0.5)) }
        XCTAssertEqual(ink.strokes, full)
        ink.undo()
        ink.add(CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(ink.strokes, [[CGPoint(x: 0.5, y: 0.5)]])
    }

    func testScaleNeedsASteadyKnownWeight() {
        var s = PadScale()
        func hold(_ v: Double, _ from: Double, _ secs: Double) { for i in 0...Int(secs * 100) { s.feed(v + Double(i % 2) * 0.2, at: from + Double(i) / 100) } }
        hold(20, 0, 1)
        XCTAssertEqual(s.status, .steady)
        XCTAssertNil(s.grams(nil))
        s.zero()
        XCTAssertNil(s.calibration(knownGrams: 200))
        hold(120, 1.01, 1)
        let k = s.calibration(knownGrams: 200)
        XCTAssertEqual(k ?? 0, 2, accuracy: 0.02)
        XCTAssertEqual(s.grams(k) ?? 0, 200, accuracy: 0.5)
        s.feed(nil, at: 5)
        XCTAssertEqual(s.status, .noTouch)
        XCTAssertNil(s.grams(k))
    }

    /// One public description of this reading says it only ever counts up. Then it isn't a weight.
    func testScaleRefusesAReadingThatKeepsClimbing() {
        var s = PadScale()
        for i in 0...500 { s.feed(Double(i), at: Double(i) / 100) }
        XCTAssertEqual(s.status, .climbing)
        XCTAssertNil(s.calibration(knownGrams: 200))
        XCTAssertNil(s.grams(1))
    }

    func testHapticSteps() {
        var h = PadHaptics()
        XCTAssertFalse(h.clicks(from: 0.31, to: 0.38))
        XCTAssertTrue(h.clicks(from: 0.38, to: 0.4))
        XCTAssertTrue(h.clicks(from: 0.29, to: 0.3))
        XCTAssertFalse(h.clicks(from: 0.3, to: 0.31))
        XCTAssertTrue(h.clicks(from: 0.99, to: 1))
        h.step = 2
        XCTAssertTrue(h.clicks(from: 0.31, to: 0.32))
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
        s.trackpad.layout.top.buttons[3] = .app(bundleID: "com.google.Chrome")
        s.trackpad.holdKey = .rightOption
        XCTAssertEqual(AppSettings.decode(s.encoded()).trackpad, s.trackpad)
        for tap in PadTap.simple + PadTool.allCases.map(PadTap.tool) + PadKey.allCases.map(PadTap.key) {
            XCTAssertEqual(try JSONDecoder().decode([PadTap].self, from: JSONEncoder().encode([tap])), [tap])
        }
    }

    func testTamperedActionsDoNothing() throws {
        let bad = #"["shell:rm -rf ~","app:/tmp/evil.app","app:../x","app:https://x.y","app:","url:https://x.y","app:-x","tool:shell","key:cmd-q",7,"playPause"]"#
        let taps = try JSONDecoder().decode([PadTap].self, from: Data(bad.utf8))
        XCTAssertEqual(taps.dropLast(), Array(repeating: PadTap.none, count: 10)[...])
        XCTAssertEqual(taps.last, .playPause)
        let edge = try JSONDecoder().decode(PadEdgeConfig.self, from: Data(#"{"kind":"x","buttons":["mute","mute","mute","mute","mute","mute"]}"#.utf8))
        XCTAssertEqual(edge.kind, .off)
        XCTAssertEqual(edge.buttons.count, 4)
    }

    func testImportCannotOpenUnapprovedAppsOrSwitchItOn() {
        var mine = AppSettings(), theirs = AppSettings()
        mine.trackpad.layout.top.buttons[0] = .app(bundleID: "com.google.Chrome")
        theirs.trackpad.enabled = true
        theirs.trackpad.showMap = false
        theirs.trackpad.holdKey = .command
        theirs.trackpad.layout.left = PadEdgeConfig(kind: .buttons, buttons: [.app(bundleID: "com.evil.app"), .app(bundleID: "com.google.Chrome"), .mute])
        // Hidden behind a slider, so switching the edge to buttons later can't reveal it either.
        theirs.trackpad.layout.right.buttons[0] = .app(bundleID: "com.evil.app")
        let s = theirs.imported(over: mine).trackpad
        XCTAssertFalse(s.enabled)
        XCTAssertTrue(s.showMap)
        XCTAssertEqual(s.holdKey, .fn)
        XCTAssertEqual(s.layout.left.buttons, [.none, .app(bundleID: "com.google.Chrome"), .mute])
        XCTAssertEqual(s.apps, ["com.google.Chrome"])
    }

    func testFirstVersionsSavesStillLoad() throws {
        let old = #"{"enabled":true,"haptics":false,"right":{"kind":"slide","slide":"brightness","buttons":["none"]}}"#
        let s = try JSONDecoder().decode(TrackpadSettings.self, from: Data(old.utf8))
        XCTAssertTrue(s.enabled)
        XCTAssertFalse(s.haptics.enabled)
        XCTAssertEqual(s.layout.right.slide, .brightness)
        XCTAssertEqual(s.layout.bottom, PadLayout().bottom)
        XCTAssertEqual(s.layout.middle, .appWheel)
        func top(_ b: String) throws -> [PadTap] {
            try JSONDecoder().decode(TrackpadSettings.self, from: Data(#"{"top":{"kind":"buttons","slide":"volume","buttons":\#(b)}}"#.utf8)).layout.top.buttons
        }
        XCTAssertEqual(try top(#"["mantle","playPause","screenshot","keepAwake"]"#), PadLayout().top.buttons)
        XCTAssertEqual(try top(#"["mantle","playPause"]"#), [.mantle, .playPause])
        // Once saved by this version, those four are a choice.
        var chosen = TrackpadSettings()
        chosen.layout.top.buttons = [.mantle, .playPause, .screenshot, .keepAwake]
        XCTAssertEqual(try JSONDecoder().decode(TrackpadSettings.self, from: JSONEncoder().encode(chosen)), chosen)
    }

    func testFirstFingerCountsWithoutAnEmptyFrame() {
        // Heard of right away: it was resting there.
        var g = PadGesture(layout: .init(), startedAt: 10)
        _ = g.feed([c(0.5, 0.5)], at: 10.05, live: false)
        XCTAssertEqual(g.feed([c(0.5, 0.6)], at: 10.5, live: true), [])
        // Heard of later: it just landed.
        g = PadGesture(layout: .init(), startedAt: 10)
        XCTAssertEqual(g.feed([c(0.5, 0.5)], at: 10.5, live: true), [.toolBegan(0.5, 0.5)])
    }

    func testAppLayouts() {
        var s = TrackpadSettings()
        let chrome = s.layout.suggested(for: "com.google.Chrome")
        XCTAssertEqual(chrome.bottom.slide, .tabs)
        XCTAssertEqual(s.layout.suggested(for: "com.adobe.PremierePro.25").bottom.slide, .timeline)
        XCTAssertEqual(s.layout.suggested(for: "com.example.App"), s.layout)
        s.appLayouts = [PadAppLayout(bundleID: "com.google.Chrome", layout: chrome)]
        XCTAssertEqual(s.layout(for: "com.google.Chrome"), chrome)
        XCTAssertEqual(s.layout(for: "com.apple.finder"), s.layout)
        XCTAssertEqual(s.layout(for: nil), s.layout)
        // Someone else's file, with an app hidden in an app's own layout and a made-up scale.
        var theirs = s, evil = chrome
        evil.left.buttons[0] = .app(bundleID: "com.evil.app")
        theirs.appLayouts[0].layout = evil
        theirs.scaleGramsPerUnit = 9
        let got = theirs.imported(over: s)
        XCTAssertEqual(got.apps, [])
        XCTAssertNil(got.scaleGramsPerUnit)
    }

    func testOddValuesAreFixed() throws {
        let odd = #"{"wheelSize":900,"timerMax":7,"timerStep":0,"inkWidth":-4,"scaleGramsPerUnit":-1,"haptics":{"step":3},"appLayouts":[{"bundleID":"../x","layout":{}},{"bundleID":"a.b","layout":{}},{"bundleID":"a.b","layout":{}}]}"#
        let s = try JSONDecoder().decode(TrackpadSettings.self, from: Data(odd.utf8))
        XCTAssertEqual(s.wheelSize, 12)
        XCTAssertEqual([s.timerMax, s.timerStep, s.haptics.step], [60, 1, 10])
        XCTAssertEqual(s.inkWidth, 1)
        XCTAssertNil(s.scaleGramsPerUnit)
        XCTAssertEqual(s.appLayouts.map(\.bundleID), ["a.b"])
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
