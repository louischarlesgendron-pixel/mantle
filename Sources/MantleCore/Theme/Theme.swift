import Foundation

/// A color stored as plain numbers so themes can live in a JSON file you edit by hand.
public struct RGBA: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Accepts "#RGB", "#RRGGBB" or "#RRGGBBAA", with or without the leading "#".
    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, let value = UInt64(s, radix: 16) else { return nil }
        if s.count == 6 {
            red = Double((value >> 16) & 0xFF) / 255
            green = Double((value >> 8) & 0xFF) / 255
            blue = Double(value & 0xFF) / 255
            alpha = 1
        } else {
            red = Double((value >> 24) & 0xFF) / 255
            green = Double((value >> 16) & 0xFF) / 255
            blue = Double((value >> 8) & 0xFF) / 255
            alpha = Double(value & 0xFF) / 255
        }
    }

    /// Relative luminance (sRGB, 0 dark to 1 bright), ignoring alpha.
    public var luminance: Double {
        func lin(_ v: Double) -> Double {
            let c = min(max(v, 0), 1)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(red) + 0.7152 * lin(green) + 0.0722 * lin(blue)
    }

    /// True when white text on this color would be hard to read: bright and mostly opaque.
    public var tooBrightForWhiteText: Bool {
        alpha > 0.35 && luminance > 0.45
    }

    public var hexString: String {
        func c(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        if alpha >= 0.999 {
            return String(format: "#%02X%02X%02X", c(red), c(green), c(blue))
        }
        return String(format: "#%02X%02X%02X%02X", c(red), c(green), c(blue), c(alpha))
    }

    func clamped() -> RGBA {
        func c(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
        return RGBA(red: c(red), green: c(green), blue: c(blue), alpha: c(alpha))
    }
}

public enum MaterialStyle: String, Codable, CaseIterable, Sendable {
    case ultraThin, thin, regular, thick, ultraThick, solid
    /// The system's glass (macOS 26). Falls back to a thin material with a glass rim on older macOS.
    case liquidGlass

    /// "frosted" was, briefly, a second name for this one.
    public init(from decoder: Decoder) throws {
        let name = try decoder.singleValueContainer().decode(String.self)
        guard let m = name == "frosted" ? .liquidGlass : MaterialStyle(rawValue: name) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown material \(name)"))
        }
        self = m
    }

    public var title: String {
        switch self {
        case .ultraThin: return "Ultra thin"
        case .thin: return "Thin"
        case .regular: return "Regular"
        case .thick: return "Thick"
        case .ultraThick: return "Ultra thick"
        case .solid: return "Solid"
        // "Liquid Glass" is the name of a whole panel style.
        case .liquidGlass: return "Glass"
        }
    }
}

public enum FontStyle: String, Codable, CaseIterable, Sendable {
    case system, rounded, serif, monospaced
}

public enum AppearancePreference: String, Codable, CaseIterable, Sendable {
    case system, light, dark
}

/// Every visual decision in the app reads from this struct. Change a value here
/// (or in a theme JSON file) and the whole panel follows.
public struct Theme: Codable, Hashable, Sendable, Identifiable {
    public var id: String { name }

    public var name: String
    /// nil means "use the macOS accent color".
    public var accent: RGBA?
    /// Optional tint laid over the panel material.
    public var tint: RGBA?
    public var tintOpacity: Double
    /// Card fill. nil means a subtle system fill that adapts to light and dark.
    public var cardFill: RGBA?
    public var material: MaterialStyle
    public var appearance: AppearancePreference
    public var font: FontStyle
    public var baseFontSize: Double
    public var panelCornerRadius: Double
    public var cardCornerRadius: Double
    public var spacing: Double
    public var padding: Double
    public var panelWidth: Double
    public var showCardBorders: Bool
    public var compact: Bool

    public init(
        name: String,
        accent: RGBA? = nil,
        tint: RGBA? = nil,
        tintOpacity: Double = 0,
        cardFill: RGBA? = nil,
        material: MaterialStyle = .regular,
        appearance: AppearancePreference = .system,
        font: FontStyle = .system,
        baseFontSize: Double = 13,
        panelCornerRadius: Double = 16,
        cardCornerRadius: Double = 12,
        spacing: Double = 10,
        padding: Double = 14,
        panelWidth: Double = 380,
        showCardBorders: Bool = false,
        compact: Bool = false
    ) {
        self.name = name
        self.accent = accent
        self.tint = tint
        self.tintOpacity = tintOpacity
        self.cardFill = cardFill
        self.material = material
        self.appearance = appearance
        self.font = font
        self.baseFontSize = baseFontSize
        self.panelCornerRadius = panelCornerRadius
        self.cardCornerRadius = cardCornerRadius
        self.spacing = spacing
        self.padding = padding
        self.panelWidth = panelWidth
        self.showCardBorders = showCardBorders
        self.compact = compact
    }

    // Decoding is forgiving: a theme file only needs the keys it wants to change.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let base = Theme.standard
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Custom"
        accent = try c.decodeIfPresent(RGBA.self, forKey: .accent)
        tint = try c.decodeIfPresent(RGBA.self, forKey: .tint)
        tintOpacity = try c.decodeIfPresent(Double.self, forKey: .tintOpacity) ?? base.tintOpacity
        cardFill = try c.decodeIfPresent(RGBA.self, forKey: .cardFill)
        material = try c.decodeIfPresent(MaterialStyle.self, forKey: .material) ?? base.material
        appearance = try c.decodeIfPresent(AppearancePreference.self, forKey: .appearance) ?? base.appearance
        font = try c.decodeIfPresent(FontStyle.self, forKey: .font) ?? base.font
        baseFontSize = try c.decodeIfPresent(Double.self, forKey: .baseFontSize) ?? base.baseFontSize
        panelCornerRadius = try c.decodeIfPresent(Double.self, forKey: .panelCornerRadius) ?? base.panelCornerRadius
        cardCornerRadius = try c.decodeIfPresent(Double.self, forKey: .cardCornerRadius) ?? base.cardCornerRadius
        spacing = try c.decodeIfPresent(Double.self, forKey: .spacing) ?? base.spacing
        padding = try c.decodeIfPresent(Double.self, forKey: .padding) ?? base.padding
        panelWidth = try c.decodeIfPresent(Double.self, forKey: .panelWidth) ?? base.panelWidth
        showCardBorders = try c.decodeIfPresent(Bool.self, forKey: .showCardBorders) ?? base.showCardBorders
        compact = try c.decodeIfPresent(Bool.self, forKey: .compact) ?? base.compact
    }

    /// Keeps every number in a range the UI can draw, so a typo in a theme file
    /// can never produce an invisible or gigantic panel.
    public func sanitized() -> Theme {
        func clamp(_ v: Double, _ lo: Double, _ hi: Double, _ fallback: Double) -> Double {
            guard v.isFinite else { return fallback }
            return min(max(v, lo), hi)
        }
        var t = self
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        t.name = trimmed.isEmpty ? "Custom" : String(trimmed.prefix(40))
        t.accent = accent?.clamped()
        t.tint = tint?.clamped()
        t.cardFill = cardFill?.clamped()
        t.tintOpacity = clamp(tintOpacity, 0, 0.9, 0)
        t.baseFontSize = clamp(baseFontSize, 10, 20, 13)
        t.panelCornerRadius = clamp(panelCornerRadius, 0, 40, 16)
        t.cardCornerRadius = clamp(cardCornerRadius, 0, 32, 12)
        t.spacing = clamp(spacing, 2, 32, 10)
        t.padding = clamp(padding, 4, 40, 14)
        t.panelWidth = clamp(panelWidth, 300, 640, 380)
        return t
    }
}

