import XCTest
@testable import MantleCore

final class FanAndSensorTests: XCTestCase {
    func testFourCC() {
        XCTAssertEqual(FourCC("F0Ac").description, "F0Ac")
        XCTAssertEqual(FourCC("FS! ").rawValue, 0x4653_2120)
        XCTAssertEqual(FourCC("ab").description, "ab  ")  // padded with spaces
        XCTAssertEqual(FourCC(rawValue: 0x2342_4559 + 0x0008_0000).description.count, 4)
    }

    func testDecodeFloatLittleEndian() {
        let bytes = SMCDecoder.encode(type: "flt ", value: 2345.5)!
        XCTAssertEqual(bytes.count, 4)
        XCTAssertEqual(SMCDecoder.decode(type: "flt ", bytes: bytes)!, 2345.5, accuracy: 0.01)
        // 1.0f little-endian
        XCTAssertEqual(SMCDecoder.decode(type: "flt ", bytes: [0x00, 0x00, 0x80, 0x3F]), 1.0)
    }

    func testDecodeIntelFixedPoint() {
        // fpe2: 0x1F40 / 4 = 2000 rpm
        XCTAssertEqual(SMCDecoder.decode(type: "fpe2", bytes: [0x1F, 0x40]), 2000)
        XCTAssertEqual(SMCDecoder.encode(type: "fpe2", value: 2000), [0x1F, 0x40])
        // sp78: 0x3A80 / 256 = 58.5 °C
        XCTAssertEqual(SMCDecoder.decode(type: "sp78", bytes: [0x3A, 0x80]), 58.5)
        // negative sp78
        XCTAssertEqual(SMCDecoder.decode(type: "sp78", bytes: [0xFF, 0x00]), -1)
    }

    func testDecodeIntegersAndUnknown() {
        XCTAssertEqual(SMCDecoder.decode(type: "ui8 ", bytes: [2]), 2)
        XCTAssertEqual(SMCDecoder.decode(type: "ui16", bytes: [0x01, 0x00]), 256)
        XCTAssertEqual(SMCDecoder.decode(type: "ui32", bytes: [0, 0, 0x04, 0xD2]), 1234)
        XCTAssertEqual(SMCDecoder.decode(type: "si8 ", bytes: [0xFF]), -1)
        XCTAssertNil(SMCDecoder.decode(type: "ch8*", bytes: [0x41]))
        XCTAssertNil(SMCDecoder.decode(type: "flt ", bytes: [0, 0]))
        XCTAssertNil(SMCDecoder.decode(type: "flt ", bytes: [0, 0, 0xC0, 0x7F]))  // NaN rejected
    }

    func testSensorGroups() {
        XCTAssertEqual(TemperatureSensors.group(forKey: "Tp09"), .cpu)
        XCTAssertEqual(TemperatureSensors.group(forKey: "Te05"), .cpu)
        XCTAssertEqual(TemperatureSensors.group(forKey: "TC0P"), .cpu)
        XCTAssertEqual(TemperatureSensors.group(forKey: "Tg0f"), .gpu)
        XCTAssertEqual(TemperatureSensors.group(forKey: "TB0T"), .battery)
        XCTAssertEqual(TemperatureSensors.group(forKey: "TH0x"), .storage)
        XCTAssertEqual(TemperatureSensors.group(forKey: "Tz99"), .other)
        XCTAssertEqual(TemperatureSensors.group(forKey: "F0Ac"), .other)
    }

    func testSummarizeDropsImplausible() {
        let r = [TemperatureReading(key: "Tp01", celsius: 50), TemperatureReading(key: "Tp05", celsius: 70),
                 TemperatureReading(key: "Tp09", celsius: 0), TemperatureReading(key: "Tg0f", celsius: 200),
                 TemperatureReading(key: "TB0T", celsius: 31)]
        let s = TemperatureSensors.summarize(r)
        XCTAssertEqual(s.map(\.group), [.cpu, .battery])
        XCTAssertEqual(s[0].average, 60)
        XCTAssertEqual(s[0].maximum, 70)
        XCTAssertEqual(s[0].count, 2)
    }

