import AppKit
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
    @Environment(\.liquidLook) private var liquid
    var shape: S
    var highlighted = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if liquid { content.modifier(LiquidTile(shape: shape, highlighted: highlighted)) } else { styled(content) }
    }

    @ViewBuilder
    private func styled(_ content: Content) -> some View {
        switch style {
        case .island:
            content.background(shape.fill(highlighted ? theme.accentColor.opacity(0.9) : Color.white.opacity(0.09)))
        case .classic:
            content.background(shape.fill(Color.primary.opacity(0.05)))
        case .controlCenter, .glassList, .liquidGlass:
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
    private var onGlyph: Color { style == .island ? .white : theme.accentOnWhite }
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
                    Text(subtitle).font(theme.font(0.8)).foregroundStyle(QuietText()).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 12)
        .frame(height: height)
        .modifier(HoverChevron())
        .tileSurface(shape)
        .contentShape(shape)
    }
}

/// A round one-tap button: glass when off, solid white with an accent glyph when on.
struct RoundButton: View {
    @Environment(\.iconName) private var name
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
                .foregroundStyle(isOn ? (style == .island ? .white : theme.accentOnWhite) : .primary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background {
                    if isOn { Circle().fill(style == .island ? theme.accentColor : .white) }
                }
                .tileSurface(Circle())
                .contentShape(Circle())
                // Four to a row: on a narrow panel the names shrink instead of touching.
                .iconName(name, width: min(size + 24, (theme.panelWidth - 2 * theme.padding) / 4 - 6))
        }
        .buttonStyle(PressStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct IconNameKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// The name a round button writes under itself (nil: icon only).
    var iconName: String? {
        get { self[IconNameKey.self] }
        set { self[IconNameKey.self] = newValue }
    }
}

/// An icon's name under it. The name may be wider than the icon without widening the control,
/// so the grid, the remove badges and the icons themselves stay where they are.
private struct IconNameLabel: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.liquidLook) private var liquid
    let name: String?
    let width: CGFloat

    func body(content: Content) -> some View {
        if let name {
            let font = theme.font(0.8, weight: .medium)
            VStack(spacing: 5) {
                content
                Text(" ").font(font).hidden()
                    .overlay {
                        Text(name).font(font).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(liquid ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
                            // On clear glass the name sits on the desktop itself, so it gets the
                            // soft shadow macOS gives the names of desktop icons.
                            .shadow(color: .black.opacity(liquid ? 0.5 : 0), radius: 1.5, y: 0.5)
                            .shadow(color: .black.opacity(liquid ? 0.3 : 0), radius: 5)
                            .frame(width: width)
                            .contentShape(Rectangle())
                    }
                    .accessibilityHidden(true)  // the button already says it
            }
        } else {
            content
        }
    }
}

extension View {
    func iconName(_ name: String?, width: CGFloat) -> some View { modifier(IconNameLabel(name: name, width: width)) }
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
                Text(value).font(theme.font(0.78, weight: .semibold)).monospacedDigit()
                    .minimumScaleFactor(0.6).lineLimit(1).padding(.horizontal, 5)
            }
            .frame(width: 46, height: 46)
            Text(label).font(theme.font(0.72)).foregroundStyle(QuietText()).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

/// How buttons react to a press: they shrink a touch, or light up in the Control Center look.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressBody(configuration: configuration)
    }
}

private struct PressBody: View {
    @Environment(\.liquidLook) private var liquid
    @Environment(\.insideGlass) private var inside
    let configuration: ButtonStyleConfiguration

    var body: some View {
        if liquid {
            // Control Center lights the glass instead of shrinking the button (see LiquidTile).
            configuration.label
                .contentShape(Rectangle())
                .environment(\.glassPressed, configuration.isPressed)
                .preference(key: GlassPressKey.self, value: configuration.isPressed)
                .opacity(inside && configuration.isPressed ? 0.8 : 1)
                .animation(configuration.isPressed ? LiquidTuning.pressIn : LiquidTuning.pressOut, value: configuration.isPressed)
        } else {
            shrinking
        }
    }

    private var shrinking: some View {
        configuration.label
            // The whole frame takes the click, not just the drawn pixels: without this,
            // clicks on the see-through parts of a glass button were ignored.
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Takes the first click even when the window isn't focused (the notch panel never steals
/// focus from the app you're in), so a click is never spent just activating the window.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Reports whether the window holding this view is on screen (the menu bar panel).
struct WindowVisibilityReader: NSViewRepresentable {
    var onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ReaderView { ReaderView(onChange: onChange) }
    func updateNSView(_ view: ReaderView, context: Context) { view.onChange = onChange }
    static func dismantleNSView(_ view: ReaderView, coordinator: ()) { view.report(false) }

    final class ReaderView: NSView {
        var onChange: (Bool) -> Void
        private var visible = false
        private var observers: [NSObjectProtocol] = []
        init(onChange: @escaping (Bool) -> Void) { self.onChange = onChange; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return report(false) }
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] n in
                    MainActor.assumeIsolated { () -> Void in
                        self?.report(n.name == NSWindow.willCloseNotification ? false : self?.window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false)
                    }
                })
            }
            report(window.isVisible && window.occlusionState.contains(.visible))
        }

        func report(_ v: Bool) {
            guard v != visible else { return }
            visible = v
            onChange(v)
        }
        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}
