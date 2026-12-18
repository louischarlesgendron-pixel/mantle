import AppKit
import UserNotifications

/// Local notifications. Only works when running as a real .app bundle
/// (UserNotifications crashes in a bare command-line binary, so we check first).
public enum Notifier {
    public static var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    public static func requestPermission() {
        guard isAvailable else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Whether Mantle may show notifications (nil when it can't tell).
    public static func isAllowed() async -> Bool? {
        guard isAvailable else { return nil }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        switch status {
        case .authorized, .provisional: return true
        case .denied: return false
        case .notDetermined: return false
        default: return nil
        }
    }

    /// Shows macOS's prompt the first time; once the user has answered, macOS won't ask
    /// again, so this opens Mantle's page in System Settings › Notifications instead.
    public static func requestOrOpenSettings() {
        guard isAvailable else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            if settings.authorizationStatus == .notDetermined {
                requestPermission()
            } else {
                DispatchQueue.main.async { openSettings() }
            }
        }
    }

    public static func openSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        let pane = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")
            ?? URL(string: "x-apple.systempreferences:com.apple.preference.notifications")!
        NSWorkspace.shared.open(pane)
    }

    public static func send(title: String, body: String, id: String = UUID().uuidString) {
        guard isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}
