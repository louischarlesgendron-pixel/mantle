import CryptoKit
import Foundation
import MantleCore
import Security

public enum FanHelperInstallResult: Equatable, Sendable {
    case done
    /// The user closed the password prompt. Not an error.
    case cancelled
    case failed(String)
}

/// Installs or removes the fan helper by running the script bundled in the app's Resources
/// through AppleScript's `do shell script ... with administrator privileges`, which shows the
/// system password prompt.
///
/// Other programs of the same user may be able to change files inside Mantle.app, so nothing
/// that runs as root is taken from there on trust: the script must match `scriptSHA256` (part
/// of this signed, already running program) and is handed over by value, and the script itself
/// checks a root-only copy of the app against `runningRequirement`.
public enum FanHelperInstaller {
    public static let scriptName = "install-fan-helper.sh"

    /// The bundled installer, if this copy of Mantle has one.
    public static var bundledScript: URL? {
        Bundle.main.url(forResource: "install-fan-helper", withExtension: "sh")
    }

    /// SHA-256 of scripts/install-fan-helper.sh. After editing the script, update this
    /// (`shasum -a 256 scripts/install-fan-helper.sh`); a test compares the two.
    public static let scriptSHA256 = "d90c7b7fd99a953fd8afc374c49502ffd33843f9d47d743109b9aab33993880c"

    /// The script's text, only if it is exactly the one this build was made with.
    static func trustedScript(_ data: Data) -> String? {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return hash == scriptSHA256 ? String(data: data, encoding: .utf8) : nil
    }

    /// A signature requirement the running Mantle itself meets, for the script to demand of
    /// the app it installs from. macOS checks it against the running process, so replacing
    /// Mantle.app on disk doesn't change the answer.
    static func runningRequirement() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        let hash = (dict[kSecCodeInfoUnique as String] as? Data)?.map { String(format: "%02x", $0) }.joined()
        let candidate = FanHelperAccess.requirement(teamID: dict[kSecCodeInfoTeamIdentifier as String] as? String)
            ?? hash.flatMap { FanHelperAccess.requirement(cdhash: $0) }
        var requirement: SecRequirement?
        guard let candidate,
              SecRequirementCreateWithString(candidate as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecCodeCheckValidity(code, [], requirement) == errSecSuccess else { return nil }
        return candidate
    }

    public static func install(appPath: String = Bundle.main.bundleURL.path,
                               done: @escaping @Sendable (FanHelperInstallResult) -> Void) {
        guard let requirement = runningRequirement() else {
            return done(.failed("Mantle's code signature is not valid. Reinstall Mantle first."))
        }
        run(arguments: [appPath, requirement], done: done)
    }

    public static func uninstall(done: @escaping @Sendable (FanHelperInstallResult) -> Void) {
        run(arguments: ["--uninstall"], done: done)
    }

    private static func run(arguments: [String], done: @escaping @Sendable (FanHelperInstallResult) -> Void) {
        guard let url = bundledScript, let data = try? Data(contentsOf: url) else {
            return done(.failed("This copy of Mantle has no installer. Build it with scripts/build-app.sh."))
        }
        guard let script = trustedScript(data) else {
            return done(.failed("The installer inside Mantle was changed. Reinstall Mantle first."))
        }
        guard let source = AppleScriptQuoting.adminInlineScript(source: script, arguments: arguments) else {
            return done(.failed("The path to Mantle has characters the installer can't handle."))
        }
        // Off the main thread: the password prompt and the install block until they finish.
        DispatchQueue.global(qos: .userInitiated).async {
            var errorInfo: NSDictionary?
            let result: FanHelperInstallResult
            if let apple = NSAppleScript(source: source) {
                _ = apple.executeAndReturnError(&errorInfo)
                if let info = errorInfo {
                    let number = (info[NSAppleScript.errorNumber] as? Int) ?? 0
                    let message = (info[NSAppleScript.errorMessage] as? String) ?? "The installer failed."
                    result = number == -128 ? .cancelled : .failed(message)
                } else {
                    result = .done
                }
            } else {
                result = .failed("Couldn't start the installer.")
            }
            DispatchQueue.main.async { done(result) }
        }
    }
}
