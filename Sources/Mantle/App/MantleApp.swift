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
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon even when run straight from `swift run`.
        NSApp.setActivationPolicy(.accessory)
        MainActor.assumeIsolated { () -> Void in
            AppModel.shared.start()
            let args = ProcessInfo.processInfo.arguments
            NotchController.shared.allowWithoutNotch = args.contains("--notch-anywhere")
            NotchController.shared.start()
            PrivacyController.shared.start()
            HoldToEdit.shared.install()
            DebugHooks.installIfEnabled()
            // Used by CI and on-Mac checks to prove these windows really open.
            if let i = args.firstIndex(of: "--render-previews"), i + 1 < args.count {
                PreviewRenderer.run(to: args[i + 1])
                return
            }
            if args.contains("--open-settings") { SettingsWindowController.shared.show() }
            if args.contains("--open-notch") {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(500))
                    NotchController.shared.open(pinned: true)
                }
            }
        }
    }
}

struct MenuBarLabel: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let text = model.menuBarText
        HStack(spacing: 4) {
            // A typo'd or half-typed symbol name drew nothing, and the menu bar item vanished.
            Image(systemName: model.keepAwakeActive ? "cup.and.saucer.fill"
                  : (NSImage(systemSymbolName: model.settings.menuBarSymbol, accessibilityDescription: nil) != nil
                     ? model.settings.menuBarSymbol : "square.grid.2x2"))
            if !text.isEmpty {
                Text(text).monospacedDigit()
            }
        }
    }
}
