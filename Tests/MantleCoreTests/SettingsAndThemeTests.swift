import XCTest
@testable import MantleCore

final class ThemeTests: XCTestCase {
    func testHexParsing() {
        XCTAssertEqual(RGBA(hex: "#FF8000"), RGBA(red: 1, green: 128.0 / 255, blue: 0))
        XCTAssertEqual(RGBA(hex: "f80")?.hexString, "#FF8800")
        XCTAssertEqual(RGBA(hex: "#11223344")?.hexString, "#11223344")
        XCTAssertNil(RGBA(hex: "#12"))
        XCTAssertNil(RGBA(hex: "zzzzzz"))
    }

    func testPresetsAreValidAndUnique() {
        let names = Theme.presets.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
        for t in Theme.presets { XCTAssertEqual(t, t.sanitized(), "\(t.name) has out-of-range values") }
    }

    func testSanitizeClampsGarbage() {
        var t = Theme.standard
        t.name = "   "
        t.panelWidth = 10_000
        t.baseFontSize = .nan
        t.cardCornerRadius = -4
        t.accent = RGBA(red: 2, green: -1, blue: .infinity)
        let s = t.sanitized()
        XCTAssertEqual(s.name, "Custom")
        XCTAssertEqual(s.panelWidth, 640)
        XCTAssertEqual(s.baseFontSize, 13)
        XCTAssertEqual(s.cardCornerRadius, 0)
        XCTAssertEqual(s.accent, RGBA(red: 1, green: 0, blue: 0))
    }

    func testRoundTripAndPartialFile() throws {
        let midnight = try XCTUnwrap(Theme.preset(named: "midnight"))
        XCTAssertEqual(try ThemeFile.decode(ThemeFile.encode(midnight)), midnight)

        let partial = #"{"name":"Mine","cardCornerRadius":3,"accent":{"red":0,"green":0.5,"blue":1,"alpha":1}}"#
        let t = try ThemeFile.decode(Data(partial.utf8))
        XCTAssertEqual(t.name, "Mine")
        XCTAssertEqual(t.cardCornerRadius, 3)
        XCTAssertEqual(t.panelWidth, Theme.standard.panelWidth)
        XCTAssertEqual(t.accent?.green, 0.5)
    }

    func testInvalidFileThrows() {
        XCTAssertThrowsError(try ThemeFile.decode(Data("[]".utf8)))
    }
}

final class SettingsTests: XCTestCase {
    func testDefaultsRoundTrip() {
        let s = AppSettings()
        XCTAssertEqual(AppSettings.decode(s.encoded()), s)
    }

    func testOldOrPartialSettingsKeepDefaults() {
        let json = #"{"themeName":"Paper","clipboardMaxItems":50,"featureOrder":["clipboard","system"]}"#
        let s = AppSettings.decode(Data(json.utf8))
        XCTAssertEqual(s.themeName, "Paper")
        XCTAssertEqual(s.clipboardMaxItems, 50)
        XCTAssertEqual(Array(s.featureOrder.prefix(2)), [.clipboard, .system])
        XCTAssertEqual(Set(s.featureOrder), Set(FeatureID.allCases), "new features must be appended")
        XCTAssertEqual(s.shortcuts, DefaultShortcuts.map)
        XCTAssertEqual(s.alertRules.map(\.metric), AlertRule.defaults.map(\.metric))
        XCTAssertEqual(s.theme.name, "Paper")
    }

    func testGarbageFallsBackToDefaults() {
        XCTAssertEqual(AppSettings.decode(Data("garbage".utf8)), AppSettings())
    }

