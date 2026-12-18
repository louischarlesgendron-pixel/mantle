import Foundation

/// Clears this app's entry from a macOS privacy list (`tccutil reset`), so the next request
/// shows a fresh prompt for the copy of Mantle that is running now. Used when System
/// Settings shows Mantle switched on but macOS still refuses it: the switch belongs to an
/// older, differently signed copy.
public enum PrivacyReset {
    /// tccutil's names for the lists Mantle uses.
    public enum Service: String, CaseIterable, Sendable {
        case accessibility = "Accessibility"
        case screenCapture = "ScreenCapture"
        case audioCapture = "AudioCapture"
        case appleEvents = "AppleEvents"
        case all = "All"
    }

    /// Returns true when tccutil reported success.
    @discardableResult
    public static func reset(_ service: Service, bundleID: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        p.arguments = ["reset", service.rawValue, bundleID]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}
