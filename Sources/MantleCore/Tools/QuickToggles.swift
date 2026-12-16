import Foundation

/// One-tap system actions. The commands live here (plain data) so they can be
/// reviewed and tested; MantleSystem runs them.
public enum QuickAction: String, CaseIterable, Codable, Sendable, Identifiable {
    case toggleDarkMode, toggleDesktopIcons, lockScreen, sleepDisplay, emptyTrash, toggleHiddenFiles

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .toggleDarkMode: return "Dark Mode"
        case .toggleDesktopIcons: return "Desktop Icons"
        case .lockScreen: return "Lock Screen"
        case .sleepDisplay: return "Sleep Display"
        case .emptyTrash: return "Empty Trash"
        case .toggleHiddenFiles: return "Hidden Files"
        }
    }

    public var symbol: String {
        switch self {
        case .toggleDarkMode: return "circle.lefthalf.filled"
        case .toggleDesktopIcons: return "menubar.dock.rectangle"
        case .lockScreen: return "lock.fill"
        case .sleepDisplay: return "moon.fill"
        case .emptyTrash: return "trash.fill"
        case .toggleHiddenFiles: return "eye"
        }
    }

    /// Destructive actions get a confirmation first.
    public var needsConfirmation: Bool { self == .emptyTrash }

    public enum Command: Equatable, Sendable {
        case appleScript(String)
        case process(path: String, arguments: [String])
        case processChain([(path: String, arguments: [String])])

        public static func == (a: Command, b: Command) -> Bool {
            switch (a, b) {
            case let (.appleScript(x), .appleScript(y)): return x == y
            case let (.process(p1, a1), .process(p2, a2)): return p1 == p2 && a1 == a2
            case let (.processChain(x), .processChain(y)):
                return x.count == y.count && zip(x, y).allSatisfy { $0.path == $1.path && $0.arguments == $1.arguments }
            default: return false
            }
        }
    }

    /// `currentlyOn` is the current state for toggles (read by the caller).
    public func command(currentlyOn: Bool) -> Command {
        switch self {
        case .toggleDarkMode:
            return .appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to \(currentlyOn ? "false" : "true")")
        case .toggleDesktopIcons:
            return .processChain([
                ("/usr/bin/defaults", ["write", "com.apple.finder", "CreateDesktop", "-bool", currentlyOn ? "false" : "true"]),
                ("/usr/bin/killall", ["Finder"]),
            ])
        case .toggleHiddenFiles:
            return .processChain([
                ("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", currentlyOn ? "false" : "true"]),
                ("/usr/bin/killall", ["Finder"]),
            ])
        case .lockScreen:
            // ⌃⌘Q is the system Lock Screen shortcut. Needs Accessibility for System Events.
            return .appleScript("tell application \"System Events\" to keystroke \"q\" using {control down, command down}")
        case .sleepDisplay:
            return .process(path: "/usr/bin/pmset", arguments: ["displaysleepnow"])
        case .emptyTrash:
            return .appleScript("tell application \"Finder\" to empty trash")
        }
    }

    public var isToggle: Bool {
        switch self {
        case .toggleDarkMode, .toggleDesktopIcons, .toggleHiddenFiles: return true
        default: return false
        }
    }
}
