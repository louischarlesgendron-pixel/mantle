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
    case volume, brightness, fans, media, timer, tabs, timeline
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .volume: return "Volume"
        case .brightness: return "Screen Brightness"
        case .fans: return "Fan Speed"
        case .media: return "Move Through Song"
        case .timer: return "Timer"
        case .tabs: return "Switch Tabs"
        case .timeline: return "Move Through Video"
        }
    }
    public var symbol: String {
        switch self {
        case .volume: return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .fans: return "fan"
        case .media: return "waveform"
        case .timer: return "timer"
        case .tabs: return "square.on.square"
        case .timeline: return "timeline.selection"
        }
    }
    /// These send a key for every bit of movement, instead of having a level.
    public var stepSize: Double? {
        switch self {
        case .tabs: return 0.07
        case .timeline: return 0.012
        default: return nil
        }
    }
}

/// What tapping a button does. Fixed lists plus "open this app": there is deliberately no
/// way to store a shell command, a script, a file or a web address here, because settings
/// files get shared between people.
public enum PadTap: Hashable, Sendable {
    case none
    case app(bundleID: String)
    case playPause, nextTrack, previousTrack, mute
    case screenshot, copyText, pickColor
    case keepAwake, darkMode, lockScreen, sleepDisplay
    case mantle, commandBar, clipboard
    case tool(PadTool)
    case key(PadKey)

    /// Everything on its own: not an app, a tool or a shortcut.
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
        case .tool(let t): return t.title
        case .key(let k): return k.title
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
        case .tool(let t): return t.symbol
        case .key(let k): return k.symbol
        }
    }

    /// Letters, digits, dots, dashes and underscores only: an app's identifier, never a path or address.
    public static func isValidBundleID(_ s: String) -> Bool {
        !s.isEmpty && s.utf8.count <= 155 && !s.hasPrefix(".") && !s.hasPrefix("-")
            && s.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0) }
    }
}

extension PadTap: Codable {
    private var name: String {
        switch self {
        case .app(let id): return "app:" + id
        case .tool(let t): return "tool:" + t.rawValue
        case .key(let k): return "key:" + k.rawValue
        default: return String(describing: self)
        }
    }

