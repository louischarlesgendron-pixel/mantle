import XCTest
import Security
import MantleCore
@testable import MantleSystem

final class InstallTrustTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Fails after editing the script: put its new `shasum -a 256` in FanHelperInstaller.scriptSHA256.
    func testInstallerScriptMatchesItsHash() throws {
        var data = try Data(contentsOf: root.appendingPathComponent("scripts/install-fan-helper.sh"))
        XCTAssertNotNil(FanHelperInstaller.trustedScript(data))
        data.append(0x20)
        XCTAssertNil(FanHelperInstaller.trustedScript(data), "any change is refused")
    }

    func testAdminCommandsCompileAndTheInlineScriptRuns() throws {
        let script = "printf '%s|' \"$@\"; echo 'it'\\''s \"fine\" $HOME' # comment\n"
        let args = ["/A b/Man'tle.app", UpdateTrust.officialRequirement]
        let admin = try XCTUnwrap(AppleScriptQuoting.adminInlineScript(source: script, arguments: args))
        // The same command without the password prompt.
        let plain = admin.replacingOccurrences(of: " with administrator privileges", with: "")
        var error: NSDictionary?
        let out = NSAppleScript(source: plain)?.executeAndReturnError(&error)
        XCTAssertNil(error)
        XCTAssertEqual(out?.stringValue, "/A b/Man'tle.app|\(UpdateTrust.officialRequirement)|it's \"fine\" $HOME")
        let swap = try XCTUnwrap(AppleScriptQuoting.adminInlineScript(source: UpdateTrust.privilegedSwapScript, arguments: ["a", "b", "c"]))
        XCTAssertTrue(NSAppleScript(source: swap)?.compileAndReturnError(&error) ?? false)
    }

    func testOfficialRequirementParses() {
        var r: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(UpdateTrust.officialRequirement as CFString, [], &r), errSecSuccess)
    }

    /// The test runner is a signed program that isn't Mantle, so it must be refused.
    func testUpdateRejectsAnotherSigner() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mantle-fake-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = dir.appendingPathComponent("Mantle.app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: macOS.appendingPathComponent("Mantle").path)
        let plist: [String: Any] = ["CFBundleIdentifier": Updater.bundleID, "CFBundleExecutable": "Mantle",
                                    "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "99.0.0"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["--force", "--sign", "-", app.path]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        XCTAssertThrowsError(try Updater.validate(app: app, newerThan: AppVersion("1.0.0"), expecting: AppVersion("99.0.0")!)) { error in
            guard case UpdateError.signature = error else { return XCTFail("\(error)") }
        }
    }
}
