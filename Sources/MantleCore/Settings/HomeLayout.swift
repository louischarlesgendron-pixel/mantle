import Foundation

/// Something you can put on the panel's home screen.
public enum HomeWidget: String, Codable, CaseIterable, Sendable, Identifiable {
    // Pills and cards
    case keepAwake, clipboard, system
    // Full-width rows
    case nowPlaying, sound, display, windows, fans
    // Small tiles
    case colors, notes, timer, quitApps, cleanLink, darkMode, desktopIcons, lock, sleepDisplay, activity
    case screenshot, copyText, scanQR
    case snippets, shelf
    case speedTest, ejectDisks, mixer
    case ports, cleanup

    public var id: String { rawValue }

    public enum Size: Sendable { case pill, card, wide, tile }

    public var size: Size {
        switch self {
        case .keepAwake, .clipboard: return .pill
        case .system: return .card
        case .nowPlaying, .sound, .display, .windows, .fans, .mixer: return .wide
        default: return .tile
        }
    }

    public var title: String {
        switch self {
        case .keepAwake: return "Keep Awake"
        case .clipboard: return "Clipboard"
        case .system: return "System"
        case .nowPlaying: return "Now Playing"
        case .sound: return "Sound"
        case .display: return "Brightness"
        case .windows: return "Window Layouts"
        case .fans: return "Fan"
        case .colors: return "Color"
        case .notes: return "Notes"
        case .timer: return "Timer"
        case .quitApps: return "Quit apps"
        case .cleanLink: return "Clean link"
        case .darkMode: return "Dark mode"
        case .desktopIcons: return "Desktop icons"
        case .lock: return "Lock"
        case .sleepDisplay: return "Sleep display"
        case .activity: return "Activity"
        case .screenshot: return "Screenshot"
        case .copyText: return "Copy text"
        case .scanQR: return "Scan QR"
        case .snippets: return "Snippets"
        case .shelf: return "File shelf"
        case .speedTest: return "Speed test"
        case .ejectDisks: return "Eject disks"
        case .mixer: return "Volume mixer"
        case .ports: return "Ports"
        case .cleanup: return "Clean up"
        }
    }

    public var symbol: String {
        switch self {
        case .keepAwake: return "cup.and.saucer"
        case .clipboard: return "doc.on.clipboard"
        case .system: return "cpu"
        case .nowPlaying: return "music.note"
        case .sound: return "speaker.wave.2.fill"
        case .display: return "sun.max.fill"
        case .windows: return "rectangle.split.2x1"
        case .fans: return "fan"
        case .colors: return "eyedropper"
        case .notes: return "note.text"
        case .timer: return "timer"
        case .quitApps: return "xmark.app"
        case .cleanLink: return "link"
        case .darkMode: return "circle.lefthalf.filled"
        case .desktopIcons: return "menubar.dock.rectangle"
        case .lock: return "lock.fill"
        case .sleepDisplay: return "moon.fill"
        case .activity: return "chart.bar.xaxis"
        case .screenshot: return "camera.viewfinder"
        case .copyText: return "text.viewfinder"
        case .scanQR: return "qrcode.viewfinder"
        case .snippets: return "text.quote"
        case .shelf: return "tray.full"
        case .speedTest: return "speedometer"
        case .ejectDisks: return "eject.fill"
        case .mixer: return "slider.vertical.3"
        case .ports: return "server.rack"
        case .cleanup: return "internaldrive"
        }
    }

    /// The feature that must be turned on (in Settings > General) for this to show.
    public var feature: FeatureID? {
        switch self {
        case .keepAwake: return .keepAwake
        case .clipboard: return .clipboard
        case .system, .activity: return .system
        case .windows: return .windows
        case .fans: return .fans
        case .colors: return .colorPicker
        case .notes: return .scratchpad
        case .quitApps: return .quitApps
        case .cleanLink: return .cleanURL
        case .darkMode, .desktopIcons, .lock, .sleepDisplay: return .toggles
        case .nowPlaying, .sound, .display, .timer, .screenshot, .copyText, .scanQR, .snippets, .shelf,
             .speedTest, .ejectDisks, .mixer, .ports, .cleanup: return nil
        }
    }
}

/// Which widgets the home screen shows, in order. Edited from the panel (Edit) or Settings.
public struct HomeLayout: Codable, Equatable, Sendable {
    public private(set) var items: [HomeWidget]

    public static let standard = HomeLayout(items: [
        .keepAwake, .clipboard, .system,
        .nowPlaying, .sound, .display,
        .windows,
        .colors, .notes, .timer, .quitApps,
        .darkMode, .lock, .sleepDisplay, .cleanLink,
        .screenshot, .copyText, .scanQR,
        .snippets, .shelf, .speedTest, .ejectDisks, .ports, .cleanup,
        .mixer,
        .fans,
    ])

    public init(items: [HomeWidget]) {
        var seen = Set<HomeWidget>()
        self.items = items.filter { seen.insert($0).inserted }
    }

    // Saved as names, so a widget removed in a later version is skipped, not an error.
    // `known` lists every widget that existed when this was saved: a widget added to Mantle
    // later appears for people with their own layout too (they can still remove it).
    private enum CodingKeys: String, CodingKey { case items, known }

    /// Widgets that existed before `known` was saved.
    static let firstKnown: Set<String> = ["keepAwake", "clipboard", "system", "nowPlaying", "sound", "display", "windows",
        "fans", "colors", "notes", "timer", "quitApps", "cleanLink", "darkMode", "desktopIcons", "lock", "sleepDisplay", "activity"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let names = try c.decode([String].self, forKey: .items)
        let known = (try? c.decode([String].self, forKey: .known)).map(Set.init) ?? Self.firstKnown
        self.init(items: names.compactMap(HomeWidget.init(rawValue:)))
        for w in Self.standard.items where !known.contains(w.rawValue) { addBySize(w) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items.map(\.rawValue), forKey: .items)
        try c.encode(HomeWidget.allCases.map(\.rawValue), forKey: .known)
    }

