import SwiftUI
import MantleCore
import MantleSystem

@main
struct MantleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(model)
                .environment(\.theme, model.theme)
                .preferredColorScheme(model.theme.colorScheme)
        } label: {
            MenuBarLabel().environmentObject(model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(model)
                .environment(\.theme, model.theme)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon even when run straight from `swift run`.
        NSApp.setActivationPolicy(.accessory)
        MainActor.assumeIsolated { () -> Void in AppModel.shared.start() }
    }
}

struct MenuBarLabel: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let text = model.menuBarText
        HStack(spacing: 4) {
            Image(systemName: model.keepAwakeActive ? "cup.and.saucer.fill" : model.settings.menuBarSymbol)
            if !text.isEmpty {
                Text(text).monospacedDigit()
            }
        }
    }
}