    func testClampsOutOfRangeNumbers() {
        let s = AppSettings.decode(Data(#"{"refreshInterval":0,"clipboardMaxItems":99999999,"windowGap":-3}"#.utf8))
        XCTAssertEqual(s.refreshInterval, 1)
        XCTAssertEqual(s.clipboardMaxItems, 5000)
        XCTAssertEqual(s.windowGap, 0)
    }

    func testUserShortcutOverridesSurvive() {
        var s = AppSettings()
        let key = ShortcutAction.snap(.leftHalf).storageKey
        s.shortcuts[key] = KeyCombo(keyCode: KeyCombo.Key.h, modifiers: [.command, .option])
        let back = AppSettings.decode(s.encoded())
        XCTAssertEqual(back.shortcuts[key]?.keyCode, KeyCombo.Key.h)
    }

    func testFanModeRoundTrip() {
        var s = AppSettings()
        // Saves from before moods: the Quiet preset curve comes back as the Videos mood.
        s.fanMode = .curve(.quiet)
        XCTAssertEqual(AppSettings.decode(s.encoded()).fanMode, .mood(.videos))
        s.fanMode = .mood(.aiWork)
        XCTAssertEqual(AppSettings.decode(s.encoded()).fanMode, .mood(.aiWork))
        s.fanMode = .fixed(percent: 40)
        XCTAssertEqual(AppSettings.decode(s.encoded()).fanMode, .fixed(percent: 40))
    }

    func testCustomThemeSelection() {
        var s = AppSettings()
        var t = Theme.standard
        t.name = "Louis"
        t.cardCornerRadius = 20
        s.customTheme = t
        s.themeName = "Louis"
        XCTAssertEqual(s.theme.cardCornerRadius, 20)
        s.themeName = "Graphite"
        XCTAssertEqual(s.theme.name, "Graphite")
        s.themeName = "Deleted theme"
        XCTAssertEqual(s.theme.name, "Louis")
    }

    func testDefaultShortcutsHaveNoConflictsAndAreValid() {
        XCTAssertTrue(AppSettings().conflictingShortcuts.isEmpty)
        for (key, combo) in DefaultShortcuts.map {
            XCTAssertTrue(combo.isValid, key)
            XCTAssertNotNil(ShortcutAction(storageKey: key), key)
        }
        XCTAssertEqual(DefaultShortcuts.map.count, ShortcutAction.all.count)
    }

    func testConflictDetection() {
        var s = AppSettings()
        s.shortcuts[ShortcutAction.colorPicker.storageKey] = s.shortcuts[ShortcutAction.snap(.leftHalf).storageKey]
        XCTAssertEqual(s.conflictingShortcuts.count, 1)
    }

    func testKeyComboDisplayAndCarbonFlags() {
        let c = KeyCombo(keyCode: KeyCombo.Key.left, modifiers: [.control, .option])
        XCTAssertEqual(c.displayString, "⌃⌥←")
        XCTAssertEqual(c.modifiers.carbonFlags, (1 << 12) | (1 << 11))
        XCTAssertFalse(KeyCombo(keyCode: KeyCombo.Key.a, modifiers: [.shift]).isValid)
        XCTAssertFalse(KeyCombo(keyCode: KeyCombo.Key.a, modifiers: []).isValid)
        XCTAssertEqual(KeyCombo.keyName(999), "Key 999")
    }

    func testShortcutStorageKeysRoundTrip() {
        for a in ShortcutAction.all { XCTAssertEqual(ShortcutAction(storageKey: a.storageKey), a) }
        XCTAssertNil(ShortcutAction(storageKey: "snap.nope"))
    }

    func testBrightFillsAreFlaggedForWhiteText() {
        XCTAssertTrue(RGBA(hex: "#FFFFFF")!.tooBrightForWhiteText)
        XCTAssertTrue(RGBA(hex: "#F5F0E1")!.tooBrightForWhiteText)
        XCTAssertFalse(RGBA(hex: "#1C1C1E")!.tooBrightForWhiteText)
        XCTAssertFalse(RGBA(hex: "#3A3A3C")!.tooBrightForWhiteText)
        // A faint white wash still lets the dark glass through.
        XCTAssertFalse(RGBA(red: 1, green: 1, blue: 1, alpha: 0.1).tooBrightForWhiteText)
    }
}

final class FanCurveNameTests: XCTestCase {
    func testNamesAreShortAndHuman() {
        XCTAssertEqual(FanCurve.quiet.name, "Quiet")
        XCTAssertEqual(FanCurve.balanced.name, "Balanced")
        XCTAssertEqual(FanCurve.cool.name, "Cool")
        let custom = FanCurve(points: [.init(celsius: 50, percent: 10), .init(celsius: 90, percent: 100)])
        XCTAssertEqual(custom.name, "Custom")
    }

    func testClearedShortcutStaysClearedAfterReload() {
        var s = AppSettings()
        let key = ShortcutAction.colorPicker.storageKey
        s.shortcuts[key] = nil
        let reloaded = AppSettings.decode(s.encoded())
        XCTAssertNil(reloaded.shortcuts[key])
        // Setting it again brings it back for good.
        var again = reloaded
        again.shortcuts[key] = DefaultShortcuts.map[key]
        XCTAssertEqual(AppSettings.decode(again.encoded()).shortcuts[key], DefaultShortcuts.map[key])
        // Other defaults are untouched.
        XCTAssertEqual(reloaded.shortcuts[ShortcutAction.keepAwakeToggle.storageKey], DefaultShortcuts.map[ShortcutAction.keepAwakeToggle.storageKey])
    }

    func testImportNeverRemovesPrivacyProtection() {
        var mine = AppSettings()
        mine.clipboardExcludedApps = ["com.my.secrets"]
        mine.autoClear = AutoClearPolicy(enabled: true, delay: 30)
        mine.clipboardMaxAgeDays = 7
        mine.knownFanCount = 0
        var file = AppSettings()
        file.clipboardExcludedApps = ["com.other"]
        file.autoClear.enabled = false
        file.clipboardMaxAgeDays = 0
        file.autoCheckUpdates = false
        file.privacyNotices = false
        file.enabledFeatures.remove(.privacy)
        file.knownFanCount = 2
        file.windowGap = 12
        let s = file.imported(over: mine)
        XCTAssertEqual(s.clipboardExcludedApps, ["com.my.secrets", "com.other"])
        XCTAssertEqual(s.autoClear, mine.autoClear)
        XCTAssertEqual(s.clipboardMaxAgeDays, 7)
        XCTAssertTrue(s.autoCheckUpdates); XCTAssertTrue(s.privacyNotices)
        XCTAssertTrue(s.enabledFeatures.contains(.privacy))
        XCTAssertEqual(s.knownFanCount, 0)
        XCTAssertEqual(s.windowGap, 12, "everything else comes from the file")
    }

    func testAbsurdFanPercentIsBroughtIntoRange() throws {
        var s = AppSettings()
        s.fanMode = .fixed(percent: -1e300)
        s.lastManualFans = [0: .percent(1e300)]
        let back = AppSettings.decode(s.encoded())
        XCTAssertEqual(back.fanMode, .fixed(percent: 0))
        XCTAssertEqual(back.fanMode.name, "Fixed 0%")
        XCTAssertEqual(back.lastManualFans, [0: .percent(100)])
    }
}