    /// Widgets you could add.
    public var hidden: [HomeWidget] { HomeWidget.allCases.filter { !items.contains($0) } }

    public func contains(_ w: HomeWidget) -> Bool { items.contains(w) }

    public mutating func remove(_ w: HomeWidget) { items.removeAll { $0 == w } }

    /// Adds a widget back where it belongs: after the nearest widget that comes before it
    /// in the standard layout (so a removed System card returns to the top, not the
    /// bottom). Widgets outside the standard layout join others of their size.
    public mutating func add(_ w: HomeWidget) {
        guard !items.contains(w) else { return }
        let order = HomeLayout.standard.items
        if let pos = order.firstIndex(of: w) {
            if let before = order[..<pos].reversed().first(where: { items.contains($0) }),
               let i = items.firstIndex(of: before) {
                items.insert(w, at: i + 1)
            } else {
                items.insert(w, at: 0)
            }
            return
        }
        addBySize(w)
    }

    /// Joins the others of its size (how widgets new to an old save are added).
    mutating func addBySize(_ w: HomeWidget) {
        guard !items.contains(w) else { return }
        if let last = items.lastIndex(where: { $0.size == w.size }) {
            items.insert(w, at: last + 1)
        } else {
            items.append(w)
        }
    }

    /// Moves a widget to just before another (or to the end with nil).
    public mutating func move(_ w: HomeWidget, before target: HomeWidget?) {
        guard w != target, items.contains(w) else { return }
        items.removeAll { $0 == w }
        if let target, let i = items.firstIndex(of: target) { items.insert(w, at: i) } else { items.append(w) }
    }

    /// Puts a widget at `index` of the final order (clamped), the others shifting along.
    /// Dragging onto a widget uses that widget's index, so it swaps places in either direction.
    /// Returns whether anything changed.
    @discardableResult
    public mutating func move(_ w: HomeWidget, toIndex index: Int) -> Bool {
        guard let from = items.firstIndex(of: w) else { return false }
        let to = min(max(0, index), items.count - 1)
        guard to != from else { return false }
        items.remove(at: from)
        items.insert(w, at: to)
        return true
    }

    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.map { items[$0] }
        var rest = items.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let shift = source.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: min(max(0, destination - shift), rest.count))
        items = rest
    }

    // MARK: Arranging

    public enum Row: Equatable, Sendable {
        /// Pills stacked on the left, a card on the right.
        case pillsBesideCard(pills: [HomeWidget], card: HomeWidget)
        /// A card on the left, pills stacked on the right (the card comes first in the order).
        case cardBesidePills(card: HomeWidget, pills: [HomeWidget])
        /// Up to two pills side by side.
        case pills([HomeWidget])
        case wide(HomeWidget)
        /// Up to four tiles.
        case tiles([HomeWidget])

        public var widgets: [HomeWidget] {
            switch self {
            case .pillsBesideCard(let pills, let card): return pills + [card]
            case .cardBesidePills(let card, let pills): return [card] + pills
            case .pills(let w), .tiles(let w): return w
            case .wide(let w): return [w]
            }
        }
    }

    /// Groups the visible widgets into rows, keeping their order.
    public static func rows(for widgets: [HomeWidget]) -> [Row] {
        var rows: [Row] = []
        var i = 0
        while i < widgets.count {
            let w = widgets[i]
            switch w.size {
            case .wide:
                rows.append(.wide(w)); i += 1
            case .tile:
                var run: [HomeWidget] = []
                while i < widgets.count, widgets[i].size == .tile { run.append(widgets[i]); i += 1 }
                stride(from: 0, to: run.count, by: 4).forEach { rows.append(.tiles(Array(run[$0..<min($0 + 4, run.count)]))) }
            case .pill, .card:
                var run: [HomeWidget] = []
                while i < widgets.count, [.pill, .card].contains(widgets[i].size) { run.append(widgets[i]); i += 1 }
                rows += pillAndCardRows(run)
            }
        }
        return rows
    }

    /// Lays out a run of pills and cards in their saved order. A card takes up to two pills
    /// next to it, as tall as they are, on the side where they come in the order.
    static func pillAndCardRows(_ run: [HomeWidget]) -> [Row] {
        func pairs(_ pills: ArraySlice<HomeWidget>) -> [Row] {
            stride(from: pills.startIndex, to: pills.endIndex, by: 2).map {
                .pills(Array(pills[$0..<min($0 + 2, pills.endIndex)]))
            }
        }
        var rows: [Row] = []
        var i = 0
        while i < run.count {
            if run[i].size == .card {
                let card = run[i]
                i += 1
                var beside: [HomeWidget] = []
                while i < run.count, run[i].size == .pill, beside.count < 2 { beside.append(run[i]); i += 1 }
                rows.append(beside.isEmpty ? .pillsBesideCard(pills: [], card: card) : .cardBesidePills(card: card, pills: beside))
            } else {
                var pills: [HomeWidget] = []
                while i < run.count, run[i].size == .pill { pills.append(run[i]); i += 1 }
                if i < run.count, run[i].size == .card {
                    // The last two pills sit beside the card; any before them pair up above.
                    let split = max(0, pills.count - 2)
                    rows += pairs(pills[0..<split])
                    rows.append(.pillsBesideCard(pills: Array(pills[split...]), card: run[i]))
                    i += 1
                } else {
                    rows += pairs(pills[...])
                }
            }
        }
        return rows
    }
}