    func testFanPercentAndClamp() {
        let fan = FanInfo(index: 0, currentRPM: 3000, minRPM: 1200, maxRPM: 6000)
        XCTAssertEqual(fan.rpm(forPercent: 0), 1200)
        XCTAssertEqual(fan.rpm(forPercent: 50), 3600)
        XCTAssertEqual(fan.rpm(forPercent: 150), 6000)
        XCTAssertEqual(fan.rpm(forPercent: .nan), 1200)
        XCTAssertEqual(fan.clampedRPM(99_999), 6000)
        XCTAssertEqual(fan.clampedRPM(-5), 1200)
        XCTAssertEqual(fan.clampedRPM(.infinity), 1200)
        XCTAssertEqual(fan.fraction, 0.375, accuracy: 1e-9)
    }

    func testCurveInterpolatesAndClamps() {
        let c = FanCurve.balanced
        XCTAssertEqual(c.percent(at: 20), 0)
        XCTAssertEqual(c.percent(at: 45), 0)
        XCTAssertEqual(c.percent(at: 55), 15, accuracy: 1e-9)
        XCTAssertEqual(c.percent(at: 90), 100)
        XCTAssertEqual(c.percent(at: 120), 100)
        XCTAssertEqual(c.percent(at: .nan), 100, "unknown temperature must mean full speed")
    }

    func testCurveIsMadeMonotonicAndSorted() {
        let c = FanCurve(points: [.init(celsius: 80, percent: 20), .init(celsius: 50, percent: 60),
                                  .init(celsius: 90, percent: 500)])
        XCTAssertEqual(c.points.map(\.celsius), [50, 80, 90])
        XCTAssertEqual(c.points.map(\.percent), [60, 60, 100])
        // Never decreasing as temperature rises.
        var last = -1.0
        for t in stride(from: 0.0, through: 110.0, by: 0.5) {
            let p = c.percent(at: t)
            XCTAssertGreaterThanOrEqual(p, last)
            last = p
        }
    }

    func testEmptyCurveFallsBack() {
        XCTAssertEqual(FanCurve(points: []).points, FanCurve.balanced.points)
    }

    func testSafetyPolicy() {
        let p = FanSafetyPolicy(heartbeatTimeout: 15, emergencyCelsius: 98)
        let now = Date(timeIntervalSince1970: 5000)
        XCTAssertEqual(p.evaluate(lastHeartbeat: now.addingTimeInterval(-5), now: now, hottestCelsius: 70), .keep)
        XCTAssertNotEqual(p.evaluate(lastHeartbeat: now.addingTimeInterval(-16), now: now, hottestCelsius: 70), .keep)
        XCTAssertNotEqual(p.evaluate(lastHeartbeat: nil, now: now, hottestCelsius: 70), .keep)
        // Too hot: full speed, never handed to macOS (which ran the fan at ~2,500 rpm at 102 °C).
        XCTAssertEqual(p.evaluate(lastHeartbeat: now, now: now, hottestCelsius: 98), .fullSpeed(reason: "temperature 98°C"))
        XCTAssertEqual(p.evaluate(lastHeartbeat: now, now: now, hottestCelsius: 103), .fullSpeed(reason: "temperature 103°C"))
        // Hot but the app is gone: macOS, not a fan stuck in a mode nobody watches.
        XCTAssertEqual(p.evaluate(lastHeartbeat: now.addingTimeInterval(-16), now: now, hottestCelsius: 103),
                       .revertToAutomatic(reason: "client stopped responding"))
        XCTAssertEqual(p.evaluate(lastHeartbeat: now, now: now, hottestCelsius: .nan), .revertToAutomatic(reason: "temperature unreadable"))
        XCTAssertNotEqual(p.evaluate(lastHeartbeat: now, now: now, hottestCelsius: nil), .keep)
    }

    func testPlanner() {
        let fans = [FanInfo(index: 0, currentRPM: 0, minRPM: 1000, maxRPM: 5000),
                    FanInfo(index: 1, currentRPM: 0, minRPM: 1200, maxRPM: 5200)]
        XCTAssertNil(FanPlanner.targets(mode: .automatic, fans: fans, hottestCelsius: 60))
        XCTAssertEqual(FanPlanner.targets(mode: .fixed(percent: 50), fans: fans, hottestCelsius: nil), [0: 3000, 1: 3200])
        XCTAssertNil(FanPlanner.targets(mode: .curve(.balanced), fans: fans, hottestCelsius: nil),
                     "no temperature: give control back to macOS")
        XCTAssertEqual(FanPlanner.targets(mode: .curve(.balanced), fans: fans, hottestCelsius: 90), [0: 5000, 1: 5200])
        XCTAssertNil(FanPlanner.targets(mode: .curve(.balanced), fans: fans, hottestCelsius: 40),
                     "a cool Mac stays on automatic so an idle fan can stay off")
    }
}

