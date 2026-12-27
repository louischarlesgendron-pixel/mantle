import XCTest
@testable import MantleCore

final class UpdateTests: XCTestCase {
    func testParsesVersions() {
        XCTAssertEqual(AppVersion("1.2.3")?.numbers, [1, 2, 3])
        XCTAssertEqual(AppVersion("v1.2.3")?.numbers, [1, 2, 3])
        XCTAssertEqual(AppVersion(" V2.0 ")?.numbers, [2, 0])
        XCTAssertEqual(AppVersion("1.2.3-beta.1")?.preRelease, ["beta", "1"])
        XCTAssertEqual(AppVersion("1.2.3+build5")?.description, "1.2.3")
        for bad in ["", "v", "abc", "1..2", "1.x", "1.2.3-", "1.2.3.4.5", "١.٢"] {
            XCTAssertNil(AppVersion(bad), bad)
        }
    }

    func testOrdering() {
        XCTAssertLessThan(AppVersion("1.2.3")!, AppVersion("1.2.4")!)
        XCTAssertLessThan(AppVersion("1.9.0")!, AppVersion("1.10.0")!)
        XCTAssertLessThan(AppVersion("1.9")!, AppVersion("2")!)
        XCTAssertEqual(AppVersion("1.2")!, AppVersion("v1.2.0")!)
        XCTAssertEqual(AppVersion("1.2")!.hashValue, AppVersion("1.2.0")!.hashValue)
    }

    func testPreReleaseOrdering() {
        XCTAssertLessThan(AppVersion("1.0.0-beta")!, AppVersion("1.0.0")!)
        XCTAssertLessThan(AppVersion("1.0.0-alpha")!, AppVersion("1.0.0-beta")!)
        XCTAssertLessThan(AppVersion("1.0.0-beta.2")!, AppVersion("1.0.0-beta.11")!)
        XCTAssertLessThan(AppVersion("1.0.0-beta")!, AppVersion("1.0.0-beta.1")!)
        XCTAssertLessThan(AppVersion("0.9.9")!, AppVersion("1.0.0-alpha")!)
    }

    static let json = """
    {
      "url": "https://api.github.com/repos/louischarlesgendron-pixel/mantle/releases/1",
      "html_url": "https://github.com/louischarlesgendron-pixel/mantle/releases/tag/v1.4.0",
      "id": 1, "tag_name": "v1.4.0", "name": "Mantle 1.4.0",
      "draft": false, "prerelease": false,
      "author": {"login": "someone", "id": 7},
      "body": "## Changes\\n- Fan page\\n- Updater",
      "assets": [
        {"name": "Mantle.zip.sha256", "size": 65, "content_type": "text/plain",
         "browser_download_url": "https://github.com/louischarlesgendron-pixel/mantle/releases/download/v1.4.0/Mantle.zip.sha256"},
        {"name": "Mantle.zip", "size": 4123456, "content_type": "application/zip",
         "browser_download_url": "https://github.com/louischarlesgendron-pixel/mantle/releases/download/v1.4.0/Mantle.zip"}
      ]
    }
    """

    func testDecodesRelease() throws {
        let r = try JSONDecoder().decode(ReleaseInfo.self, from: Data(Self.json.utf8))
        XCTAssertEqual(r.tagName, "v1.4.0")
        XCTAssertEqual(r.version, AppVersion("1.4.0"))
        XCTAssertEqual(r.zipAsset?.size, 4123456)
        XCTAssertEqual(r.zipAsset?.browserDownloadURL.lastPathComponent, "Mantle.zip")
        XCTAssertEqual(r.checksumAsset?.name, "Mantle.zip.sha256")
        XCTAssertTrue(r.body.contains("Updater"))
        XCTAssertTrue(r.isInstallable)
    }

    func testNotInstallableCases() throws {
        let d = Data(Self.json.utf8)
        var r = try JSONDecoder().decode(ReleaseInfo.self, from: d)
        r.draft = true; XCTAssertFalse(r.isInstallable)
        r.draft = false; r.prerelease = true; XCTAssertFalse(r.isInstallable)
        r.prerelease = false; r.assets.removeAll { $0.name == "Mantle.zip.sha256" }; XCTAssertFalse(r.isInstallable)
    }

