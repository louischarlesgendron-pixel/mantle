import Foundation

/// A global keyboard shortcut. Key codes are the macOS virtual key codes
/// (kVK_* in Carbon's Events.h), stored as numbers so this stays platform-free.
public struct KeyCombo: Codable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)

        /// Carbon modifier flags for RegisterEventHotKey.
        public var carbonFlags: UInt32 {
            var f: UInt32 = 0
            if contains(.command) { f |= 1 << 8 }   // cmdKey
            if contains(.shift) { f |= 1 << 9 }     // shiftKey
            if contains(.option) { f |= 1 << 11 }   // optionKey
            if contains(.control) { f |= 1 << 12 }  // controlKey
            return f
        }
    }

    public var keyCode: UInt32
    public var modifiers: Modifiers

    public init(keyCode: UInt32, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// A shortcut without modifiers would steal normal typing.
    public var isValid: Bool { !modifiers.subtracting(.shift).isEmpty }

    public var displayString: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + KeyCombo.keyName(keyCode)
    }

    public static func keyName(_ code: UInt32) -> String {
        if let name = names[code] { return name }
        return "Key \(code)"
    }

    // Common kVK_ANSI_* and special key codes.
    public enum Key {
        public static let a: UInt32 = 0x00, s: UInt32 = 0x01, d: UInt32 = 0x02, f: UInt32 = 0x03
        public static let h: UInt32 = 0x04, g: UInt32 = 0x05, z: UInt32 = 0x06, x: UInt32 = 0x07
        public static let c: UInt32 = 0x08, v: UInt32 = 0x09, b: UInt32 = 0x0B, q: UInt32 = 0x0C
        public static let w: UInt32 = 0x0D, e: UInt32 = 0x0E, r: UInt32 = 0x0F, y: UInt32 = 0x10
        public static let t: UInt32 = 0x11, one: UInt32 = 0x12, two: UInt32 = 0x13, three: UInt32 = 0x14
        public static let four: UInt32 = 0x15, six: UInt32 = 0x16, five: UInt32 = 0x17
        public static let nine: UInt32 = 0x19, seven: UInt32 = 0x1A, eight: UInt32 = 0x1C, zero: UInt32 = 0x1D
        public static let o: UInt32 = 0x1F, u: UInt32 = 0x20, i: UInt32 = 0x22, p: UInt32 = 0x23
        public static let l: UInt32 = 0x25, j: UInt32 = 0x26, k: UInt32 = 0x28, n: UInt32 = 0x2D, m: UInt32 = 0x2E
        public static let returnKey: UInt32 = 0x24, space: UInt32 = 0x31, delete: UInt32 = 0x33, escape: UInt32 = 0x35
        public static let left: UInt32 = 0x7B, right: UInt32 = 0x7C, down: UInt32 = 0x7D, up: UInt32 = 0x7E
    }

    private static let names: [UInt32: String] = [
        0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H", 0x05: "G", 0x06: "Z", 0x07: "X",
        0x08: "C", 0x09: "V", 0x0B: "B", 0x0C: "Q", 0x0D: "W", 0x0E: "E", 0x0F: "R", 0x10: "Y",
        0x11: "T", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x16: "6", 0x17: "5", 0x19: "9",
        0x1A: "7", 0x1C: "8", 0x1D: "0", 0x1F: "O", 0x20: "U", 0x22: "I", 0x23: "P", 0x25: "L",
        0x26: "J", 0x28: "K", 0x2D: "N", 0x2E: "M",
        0x24: "↩", 0x31: "Space", 0x33: "⌫", 0x35: "⎋",
        0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
    ]
}

/// Everything that can have a global shortcut.
public enum ShortcutAction: Hashable, Codable, Sendable {
    case snap(SnapAction)
    case clipboardPanel
    case keepAwakeToggle
    case colorPicker
    case cleanClipboardURL
    case commandBar

    public var title: String {
        switch self {
        case .snap(let a): return a.title
        case .clipboardPanel: return "Show Clipboard History"
        case .keepAwakeToggle: return "Toggle Keep Awake"
        case .colorPicker: return "Pick Color"
        case .cleanClipboardURL: return "Clean Link on Clipboard"
        case .commandBar: return "Open Command Bar"
        }
    }

