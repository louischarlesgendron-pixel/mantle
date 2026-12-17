import Foundation
import MantleCore

public enum FanHelperInstallResult: Equatable, Sendable {
    case done
    /// The user closed the password prompt. Not an error.
    case cancelled
    case failed(String)
}

/// Installs or removes the fan helper by running the script bundled in the app's Resources
/// through AppleScript's `do shell script ... with administrator privileges`, which shows the
/// system password prompt. Needs no entitlements, so it works under the hardened runtime.
public enum FanHelperInstaller {
    public static let scriptName = "install-fan-helper.sh"

    /// The bundled installer, if this copy of Mantle has one.
    public static var bundledScript: URL? {
        Bundle.main.url(forResource: "install-fan-helper", withExtension: "sh")
    }

    public static func install(appPath: String = Bundle.main.bundleURL.path,
                               done: @escaping @Sendable (FanHelperInstallResult) -> Void) {
        run(arguments: [appPath], done: done)
    }

    public static func uninstall(done: @escaping @Sendable (FanHelperInstallResult) -> Void) {
        run(arguments: ["--uninstall"], done: done)
    }

    private static func run(arguments: [String], done: @escaping @Sendable (FanHelperInstallResult) -> Void) {
        guard let script = bundledScript?.path else {
            return done(.failed("This copy of Mantle has no installer. Build it with scripts/build-app.sh."))
        }
        guard let source = AppleScriptQuoting.adminShellScript(script: script, arguments: arguments) else {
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
