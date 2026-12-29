import SwiftUI
import MantleCore

extension Theme {
    /// macOS keeps nested corners concentric: an inner radius is the outer radius
    /// minus the gap between the two edges. Never below 4 so small things stay soft.
    func concentric(_ outer: Double, inset: Double) -> Double { max(4, outer - inset) }
}

extension View {
    /// The real macOS 26 Liquid Glass when the SDK and the system have it, otherwise a
    /// close stand-in: thin material, a soft top highlight and a hairline rim.
    ///
    /// Always the regular variant, never `Glass.clear`: clear glass is drawn frosted while
    /// its window isn't focused, but turns almost fully see-through the moment the window
    /// becomes key (a click on Back, a text field, ...), so the panel suddenly looked washed
    /// out and different. Regular glass looks the same focused or not.
    @ViewBuilder
    func mantleGlass<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if PreviewRenderer.isRendering {
            // Offscreen renders can't sample the desktop, so paint an approximation.
            self.modifier(PaintedGlass(shape: shape))
        } else if #available(macOS 26.0, *) {
            self.glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: shape)
        } else {
            self.modifier(GlassFallback(shape: shape, tint: tint))
        }
        #else
        self.modifier(GlassFallback(shape: shape, tint: tint))
        #endif
    }

    /// Clear Liquid Glass, the kind Control Center's controls are made of. Only `LiquidTile` uses
    /// it, always over a dark shade: on its own, white text can't be read on it.
    @ViewBuilder
    func mantleClearGlass<S: Shape>(in shape: S) -> some View {
        #if compiler(>=6.2)
        if PreviewRenderer.isRendering {
            self.modifier(PaintedGlass(shape: shape))
        } else if #available(macOS 26.0, *) {
            self.glassEffect(.clear, in: shape)
        } else {
            self.modifier(GlassFallback(shape: shape, tint: nil))
        }
        #else
        self.modifier(GlassFallback(shape: shape, tint: nil))
        #endif
    }

    /// Panel surface for the current theme: Liquid Glass, or the theme's material.
    @ViewBuilder
    func panelSurface(_ theme: Theme, liquid: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.panelCornerRadius, style: .continuous)
        if liquid {
            // The menu bar window's own background: dark enough for white text.
            self.mantleGlass(in: shape, tint: .black.opacity(0.3))
        } else if theme.material == .liquidGlass {
            self.mantleGlass(in: shape, tint: theme.tint.map { $0.color.opacity(max(theme.tintOpacity, 0.08)) })
        } else {
            self.background(PanelBackground()).clipShape(shape)
        }
    }
}

private struct GlassFallback<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint { shape.fill(tint) }
                    shape.fill(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0)],
                                              startPoint: .top, endPoint: .center))
                }
            }
            .clipShape(shape)
            .overlay {
                shape.stroke(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)],
                                            startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
            }
    }
}

/// The notch outline: concave "ears" where it meets the top of the screen, like the
/// hardware notch, and big continuous-looking corners at the bottom. Both radii animate,
/// so the shape can grow out of the real notch.
struct NotchShape: Shape {
    var earRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(earRadius, bottomRadius) }
        set { earRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let e = min(earRadius, rect.width / 4, rect.height / 2)
        let b = min(bottomRadius, (rect.width - 2 * e) / 2, rect.height - e)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + e, y: rect.minY + e), control: CGPoint(x: rect.minX + e, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + e, y: rect.maxY - b))
        // Two cubic segments per corner read closer to Apple's squircle than one arc.
        p.addCurve(to: CGPoint(x: rect.minX + e + b, y: rect.maxY),
                   control1: CGPoint(x: rect.minX + e, y: rect.maxY - b * 0.35),
                   control2: CGPoint(x: rect.minX + e + b * 0.35, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - e - b, y: rect.maxY))
        p.addCurve(to: CGPoint(x: rect.maxX - e, y: rect.maxY - b),
                   control1: CGPoint(x: rect.maxX - e - b * 0.35, y: rect.maxY),
                   control2: CGPoint(x: rect.maxX - e, y: rect.maxY - b * 0.35))
        p.addLine(to: CGPoint(x: rect.maxX - e, y: rect.minY + e))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - e, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// What previews draw instead of Liquid Glass.
struct PaintedGlass<S: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let shape: S
    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content
            .background(shape.fill(dark ? Color.white.opacity(0.13) : Color(white: 0.96).opacity(0.82)))
            .background(shape.fill(LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center)))
            .overlay(shape.stroke(LinearGradient(colors: [.white.opacity(dark ? 0.45 : 0.9), .white.opacity(dark ? 0.08 : 0.4)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
    }
}


/// Control Center's look: white "vibrant" text and symbols on see-through glass, in light
/// and dark mode alike; modules are a faint frosted layer with a bright rim; anything that
/// is on turns solid white with an accent-colored symbol.
private struct NativeLookKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var nativeLook: Bool {
        get { self[NativeLookKey.self] }
        set { self[NativeLookKey.self] = newValue }
    }
}

/// Tuning for the native look, so variants can be compared side by side (debug hook "look").
enum NativeLookTuning {
    /// Darkening over the panel's glass so white text always reads: [light Mac, dark Mac].
    /// Almost none: like Control Center, the space between modules is just blurred desktop.
    nonisolated(unsafe) static var dim: (light: Double, dark: Double) = (0.16, 0.30)
    nonisolated(unsafe) static var moduleFill: Double = 0.10
    /// Modules carry the contrast: a grey-glass shade under white text, like Control Center's.
    nonisolated(unsafe) static var moduleShade: Double = 0.0
    /// Which glass to draw under the panel: 0 the Mac's mode, 1 always light, 2 always dark.
    nonisolated(unsafe) static var glassScheme: Int = 2
    nonisolated(unsafe) static var rim: Double = 0.55
}
