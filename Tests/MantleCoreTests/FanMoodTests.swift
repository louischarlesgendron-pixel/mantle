import XCTest
@testable import MantleCore

/// The fan moods and the rules that keep every forced speed safe. These run in CI on every PR,
/// so a change that would let fans stay slow while the chip is hot fails the build.
final class FanMoodTests: XCTestCase {
    // Louis's M6: one fan, 2000...8250 rpm, idles at 0.
    let fan = FanInfo(index: 0, currentRPM: 0, minRPM: 2000, maxRPM: 8250)
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func input(_ mode: FanMode, _ celsius: Double?, at seconds: Double, thermal: ThermalLevel = .nominal,
                       battery: Bool = false, pause: Bool = true, fans: [FanInfo]? = nil) -> FanGovernor.Input {
        FanGovernor.Input(mode: mode, fans: fans ?? [fan], celsius: celsius, thermal: thermal,
                          onBattery: battery, pauseOnBattery: pause, now: t0.addingTimeInterval(seconds))
    }

    /// Feeds the same temperature for a while, one sample every `step` seconds.
    @discardableResult
    private func run(_ g: inout FanGovernor, _ mode: FanMode, _ celsius: Double?, from: Double, seconds: Double,
                     step: Double = 3, thermal: ThermalLevel = .nominal) -> FanGovernor.Output {
        var out = g.plan(input(mode, celsius, at: from, thermal: thermal))
        var t = from + step
        while t <= from + seconds {
            out = g.plan(input(mode, celsius, at: t, thermal: thermal))
            t += step
        }
        return out
    }

    // MARK: Moods

    func testEveryMoodRestsWithMacOSWhenCool() {
        for mood in FanMood.allCases {
            var g = FanGovernor()
            let out = run(&g, .mood(mood), 45, from: 0, seconds: 60)
            XCTAssertNil(out.targets, "\(mood) forced the fans at 45 °C")
            XCTAssertEqual(out.reason, .resting)
        }
    }

    func testEveryMoodReachesFullSpeedBeforeTheSafetyLimit() {
        for mood in FanMood.allCases {
            let curve = mood.tuning.curve
            XCTAssertEqual(curve.percent(at: 96), 100, "\(mood) isn't at full speed by 96 °C")
            // Never goes down as heat goes up.
            var last = -1.0
            for c in stride(from: 30.0, through: 110, by: 1) {
                XCTAssertGreaterThanOrEqual(curve.percent(at: c), last)
                last = curve.percent(at: c)
            }
            XCTAssertNotNil(curve.restCelsius)
        }
    }

    func testMoodsAreOrderedByHowMuchTheyCool() {
        // At a typical sustained-load 80 °C: Gaming cools most, Videos least.
        let at80 = FanMood.allCases.map { ($0, $0.tuning.curve.percent(at: 80)) }
        let byMood = Dictionary(uniqueKeysWithValues: at80)
        XCTAssertGreaterThan(byMood[.heavyLoad]!, byMood[.everyday]!)
        XCTAssertGreaterThan(byMood[.everyday]!, byMood[.videos]!)
        // AI starts earliest of the quiet ones, but holds a moderate speed instead of roaring.
        XCTAssertGreaterThan(byMood[.aiWork]!, byMood[.videos]!)
        XCTAssertLessThanOrEqual(byMood[.aiWork]!, 50)
        XCTAssertLessThan(FanMood.aiWork.tuning.curve.restCelsius!, FanMood.everyday.tuning.curve.restCelsius!)
    }

    func testSpeedRampsGraduallyInsteadOfJumping() {
        var g = FanGovernor()
        let mood = FanMode.mood(.aiWork)
        run(&g, mood, 50, from: 0, seconds: 30)  // settle cool
        // Load starts: the chip jumps to 85 °C.
        let first = g.plan(input(mood, 85, at: 33))
        guard case .following(let p1) = first.reason else { return XCTFail("\(first.reason)") }
        XCTAssertLessThanOrEqual(p1, FanMood.aiWork.tuning.rampUpPerSecond * 3 + 0.001)
        // Many seconds later it has climbed, but never by more than the ramp allows per step.
        var last = p1
        for i in 1...40 {
            let out = g.plan(input(mood, 85, at: 33 + Double(i) * 3))
            if case .following(let p) = out.reason {
                XCTAssertLessThanOrEqual(p - last, FanMood.aiWork.tuning.rampUpPerSecond * 3 + 0.001)
                last = p
            }
        }
        XCTAssertGreaterThan(last, 40)
    }