    /// Stable string key for settings storage.
    public var storageKey: String {
        switch self {
        case .snap(let a): return "snap." + a.rawValue
        case .clipboardPanel: return "clipboardPanel"
        case .keepAwakeToggle: return "keepAwakeToggle"
        case .colorPicker: return "colorPicker"
        case .cleanClipboardURL: return "cleanClipboardURL"
        case .commandBar: return "commandBar"
        }
    }

    public init?(storageKey: String) {
        if storageKey.hasPrefix("snap."), let a = SnapAction(rawValue: String(storageKey.dropFirst(5))) {
            self = .snap(a)
            return
        }
        switch storageKey {
        case "clipboardPanel": self = .clipboardPanel
        case "keepAwakeToggle": self = .keepAwakeToggle
        case "colorPicker": self = .colorPicker
        case "cleanClipboardURL": self = .cleanClipboardURL
        case "commandBar": self = .commandBar
        default: return nil
        }
    }

    public static var all: [ShortcutAction] {
        SnapAction.allCases.map { .snap($0) } + [.clipboardPanel, .keepAwakeToggle, .colorPicker, .cleanClipboardURL, .commandBar]
    }
}

public enum DefaultShortcuts {
    private static let co: KeyCombo.Modifiers = [.control, .option]
    private static let cos: KeyCombo.Modifiers = [.control, .option, .shift]
    private static let coc: KeyCombo.Modifiers = [.control, .option, .command]
    typealias K = KeyCombo.Key

    /// Defaults avoid ⌘-only combos that apps already use.
    public static let map: [String: KeyCombo] = {
        let m: [ShortcutAction: KeyCombo] = [
            .snap(.leftHalf): KeyCombo(keyCode: K.left, modifiers: co),
            .snap(.rightHalf): KeyCombo(keyCode: K.right, modifiers: co),
            .snap(.topHalf): KeyCombo(keyCode: K.up, modifiers: co),
            .snap(.bottomHalf): KeyCombo(keyCode: K.down, modifiers: co),
            .snap(.topLeft): KeyCombo(keyCode: K.u, modifiers: co),
            .snap(.topRight): KeyCombo(keyCode: K.i, modifiers: co),
            .snap(.bottomLeft): KeyCombo(keyCode: K.j, modifiers: co),
            .snap(.bottomRight): KeyCombo(keyCode: K.k, modifiers: co),
            .snap(.leftThird): KeyCombo(keyCode: K.d, modifiers: co),
            .snap(.centerThird): KeyCombo(keyCode: K.f, modifiers: co),
            .snap(.rightThird): KeyCombo(keyCode: K.g, modifiers: co),
            .snap(.leftTwoThirds): KeyCombo(keyCode: K.e, modifiers: co),
            .snap(.rightTwoThirds): KeyCombo(keyCode: K.t, modifiers: co),
            .snap(.maximize): KeyCombo(keyCode: K.returnKey, modifiers: co),
            .snap(.almostMaximize): KeyCombo(keyCode: K.returnKey, modifiers: cos),
            .snap(.center): KeyCombo(keyCode: K.c, modifiers: co),
            .snap(.nextDisplay): KeyCombo(keyCode: K.right, modifiers: coc),
            .snap(.previousDisplay): KeyCombo(keyCode: K.left, modifiers: coc),
            .snap(.restore): KeyCombo(keyCode: K.delete, modifiers: co),
            .clipboardPanel: KeyCombo(keyCode: K.v, modifiers: co),
            .keepAwakeToggle: KeyCombo(keyCode: K.a, modifiers: cos),
            .colorPicker: KeyCombo(keyCode: K.p, modifiers: cos),
            .cleanClipboardURL: KeyCombo(keyCode: K.l, modifiers: cos),
            // ⌃⌥Space alone switches input sources on many Macs, so Shift is added.
            .commandBar: KeyCombo(keyCode: K.space, modifiers: cos),
        ]
        return Dictionary(uniqueKeysWithValues: m.map { ($0.key.storageKey, $0.value) })
    }()
}
