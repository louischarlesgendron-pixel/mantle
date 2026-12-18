import XCTest
@testable import MantleCore

final class PowerFlowTests: XCTestCase {
    func testTelemetryOnChargerWhileCharging() {
        let t: [String: Any] = ["SystemPowerIn": 61_000, "SystemLoad": 22_400, "BatteryPower": 38_000]
        let f = PowerFlow.make(telemetry: t, amperageMA: 3_000, voltageMV: 12_600,
                               adapter: ["Watts": 96, "Name": "96W USB-C Power Adapter"], onAdapter: true)
        XCTAssertEqual(f.adapterRatedWatts, 96)
        XCTAssertEqual(f.inputWatts!, 61, accuracy: 0.01)
        XCTAssertEqual(f.systemWatts!, 22.4, accuracy: 0.01)
        XCTAssertEqual(f.batteryWatts!, 38, accuracy: 0.01)
        XCTAssertEqual(f.batteryDirection, .charging)
        XCTAssertEqual(f.adapterLoad!, 61.0 / 96, accuracy: 0.001)
        XCTAssertEqual(f.summary, "Charger 61 W · Mac 22 W · Battery +38 W")
    }

    func testOnBatteryWithoutTelemetryUsesCurrentTimesVoltage() {
        // -1 500 mA at 12.0 V: the battery gives 18 W, all of it to the Mac.
        let f = PowerFlow.make(telemetry: nil, amperageMA: -1_500, voltageMV: 12_000, adapter: ["Watts": 96], onAdapter: false)
        XCTAssertNil(f.adapterRatedWatts, "no charger plugged in")
        XCTAssertNil(f.inputWatts)
        XCTAssertEqual(f.batteryWatts!, -18, accuracy: 0.001)
        XCTAssertEqual(f.systemWatts!, 18, accuracy: 0.001)
        XCTAssertEqual(f.batteryDirection, .discharging)
        XCTAssertEqual(f.summary, "Mac 18.0 W · Battery −18.0 W")
    }

    func testTelemetryBatteryKeepsTheCurrentsDirection() {
        let f = PowerFlow.make(telemetry: ["BatteryPower": 9_500], amperageMA: -800, voltageMV: 12_000, adapter: nil, onAdapter: false)
        XCTAssertEqual(f.batteryWatts!, -9.5, accuracy: 0.001)
    }

    /// Read from an M6 MacBook Pro: telemetry's battery figure carries its own minus sign.
    func testNegativeTelemetryBatteryIsUsed() {
        let t: [String: Any] = ["SystemPowerIn": 0, "SystemLoad": 29_086, "BatteryPower": -29_086]
        let f = PowerFlow.make(telemetry: t, amperageMA: -2_410, voltageMV: 11_277, adapter: nil, onAdapter: false)
        XCTAssertEqual(f.batteryWatts!, -29.086, accuracy: 0.001)
        XCTAssertEqual(f.summary, "Mac 29 W · Battery −29 W")
    }

    /// Same Mac, seconds after plugging in: telemetry still says 3 mW from the charger.
    func testJustPluggedInDoesNotShowAnEmptyCharger() {
        let t: [String: Any] = ["SystemPowerIn": 3, "SystemLoad": 13_259, "BatteryPower": -13_256]
        let f = PowerFlow.make(telemetry: t, amperageMA: -480, voltageMV: 11_229, adapter: ["Watts": 68], onAdapter: true)
        XCTAssertEqual(f.batteryWatts!, -5.39, accuracy: 0.01)
        XCTAssertEqual(f.inputWatts!, 13.259 - 5.39, accuracy: 0.01)
    }

    func testFullBatteryOnChargerIsIdleAndInputFallsBackToSystem() {
        let f = PowerFlow.make(telemetry: ["SystemLoad": 7_000], amperageMA: 0, voltageMV: 13_000, adapter: ["Watts": 70], onAdapter: true)
        XCTAssertEqual(f.batteryDirection, .idle)
        XCTAssertEqual(f.inputWatts!, 7, accuracy: 0.001)
        XCTAssertEqual(f.summary, "Charger 7.0 W · Mac 7.0 W")
    }

    func testImplausibleReadingsAreDropped() {
        let f = PowerFlow.make(telemetry: ["SystemLoad": 9_000_000], amperageMA: nil, voltageMV: nil, adapter: ["Watts": 0], onAdapter: true)
        XCTAssertNil(f.systemWatts)
        XCTAssertNil(f.adapterRatedWatts)
        XCTAssertEqual(f.summary, "Charger on")
    }

