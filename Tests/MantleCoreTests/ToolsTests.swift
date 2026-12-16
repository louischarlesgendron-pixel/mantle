import XCTest
@testable import MantleCore

final class FakePower: PowerAssertionProviding {
    var active: Set<UInt32> = []
    var next: UInt32 = 1
    var fail = false
    var lastDisplay: Bool?
    struct Refused: Error {}

    func acquire(preventDisplaySleep: Bool, reason: String) throws -> UInt32 {
        if fail { throw Refused() }
        lastDisplay = preventDisplaySleep
        defer { next += 1 }
        active.insert(next)
        return next
    }

    func release(_ token: UInt32) { active.remove(token) }
}

final class KeepAwakeTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 100)

    func testTimedSessionEndsAndReleases() {
        let power = FakePower()
        let k = KeepAwakeController(provider: power)
        XCTAssertTrue(k.start(.minutes(15), now: t0))
        XCTAssertEqual(power.active.count, 1)
        XCTAssertEqual(k.remaining(now: t0.addingTimeInterval(60)), 14 * 60)
        XCTAssertFalse(k.tick(now: t0.addingTimeInterval(899)))
        XCTAssertTrue(k.tick(now: t0.addingTimeInterval(900)))
        XCTAssertFalse(k.isActive)
        XCTAssertTrue(power.active.isEmpty, "assertion must be released")
    }

    func testRestartReplacesAssertionWithoutLeaking() {
        let power = FakePower()
        let k = KeepAwakeController(provider: power)
        k.start(.indefinite, now: t0)
        k.start(.minutes(30), now: t0)
        k.start(.minutes(60), now: t0)
        XCTAssertEqual(power.active.count, 1)
        XCTAssertNil(KeepAwakeController(provider: FakePower()).remaining())
    }

    func testIndefiniteNeverExpires() {
        let power = FakePower()
        let k = KeepAwakeController(provider: power)
        k.start(.indefinite, now: t0)
        XCTAssertFalse(k.tick(now: t0.addingTimeInterval(1e7)))
        XCTAssertNil(k.remaining(now: t0))
        k.toggle()
        XCTAssertFalse(k.isActive)
        XCTAssertTrue(power.active.isEmpty)
    }

    func testFailureIsReported() {
        let power = FakePower()
        power.fail = true
        let k = KeepAwakeController(provider: power)
        XCTAssertFalse(k.start(.minutes(15), now: t0))
        XCTAssertFalse(k.isActive)
        XCTAssertNotNil(k.lastError)
    }

    func testDisplayOption() {
        let power = FakePower()
        let k = KeepAwakeController(provider: power, preventDisplaySleep: false)
        k.start(.indefinite)
        XCTAssertEqual(power.lastDisplay, false)
    }

    func testDeinitReleases() {
        let power = FakePower()
        var k: KeepAwakeController? = KeepAwakeController(provider: power)
        k?.start(.indefinite)
        k = nil
        XCTAssertTrue(power.active.isEmpty)
    }

    func testDurationTitles() {
        XCTAssertEqual(KeepAwakeDuration.minutes(30).title, "30 min")
        XCTAssertEqual(KeepAwakeDuration.minutes(120).title, "2 h")
        XCTAssertEqual(KeepAwakeDuration.minutes(0).seconds, 60)
    }
}

final class ScratchpadTests: XCTestCase {
    func testAlwaysAtLeastOneTab() {
        var s = Scratchpad()
        s.closeTab(s.selectedID)
        XCTAssertEqual(s.tabs.count, 1)
        XCTAssertEqual(s.selectedID, s.tabs[0].id)
    }

    func testAddSelectCloseMovesSelection() {
        var s = Scratchpad()
        let first = s.selectedID
        let second = s.addTab()!
        let third = s.addTab()!
        XCTAssertEqual(s.selectedID, third)
        s.select(second)
        s.closeTab(second)
        XCTAssertEqual(s.selectedID, third)
        s.select(UUID())  // unknown id is ignored
        XCTAssertEqual(s.selectedID, third)
        XCTAssertTrue(s.tabs.contains { $0.id == first })
    }

    func testTabLimit() {
        var s = Scratchpad()
        for _ in 0..<50 { s.addTab() }
        XCTAssertEqual(s.tabs.count, Scratchpad.maxTabs)
    }

    func testTitles() {
        XCTAssertEqual(NoteTab(text: "# Groceries\nmilk").title, "Groceries")
        XCTAssertEqual(NoteTab(text: "").title, "Untitled")
        XCTAssertEqual(NoteTab(text: "x", customTitle: "Mine").title, "Mine")
        XCTAssertTrue(NoteTab(text: String(repeating: "a", count: 80)).title.hasSuffix("…"))
    }

