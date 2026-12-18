import AppKit
import CoreGraphics
import MantleCore
import MantleSystem

/// Asking for macOS privacy permissions, and repairing them when System Settings shows
/// Mantle switched on but macOS still refuses it.
///
/// Why that happens: macOS ties a permission to the exact signed copy of an app. Builds
/// signed ad hoc (no certificate) count as a new app after every update, while System
/// Settings keeps showing the old copy's switch as on. So the first time a build is
/// refused, Mantle shows macOS's prompt; if it's refused again, Mantle offers to clear its
/// old entry (`tccutil reset`) and ask fresh, which ties the permission to this copy.
extension AppModel {
    /// When this process started: a Screen Recording grant only counts after a relaunch.
    static let launchedAt = Date()

    /// Identifies this exact build, so an update's first refusal prompts instead of repairing.
    static var buildID: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let modified = (try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(version) (\(build)) \(Int(modified))"
    }

    private static func recordKey(_ p: Permission) -> String { "permissionAsked.\(p.rawValue)" }

    private func lastAsk(_ p: Permission) -> PermissionAsk.Record? {
        PermissionAsk.Record(string: UserDefaults.standard.string(forKey: Self.recordKey(p)))
    }

    private func noteAsked(_ p: Permission) {
        let r = PermissionAsk.Record(build: Self.buildID, askedAt: Date())
        UserDefaults.standard.set(r.string, forKey: Self.recordKey(p))
    }

    /// Shows macOS's own prompt where there is one. Automation prompts by itself on first use.
    private func requestFromSystem(_ p: Permission) {
        switch p {
        case .accessibility: AccessibilityPermission.request()
        case .screenRecording: CGRequestScreenCaptureAccess()
        case .automation: break
        }
    }

    /// A feature found `p` missing: prompt, offer a relaunch, or offer to repair.
    func askPermission(_ p: Permission, for feature: String) {
        let step = PermissionAsk.step(previous: lastAsk(p), build: Self.buildID, launchedAt: Self.launchedAt,
                                      needsRelaunch: p == .screenRecording)
        switch step {
        case .prompt:
            noteAsked(p)
            requestFromSystem(p)
            toast = "Allow Mantle in \(p.name)"
            HUDController.shared.show(HUDMessage(title: "\(feature) needs \(p.name) access",
                                                 symbol: "lock.fill", tint: .orange,
                                                 action: { p.openSettings() },
                                                 actionHint: "Click to allow Mantle in System Settings"))
        case .relaunch:
            toast = "Relaunch Mantle to use \(p.name)"
            HUDController.shared.show(HUDMessage(title: "Relaunch Mantle to use \(p.name)",
                                                 detail: "macOS applies it after a relaunch",
                                                 symbol: "arrow.clockwise", tint: .orange,
                                                 action: { [weak self] in self?.relaunch() },
                                                 actionHint: "Click to relaunch now"),
                                      for: 5)
        case .repair:
            toast = "\(feature) still can't use \(p.name)"
            HUDController.shared.show(HUDMessage(title: "\(feature) still can't use \(p.name)",
                                                 detail: "Already on in Settings? That's an old copy's switch",
                                                 symbol: "lock.trianglebadge.exclamationmark", tint: .orange,
                                                 action: { [weak self] in self?.repairPermission(p) },
                                                 actionHint: "Click to reset it and allow again"),
                                      for: 6)
        }
    }

    /// Clears Mantle's old entry for `p`, then asks fresh for this copy and opens the pane.
    func repairPermission(_ p: Permission) {
        PrivacyReset.reset(p.privacyService)
        noteAsked(p)
        if p == .automation {
            // There is no Automation prompt to show from here: macOS asks only when the
            // action that controls the other app runs again, and the pane is empty until then.
            showToast("Now try it again", detail: "macOS will ask to let Mantle control that app")
        } else {
            requestFromSystem(p)
            p.openSettings()
        }
        accessibilityGranted = AccessibilityPermission.isGranted
    }

    /// Clears every permission Mantle holds, so each feature asks again for this copy.
    func resetAllPermissions() {
        PrivacyReset.reset(.all)
        for p in [Permission.accessibility, .screenRecording, .automation] {
            UserDefaults.standard.removeObject(forKey: Self.recordKey(p))
        }
        accessibilityGranted = AccessibilityPermission.isGranted
        showToast("Mantle's permissions were reset", detail: "Each feature asks again the next time you use it")
    }

    /// Quits and opens Mantle again (Screen Recording only applies to a fresh launch).
    func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The path is an argument ($1), never part of the script text.
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$1\"", "sh", Bundle.main.bundleURL.path]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        NSApp.terminate(nil)
    }
}

extension Permission {
    var privacyService: PrivacyReset.Service {
        switch self {
        case .accessibility: return .accessibility
        case .screenRecording: return .screenCapture
        case .automation: return .appleEvents
        }
    }
}