    func testThermalLevels() {
        XCTAssertEqual(ThermalLevel(raw: 2), .serious)
        XCTAssertEqual(ThermalLevel(raw: 99), .nominal)
        XCTAssertFalse(ThermalLevel.fair.isThrottling)
        XCTAssertTrue(ThermalLevel.serious.isThrottling)
        XCTAssertTrue(ThermalLevel.critical > .fair)
    }
}

final class PrivacyStateTests: XCTestCase {
    let apps = [
        MixerGrouping.RunningApp(bundleID: "us.zoom.xos", name: "zoom.us", pid: 10),
        MixerGrouping.RunningApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", pid: 20),
        MixerGrouping.RunningApp(bundleID: "com.apple.Safari", name: "Safari", pid: 30),
        MixerGrouping.RunningApp(bundleID: "app.mantle", name: "Mantle", pid: 40),
    ]

    func testGroupsHelpersAndDropsAppleDaemonsAndSilentApps() {
        let procs = [
            AudioProcessInfo(objectID: 1, pid: 10, bundleID: "us.zoom.xos", isPlaying: true),
            AudioProcessInfo(objectID: 2, pid: 21, bundleID: "com.tinyspeck.slackmacgap.helper", isPlaying: false),
            AudioProcessInfo(objectID: 3, pid: 99, bundleID: "com.apple.corespeechd", isPlaying: true),
            AudioProcessInfo(objectID: 4, pid: 98, bundleID: "com.apple.WebKit.GPU", isPlaying: true),
            AudioProcessInfo(objectID: 5, pid: 40, bundleID: "app.mantle", isPlaying: true),
            AudioProcessInfo(objectID: 6, pid: 77, bundleID: "com.example.recorder", isPlaying: true),
        ]
        let users = PrivacyGrouping.micUsers(procs, apps: apps, ownBundleID: "app.mantle")
        XCTAssertEqual(Set(users.map(\.id)), ["us.zoom.xos", MixerGrouping.webContentID, "com.example.recorder"])
        XCTAssertEqual(users.first { $0.id == "us.zoom.xos" }?.appPID, 10)
    }

    func testTexts() {
        XCTAssertNil(PrivacyState.idle.micText)
        XCTAssertEqual(PrivacyState(micInUse: true, micUsers: [], cameraInUse: false).micText, "The microphone is on")
        let two = PrivacyState(micInUse: false, micUsers: [SensorUser(id: "a", name: "Zoom"), SensorUser(id: "b", name: "Slack")],
                               cameraInUse: true)
        XCTAssertTrue(two.micInUse, "users imply the mic is on")
        XCTAssertEqual(two.micText, "Zoom and Slack are using the microphone")
        XCTAssertEqual(two.cameraText, "The camera is on")
        let four = PrivacyState(micInUse: true, micUsers: ["A", "B", "C", "D"].map { SensorUser(id: $0, name: $0) }, cameraInUse: false)
        XCTAssertEqual(four.micText, "A, B and 2 more are using the microphone")
    }

    func testNoticesOnlyForThingsThatStart() {
        let zoom = SensorUser(id: "z", name: "Zoom")
        let slack = SensorUser(id: "s", name: "Slack")
        let a = PrivacyState(micInUse: true, micUsers: [zoom], cameraInUse: false)
        XCTAssertEqual(PrivacyState.notices(from: .idle, to: a), [.micStarted(names: ["Zoom"])])
        XCTAssertEqual(PrivacyState.notices(from: a, to: a), [])
        let b = PrivacyState(micInUse: true, micUsers: [zoom, slack], cameraInUse: true)
        XCTAssertEqual(PrivacyState.notices(from: a, to: b), [.micStarted(names: ["Slack"]), .cameraStarted])
        XCTAssertEqual(PrivacyState.notices(from: b, to: .idle), [], "stopping shows no notice")
        let anonymous = PrivacyState(micInUse: true, micUsers: [], cameraInUse: false)
        XCTAssertEqual(PrivacyState.notices(from: .idle, to: anonymous), [.micStarted(names: [])])
        XCTAssertEqual(PrivacyState.Notice.micStarted(names: ["Zoom"]).title, "Zoom is using the mic")
        XCTAssertEqual(PrivacyState.Notice.micStarted(names: []).title, "Microphone on")
    }
}

final class NetTopTests: XCTestCase {
    func testParsesWithATimeColumnAndDottedNames() {
        let csv = """
        time,,bytes_in,bytes_out,
        10:01:02.123456,launchd.1,0,0,
        10:01:02.123500,Google Chrome He.4321,123456,7890,
        10:01:02.123600,com.apple.WebKit.Networking.555,1000,20,
        10:01:02.123700,garbage line,
        """
        let s = NetTop.parse(csv)
        XCTAssertEqual(s.map(\.pid), [1, 4321, 555])
        XCTAssertEqual(s[1], NetTopSample(pid: 4321, name: "Google Chrome He", bytesIn: 123456, bytesOut: 7890))
        XCTAssertEqual(s[2].name, "com.apple.WebKit.Networking")
    }

