import AppKit
import MantleCore

public struct ActionError: Error, CustomStringConvertible {
    /// Which macOS permission is missing, when that's why it failed.
    public enum Missing: Sendable { case automation, accessibility }
    public let message: String
    public var missing: Missing? = nil
    public var description: String { message }
}

/// Runs QuickAction commands and reads the current state of toggles.
public enum ActionRunner {
    public static func isOn(_ action: QuickAction) -> Bool {
        switch action {
        case .toggleDarkMode:
            return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        case .toggleDesktopIcons:
            // Finder's default is "show icons".
            return finderBool("CreateDesktop") ?? true
        case .toggleHiddenFiles:
            return finderBool("AppleShowAllFiles") ?? false
        default:
            return false
        }
    }

    private static func finderBool(_ key: String) -> Bool? {
        CFPreferencesAppSynchronize("com.apple.finder" as CFString)
        let value = CFPreferencesCopyAppValue(key as CFString, "com.apple.finder" as CFString)
        if let n = value as? NSNumber { return n.boolValue }
        if let s = value as? String { return ["1", "true", "yes"].contains(s.lowercased()) }
        return nil
    }

    public static func run(_ action: QuickAction) throws {
        try run(action.command(currentlyOn: isOn(action)))
    }

    public static func run(_ command: QuickAction.Command) throws {
        switch command {
        case .appleScript(let source):
            try runAppleScript(source)
        case .process(let path, let args):
            try runProcess(path, args)
        case .processChain(let steps):
            for step in steps { try runProcess(step.path, step.arguments) }
        }
    }

    public static func runAppleScript(_ source: String) throws {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { throw ActionError(message: "Invalid script.") }
        script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            let text = (error[NSAppleScript.errorMessage] as? String) ?? "AppleScript error \(code)."
            // -1743: not allowed to control that app (Automation).
            if code == -1743 {
                throw ActionError(message: "macOS blocked this. Allow Mantle under System Settings > Privacy & Security > Automation.",
                                  missing: .automation)
            }
            // 1002 / "not allowed to send keystrokes": System Events needs Accessibility.
            if code == 1002 || text.lowercased().contains("send keystrokes") || text.lowercased().contains("assistive access") {
                throw ActionError(message: text, missing: .accessibility)
            }
            throw ActionError(message: text)
        }
    }

    /// Runs a command and waits for it. Arguments are passed directly, never through a shell.
    @discardableResult
    public static func runProcess(_ path: String, _ arguments: [String], timeout: TimeInterval = 10) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = out
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { usleep(20_000) }
        if process.isRunning { process.terminate(); throw ActionError(message: "\(path) timed out.") }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self)
        // killall exits 1 when nothing matched, which is fine for "restart Finder".
        if process.terminationStatus != 0 && !(path.hasSuffix("killall") && process.terminationStatus == 1) {
            throw ActionError(message: text.isEmpty ? "\(path) failed (\(process.terminationStatus))." : text)
        }
        return text
    }
}

public enum RunningApps {
    @MainActor
    public static func list() -> [RunningAppInfo] {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated }
            .map { RunningAppInfo(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier,
                                  name: $0.localizedName ?? $0.bundleIdentifier ?? "App",
                                  isFrontmost: $0.processIdentifier == front) }
    }

    @MainActor
    public static func icon(pid: Int32) -> NSImage? {
        NSRunningApplication(processIdentifier: pid)?.icon
    }

    /// Polite quit (apps can still ask to save). Returns how many accepted.
    @MainActor
    @discardableResult
    public static func quit(_ apps: [RunningAppInfo]) -> Int {
        apps.reduce(0) { n, app in
            (NSRunningApplication(processIdentifier: app.pid)?.terminate() ?? false) ? n + 1 : n
        }
    }
}