    func testNullBodyAndMissingAssets() throws {
        let j = #"{"tag_name":"v2.0.0","html_url":"https://github.com/x/y/releases/tag/v2.0.0","body":null}"#
        let r = try JSONDecoder().decode(ReleaseInfo.self, from: Data(j.utf8))
        XCTAssertEqual(r.body, "")
        XCTAssertTrue(r.assets.isEmpty)
        XCTAssertFalse(r.isInstallable)
    }

    func testChecksumParsing() {
        let h = String(repeating: "ab", count: 32)
        XCTAssertEqual(ReleaseInfo.parseChecksum(h + "\n"), h)
        XCTAssertEqual(ReleaseInfo.parseChecksum(h.uppercased() + "  Mantle.zip\n"), h)
        XCTAssertNil(ReleaseInfo.parseChecksum("deadbeef"))
        XCTAssertNil(ReleaseInfo.parseChecksum(""))
        XCTAssertNil(ReleaseInfo.parseChecksum(String(repeating: "zz", count: 32)))
    }

    func testCheckPolicy() {
        let p = UpdateCheckPolicy()
        let now = Date()
        XCTAssertTrue(p.shouldCheck(enabled: true, lastCheck: nil, now: now))
        XCTAssertFalse(p.shouldCheck(enabled: false, lastCheck: nil, now: now))
        XCTAssertFalse(p.shouldCheck(enabled: true, lastCheck: now.addingTimeInterval(-3600), now: now))
        XCTAssertTrue(p.shouldCheck(enabled: true, lastCheck: now.addingTimeInterval(-24 * 3600), now: now))
        XCTAssertTrue(p.shouldCheck(enabled: true, lastCheck: now.addingTimeInterval(3600), now: now))
    }

    func testShouldOffer() {
        let cur = AppVersion("1.0.0")!, new = AppVersion("1.1.0")!
        XCTAssertTrue(UpdateCheckPolicy.shouldOffer(latest: new, current: cur, skipped: nil))
        XCTAssertFalse(UpdateCheckPolicy.shouldOffer(latest: cur, current: cur, skipped: nil))
        XCTAssertFalse(UpdateCheckPolicy.shouldOffer(latest: new, current: cur, skipped: "v1.1.0"))
        XCTAssertTrue(UpdateCheckPolicy.shouldOffer(latest: AppVersion("1.2.0")!, current: cur, skipped: "1.1.0"))
    }

    func testTrustRequirement() {
        XCTAssertEqual(UpdateTrust.requirement(teamID: "ABCDE12345"),
                       "anchor apple generic and certificate leaf[subject.OU] = \"ABCDE12345\"")
        XCTAssertNil(UpdateTrust.requirement(teamID: ""))
        XCTAssertNil(UpdateTrust.requirement(teamID: "abcde12345"))
        XCTAssertNil(UpdateTrust.requirement(teamID: "ABC\" or true"))
    }

    func testSettingsDefaultsAndOldSaves() throws {
        let s = AppSettings()
        XCTAssertTrue(s.autoCheckUpdates)
        XCTAssertNil(s.lastUpdateCheck); XCTAssertNil(s.skippedVersion)
        let old = AppSettings.decode(Data("{\"themeName\":\"Standard\"}".utf8))
        XCTAssertTrue(old.autoCheckUpdates)
        var t = AppSettings()
        t.autoCheckUpdates = false; t.skippedVersion = "1.2.0"; t.lastUpdateCheck = Date(timeIntervalSince1970: 1_000_000)
        let back = AppSettings.decode(t.encoded())
        XCTAssertFalse(back.autoCheckUpdates)
        XCTAssertEqual(back.skippedVersion, "1.2.0")
        XCTAssertEqual(back.lastUpdateCheck, t.lastUpdateCheck)
    }

    func testOfficialRequirementMatchesInstallScript() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .resolvingSymlinksInPath()
        XCTAssertEqual(UpdateTrust.officialRequirement, FanHelperAccess.requirement(teamID: UpdateTrust.officialTeamID))
        let script = try String(contentsOf: root.appendingPathComponent("scripts/install.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("\nTEAM=\"\(UpdateTrust.officialTeamID)\"\n"))
    }
}