    func testNoOnOffFlappingNearTheStartTemperature() {
        // Everyday starts at 60 °C. A chip hovering around 59-62 must not switch the fans
        // on and off every few seconds.
        var g = FanGovernor()
        let mood = FanMode.mood(.everyday)
        run(&g, mood, 70, from: 0, seconds: 30)
        var released = 0
        for i in 0..<40 {
            let c = i % 2 == 0 ? 58.0 : 62.0
            if g.plan(input(mood, c, at: 33 + Double(i) * 3)).targets == nil { released += 1 }
        }
        XCTAssertEqual(released, 0)
        // Only once it's well below the start (60 - 6) and the fans have wound down.
        let out = run(&g, mood, 45, from: 200, seconds: 300)
        XCTAssertNil(out.targets)
        XCTAssertEqual(out.reason, .resting)
    }

    func testAShortSpikeDoesNotRevTheVideosMood() {
        var g = FanGovernor()
        let mood = FanMode.mood(.videos)
        run(&g, mood, 55, from: 0, seconds: 60)
        // One 90 °C sample (a page load) and back.
        _ = g.plan(input(mood, 90, at: 63))
        let after = g.plan(input(mood, 55, at: 66))
        XCTAssertNil(after.targets)
    }

    // MARK: Safety

    func testSafetyBoostAtNinetyFiveInEveryForcedMode() {
        let modes: [FanMode] = FanMood.allCases.map { .mood($0) }
            + [.manual([0: .rpm(2000)]), .fixed(percent: 10), .curve(.quiet)]
        for mode in modes {
            var g = FanGovernor()
            run(&g, mode, 70, from: 0, seconds: 30)
            let out = run(&g, mode, 96, from: 33, seconds: 15)
            XCTAssertEqual(out.targets?[0], 8250, "\(mode) not at full speed at 96 °C")
            guard case .safetyBoost = out.reason else { return XCTFail("\(mode): \(out.reason)") }
        }
    }

    func testSafetyBoostWhenMacOSSaysItIsThrottling() {
        var g = FanGovernor()
        let out = g.plan(input(.manual([0: .rpm(2500)]), 70, at: 0, thermal: .serious))
        XCTAssertEqual(out.targets?[0], 8250)
        // Ends when macOS is back to normal and the chip is cooler.
        let after = g.plan(input(.manual([0: .rpm(2500)]), 70, at: 3, thermal: .fair))
        XCTAssertEqual(after.targets?[0], 2500)
        XCTAssertEqual(after.reason, .steady)
    }

    func testSafetyBoostHoldsUntilWellCooled() {
        var g = FanGovernor()
        let mood = FanMode.mood(.videos)
        run(&g, mood, 97, from: 0, seconds: 15)
        XCTAssertTrue(g.boosting)
        // 92 °C is cooler, but not cool enough to end it (no on/off at the limit).
        let warm = run(&g, mood, 92, from: 18, seconds: 30)
        XCTAssertEqual(warm.targets?[0], 8250)
        // Down at 80 °C it ends, and the mood winds down gradually from full speed
        // instead of dropping straight to its own (much lower) speed.
        let cooled = run(&g, mood, 80, from: 51, seconds: 9)
        XCTAssertFalse(g.boosting)
        guard case .following(let p) = cooled.reason else { return XCTFail("\(cooled.reason)") }
        XCTAssertGreaterThan(p, 80)
    }

    func testAutomaticIsNeverTouchedEvenWhenHot() {
        var g = FanGovernor()
        let out = g.plan(input(.automatic, 105, at: 0, thermal: .critical))
        XCTAssertNil(out.targets)
        XCTAssertEqual(out.reason, .macOS)
        // Manual with every fan on automatic is the same.
        XCTAssertNil(g.plan(input(.manual([0: .automatic]), 105, at: 3, thermal: .critical)).targets)
    }