    /// nil for anything that isn't on the list.
    init?(name: String) {
        if name.hasPrefix("app:") {
            let id = String(name.dropFirst(4))
            guard Self.isValidBundleID(id) else { return nil }
            self = .app(bundleID: id)
        } else if name.hasPrefix("tool:"), let t = PadTool(rawValue: String(name.dropFirst(5))) {
            self = .tool(t)
        } else if name.hasPrefix("key:"), let k = PadKey(rawValue: String(name.dropFirst(4))) {
            self = .key(k)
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

/// What each part of the trackpad does.
public struct PadLayout: Codable, Equatable, Sendable {
    public var left = PadEdgeConfig(kind: .slide, slide: .brightness)
    public var right = PadEdgeConfig(kind: .slide, slide: .volume)
    public var top = PadEdgeConfig(kind: .buttons, buttons: [.tool(.windowPlacer), .tool(.sketch), .tool(.timer), .screenshot])
    public var bottom = PadEdgeConfig(kind: .slide, slide: .media)
    public var middle = PadMiddle.appWheel

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PadLayout()
        left = (try? c.decode(PadEdgeConfig.self, forKey: .left)) ?? d.left
        right = (try? c.decode(PadEdgeConfig.self, forKey: .right)) ?? d.right
        top = (try? c.decode(PadEdgeConfig.self, forKey: .top)) ?? d.top
        bottom = (try? c.decode(PadEdgeConfig.self, forKey: .bottom)) ?? d.bottom
        middle = (try? c.decode(PadMiddle.self, forKey: .middle)) ?? d.middle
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

    func openingOnly(_ allowed: Set<String>) -> PadLayout {
        var l = self
        for edge in PadEdge.allCases {
            l[edge].buttons = l[edge].buttons.map {
                if case .app(let id) = $0, !allowed.contains(id) { return .none }
                return $0
            }
        }
        return l
    }

    /// A starting point for an app's own layout: tabs for browsers, the timeline for video editors.
    public func suggested(for bundleID: String) -> PadLayout {
        var l = self
        if PadAppLayout.browsers.contains(bundleID) {
            l.bottom = PadEdgeConfig(kind: .slide, slide: .tabs)
            l.top = PadEdgeConfig(kind: .buttons, buttons: [.key(.back), .key(.newTab), .key(.closeTab), .key(.reopenTab)])
        } else if PadAppLayout.isVideoEditor(bundleID) {
            l.bottom = PadEdgeConfig(kind: .slide, slide: .timeline)
            l.top = PadEdgeConfig(kind: .buttons, buttons: [.key(.undo), .key(.redo), .tool(.windowPlacer), .screenshot])
        }
        return l
    }
}

/// A layout used only while one app is in front.
public struct PadAppLayout: Codable, Equatable, Sendable, Identifiable {
    public var bundleID: String
    public var layout: PadLayout
    public var id: String { bundleID }
    public init(bundleID: String, layout: PadLayout) { self.bundleID = bundleID; self.layout = layout }

    static let browsers: Set<String> = ["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "com.microsoft.edgemac",
                                        "company.thebrowser.Browser", "company.thebrowser.dia", "com.brave.Browser", "com.vivaldi.Vivaldi",
                                        "com.operasoftware.Opera"]
    static func isVideoEditor(_ id: String) -> Bool {
        ["com.apple.FinalCut", "com.apple.iMovieApp", "com.blackmagic-design.DaVinciResolve", "com.adobe.PremierePro",
         "com.lemon.lvoverseas", "com.apple.QuickTimePlayerX"].contains { id == $0 || id.hasPrefix($0 + ".") }
    }
}

/// The small clicks felt while sliding and tapping.
public struct PadHaptics: Codable, Equatable, Sendable {
    public enum Strength: String, Codable, CaseIterable, Sendable, Identifiable {
        case light, medium, strong
        public var id: String { rawValue }
    }
    public static let steps = [2, 5, 10, 20, 25]

    public var enabled = true
    public var strength = Strength.medium
    /// A click every this many percent.
    public var step = 10
    public var onButtons = true
    public var onTools = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PadHaptics()
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? d.enabled
        strength = (try? c.decode(Strength.self, forKey: .strength)) ?? d.strength
        step = (try? c.decode(Int.self, forKey: .step)).flatMap { Self.steps.contains($0) ? $0 : nil } ?? d.step
        onButtons = (try? c.decode(Bool.self, forKey: .onButtons)) ?? d.onButtons
        onTools = (try? c.decode(Bool.self, forKey: .onTools)) ?? d.onTools
    }

    /// Whether going from `a` to `b` (0...1) passes a click. The two ends always have one.
    public func clicks(from a: Double, to b: Double) -> Bool {
        guard a != b else { return false }
        if b <= 0 || b >= 1 { return true }
        let n = 100 / Double(step)
        // A hair over, so 0.3 lands on its step in spite of rounding.
        return (a * n + 1e-6).rounded(.down) != (b * n + 1e-6).rounded(.down)
    }
}

public enum PadInkColor: String, Codable, CaseIterable, Sendable, Identifiable {
    case black, blue, red
    public var id: String { rawValue }
}

public struct TrackpadSettings: Codable, Equatable, Sendable {
    public static let timerMaxes = [15, 30, 60, 90, 120, 180], timerSteps = [1, 5, 10, 15]

    /// Off until the person turns it on: it needs Accessibility and changes what a key does.
    public var enabled = false
    public var holdKey: PadHoldKey = .fn
    public var showMap = true
    /// Slides get finer as the finger moves toward the middle.
    public var precision = true
    public var haptics = PadHaptics()
    public var layout = PadLayout()
    /// Layouts for the app in front. Everything else uses `layout`.
    public var appLayouts: [PadAppLayout] = []
    public var wheelSize = 10
    public var wheelByName = false
    public var grid = PadGrid.six
    /// Minutes.
    public var timerMax = 60
    public var timerStep = 1
    public var timerInNotch = true
    public var inkColor = PadInkColor.black
    /// Points, on a canvas as wide as the sketch window.
    public var inkWidth = 3.0
    /// Set by weighing something known. Belongs to this Mac's trackpad.
    public var scaleGramsPerUnit: Double?
    public var scaleKnownGrams = 200.0

    public init() {}

    private enum OldKeys: String, CodingKey { case haptics }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TrackpadSettings()
        func v<T: Decodable>(_ k: CodingKeys, _ fallback: T) -> T { (try? c.decode(T.self, forKey: k)) ?? fallback }
        enabled = v(.enabled, d.enabled)
        holdKey = v(.holdKey, d.holdKey)
        showMap = v(.showMap, d.showMap)
        precision = v(.precision, d.precision)
        haptics = v(.haptics, d.haptics)
        // The first version saved haptics as on or off, and the edges next to it.
        if let on = try? decoder.container(keyedBy: OldKeys.self).decode(Bool.self, forKey: .haptics) { haptics.enabled = on }
        if let saved = try? c.decode(PadLayout.self, forKey: .layout) { layout = saved } else {
            layout = (try? PadLayout(from: decoder)) ?? d.layout
            // Buttons nobody had changed become the new ones, so the new tools can be found.
            if layout.top.buttons == [.mantle, .playPause, .screenshot, .keepAwake] { layout.top.buttons = d.layout.top.buttons }
        }
        var seen: Set<String> = []
        appLayouts = v(.appLayouts, []).filter { PadTap.isValidBundleID($0.bundleID) && seen.insert($0.bundleID).inserted }
        wheelSize = min(max(v(.wheelSize, d.wheelSize), AppWheel.sizes.lowerBound), AppWheel.sizes.upperBound)
        wheelByName = v(.wheelByName, d.wheelByName)
        grid = v(.grid, d.grid)
        timerMax = Self.timerMaxes.contains(v(.timerMax, 0)) ? v(.timerMax, 0) : d.timerMax
        timerStep = Self.timerSteps.contains(v(.timerStep, 0)) ? v(.timerStep, 0) : d.timerStep
        timerInNotch = v(.timerInNotch, d.timerInNotch)
        inkColor = v(.inkColor, d.inkColor)
        inkWidth = min(max(v(.inkWidth, d.inkWidth), 1), 8)
        scaleGramsPerUnit = (try? c.decode(Double.self, forKey: .scaleGramsPerUnit)).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        scaleKnownGrams = min(max(v(.scaleKnownGrams, d.scaleKnownGrams), 1), 5000)
    }

    /// The layout for the app in front.
    public func layout(for bundleID: String?) -> PadLayout {
        appLayouts.first { $0.bundleID == bundleID }?.layout ?? layout
    }

    /// Apps some button opens, in any layout.
    public var apps: Set<String> { appLayouts.reduce(layout.apps) { $0.union($1.layout.apps) } }

    /// A settings file from someone else can bring layouts, but can't switch the feature or
    /// its map on or off, or make a button open an app this person never picked themselves.
    public func imported(over current: TrackpadSettings) -> TrackpadSettings {
        var s = self
        s.enabled = current.enabled
        s.holdKey = current.holdKey
        s.showMap = current.showMap
        s.scaleGramsPerUnit = current.scaleGramsPerUnit
        let allowed = current.apps
        s.layout = s.layout.openingOnly(allowed)
        s.appLayouts = s.appLayouts.map { PadAppLayout(bundleID: $0.bundleID, layout: $0.layout.openingOnly(allowed)) }
        return s
    }
}
