import SwiftUI
import MantleCore

extension RGBA {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }

    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        self.init(red: Double(ns.redComponent), green: Double(ns.greenComponent),
                  blue: Double(ns.blueComponent), alpha: Double(ns.alphaComponent))
    }
}

extension Theme {
    var accentColor: Color { accent?.color ?? .accentColor }
    /// For a glyph on a white "on" button: always the accent the person chose, also on glass
    /// pages, where `accentColor` itself is white (see `forGlassPage`).
    @MainActor var accentOnWhite: Color { AppModel.shared.theme.accentColor }
    /// For text on a fill of the accent color.
    var textOnAccent: Color { accent == Self.glassInk ? .black.opacity(0.85) : .white }

    private static let glassInk = RGBA(red: 1, green: 1, blue: 1, alpha: 1)
    /// On clear glass, text and icons are white as in Control Center: a red or blue accent
    /// can't be read there, whatever is behind it.
    var forGlassPage: Theme {
        var t = self
        t.accent = Self.glassInk
        return t
    }

    var fontDesign: Font.Design {
        switch font {
        case .system: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }

    var colorScheme: ColorScheme? {
        switch appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func font(_ scale: Double = 1, weight: Font.Weight = .regular) -> Font {
        .system(size: baseFontSize * scale, weight: weight, design: fontDesign)
    }

    var cardSpacing: CGFloat { compact ? spacing * 0.7 : spacing }
    var cardPadding: CGFloat { compact ? padding * 0.75 : padding }
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme.standard
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

/// The panel background: a material, an optional tint, or a solid color.
struct PanelBackground: View {
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            switch theme.material {
            case .ultraThin: Rectangle().fill(.ultraThinMaterial)
            case .thin: Rectangle().fill(.thinMaterial)
            case .regular: Rectangle().fill(.regularMaterial)
            case .thick: Rectangle().fill(.thickMaterial)
            case .ultraThick: Rectangle().fill(.ultraThickMaterial)
            case .liquidGlass: Rectangle().fill(.ultraThinMaterial)
            case .solid: Rectangle().fill(Color(nsColor: .windowBackgroundColor))
            }
            if let tint = theme.tint, theme.tintOpacity > 0 {
                Rectangle().fill(tint.color.opacity(theme.tintOpacity))
            }
        }
    }
}

/// A rounded card. Every section of the panel is one of these.
struct Card<Content: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.nativeLook) private var native
    @Environment(\.liquidLook) private var liquid
    var title: String?
    var symbol: String?
    var trailing: AnyView?
    var content: Content

    init(_ title: String? = nil, symbol: String? = nil, trailing: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.cardSpacing * 0.8) {
            if let title {
                HStack(spacing: 6) {
                    if let symbol {
                        Image(systemName: symbol).foregroundStyle(liquid ? Color.white : theme.accentColor)
                    }
                    Text(title).font(theme.font(0.92, weight: .semibold))
                        .foregroundStyle(native ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
                    Spacer(minLength: 0)
                    if let trailing { trailing }
                }
            }
            content
        }
        .padding(theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(CardSurface(fill: fill))
    }
}

/// Clear glass in the Control Center look, the theme's card in the others.
private struct CardSurface: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.liquidLook) private var liquid
    let fill: Color

    @ViewBuilder
    func body(content: Content) -> some View {
        if liquid {
            content.modifier(LiquidTile(shape: RoundedRectangle(cornerRadius: LiquidTuning.cardRadius, style: .continuous)))
        } else {
            let shape = RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous)
            content
                .background(shape.fill(fill))
                .overlay(shape.strokeBorder(Color.primary.opacity(theme.showCardBorders ? 0.12 : 0), lineWidth: 1))
        }
    }
}

extension Card {
    /// The native look always draws white text, so a bright custom card fill would hide it.
    /// Keep the custom fill only when white text still reads on it.
    private var fill: Color {
        if let custom = theme.cardFill, !(native && custom.tooBrightForWhiteText) {
            return custom.color
        }
        return Color.primary.opacity(0.055)
    }
}

/// A horizontal usage bar.
struct UsageBar: View {
    @Environment(\.theme) private var theme
    @Environment(\.liquidLook) private var liquid
    var fraction: Double
    var tint: Color? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(liquid ? 0.2 : 0.08))
                Capsule().fill(barColor)
                    .frame(width: max(0, min(1, fraction.isFinite ? fraction : 0)) * geo.size.width)
            }
        }
        .frame(height: theme.compact ? 5 : 7)
    }

    private var barColor: Color {
        if let tint { return tint }
        if fraction > 0.9 { return .red }
        if fraction > 0.75 { return .orange }
        // White like Control Center's own sliders: an accent color can disappear on clear glass.
        return liquid ? .white : theme.accentColor
    }
}

/// A small line graph for history.
struct Sparkline: View {
    @Environment(\.theme) private var theme
    @Environment(\.liquidLook) private var liquid
    private var ink: Color { liquid ? .white : theme.accentColor }
    var values: [Double]
    var maxValue: Double? = nil

    var body: some View {
        GeometryReader { geo in
            let top = max(maxValue ?? (values.max() ?? 1), 0.0001)
            let pts = values.enumerated().map { i, v in
                CGPoint(x: values.count > 1 ? geo.size.width * CGFloat(i) / CGFloat(values.count - 1) : 0,
                        y: geo.size.height * (1 - CGFloat(min(max(v / top, 0), 1))))
            }
            ZStack {
                Path { p in
                    guard let first = pts.first else { return }
                    p.move(to: CGPoint(x: first.x, y: geo.size.height))
                    pts.forEach { p.addLine(to: $0) }
                    p.addLine(to: CGPoint(x: pts.last!.x, y: geo.size.height))
                    p.closeSubpath()
                }
                .fill(LinearGradient(colors: [ink.opacity(0.35), ink.opacity(0.02)],
                                     startPoint: .top, endPoint: .bottom))
                Path { p in
                    guard let first = pts.first else { return }
                    p.move(to: first)
                    pts.dropFirst().forEach { p.addLine(to: $0) }
                }
                .stroke(ink, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
        }
    }
}

/// A circular gauge for a single percentage.
struct Ring: View {
    @Environment(\.theme) private var theme
    @Environment(\.liquidLook) private var liquid
    var fraction: Double
    var label: String
    var size: CGFloat = 54

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(liquid ? 0.2 : 0.08), lineWidth: 6)
            Circle()
                .trim(from: 0, to: max(0, min(1, fraction.isFinite ? fraction : 0)))
                .stroke(liquid ? Color.white : theme.accentColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(label).font(theme.font(0.85, weight: .semibold)).monospacedDigit()
        }
        .frame(width: size, height: size)
    }
}

/// Label on the left, value on the right.
struct StatRow: View {
    @Environment(\.theme) private var theme
    var label: String
    var value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(QuietText())
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(theme.font(0.95))
    }
}

/// A square tile button used for quick actions and snapping.
struct TileButton: View {
    @Environment(\.theme) private var theme
    @Environment(\.liquidLook) private var liquid
    var title: String
    var symbol: String
    var isOn: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: theme.baseFontSize * 1.25))
                Text(title).font(theme.font(0.78)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: theme.compact ? 44 : 54)
            .foregroundStyle(isOn ? (liquid ? theme.accentOnWhite : Color.white) : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: liquid ? 16 : theme.cardCornerRadius * 0.75, style: .continuous)
                    .fill(isOn ? (liquid ? Color.white : theme.accentColor) : Color.primary.opacity(liquid ? 0.12 : 0.06))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