final class AlertTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 0)

    func testSustainThenFireOnceThenCooldown() {
        var e = AlertEvaluator()
        let rule = AlertRule(metric: .cpu, enabled: true, threshold: 90, sustain: 60, cooldown: 600)
        XCTAssertFalse(e.feed(rule, value: 95, at: t0))
        XCTAssertFalse(e.feed(rule, value: 95, at: t0.addingTimeInterval(30)))
        XCTAssertTrue(e.feed(rule, value: 95, at: t0.addingTimeInterval(60)))
        XCTAssertFalse(e.feed(rule, value: 95, at: t0.addingTimeInterval(120)), "must not repeat while still breached")
    }

    func testDipResetsSustainTimer() {
        var e = AlertEvaluator()
        let rule = AlertRule(metric: .cpu, enabled: true, threshold: 90, sustain: 60, cooldown: 0)
        _ = e.feed(rule, value: 95, at: t0)
        _ = e.feed(rule, value: 50, at: t0.addingTimeInterval(30))
        XCTAssertFalse(e.feed(rule, value: 95, at: t0.addingTimeInterval(70)))
        XCTAssertTrue(e.feed(rule, value: 95, at: t0.addingTimeInterval(130)))
    }

    func testHysteresisRearm() {
        var e = AlertEvaluator()
        let rule = AlertRule(metric: .cpu, enabled: true, threshold: 90, sustain: 0, cooldown: 0)
        XCTAssertTrue(e.feed(rule, value: 91, at: t0))
        _ = e.feed(rule, value: 88, at: t0.addingTimeInterval(1))   // not far enough below to re-arm
        XCTAssertFalse(e.feed(rule, value: 91, at: t0.addingTimeInterval(2)))
        _ = e.feed(rule, value: 80, at: t0.addingTimeInterval(3))   // recovered
        XCTAssertTrue(e.feed(rule, value: 91, at: t0.addingTimeInterval(4)))
    }

    func testBatteryFiresBelowAndSuppressedWhilePlugged() {
        var e = AlertEvaluator()
        let rule = AlertRule(metric: .battery, enabled: true, threshold: 15, sustain: 0, cooldown: 0)
        XCTAssertFalse(e.feed(rule, value: 40, at: t0))
        XCTAssertFalse(e.feed(rule, value: 10, at: t0, suppressed: true))
        XCTAssertTrue(e.feed(rule, value: 10, at: t0.addingTimeInterval(1)))
    }

    func testDisabledNeverFires() {
        var e = AlertEvaluator()
        let rule = AlertRule(metric: .disk, enabled: false, threshold: 90, sustain: 0, cooldown: 0)
        XCTAssertFalse(e.feed(rule, value: 99, at: t0))
        XCTAssertFalse(e.feed(rule, value: .nan, at: t0))
    }
}

final class FanModeTests: XCTestCase {
    private let fan0 = FanInfo(index: 0, currentRPM: 0, minRPM: 2000, maxRPM: 8000)
    private let fan1 = FanInfo(index: 1, currentRPM: 0, minRPM: 1000, maxRPM: 5000)

    func testManualTargetsPerFanInRpmOrPercent() {
        let mode = FanMode.manual([0: .rpm(3500), 1: .percent(50)])
        let t = FanPlanner.targets(mode: mode, fans: [fan0, fan1], hottestCelsius: 50)
        XCTAssertEqual(t, [0: 3500, 1: 3000])
    }

    func testManualFanLeftAutomaticIsNotForced() {
        let t = FanPlanner.targets(mode: .manual([0: .automatic, 1: .rpm(99_999)]), fans: [fan0, fan1], hottestCelsius: 50)
        XCTAssertEqual(t, [1: 5000])  // clamped to the fan's max, fan 0 left to macOS
        XCTAssertNil(FanPlanner.targets(mode: .manual([0: .automatic]), fans: [fan0, fan1], hottestCelsius: 50))
    }