    func testUnreadableTemperatureHandsFansToMacOS() {
        var g = FanGovernor()
        let out = g.plan(input(.mood(.everyday), nil, at: 0))
        XCTAssertNil(out.targets)
        XCTAssertEqual(out.reason, .noTemperature)
        XCTAssertNil(g.plan(input(.mood(.everyday), .nan, at: 3)).targets)
        // Readings that stop after the fans were taken: back to macOS, not stuck on the last one.
        var g2 = FanGovernor()
        XCTAssertNotNil(run(&g2, .mood(.heavyLoad), 75, from: 0, seconds: 30).targets)
        let lost = g2.plan(input(.mood(.heavyLoad), nil, at: 33))
        XCTAssertNil(lost.targets)
        XCTAssertEqual(lost.reason, .noTemperature)
    }

    func testTargetsStayInsideTheFansLimits() {
        let fans = [fan, FanInfo(index: 1, currentRPM: 0, minRPM: 1200, maxRPM: 6000)]
        for mood in FanMood.allCases {
            var g = FanGovernor()
            for (i, c) in stride(from: 40.0, through: 110, by: 2).enumerated() {
                let out = g.plan(input(.mood(mood), c, at: Double(i) * 3, fans: fans))
                for f in fans {
                    if let rpm = out.targets?[f.index] {
                        XCTAssertGreaterThanOrEqual(rpm, f.minRPM)
                        XCTAssertLessThanOrEqual(rpm, f.maxRPM)
                    }
                }
            }
        }
    }

    func testNoFansReadYetSendsNothing() {
        var g = FanGovernor()
        let out = g.plan(input(.mood(.heavyLoad), 80, at: 0, fans: []))
        XCTAssertEqual(out.targets, [:])
        XCTAssertEqual(out.reason, .waiting)
    }

    // MARK: Battery

    func testMoodsLeaveFansToMacOSOnBattery() {
        var g = FanGovernor()
        let out = g.plan(input(.mood(.heavyLoad), 85, at: 0, battery: true))
        XCTAssertNil(out.targets)
        XCTAssertEqual(out.reason, .batteryPause)
        // Unless the person turned that off.
        var g2 = FanGovernor()
        XCTAssertNotNil(g2.plan(input(.mood(.heavyLoad), 85, at: 0, battery: true, pause: false)).targets)
        // Manual and Full blast are explicit choices: they still apply on battery.
        var g3 = FanGovernor()
        XCTAssertNotNil(g3.plan(input(.fullSpeed, 50, at: 0, battery: true)).targets)
    }

    // MARK: Drift, timer, hardware, migration

    func testDriftIsSpottedWhenAFanWasReleasedBehindMantlesBack() {
        let forced = FanInfo(index: 0, currentRPM: 4000, minRPM: 2000, maxRPM: 8250, targetRPM: 4000, isManual: true)
        let released = FanInfo(index: 0, currentRPM: 0, minRPM: 2000, maxRPM: 8250, targetRPM: 0, isManual: false)
        let wrongTarget = FanInfo(index: 0, currentRPM: 2000, minRPM: 2000, maxRPM: 8250, targetRPM: 2000, isManual: true)
        XCTAssertFalse(FanDrift.needsReapply(expected: [0: 4000], fans: [forced]))
        XCTAssertTrue(FanDrift.needsReapply(expected: [0: 4000], fans: [released]))
        XCTAssertTrue(FanDrift.needsReapply(expected: [0: 4000], fans: [wrongTarget]))
        XCTAssertFalse(FanDrift.needsReapply(expected: nil, fans: [released]))
    }

    func testMoodTimer() {
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertNil(FanModeDuration.untilChanged.endDate(from: now))
        XCTAssertEqual(FanModeDuration.oneHour.endDate(from: now), now.addingTimeInterval(3600))
        XCTAssertFalse(FanModeDuration.hasExpired(mode: .mood(.aiWork), until: nil, now: now))
        XCTAssertFalse(FanModeDuration.hasExpired(mode: .mood(.aiWork), until: now.addingTimeInterval(1), now: now))
        XCTAssertTrue(FanModeDuration.hasExpired(mode: .mood(.aiWork), until: now, now: now))
        XCTAssertFalse(FanModeDuration.hasExpired(mode: .automatic, until: now, now: now))
    }

    func testFanlessMacsHideTheControls() {
        XCTAssertEqual(FanHardware(fanCount: 0), .none)
        XCTAssertFalse(FanHardware(fanCount: 0).showsControls)
        XCTAssertEqual(FanHardware(fanCount: 1), .fans(1))
        XCTAssertTrue(FanHardware(fanCount: 2).showsControls)
        // SMC unreadable: don't claim there are no fans.
        XCTAssertEqual(FanHardware(fanCount: nil), .unknown)
        XCTAssertTrue(FanHardware.unknown.showsControls)
    }

