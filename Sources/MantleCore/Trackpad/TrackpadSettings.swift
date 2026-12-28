import Foundation

/// The side of the trackpad a control sits on.
public enum PadEdge: String, Codable, CaseIterable, Sendable, Identifiable {
    case left, right, top, bottom
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized + " edge" }
    /// Slides along the left and right edges go up and down.
    public var isVertical: Bool { self == .left || self == .right }
}

/// What sliding along an edge changes.
public enum PadSlide: String, Codable, CaseIterable, Sendable, Identifiable {
    case volume, brightness, media
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .volume: return "Volume"
        case .brightness: return "Screen Brightness"
        case .media: return "Move Through Song"
        }
    }
    public var symbol: String {
        switch self {
        case .volume: return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .media: return "waveform"
        }
    }
}

/// What tapping a button does. A fixed list plus "open this app": there is deliberately no
/// way to store a shell command, a script, a file or a web address here, because settings
/// files get shared between people.
public enum PadTap: Hashable, Sendable {
    case none
    case app(bundleID: String)
    case playPause, nextTrack, previousTrack, mute
    case screenshot, copyText, pickColor
    case keepAwake, darkMode, lockScreen, sleepDisplay
    case mantle, commandBar, clipboard

    /// Everything but `.app`, which needs a chosen app.
    public static let simple: [PadTap] = [.none, .playPause, .previousTrack, .nextTrack, .mute, .screenshot, .copyText,
                                          .pickColor, .keepAwake, .darkMode, .lockScreen, .sleepDisplay,
                                          .mantle, .commandBar, .clipboard]

    public var title: String {
        switch self {
        case .none: return "Nothing"
        case .app: return "Open App"
        case .playPause: return "Play or Pause"
        case .nextTrack: return "Next Track"
        case .previousTrack: return "Previous Track"
        case .mute: return "Mute Sound"
        case .screenshot: return "Screenshot"
        case .copyText: return "Copy Text from Screen"
        case .pickColor: return "Pick Color"
        case .keepAwake: return "Keep Awake"
        case .darkMode: return "Dark Mode"
        case .lockScreen: return "Lock Screen"
        case .sleepDisplay: return "Sleep Display"
        case .mantle: return "Open Mantle"
        case .commandBar: return "Command Bar"
        case .clipboard: return "Clipboard Picker"
        }
    }

    public var symbol: String {
        switch self {
        case .none: return "circle.dashed"
        case .app: return "app"
        case .playPause: return "playpause.fill"
        case .nextTrack: return "forward.fill"
        case .previousTrack: return "backward.fill"
        case .mute: return "speaker.slash.fill"
        case .screenshot: return "camera.viewfinder"
        case .copyText: return "text.viewfinder"
        case .pickColor: return "eyedropper"
        case .keepAwake: return "cup.and.saucer.fill"
        case .darkMode: return "circle.lefthalf.filled"
        case .lockScreen: return "lock.fill"
        case .sleepDisplay: return "moon.fill"
        case .mantle: return "square.grid.2x2.fill"
        case .commandBar: return "command"
        case .clipboard: return "doc.on.clipboard"
        }
    }

    /// Letters, digits, dots, dashes and underscores only: an app's identifier, never a path or address.
    static func isValidBundleID(_ s: String) -> Bool {
        !s.isEmpty && s.utf8.count <= 155 && !s.hasPrefix(".") && !s.hasPrefix("-")
            && s.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0) }
    }
}

extension PadTap: Codable {
    private var name: String {
        if case .app(let id) = self { return "app:" + id }
        return String(describing: self)
    }

    /// nil for anything that isn't on the list.
    init?(name: String) {
        if name.hasPrefix("app:") {
            let id = String(name.dropFirst(4))
            guard Self.isValidBundleID(id) else { return nil }
            self = .app(bundleID: id)
        } else if let known = Self.simple.first(where: { $0.name == name }) {
            self = known
        } else { return nil }
    }

    public init(from decoder: Decoder) throws {
        // Unknown actions (a newer version's, or a tampered file) do nothing.
        self = PadTap(name: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .none
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(name)
    }
}

/// One edge: a slider, a row of buttons, or nothing.
public struct PadEdgeConfig: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case off, slide, buttons }
    public static let buttonRange = 1...4

    public var kind: Kind
    public var slide: PadSlide
    public var buttons: [PadTap]

    public init(kind: Kind, slide: PadSlide = .volume, buttons: [PadTap] = [.none, .none, .none, .none]) {
        self.kind = kind; self.slide = slide; self.buttons = buttons
        fixCount()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decode(Kind.self, forKey: .kind)) ?? .off
        slide = (try? c.decode(PadSlide.self, forKey: .slide)) ?? .volume
        buttons = (try? c.decode([PadTap].self, forKey: .buttons)) ?? []
        fixCount()
    }

    private mutating func fixCount() {
        if buttons.isEmpty { buttons = [.none, .none, .none, .none] }
        buttons = Array(buttons.prefix(Self.buttonRange.upperBound))
    }

    public mutating func setButtonCount(_ n: Int) {
        let n = min(max(n, Self.buttonRange.lowerBound), Self.buttonRange.upperBound)
        buttons = Array((buttons + Array(repeating: PadTap.none, count: n)).prefix(n))
    }
}

