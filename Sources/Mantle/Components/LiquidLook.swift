import AppKit
import SwiftUI
import MantleCore

// The "Liquid Glass" appearance, matched to the real Control Center on macOS 27 by recording
// both over the same backgrounds. What makes Control Center look the way it does:
//  - there is no panel: controls float over a desktop that is only softly blurred and dimmed;
//  - each control is clear glass over a dark shade, so what's behind shows and bends at the
//    edges; the thin rim (bright top and bottom, dark sides) comes from the glass itself;
//  - text is white in light and dark mode alike, and nothing casts a shadow;
//  - a pressed control lights up and grows a touch, and stays lit while held;
//  - everything fades in place, it doesn't fly in.
// The look this replaced lives on as the "Frosted" background.

private struct LiquidLookKey: EnvironmentKey { static let defaultValue = false }
private struct InsideGlassKey: EnvironmentKey { static let defaultValue = false }
private struct GlassPressedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The Control Center look is on for this panel.
    var liquidLook: Bool {
        get { self[LiquidLookKey.self] }
        set { self[LiquidLookKey.self] = newValue }
    }
    /// Already on a piece of glass: nested surfaces are flat fills, because glass on glass
    /// has nothing to refract and only looks muddy.
    var insideGlass: Bool {
        get { self[InsideGlassKey.self] }
        set { self[InsideGlassKey.self] = newValue }
    }
    /// The button this glass belongs to is held down.
    var glassPressed: Bool {
        get { self[GlassPressedKey.self] }
        set { self[GlassPressedKey.self] = newValue }
    }
}

/// Tells the glass around a button that it's held down, so the whole control lights up.
struct GlassPressKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// Numbers measured from Control Center (macOS 27.3, sRGB, over plain white, grey and black).
enum LiquidTuning {
    /// Control Center's grid: 64-point controls, 12 points apart, four across.
    static let cell: CGFloat = 64
    static let gap: CGFloat = 12
    static let homeWidth: CGFloat = 4 * cell + 3 * gap
    /// Black under the clear glass. With the dim below, white reads as 189, mid grey as 111
    /// and black as 32; Control Center measures 189, 112 and 33.
    static let shade = 0.29
    /// The same with Increase Contrast on.
    static let shadeHighContrast = 0.6
    /// How much the desktop behind the controls darkens and blurs, and over what distance it fades out.
    static let dim = 0.09
    /// With names under the icons, which sit on the desktop itself: dark enough that white
    /// names read over a white window as well as Control Center's own text does.
    static let dimBehindNames = 0.26
    static let blur: CGFloat = 5
    static let feather: CGFloat = 38
    /// A pressed control: how much white it gains and how far each edge moves out.
    static let pressLight = 0.13
    static let pressGrow: CGFloat = 2
    static let pressIn = Animation.easeOut(duration: 0.1)
    static let pressOut = Animation.easeOut(duration: 0.32)
    /// The panel fades in place, settling by a few points.
    static let fadeIn = 0.26, fadeOut = 0.22
    static let settle: CGFloat = 3

    /// Clear glass needs macOS 26; before that the setting draws the Frosted look.
    static var isSupported: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }
}

extension AppSettings {
    /// Whether to draw the Control Center look.
    var showsLiquidLook: Bool { wantsLiquidLook && LiquidTuning.isSupported }
}

/// One control: clear glass over a dark shade. Lights up and grows while pressed.
struct LiquidTile<S: Shape>: ViewModifier {
    @Environment(\.insideGlass) private var inside
    @Environment(\.glassPressed) private var pressed
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var pressedInside = false
    let shape: S
    var highlighted = false

    func body(content: Content) -> some View {
        let lit = pressed || pressedInside
        content
            .environment(\.insideGlass, true)
            .environment(\.glassPressed, false)
            .onPreferenceChange(GlassPressKey.self) { pressedInside = $0 }
            .transformPreference(GlassPressKey.self) { $0 = false }
            .background {
                ZStack {
                    if inside {
                        shape.fill(Color.white.opacity(0.1))
                    } else {
                        shape.fill(Color.black.opacity(contrast == .increased ? LiquidTuning.shadeHighContrast : LiquidTuning.shade))
                        Color.clear.mantleClearGlass(in: shape)
                    }
                    shape.fill(Color.white).opacity(highlighted ? 0.96 : 0)
                    shape.fill(Color.white).opacity(lit && !highlighted ? LiquidTuning.pressLight : 0)
                }
                .animation(.easeOut(duration: 0.2), value: highlighted)
            }
            .visualEffect { [lit] c, g in
                c.scaleEffect(x: lit ? 1 + 2 * LiquidTuning.pressGrow / max(g.size.width, 1) : 1,
                              y: lit ? 1 + 2 * LiquidTuning.pressGrow / max(g.size.height, 1) : 1)
            }
            .animation(lit ? LiquidTuning.pressIn : LiquidTuning.pressOut, value: lit)
    }
}

/// What lies behind the floating controls: the softened desktop on the home screen, or, for a
/// page, one large piece of glass, like a Control Center module that has expanded. That one is
/// regular glass, darker than the controls, because pages hold small text.
struct LiquidSurface: ViewModifier {
    let floating: Bool
    let sheet: Bool
    var names = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if floating {
            let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
            content
                .clipShape(SheetClip(on: sheet))
                .background {
                    if sheet {
                        Color.clear.mantleGlass(in: shape, tint: .black.opacity(0.3)).transition(.opacity)
                    } else {
                        LiquidBackdrop(dim: names ? LiquidTuning.dimBehindNames : LiquidTuning.dim).padding(.vertical, -LiquidTuning.feather * 0.6).transition(.opacity)
                    }
                }
        } else {
            content
        }
    }
}