    func testOldPresetsBecomeMoods() {
        XCTAssertEqual(FanMode.curve(.quiet).migrated, .mood(.videos))
        XCTAssertEqual(FanMode.curve(.balanced).migrated, .mood(.everyday))
        XCTAssertEqual(FanMode.curve(.cool).migrated, .mood(.heavyLoad))
        let custom = FanMode.curve(FanCurve(points: [.init(celsius: 40, percent: 10), .init(celsius: 90, percent: 90)]))
        XCTAssertEqual(custom.migrated, custom)
        XCTAssertEqual(FanMode.fullSpeed.migrated, .fullSpeed)
    }

    func testPickerOffersMoodsWithReadableNames() {
        XCTAssertEqual(FanMode.Profile.picker.first, .automatic)
        XCTAssertFalse(FanMode.Profile.picker.contains(.custom))
        for p in FanMode.Profile.picker {
            XCTAssertFalse(p.title.isEmpty); XCTAssertFalse(p.detail.isEmpty); XCTAssertFalse(p.symbol.isEmpty)
        }
        XCTAssertEqual(FanMode.mood(.aiWork).name, "AI")
        XCTAssertFalse(FanMode.mood(.aiWork).holdsSteadySpeed)
        XCTAssertTrue(FanMode.mood(.aiWork).followsTemperature)
    }

    func testSettingsKeepMoodTimerAndBatteryChoice() {
        var s = AppSettings()
        XCTAssertTrue(s.fanPauseOnBattery)
        s.fanMode = .mood(.heavyLoad)
        s.fanModeDuration = .threeHours
        s.fanModeUntil = Date(timeIntervalSince1970: 12345)
        s.fanPauseOnBattery = false
        let back = AppSettings.decode(s.encoded())
        XCTAssertEqual(back.fanMode, .mood(.heavyLoad))
        XCTAssertEqual(back.fanModeDuration, .threeHours)
        XCTAssertEqual(back.fanModeUntil, Date(timeIntervalSince1970: 12345))
        XCTAssertFalse(back.fanPauseOnBattery)
    }
}

/// MacBook Air (no fans) showed fan controls in 1.1.9: its SMC has no FNum key at all,
/// which was read as "unknown" instead of "no fans".
final class FanlessDetectionTests: XCTestCase {
    func testMissingFanKeysMeanNoFans() {
        XCTAssertEqual(FanHardware(fnumExists: false, fnum: nil, firstFanExists: false), .none)
        XCTAssertFalse(FanHardware(fnumExists: false, fnum: nil, firstFanExists: false).showsControls)
    }

    func testZeroFansMeansNoFans() {
        XCTAssertEqual(FanHardware(fnumExists: true, fnum: 0, firstFanExists: false), .none)
    }

    func testFansFound() {
        XCTAssertEqual(FanHardware(fnumExists: true, fnum: 1, firstFanExists: true), .fans(1))
        XCTAssertEqual(FanHardware(fnumExists: true, fnum: 2, firstFanExists: true), .fans(2))
    }

    func testUnreadableCountNeverHidesControls() {
        XCTAssertEqual(FanHardware(fnumExists: true, fnum: nil, firstFanExists: true), .unknown)
        XCTAssertEqual(FanHardware(fnumExists: true, fnum: .nan, firstFanExists: true), .unknown)
        // No FNum but a fan speed key: odd hardware, keep the controls.
        XCTAssertEqual(FanHardware(fnumExists: false, fnum: nil, firstFanExists: true), .unknown)
    }

    func testCountIsRememberedBetweenLaunches() {
        XCTAssertEqual(FanHardware.none.savedCount, 0)
        XCTAssertEqual(FanHardware.fans(1).savedCount, 1)
        XCTAssertNil(FanHardware.unknown.savedCount)
        var s = AppSettings()
        XCTAssertNil(s.knownFanCount)
        s.knownFanCount = 0
        XCTAssertEqual(AppSettings.decode(s.encoded()).knownFanCount, 0)
        XCTAssertEqual(FanHardware(fanCount: AppSettings.decode(s.encoded()).knownFanCount), .none)
    }
}
