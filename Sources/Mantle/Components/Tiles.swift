import SwiftUI
import MantleCore

// Building blocks for the home screens. Control Center's grammar:
//  - a round button is a single action or an on/off switch,
//  - a pill is a feature: tap its circle to act, tap the rest to open its page,
//  - a module is live information; tap it to see the details.
// Corners are continuous and nested corners stay concentric, like macOS.

/// The surface behind one tile, matching the panel style.
struct TileSurface<S: Shape>: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.panelStyle) private var style
    var shape: S
    var highlighted = false

    func body(content: Content) -> some View {
        switch style {
        case .island:
            content.background(shape.fill(highlighted ? theme.accentColor.opacity(0.9) : Color.white.opacity(0.09)))
        case .classic:
            content.background(shape.fill(Color.primary.opacity(0.05)))
        case .controlCenter, .glassList:
            if theme.material == .liquidGlass {
                content.mantleGlass(in: shape)
            } else {
                content
                    .background(shape.fill(Color.primary.opacity(0.07)))
                    .overlay(shape.stroke(Color.white.opacity(0.18), lineWidth: 0.5))
            }
        }
    }
}

extension View {
    func tileSurface<S: Shape>(_ shape: S, highlighted: Bool = false) -> some View {
        modifier(TileSurface(shape: shape, highlighted: highlighted))
    }
}

private struct PanelStyleKey: EnvironmentKey { static let defaultValue = PanelStyle.controlCenter }
extension EnvironmentValues {
    var panelStyle: PanelStyle {
        get { self[PanelStyleKey.self] }
        set { self[PanelStyleKey.self] = newValue }
    }
}

/// A circle that turns white with an accent-colored glyph when it's on, like Control Center.
struct ToggleGlyph: View {
    @Environment(\.theme) private var theme
    @Environment(\.panelStyle) private var style
    var symbol: String
    var isOn: Bool
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(isOn ? onGlyph : Color.primary)
            .frame(width: size, height: size)
            .background(Circle().fill(isOn ? onFill : Color.primary.opacity(0.12)))
            .contentTransition(.symbolEffect(.replace))
    }

    private var onFill: Color { style == .island ? theme.accentColor : .white }
    private var onGlyph: Color { style == .island ? .white : theme.accentColor }
}

/// Feature pill: the circle acts (or toggles), the rest opens the feature's page.
struct FeaturePill: View {
    @Environment(\.theme) private var theme
    var symbol: String
    var title: String
    var subtitle: String
    var isOn = false
    var height: CGFloat = 58
    var act: (() -> Void)?
    var open: (() -> Void)?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: height * 0.42, style: .continuous)
        HStack(spacing: 9) {
            if let act {
                Button(action: act) { ToggleGlyph(symbol: symbol, isOn: isOn) }
                    .buttonStyle(PressStyle())
                    .help(title)
            } else {
                ToggleGlyph(symbol: symbol, isOn: isOn)
            }
            Button {
                (open ?? act)?()
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(theme.font(0.95, weight: .semibold)).lineLimit(1)
                    Text(subtitle).font(theme.font(0.8)).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 12)
        .frame(height: height)
        .tileSurface(shape)
        .contentShape(shape)
    }
}

/// A round one-tap button: glass when off, solid white with an accent glyph when on.
struct RoundButton: View {
    @Environment(\.theme) private var theme
    @Environment(\.panelStyle) private var style
    var symbol: String
    var help: String
    var isOn = false
    var size: CGFloat = 50
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.34, weight: .semibold))
                .foregroundStyle(isOn ? (style == .island ? .white : theme.accentColor) : .primary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background {
                    if isOn { Circle().fill(style == .island ? theme.accentColor : .white) }
                }
                .tileSurface(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A tile with live information. Tapping it opens `open`.
struct InfoModule<Content: View>: View {
    @Environment(\.theme) private var theme
    var title: String?
    var symbol: String?
    var open: (() -> Void)?
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let body = VStack(alignment: .leading, spacing: 8) {
            if let title {
                HStack(spacing: 5) {
                    if let symbol { Image(systemName: symbol).foregroundStyle(theme.accentColor) }
                    Text(title).font(theme.font(0.9, weight: .semibold))
                    Spacer(minLength: 0)
                    if open != nil {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                    }
                }
            }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tileSurface(shape)
        .contentShape(shape)

        if let open {
            Button(action: open) { body }.buttonStyle(PressStyle())
        } else {
            body
        }
    }
}

/// A small gauge: value in the middle, label under it.
struct MiniGauge: View {
    @Environment(\.theme) private var theme
    var fraction: Double
    var value: String
    var label: String
    var tint: Color?

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: 4.5)
                Circle()
                    .trim(from: 0, to: max(0.001, min(1, fraction.isFinite ? fraction : 0)))
                    .stroke(tint ?? theme.accentColor, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.smooth(duration: 0.5), value: fraction)
                Text(value).font(theme.font(0.78, weight: .semibold)).monospacedDigit()
                    .minimumScaleFactor(0.6).lineLimit(1).padding(.horizontal, 5)
            }
            .frame(width: 46, height: 46)
            Text(label).font(theme.font(0.72)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Buttons shrink a touch while pressed, like macOS 26 controls.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