    func testUpdateOnlyTouchesDateWhenChanged() {
        var s = Scratchpad()
        let id = s.selectedID
        let t1 = Date(timeIntervalSince1970: 10)
        s.updateText("hi", for: id, now: t1)
        s.updateText("hi", for: id, now: Date(timeIntervalSince1970: 20))
        XCTAssertEqual(s.selected.modified, t1)
    }

    func testDecodeEmptyOrBadSelection() throws {
        let s = try JSONDecoder().decode(Scratchpad.self, from: Data(#"{"tabs":[],"selectedID":"00000000-0000-0000-0000-000000000000"}"#.utf8))
        XCTAssertEqual(s.tabs.count, 1)
        XCTAssertEqual(s.selectedID, s.tabs[0].id)
        var full = Scratchpad()
        full.updateText("saved", for: full.selectedID)
        let back = try JSONDecoder().decode(Scratchpad.self, from: JSONEncoder().encode(full))
        XCTAssertEqual(back.selected.text, "saved")
    }
}

final class MiscToolsTests: XCTestCase {
    func testColorFormats() {
        XCTAssertEqual(ColorFormat.hex.string(red: 1, green: 0.5, blue: 0), "#FF8000")
        XCTAssertEqual(ColorFormat.rgb.string(red: 1, green: 0.5, blue: 0), "rgb(255, 128, 0)")
        XCTAssertEqual(ColorFormat.hsl.string(red: 1, green: 0, blue: 0), "hsl(0, 100%, 50%)")
        XCTAssertEqual(ColorFormat.hsl.string(red: 0, green: 0, blue: 1), "hsl(240, 100%, 50%)")
        XCTAssertEqual(ColorFormat.hsl.string(red: 0.5, green: 0.5, blue: 0.5), "hsl(0, 0%, 50%)")
        XCTAssertEqual(ColorFormat.swiftUI.string(red: 0.25, green: 0.5, blue: 1),
                       "Color(red: 0.250, green: 0.500, blue: 1.000)")
        XCTAssertEqual(ColorFormat.hex.string(red: 2, green: -1, blue: .nan), "#FF0000")
    }

    func testQuitPlannerProtectsSystemAndSelf() {
        let apps = [
            RunningAppInfo(pid: 1, bundleID: "com.apple.finder", name: "Finder", isFrontmost: false),
            RunningAppInfo(pid: 2, bundleID: "me.mantle", name: "Mantle", isFrontmost: false),
            RunningAppInfo(pid: 3, bundleID: "com.apple.Safari", name: "Safari", isFrontmost: true),
            RunningAppInfo(pid: 4, bundleID: "com.tinyspeck.slackmacgap", name: "Slack", isFrontmost: false),
            RunningAppInfo(pid: 5, bundleID: "com.spotify.client", name: "Spotify", isFrontmost: false),
            RunningAppInfo(pid: 6, bundleID: nil, name: "Unbundled", isFrontmost: false),
        ]
        let all = QuitPlanner.targets(apps, mode: .all, ownBundleID: "me.mantle", protected: ["com.spotify.client"])
        XCTAssertEqual(all.map(\.name), ["Safari", "Slack", "Unbundled"])
        let butFront = QuitPlanner.targets(apps, mode: .allButFrontmost, ownBundleID: "me.mantle")
        XCTAssertEqual(butFront.map(\.name), ["Slack", "Spotify", "Unbundled"])
    }

    func testQuickActionCommands() {
        XCTAssertEqual(QuickAction.toggleDarkMode.command(currentlyOn: true),
                       .appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to false"))
        if case .processChain(let steps) = QuickAction.toggleDesktopIcons.command(currentlyOn: true) {
            XCTAssertEqual(steps.first?.arguments.last, "false")
            XCTAssertEqual(steps.last?.path, "/usr/bin/killall")
        } else {
            XCTFail("expected a process chain")
        }
        XCTAssertTrue(QuickAction.emptyTrash.needsConfirmation)
        XCTAssertFalse(QuickAction.lockScreen.isToggle)
        for a in QuickAction.allCases {
            switch a.command(currentlyOn: false) {
            case .process(let path, _): XCTAssertTrue(path.hasPrefix("/usr/bin/"))
            case .processChain(let steps): XCTAssertTrue(steps.allSatisfy { $0.path.hasPrefix("/usr/bin/") })
            case .appleScript(let s): XCTAssertFalse(s.isEmpty)
            }
        }
    }
}