    func testCoolCurveRestsAtIdle() {
        // Cool used to force 20% at idle, so the fans never stopped.
        XCTAssertNil(FanPlanner.targets(mode: .curve(.cool), fans: [fan0], hottestCelsius: 45))
        XCTAssertNotNil(FanPlanner.targets(mode: .curve(.cool), fans: [fan0], hottestCelsius: 65))
        XCTAssertGreaterThan(FanCurve.cool.percent(at: 65), FanCurve.balanced.percent(at: 65))
    }

    func testProfilesAndNames() {
        XCTAssertEqual(FanMode.automatic.profile, .automatic)
        XCTAssertEqual(FanMode.curve(.cool).profile, .custom)
        XCTAssertEqual(FanMode.mood(.aiWork).profile, .aiWork)
        XCTAssertEqual(FanMode.fullSpeed.profile, .max)
        XCTAssertEqual(FanMode.fixed(percent: 40).profile, .manual)
        XCTAssertEqual(FanMode.manual([0: .rpm(3000)]).name, "Manual")
        XCTAssertEqual(FanMode.fixed(percent: 40).manualTargets(for: [fan0]), [0: .percent(40)])
    }

    func testManualModeSurvivesSaveAndLoad() {
        var s = AppSettings()
        s.fanMode = .manual([0: .rpm(3200), 1: .automatic])
        s.fanUnit = .percent
        let back = AppSettings.decode(s.encoded())
        XCTAssertEqual(back.fanMode, s.fanMode)
        XCTAssertEqual(back.fanUnit, .percent)
    }

    func testSmootherRisesFastFallsSlow() {
        var sm = TemperatureSmoother(rise: 0.5, fall: 0.1)
        XCTAssertEqual(sm.add(50), 50)
        XCTAssertEqual(sm.add(90), 70)
        XCTAssertEqual(sm.add(nil), 70)
        XCTAssertEqual(sm.add(40)!, 67, accuracy: 1e-9)
    }

    func testHelperOnlyTrustsAValidTeam() {
        XCTAssertNil(FanHelperAccess.requirement(teamID: nil))
        XCTAssertNil(FanHelperAccess.requirement(teamID: "ABC\" or true"))
        XCTAssertNil(FanHelperAccess.requirement(teamID: "abcde12345"))
        let r = FanHelperAccess.requirement(teamID: "AB12CD34EF")
        XCTAssertEqual(r, "identifier \"app.mantle.Mantle\" and anchor apple generic and certificate leaf[subject.OU] = \"AB12CD34EF\"")
    }
}

final class FanSteadySpeedTests: XCTestCase {
    func testOnlyForcedSpeedsAreHeld() {
        XCTAssertTrue(FanMode.fixed(percent: 30).holdsSteadySpeed)
        XCTAssertTrue(FanMode.manual([0: .rpm(3000)]).holdsSteadySpeed)
        XCTAssertFalse(FanMode.manual([0: .automatic]).holdsSteadySpeed)
        XCTAssertFalse(FanMode.manual([:]).holdsSteadySpeed)
        XCTAssertFalse(FanMode.automatic.holdsSteadySpeed)
        XCTAssertFalse(FanMode.curve(.quiet).holdsSteadySpeed)
    }
}

final class FanHelperTrustTests: XCTestCase {
    private let sampleHash = "0123456789abcdef0123456789abcdef01234567"
    private let rootFile = FanHelperTrustFile.Stat(ownerUID: 0, mode: 0o644, isRegularFile: true)
    private let rootDir = FanHelperTrustFile.Stat(ownerUID: 0, mode: 0o755, isRegularFile: true)

    func testCDHashRequirement() {
        XCTAssertEqual(FanHelperAccess.requirement(cdhash: sampleHash), "identifier \"app.mantle.Mantle\" and cdhash H\"\(sampleHash)\"")
        XCTAssertEqual(FanHelperAccess.requirement(cdhash: sampleHash.uppercased()), FanHelperAccess.requirement(cdhash: sampleHash))
        XCTAssertNil(FanHelperAccess.requirement(cdhash: String(sampleHash.dropLast())))
        XCTAssertNil(FanHelperAccess.requirement(cdhash: sampleHash + "0"))
        XCTAssertNil(FanHelperAccess.requirement(cdhash: String(sampleHash.dropLast()) + "g"))
        XCTAssertNil(FanHelperAccess.requirement(cdhash: String(sampleHash.dropLast(2)) + "\" "))
        XCTAssertNil(FanHelperAccess.requirement(cdhash: ""))
    }

