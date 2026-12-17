import SwiftUI
import AppKit
import MantleCore

/// Opens Settings in our own window. SwiftUI's SettingsLink does nothing reliable in a
/// menu-bar-only app (no Dock icon, never active), which is why the gear button was dead.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private(set) var window: NSWindow?

    func show() {
        // Close the menu bar panel first so Settings isn't hidden behind it.
        for w in NSApp.windows where w !== window && w.isVisible && w is NSPanel && w.level != .normal {
            if String(describing: type(of: w)).contains("MenuBarExtra") { w.orderOut(nil) }
        }
        NotchController.shared.close()

        if window == nil {
            let host = NSHostingController(rootView: SettingsRoot().environmentObject(AppModel.shared))
            // The window keeps its size: content changes (a theme's spacing, say) must not
            // make it jump around while you're editing.
            host.sizingOptions = []
            let w = NSWindow(contentViewController: host)
            w.title = "Mantle Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: SettingsView.sidebarWidth + SettingsView.contentWidth + LivePanelPreview.width + 1, height: 660))
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}

private struct SettingsRoot: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        HStack(spacing: 0) {
            // Settings use the system look; only the preview takes the theme.
            SettingsView()
            LivePanelPreview()
        }
        .frame(minWidth: SettingsView.sidebarWidth + SettingsView.contentWidth + LivePanelPreview.width + 1, minHeight: 620)
    }
}