public extension Theme {
    static let standard = Theme(name: "Standard", material: .liquidGlass, panelCornerRadius: 26, cardCornerRadius: 12)

    static let presets: [Theme] = [
        .standard,
        Theme(name: "Glass", tint: RGBA(red: 1, green: 1, blue: 1), tintOpacity: 0.04,
              material: .ultraThin, panelCornerRadius: 22, cardCornerRadius: 16, showCardBorders: true),
        Theme(name: "Graphite", accent: RGBA(hex: "#8E8E93"), material: .thick,
              appearance: .dark, panelCornerRadius: 14, cardCornerRadius: 10),
        Theme(name: "Midnight", accent: RGBA(hex: "#5E5CE6"), tint: RGBA(hex: "#0B1026"), tintOpacity: 0.45,
              material: .thin, appearance: .dark, font: .rounded, panelCornerRadius: 20, cardCornerRadius: 14),
        Theme(name: "Paper", accent: RGBA(hex: "#C2410C"), cardFill: RGBA(hex: "#FFFFFF"),
              material: .solid, appearance: .light, font: .serif, panelCornerRadius: 12, cardCornerRadius: 8,
              showCardBorders: true),
        Theme(name: "Terminal", accent: RGBA(hex: "#30D158"), tint: RGBA(hex: "#000000"), tintOpacity: 0.6,
              material: .thick, appearance: .dark, font: .monospaced, baseFontSize: 12,
              panelCornerRadius: 8, cardCornerRadius: 4, spacing: 8, padding: 12, compact: true),
    ]

    static func preset(named name: String) -> Theme? {
        presets.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
}

/// Reads and writes theme JSON files.
public enum ThemeFile {
    public static func encode(_ theme: Theme) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(theme)
    }

    public static func decode(_ data: Data) throws -> Theme {
        try JSONDecoder().decode(Theme.self, from: data).sanitized()
    }

    public static func load(from url: URL) throws -> Theme {
        try decode(Data(contentsOf: url))
    }

    public static func save(_ theme: Theme, to url: URL) throws {
        try encode(theme).write(to: url, options: .atomic)
    }
}