    func testParsesWithoutATimeColumnAndSkipsRepeatedHeaders() {
        let csv = ",bytes_in,bytes_out,\nmDNSResponder.300,50,60,\n,bytes_in,bytes_out,\nmDNSResponder.300,5,6,\n"
        let s = NetTop.parse(csv)
        XCTAssertEqual(s, [NetTopSample(pid: 300, name: "mDNSResponder", bytesIn: 55, bytesOut: 66)])
        XCTAssertEqual(NetTop.parse("no header here\n1,2,3"), [])
    }

    func testRates() {
        let a = [NetTopSample(pid: 1, name: "a", bytesIn: 1000, bytesOut: 100),
                 NetTopSample(pid: 2, name: "b", bytesIn: 500, bytesOut: 500)]
        let b = [NetTopSample(pid: 1, name: "a", bytesIn: 5000, bytesOut: 300),
                 NetTopSample(pid: 2, name: "b", bytesIn: 100, bytesOut: 900),   // went backwards
                 NetTopSample(pid: 3, name: "c", bytesIn: 9999, bytesOut: 0)]     // new: no rate yet
        let r = NetTop.rates(a, b, interval: 2)
        XCTAssertEqual(r, [AppNetRate(pid: 1, name: "a", inPerSecond: 2000, outPerSecond: 100),
                           AppNetRate(pid: 2, name: "b", inPerSecond: 0, outPerSecond: 200)])
    }

    func testMergingIntoTheProcessListAndRanking() {
        let list = [ProcessUsage(pid: 1, name: "Safari", cpu: 0.2, memory: 10, gpu: 0, power: 1, netIn: 99, netOut: 99)]
        let merged = ProcessUsage.merging(list, network: [
            AppNetRate(pid: 1, name: "Safari", inPerSecond: 2_000_000, outPerSecond: 10_000),
            AppNetRate(pid: 9, name: "nsurlsessiond", inPerSecond: 500_000, outPerSecond: 0),
            AppNetRate(pid: 10, name: "idle", inPerSecond: 10, outPerSecond: 10),
        ])
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(merged[0].netIn, 2_000_000, "old rates are replaced, not added to")
        let top = ProcessRanking.network.top(merged)
        XCTAssertEqual(top.map(\.name), ["Safari", "nsurlsessiond"], "background chatter under 100 B/s is left out")
        XCTAssertEqual(ProcessRanking.network.label(top[0]), "↓2.0 MB/s  ↑10.0 KB/s")
    }
}

final class SleepLogTests: XCTestCase {
    static let log = """
    2025-06-10 22:00:46 -0700 Assertions          \tPID 123(foo) Created PreventUserIdleSystemSleep
    2025-06-10 23:10:00 -0700 Sleep               \tEntering Sleep state due to 'Clamshell Sleep':TCPKeepAlive=active Using Batt (Charge:90%) 14 secs
    2025-06-11 01:10:35 -0700 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to smc.70070000 wifibt SMC.OutboxNotEmpty/ Using BATT (Charge:89%) 5 secs
    2025-06-11 01:10:45 -0700 Sleep               \tEntering Sleep state due to 'Maintenance Sleep':TCPKeepAlive=active Using Batt (Charge:89%) 14 secs
    2025-06-11 03:00:00 -0700 DarkWake            \tDarkWake from Deep Idle [CDN] : due to RTC/Maintenance Using BATT (Charge:88%) 30 secs
    2025-06-11 04:00:00 -0700 DarkWake            \tDarkWake from Deep Idle [CDNP] : due to wifibt ARPT/ Using BATT (Charge:88%) 6 secs
    2025-06-11 07:10:00 -0700 Wake                \tWake from Deep Idle [CDNVA] : due to UserActivity Assertion Using BATT (Charge:84%)
    2025-06-11 12:00:00 -0700 Sleep               \tEntering Sleep state due to 'Idle Sleep' Using AC (Charge:100%) 3 secs
    2025-06-11 12:05:00 -0700 Wake                \tWake from Deep Idle [CDNVA] : due to UserActivity Assertion Using AC (Charge:100%)
    2025-06-11 13:00:00 -0700 Sleep               \tEntering Sleep state due to 'Idle Sleep' Using AC (Charge:100%) 3 secs
    2025-06-11 15:00:00 -0700 Wake                \tWake from Deep Idle [CDNVA] : due to EC.LidOpen Using BATT (Charge:99%)
    """

