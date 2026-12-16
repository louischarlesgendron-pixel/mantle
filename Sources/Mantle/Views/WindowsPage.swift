import SwiftUI
import MantleCore
import MantleSystem

struct WindowsPage: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme

    private let groups: [(String, [SnapAction])] = [
        ("Halves", [.leftHalf, .rightHalf, .topHalf, .bottomHalf]),
        ("Quarters", [.topLeft, .topRight, .bottomLeft, .bottomRight]),
        ("Thirds", [.leftThird, .centerThird, .rightThird, .leftTwoThirds, .rightTwoThirds]),
        ("Whole", [.maximize, .almostMaximize, .center, .restore]),
        ("Displays", [.previousDisplay, .nextDisplay]),
    ]

    var body: some View {
        VStack(spacing: theme.cardSpacing) {
            if !model.accessibilityGranted {
                Card("Permission needed", symbol: "hand.raised") {
                    Text("Moving windows needs Accessibility permission.")
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Allow…") { AccessibilityPermission.request() }
                        Button("Open Settings") { AccessibilityPermission.openSettings() }
                    }
                }
            }
            ForEach(groups, id: \.0) { title, actions in
                Card(title) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                        ForEach(actions) { action in
                            TileButton(title: action.title, symbol: action.symbol) { model.snap(action) }
                                .help(shortcutHelp(action))
                        }
                    }
                }
            }
            Text("Buttons act on the window you used last. Shortcuts act on the front window.")
                .font(theme.font(0.8)).foregroundStyle(.secondary)
        }
    }

    private func shortcutHelp(_ action: SnapAction) -> String {
        guard let combo = model.settings.shortcuts[ShortcutAction.snap(action).storageKey] else { return action.title }
        return "\(action.title)  \(combo.displayString)"
    }
}