/// Keeps a page inside its sheet's rounded corners. Off, it reaches far past the controls, so
/// they can grow when pressed (the clip itself stays, to keep the view's identity).
private struct SheetClip: Shape {
    let on: Bool
    func path(in rect: CGRect) -> Path {
        on ? RoundedRectangle(cornerRadius: 34, style: .continuous).path(in: rect) : Path(rect.insetBy(dx: -200, dy: -200))
    }
}

/// Subtitles and labels. The system's secondary grey is only half white, too faint on clear
/// glass, and `Text` ignores the brighter level set by `NativeTextLevels`. Every other look
/// keeps the system's.
struct QuietText: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
        environment.liquidLook ? AnyShapeStyle(Color.white.opacity(0.82)) : AnyShapeStyle(.secondary)
    }
}

/// White text and dark-appearance controls, in light and dark mode alike, like Control Center.
struct LiquidEnvironment: ViewModifier {
    let on: Bool
    let insideGlass: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if on {
            content
                .environment(\.liquidLook, true)
                .environment(\.nativeLook, true)
                .environment(\.insideGlass, insideGlass)
                .modifier(NativeTextLevels(on: true))
                .environment(\.colorScheme, .dark)
        } else {
            content
        }
    }
}

/// A small arrow that fades in while the pointer is over a control that opens something.
struct HoverChevron: ViewModifier {
    @Environment(\.liquidLook) private var liquid
    @State private var hovered = false

    func body(content: Content) -> some View {
        if liquid {
            content
                // The text fades out under the arrow instead of running into it.
                .mask {
                    HStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .black.opacity(hovered ? 0 : 1)], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 20)
                        Rectangle().opacity(hovered ? 0 : 1).frame(width: 18)
                    }
                }
                .overlay(alignment: .trailing) {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.trailing, 14)
                        .opacity(hovered ? 1 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .onHover { hovered = $0 }
                .animation(.easeOut(duration: hovered ? 0.15 : 0.3), value: hovered)
        } else {
            content
        }
    }
}

extension View {
    /// Rows fade as they leave the scrolling area, drawn whole (the scroll view doesn't clip
    /// them), so glass is never cut in half.
    @ViewBuilder
    func liquidScrollEdge(_ on: Bool) -> some View {
        if on {
            scrollTransition(.interactive(timingCurve: .easeOut)) { c, phase in
                c.opacity(phase.isIdentity ? 1 : 0).scaleEffect(phase.isIdentity ? 1 : 0.92)
            }
        } else {
            self
        }
    }
}

// MARK: - The desktop behind the controls

/// Blurs and dims the desktop behind the controls, fading out at every edge.
struct LiquidBackdrop: View {
    var dim = LiquidTuning.dim
    var body: some View {
        ZStack {
            BackdropBlur(radius: LiquidTuning.blur, feather: LiquidTuning.feather)
            Rectangle().fill(Color.black.opacity(dim))
                .mask {
                    Rectangle().padding(LiquidTuning.feather * 0.75)
                        .blur(radius: LiquidTuning.feather * 0.4)
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A plain, untinted blur of whatever is behind the window. macOS has no public way to get
/// one (every NSVisualEffectView material adds its own color, which is what made the old panel
/// look like a sheet), so this uses the layer those materials are built on. If a future macOS
/// drops it, the class lookup fails and only the dimming is left: nothing breaks.
private struct BackdropBlur: NSViewRepresentable {
    let radius: CGFloat
    let feather: CGFloat

    func makeNSView(context: Context) -> BlurView { BlurView(radius: radius, feather: feather) }
    func updateNSView(_ view: BlurView, context: Context) {}

    final class BlurView: NSView {
        private let radius: CGFloat, feather: CGFloat
        private var maskSize = CGSize.zero

        init(radius: CGFloat, feather: CGFloat) {
            self.radius = radius
            self.feather = feather
            super.init(frame: .zero)
            wantsLayer = true
        }
        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func makeBackingLayer() -> CALayer {
            guard let type = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return CALayer() }
            let layer = type.init()
            layer.setValue(true, forKey: "windowServerAware")
            return layer
        }

        override func layout() {
            super.layout()
            guard bounds.width > 1, bounds.height > 1, bounds.size != maskSize else { return }
            maskSize = bounds.size
            let make = NSSelectorFromString("filterWithType:")
            guard let type = NSClassFromString("CAFilter") as? NSObject.Type, type.responds(to: make),
                  let filter = type.perform(make, with: "variableBlur")?.takeUnretainedValue() as? NSObject,
                  let mask = Self.mask(size: bounds.size, feather: feather) else { return }
            filter.setValue(radius, forKey: "inputRadius")
            filter.setValue(mask, forKey: "inputMaskImage")
            filter.setValue(true, forKey: "inputNormalizeEdges")
            layer?.filters = [filter]
        }

        /// Opaque in the middle, clear at the edges: more alpha, more blur.
        private static func mask(size: CGSize, feather: CGFloat) -> CGImage? {
            let scale: CGFloat = 0.25
            let w = max(2, Int(size.width * scale)), h = max(2, Int(size.height * scale))
            var px = [UInt8](repeating: 0, count: w * h * 4)
            func ramp(_ d: CGFloat) -> CGFloat {
                let t = min(1, max(0, d / (feather * scale)))
                return t * t * (3 - 2 * t)
            }
            for y in 0..<h {
                let vertical = ramp(CGFloat(min(y, h - 1 - y)))
                for x in 0..<w {
                    px[(y * w + x) * 4 + 3] = UInt8(255 * vertical * ramp(CGFloat(min(x, w - 1 - x))))
                }
            }
            guard let data = CGDataProvider(data: Data(px) as CFData) else { return nil }
            return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }
}