/// The key that turns the trackpad into controls while it's held.
public enum PadHoldKey: String, Codable, CaseIterable, Sendable, Identifiable {
    case fn, rightCommand, rightOption, command, option, control
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fn: return "Fn (🌐)"
        case .rightCommand: return "Right Command ⌘"
        case .rightOption: return "Right Option ⌥"
        case .command: return "Command ⌘"
        case .option: return "Option ⌥"
        case .control: return "Control ⌃"
        }
    }

    // CGEventFlags bits, plus the per-side bits from IOKit's IOLLEvent.h.
    static let shift: UInt64 = 0x20000, ctrl: UInt64 = 0x40000, opt: UInt64 = 0x80000, cmd: UInt64 = 0x100000, fnBit: UInt64 = 0x800000
    static let all = shift | ctrl | opt | cmd | fnBit
    static let leftCmd: UInt64 = 0x8, rightCmd: UInt64 = 0x10, leftOpt: UInt64 = 0x20, rightOpt: UInt64 = 0x40

    /// Held on its own: with any other modifier it's a shortcut, not this.
    public func isHeld(flags: UInt64) -> Bool {
        let mods = flags & Self.all
        switch self {
        case .fn: return mods == Self.fnBit
        case .command: return mods == Self.cmd
        case .option: return mods == Self.opt
        case .control: return mods == Self.ctrl
        case .rightCommand: return mods == Self.cmd && flags & Self.rightCmd != 0 && flags & Self.leftCmd == 0
        case .rightOption: return mods == Self.opt && flags & Self.rightOpt != 0 && flags & Self.leftOpt == 0
        }
    }

    /// How long the key must be held alone first. Longer for keys used in everyday shortcuts.
    public var delay: Double { self == .fn ? 0.15 : 0.3 }
}

public struct TrackpadSettings: Codable, Equatable, Sendable {
    /// Off until the person turns it on: it needs Accessibility and changes what a key does.
    public var enabled = false
    public var holdKey: PadHoldKey = .fn
    public var showMap = true
    public var haptics = true
    public var left = PadEdgeConfig(kind: .slide, slide: .brightness)
    public var right = PadEdgeConfig(kind: .slide, slide: .volume)
    public var top = PadEdgeConfig(kind: .buttons, buttons: [.mantle, .playPause, .screenshot, .keepAwake])
    public var bottom = PadEdgeConfig(kind: .slide, slide: .media)

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TrackpadSettings()
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? d.enabled
        holdKey = (try? c.decode(PadHoldKey.self, forKey: .holdKey)) ?? d.holdKey
        showMap = (try? c.decode(Bool.self, forKey: .showMap)) ?? d.showMap
        haptics = (try? c.decode(Bool.self, forKey: .haptics)) ?? d.haptics
        left = (try? c.decode(PadEdgeConfig.self, forKey: .left)) ?? d.left
        right = (try? c.decode(PadEdgeConfig.self, forKey: .right)) ?? d.right
        top = (try? c.decode(PadEdgeConfig.self, forKey: .top)) ?? d.top
        bottom = (try? c.decode(PadEdgeConfig.self, forKey: .bottom)) ?? d.bottom
    }

    public subscript(edge: PadEdge) -> PadEdgeConfig {
        get {
            switch edge { case .left: return left; case .right: return right; case .top: return top; case .bottom: return bottom }
        }
        set {
            switch edge { case .left: left = newValue; case .right: right = newValue; case .top: top = newValue; case .bottom: bottom = newValue }
        }
    }

    /// Apps some button opens.
    public var apps: Set<String> {
        Set(PadEdge.allCases.flatMap { self[$0].buttons }.compactMap { if case .app(let id) = $0 { return id } else { return nil } })
    }

    /// A settings file from someone else can bring a layout, but can't switch the feature or
    /// its map on or off, or make a button open an app this person never picked themselves.
    public func imported(over current: TrackpadSettings) -> TrackpadSettings {
        var s = self
        s.enabled = current.enabled
        s.holdKey = current.holdKey
        s.showMap = current.showMap
        let allowed = current.apps
        for edge in PadEdge.allCases {
            s[edge].buttons = s[edge].buttons.map {
                if case .app(let id) = $0, !allowed.contains(id) { return .none }
                return $0
            }
        }
        return s
    }
}