    func testTrustsRootOwnedFileWithKnownShapes() {
        let team = FanHelperAccess.requirement(teamID: "AB12CD34EF")!
        let adhoc = FanHelperAccess.requirement(cdhash: sampleHash)!
        XCTAssertEqual(FanHelperTrustFile.trustedRequirement(file: rootFile, directory: rootDir, contents: team + "\n"), team)
        XCTAssertEqual(FanHelperTrustFile.trustedRequirement(file: rootFile, directory: rootDir, contents: adhoc), adhoc)
    }

    func testRefusesWrongOwnerOrWritableFileOrDirectory() {
        let adhoc = FanHelperAccess.requirement(cdhash: sampleHash)!
        func t(_ f: FanHelperTrustFile.Stat, _ d: FanHelperTrustFile.Stat) -> String? {
            FanHelperTrustFile.trustedRequirement(file: f, directory: d, contents: adhoc)
        }
        XCTAssertNil(t(.init(ownerUID: 501, mode: 0o644, isRegularFile: true), rootDir))
        XCTAssertNil(t(.init(ownerUID: 0, mode: 0o664, isRegularFile: true), rootDir))
        XCTAssertNil(t(.init(ownerUID: 0, mode: 0o646, isRegularFile: true), rootDir))
        XCTAssertNil(t(.init(ownerUID: 0, mode: 0o644, isRegularFile: false), rootDir)) // symlink
        XCTAssertNil(t(rootFile, .init(ownerUID: 501, mode: 0o755, isRegularFile: true)))
        XCTAssertNil(t(rootFile, .init(ownerUID: 0, mode: 0o775, isRegularFile: true)))
        XCTAssertNil(t(rootFile, .init(ownerUID: 0, mode: 0o757, isRegularFile: true)))
        XCTAssertNotNil(t(.init(ownerUID: 0, mode: 0o600, isRegularFile: true), .init(ownerUID: 0, mode: 0o700, isRegularFile: true)))
    }

    func testRefusesUnexpectedContents() {
        func t(_ s: String) -> String? { FanHelperTrustFile.trustedRequirement(file: rootFile, directory: rootDir, contents: s) }
        XCTAssertNil(t(""))
        XCTAssertNil(t("anchor apple"))
        XCTAssertNil(t("identifier \"app.mantle.Mantle\""))
        XCTAssertNil(t("identifier \"app.mantle.Mantle\" and cdhash H\"\(sampleHash)\" or anchor apple"))
        XCTAssertNil(t("identifier \"app.mantle.Mantle\" and cdhash H\"\(sampleHash)\"\nanchor apple"))
        XCTAssertNil(t("identifier \"other.app\" and cdhash H\"\(sampleHash)\""))
        XCTAssertNil(t("identifier \"app.mantle.Mantle\" and anchor apple generic and certificate leaf[subject.OU] = \"abcde12345\""))
        XCTAssertNil(t(String(repeating: "a", count: 5000)))
    }
}

final class AppleScriptQuotingTests: XCTestCase {
    func testEscapesQuotesAndBackslashes() {
        XCTAssertEqual(AppleScriptQuoting.literal("/Applications/Mantle.app"), "\"/Applications/Mantle.app\"")
        XCTAssertEqual(AppleScriptQuoting.literal("/a\"b\\c"), "\"/a\\\"b\\\\c\"")
    }

    func testRefusesNewlinesAndEmpty() {
        XCTAssertNil(AppleScriptQuoting.literal("a\nb"))
        XCTAssertNil(AppleScriptQuoting.literal("a\rb"))
        XCTAssertNil(AppleScriptQuoting.literal(""))
        XCTAssertNil(AppleScriptQuoting.adminShellScript(script: "/x", arguments: ["bad\npath"]))
    }

    func testBuildsAdminCommand() {
        XCTAssertEqual(AppleScriptQuoting.adminShellScript(script: "/A/install.sh", arguments: ["/A b/Mantle.app"]),
                       "do shell script \"/bin/bash \" & quoted form of \"/A/install.sh\" & \" \" & quoted form of \"/A b/Mantle.app\" with administrator privileges")
        XCTAssertEqual(AppleScriptQuoting.adminShellScript(script: "/A/install.sh", arguments: ["--uninstall"]),
                       "do shell script \"/bin/bash \" & quoted form of \"/A/install.sh\" & \" \" & quoted form of \"--uninstall\" with administrator privileges")
    }
}