    func testEvents() {
        let e = SleepLog.events(from: Self.log)
        XCTAssertEqual(e.count, 10, "the assertion line is skipped")
        XCTAssertEqual(e[0].kind, .sleep)
        XCTAssertEqual(e[0].charge, 90)
        XCTAssertEqual(e[0].onBattery, true)
        XCTAssertEqual(e[0].reason, "Clamshell Sleep")
        XCTAssertEqual(e[1].kind, .darkWake)
        XCTAssertEqual(e[1].reason, "smc.70070000 wifibt SMC.OutboxNotEmpty")
        XCTAssertEqual(e[5].kind, .wake)
        XCTAssertEqual(e[6].onBattery, false)
    }

    func testSessions() {
        let s = SleepLog.sessions(SleepLog.events(from: Self.log))
        XCTAssertEqual(s.count, 2, "the 5-minute nap is too short to list")
        let charger = s[0]
        XCTAssertEqual(charger.verdict, .charging, "plugged in for part of it: no drain figure")
        XCTAssertNil(charger.chargeLost)
        let night = s[1]
        XCTAssertEqual(night.duration, 8 * 3600)
        XCTAssertEqual(night.chargeLost, 6)
        XCTAssertEqual(night.drainPerHour!, 0.75, accuracy: 0.001)
        XCTAssertEqual(night.verdict, .moderate)
        XCTAssertEqual(night.darkWakes, 3)
        XCTAssertEqual(night.reasons.first?.name, "Wi-Fi or Bluetooth")
        XCTAssertEqual(night.reasons.first?.count, 2)
        XCTAssertEqual(Format.hoursMinutes(night.duration), "8 h")
        XCTAssertEqual(Format.hoursMinutes(42 * 60), "42 min")
        XCTAssertEqual(Format.hoursMinutes(7 * 3600 + 48 * 60), "7 h 48 min")
    }

    /// Every real sleep is followed by a "Wake Requests" line, which is not a wake.
    func testWakeRequestsDoNotEndASleep() {
        let log = """
        2026-12-17 23:00:00 -0500 Sleep               \tEntering Sleep state due to 'Clamshell Sleep':TCPKeepAlive=active Using Batt (Charge:80%) 415 secs
        2026-12-17 23:00:02 -0500 Wake Requests       \t[process=dasd request=SleepService deltaSecs=973 wakeAt=2026-12-17 23:16:15 info="com.apple.dasd:501"]
        2026-12-18 07:00:00 -0500 Wake                \tWake from Deep Idle [CDNVA] : due to SMC.OutboxNotEmpty lid/UserActivity Assertion Using BATT (Charge:76%)
        """
        let s = SleepLog.sessions(SleepLog.events(from: log))
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s.first?.duration, 8 * 3600)
        XCTAssertEqual(s.first?.chargeLost, 4)
    }

    func testFriendlyReasons() {
        XCTAssertEqual(SleepLog.friendlyReason("RTC/Maintenance"), "Scheduled maintenance")
        XCTAssertEqual(SleepLog.friendlyReason("SMC.OutboxNotEmpty"), "Hardware events")
        XCTAssertEqual(SleepLog.friendlyReason("UserActivity Assertion"), "You (lid, key or button)")
        XCTAssertEqual(SleepLog.friendlyReason("XHC1"), "USB devices")
        XCTAssertEqual(SleepLog.friendlyReason("Something.New stuff"), "Something.New")
        XCTAssertEqual(SleepLog.friendlyReason(""), "Other")
    }

    func testGarbageIsIgnored() {
        XCTAssertEqual(SleepLog.events(from: "Sleep\nWake now\n2025-13-99 garbage Sleep Wake"), [])
        XCTAssertEqual(SleepLog.sessions([]), [])
    }
}

final class WiFiAndCleanModeTests: XCTestCase {
    func testWiFiQuality() {
        XCTAssertEqual(WiFiQuality.rate(rssi: -45, noise: -95), .excellent)
        XCTAssertEqual(WiFiQuality.rate(rssi: -45, noise: -55), .poor, "strong signal in a noisy room")
        XCTAssertEqual(WiFiQuality.rate(rssi: -62, noise: -92), .good)
        XCTAssertEqual(WiFiQuality.rate(rssi: -72, noise: -95), .fair)
        XCTAssertEqual(WiFiQuality.rate(rssi: -85, noise: -95), .poor)
        XCTAssertEqual(WiFiQuality.rate(rssi: -50, noise: 0), .excellent, "unknown noise: signal alone")
        XCTAssertEqual(WiFiReading(rssi: -60, noise: -90, transmitRate: 866).snr, 30)
        XCTAssertEqual(WiFiQuality.band(channel: 6), .ghz2)
        XCTAssertEqual(WiFiQuality.band(channel: 149), .ghz5)
        XCTAssertEqual(WiFiQuality.band(channel: 5, isSixGHz: true), .ghz6)
        XCTAssertEqual(WiFiQuality.good.bars, 3)
    }

    func testCleanModeEndsByItself() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var c = CleanSession(startedAt: t0, duration: 30)
        c.keyDown(0, at: t0)
        XCTAssertNil(c.end(at: t0.addingTimeInterval(29)))
        XCTAssertEqual(c.remaining(at: t0.addingTimeInterval(20)), 10)
        XCTAssertEqual(c.end(at: t0.addingTimeInterval(30)), .timeUp)
        XCTAssertEqual(CleanSession(startedAt: t0, duration: 1).duration, 5, "never shorter than 5 s")
    }

    func testCleanModeUnlocksOnlyWithEscAndReturnHeld() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var c = CleanSession(startedAt: t0, duration: 60)
        c.keyDown(CleanSession.escape, at: t0)
        XCTAssertEqual(c.unlockProgress(at: t0.addingTimeInterval(2)), 0, "Esc alone does nothing")
        c.keyDown(36, at: t0.addingTimeInterval(1))
        XCTAssertEqual(c.unlockProgress(at: t0.addingTimeInterval(2.5)), 0.5, accuracy: 0.001)
        // A cloth also pressing another key breaks the hold.
        c.keyDown(12, at: t0.addingTimeInterval(2))
        XCTAssertEqual(c.unlockProgress(at: t0.addingTimeInterval(3)), 0)
        c.keyUp(12, at: t0.addingTimeInterval(3))
        XCTAssertNil(c.end(at: t0.addingTimeInterval(5.9)))
        XCTAssertEqual(c.end(at: t0.addingTimeInterval(6)), .unlocked)
        c.keyUp(36, at: t0.addingTimeInterval(6))
        XCTAssertEqual(c.unlockProgress(at: t0.addingTimeInterval(7)), 0)
        // Keypad Enter counts as Return.
        c.keyDown(76, at: t0.addingTimeInterval(8))
        XCTAssertEqual(c.end(at: t0.addingTimeInterval(11)), .unlocked)
    }
}

final class NewFeatureSettingsTests: XCTestCase {
    func testFeaturesAddedLaterAreSwitchedOnForOldSaves() throws {
        // An old save: no knownFeatures, and the person had turned Alerts off.
        var old = AppSettings()
        old.enabledFeatures = Set(FeatureID.allCases).subtracting([.alerts, .privacy])
        var obj = try JSONSerialization.jsonObject(with: old.encoded()) as! [String: Any]
        obj.removeValue(forKey: "knownFeatures")
        let loaded = AppSettings.decode(try JSONSerialization.data(withJSONObject: obj))
        XCTAssertTrue(loaded.enabledFeatures.contains(.privacy), "new feature on after upgrading")
        XCTAssertFalse(loaded.enabledFeatures.contains(.alerts), "a feature you turned off stays off")
        // Once known, turning it off sticks.
        var now = loaded
        now.enabledFeatures.remove(.privacy)
        XCTAssertFalse(AppSettings.decode(now.encoded()).enabledFeatures.contains(.privacy))
    }

    func testNewSettingsRoundTripAndClamp() throws {
        var s = AppSettings()
        s.privacyNotices = false
        s.cleanModeSeconds = 60
        let back = AppSettings.decode(s.encoded())
        XCTAssertFalse(back.privacyNotices)
        XCTAssertEqual(back.cleanModeSeconds, 60)
        var obj = try JSONSerialization.jsonObject(with: s.encoded()) as! [String: Any]
        obj["cleanModeSeconds"] = 99_999
        XCTAssertEqual(AppSettings.decode(try JSONSerialization.data(withJSONObject: obj)).cleanModeSeconds, 600)
        XCTAssertTrue(AppSettings().privacyNotices)
    }

    func testNewWidgetsNeedTheirFeature() {
        XCTAssertEqual(HomeWidget.power.feature, .system)
        XCTAssertEqual(HomeWidget.wifi.feature, .system)
        XCTAssertEqual(HomeWidget.lowPower.feature, .system)
        XCTAssertEqual(HomeWidget.cleanKeyboard.feature, .toggles)
        XCTAssertEqual(ProcessRanking.allCases.last, .network)
    }
}
