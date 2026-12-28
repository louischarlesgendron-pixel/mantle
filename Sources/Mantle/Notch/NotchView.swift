import SwiftUI
import MantleCore

/// Two ways to open, by style:
///  - Island: a black shape grows out of the camera notch, like a Dynamic Island.
///  - Glass styles: a Liquid Glass shape grows out of the notch, its "ears" flaring into
///    the menu bar on both sides. Nothing is painted black, so there's no black-to-glass
///    seam. Width and height spring separately (width a little looser), which gives the
///    opening a soft, liquid wobble; the content follows a beat later with its own bounce.
/// Only cheap properties animate and the window never resizes, so it stays smooth.
struct NotchRootView: View {
    @ObservedObject var notch: NotchController
    @EnvironmentObject private var model: AppModel
    /// The Mac's own light or dark mode (read before the panel forces its own scheme).
    @Environment(\.colorScheme) private var systemScheme

    /// Glass List on a glass theme.
    private var glassListOnGlass: Bool {
        model.settings.panelStyle == .glassList && [.liquidGlass, .frosted, .ultraThin, .thin].contains(model.theme.material)
    }

    /// Liquid Glass drawn like Control Center: separate controls, no panel (see LiquidLook.swift).
    private var liquid: Bool { model.settings.showsLiquidLook }

    /// The panel's own light or dark: the theme's choice, else the Mac's.
    private var effectiveScheme: ColorScheme { model.theme.colorScheme ?? systemScheme }

    /// Glass List on glass in light mode: light frosted glass with dark text, like mockup A,
    /// instead of the white-text Control Center look (which needs grey glass to stay readable).
    private var frostedLight: Bool {
        glassListOnGlass && !liquid && LightLook.frosted && effectiveScheme == .light
    }

    /// Glass List on a glass theme gets Control Center's native look (white text on grey
    /// glass). Dark mode always; light mode only with the frosted look turned off.
    private var native: Bool { liquid || (glassListOnGlass && !frostedLight) }

    static let openSpring = Animation.spring(response: 0.5, dampingFraction: 0.66)
    static let closeSpring = Animation.spring(response: 0.3, dampingFraction: 0.92)

    var body: some View {
        let theme = model.theme
        let style = model.settings.panelStyle
        Group {
            if style == .island { island(theme) } else if liquid { liquidNotch(theme) } else { glassNotch(theme) }
        }
        .environment(\.theme, theme)
        .environment(\.nativeLook, native)
        .environment(\.frostedLight, frostedLight)
        // Brighter secondary and tertiary text than the system's grey, so labels such as
        // "User", "Memory" or "of 995 GB" stay readable on light wallpapers too.
        .modifier(NativeTextLevels(on: native))
        // Island is always black, and the native look always uses white vibrant content
        // (as Control Center does in light mode too). Otherwise follow the theme, and with
        // no theme preference, the Mac's own mode.
        .modifier(ForcedScheme(scheme: style == .island || native ? .dark : theme.colorScheme))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(notch.isOpen ? Self.openSpring : Self.closeSpring, value: notch.isOpen)
    }

    /// Nothing at all while closed (see `contentMounted`).
    @ViewBuilder
    private var panel: some View {
        if OpenMotion.emptyPanel { Color.red.opacity(0.4) }
        else if notch.contentMounted { PanelView(inNotch: true) } else { Color.clear }
    }

    private var notchSize: CGSize { notch.geometry?.notch.size ?? NotchGeometry.standInSize }

    /// The controls fade in under the notch, in place, the way Control Center opens.
    private func liquidNotch(_ theme: Theme) -> some View {
        let open = notch.isOpen
        let full = notch.openSize
        let drop = NotchController.liquidDrop
        let slow = OpenMotion.slowMotion
        return panel
            .frame(width: theme.panelWidth, height: full.height - notchSize.height - drop, alignment: .top)
            .padding(.top, notchSize.height + drop)
            .frame(width: full.width, height: full.height, alignment: .top)
            .offset(y: open ? 0 : -LiquidTuning.settle)
            .opacity(open ? 1 : 0)
            .animation(open ? .easeOut(duration: LiquidTuning.fadeIn * slow) : .easeOut(duration: LiquidTuning.fadeOut * slow), value: open)
            .allowsHitTesting(open)
    }

    private func glassNotch(_ theme: Theme) -> some View {
        let open = notch.isOpen
        let full = notch.openSize
        let closed = CGSize(width: notchSize.width + 2 * NotchController.earRadius, height: notchSize.height)
        let t = OpenMotion.current.slowed(OpenMotion.slowMotion)
        // One shape, animated by progress: its bottom corners start at the notch's own
        // corners and travel outward (width leads) and down (height follows). The glass,
        // the contents and the rim are all cut by it, so the panel visibly grows out of
        // the notch. (Animating frame sizes here never interpolated; a shape always does.)
        let shape = RevealShape(progress: open ? 1 : 0, closed: closed, open: full,
                                earRadius: NotchController.earRadius,
                                closedRadius: min(10, notchSize.height / 3),
                                openRadius: theme.panelCornerRadius + 6,
                                widthLead: t.widthLead)

        return panel
            .frame(width: theme.panelWidth, height: full.height - notchSize.height)
            .padding(.top, notchSize.height)
            // The contents settle in just behind the edges: a touch small and soft first.
            .opacity(open ? 1 : 0)
            .blur(radius: open ? 0 : t.contentBlur)
            .scaleEffect(open ? 1 : t.contentScale, anchor: .top)
            .animation(open ? .spring(response: t.contentResponse, dampingFraction: t.contentDamping).delay(t.contentDelay)
                            : .easeIn(duration: 0.2 * OpenMotion.slowMotion), value: open)
            .frame(width: full.width, height: full.height, alignment: .top)
            .background {
                ZStack(alignment: .top) {
                    glassBackground(shape, theme)
                    notchInk(open: open, t: t)
                }
            }
            .clipShape(shape)
            .overlay {
                // A lit rim traces the moving edge, so the growth reads even on clear glass.
                // It waits for the ink to clear: a white outline around black looked pasted on.
                if native {
                    shape.stroke(LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.42), .white.opacity(0.18)],
                                                startPoint: .top, endPoint: .bottom), lineWidth: 1)
                        .opacity(open || NotchBlend.current != .ink ? 1 : 0)
                        .animation(inkAnimation(open: open, t: t), value: open)
                } else if frostedLight {
                    // Frosted glass catches the light along its edge: a bright, even rim.
                    shape.stroke(LinearGradient(colors: [.white.opacity(LightLook.rim * 0.5), .white.opacity(LightLook.rim), .white.opacity(LightLook.rim * 0.7)],
                                                startPoint: .top, endPoint: .bottom), lineWidth: 1)
                        .opacity(open || NotchBlend.current != .ink ? 1 : 0)
                        .animation(inkAnimation(open: open, t: t), value: open)
                }
            }
            .animation(open ? .spring(response: t.shapeResponse, dampingFraction: t.shapeDamping)
                            : .spring(response: t.closeResponse, dampingFraction: 0.95), value: open)
            .shadow(color: .black.opacity(open ? 0.2 : 0), radius: 24, y: 12)
            .animation(.easeOut(duration: 0.25), value: open)
            // Closed, nothing of the panel may show around the hardware notch (its glass,
            // ears and rim used to peek out at the corners). It appears the instant it starts
            // growing, and fades once it has shrunk back into the notch.
            .opacity(open ? 1 : 0)
            .animation(open ? .easeOut(duration: 0.06)
                            : .easeIn(duration: 0.12 * OpenMotion.slowMotion).delay(t.closeResponse * 0.62), value: open)
            .allowsHitTesting(open)
    }

    /// Black brought into the glass where it meets the camera notch, so the two read as one
    /// material instead of a hard black cut-out sitting in clear glass (the notch itself can't
    /// be hidden or recolored). Two parts, both drawn under the contents:
    ///  - the feather: a blurred, notch-shaped black glow that dissolves into the glass below
    ///    the notch and stays while the panel is open;
    ///  - the ink: the whole shape starts solid black, as if the notch itself were stretching,
    ///    and clears to glass as the panel lands. Closing darkens it back into the notch.
    /// Only opacity animates; the blurred layer is drawn once.
    @ViewBuilder
    private func notchInk(open: Bool, t: OpenMotion) -> some View {
        let blend = NotchBlend.current
        if blend != .none {
            ZStack(alignment: .top) {
                // On light frosted glass the full black glow read as a smudge: keep it short and faint.
                NotchFeather(notch: notchSize,
                             reach: frostedLight ? LightLook.featherReach : NotchBlend.featherReach,
                             strength: frostedLight ? LightLook.featherStrength : NotchBlend.featherStrength)
                if blend == .ink {
                    Color.black
                        .opacity(open ? 0 : 1)
                        .animation(inkAnimation(open: open, t: t), value: open)
                }
            }
            .allowsHitTesting(false)
        }
    }

    /// Opening: hold the black while the shape leaves the notch, then clear it as it lands.
    /// Closing: darken quickly, so the panel is black again before it slips into the notch.
    private func inkAnimation(open: Bool, t: OpenMotion) -> Animation {
        open ? .easeOut(duration: t.inkFade).delay(t.inkDelay)
             : .easeIn(duration: t.inkReturn)
    }

    @ViewBuilder
    private func glassBackground<S: Shape>(_ shape: S, _ theme: Theme) -> some View {
        if native {
            let dark = (theme.colorScheme ?? systemScheme) == .dark
            let dim = dark ? NativeLookTuning.dim.dark : NativeLookTuning.dim.light
            // Control Center's backdrop is light glass even with white text on top; the
            // modules carry the contrast. (The panel's contents are forced dark.)
            let glassScheme: ColorScheme = switch NativeLookTuning.glassScheme {
                case 1: .light
                case 2: .dark
                default: systemScheme
            }
            Color.clear.mantleGlass(in: shape, tint: dim > 0 ? Color.black.opacity(dim) : nil)
                .environment(\.colorScheme, glassScheme)
                // Morphing live glass from one appearance to the other made it render solid
                // black for a few seconds (seen in captures). Build a fresh layer instead.
                .id(glassScheme)
        } else if frostedLight {
            // Light glass washed with white: bright and milky, the wallpaper still soft behind.
            Color.clear.mantleGlass(in: shape, tint: LightLook.whiteTint > 0 ? Color.white.opacity(LightLook.whiteTint) : nil)
                .environment(\.colorScheme, .light)
                .id("frosted-light")
        } else {
            Color.clear.mantleGlass(in: shape)
        }
    }

    private func island(_ theme: Theme) -> some View {
        let open = notch.isOpen
        let openSize = notch.openSize
        let size = open ? openSize : CGSize(width: notchSize.width + 2 * NotchController.earRadius, height: notchSize.height)
        let shape = NotchShape(earRadius: open ? NotchController.earRadius : 6,
                               bottomRadius: open ? theme.panelCornerRadius + 6 : 10)
        return ZStack(alignment: .top) {
            shape.fill(Color.black)
                .frame(width: size.width, height: size.height)
                .shadow(color: .black.opacity(open ? 0.3 : 0), radius: 22, y: 10)
            panel
                .frame(width: theme.panelWidth, height: openSize.height - notchSize.height)
                .padding(.top, notchSize.height)
                .opacity(open ? 1 : 0)
                .scaleEffect(open ? 1 : 0.94, anchor: .top)
                .offset(y: open ? 0 : -8)
                .animation(open ? Self.openSpring.delay(0.05) : .easeOut(duration: 0.12), value: open)
                .allowsHitTesting(open)
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(shape)
        }
    }
}

private struct FrostedLightKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Glass List's light frosted look is on (light mode only): modules get a glossy rim.
    var frostedLight: Bool {
        get { self[FrostedLightKey.self] }
        set { self[FrostedLightKey.self] = newValue }
    }
}

/// Glass List's light mode (dark mode is the native look and doesn't read these).
/// Debug hook "light-look:<frosted 0|1>,<whiteTint>,<rim>[,<featherReach>,<featherStrength>]" compares variants live.
enum LightLook {
    /// On: light frosted glass with dark text. Off: the old white-text look on grey glass.
    nonisolated(unsafe) static var frosted = true
    /// White tint on the light glass. Measured on Louis's Mac, more tint reads slightly
    /// greyer, not whiter (0 was the brightest; tiles still stand apart), so none by default.
    nonisolated(unsafe) static var whiteTint: Double = 0
    /// Brightness of the panel's edge highlight.
    nonisolated(unsafe) static var rim: Double = 0.85
    /// The black glow under the notch, shorter and fainter than on dark glass.
    nonisolated(unsafe) static var featherReach: CGFloat = 8
    nonisolated(unsafe) static var featherStrength: Double = 0.35
}

/// Applies a color scheme only when there is one; nil leaves the system's.
struct ForcedScheme: ViewModifier {
    var scheme: ColorScheme?
    func body(content: Content) -> some View {
        if let scheme { content.environment(\.colorScheme, scheme) } else { content }
    }
}


/// The opening motion's springs. `current` is what ships; checks can swap in variants.
struct OpenMotion {
    /// The shape's spring, and how far ahead the width runs of the height (0 = together).
    var shapeResponse = 0.62, shapeDamping = 0.84, widthLead = 0.35
    var contentResponse = 0.42, contentDamping = 0.9, contentDelay = 0.08
    var contentScale = 0.97, contentBlur = 3.0
    /// Closing plays the opening backwards: the panel pulls up, then in, into the notch.
    var closeResponse = 0.42
    /// The notch's black: how long it holds while opening, how long it takes to clear into
    /// glass, and how fast it comes back on close (see `NotchBlend`).
    var inkDelay = 0.1, inkFade = 0.34, inkReturn = 0.2

    nonisolated(unsafe) static var current = OpenMotion()
    /// Checks record the opening slowed down to see every step (1 = real speed).
    nonisolated(unsafe) static var slowMotion = 1.0
    /// Checks only: draw a plain fill instead of the contents, to time the shape alone.
    nonisolated(unsafe) static var emptyPanel = false

    func slowed(_ f: Double) -> OpenMotion {
        guard f != 1 else { return self }
        var m = self
        m.shapeResponse *= f; m.contentResponse *= f; m.contentDelay *= f; m.closeResponse *= f
        m.inkDelay *= f; m.inkFade *= f; m.inkReturn *= f
        return m
    }

    /// Variants compared while tuning (debug hook "motion:<name>").
    static let variants: [String: OpenMotion] = [
        "smooth": OpenMotion(),
        "together": OpenMotion(widthLead: 0),
        "bouncy": OpenMotion(shapeResponse: 0.5, shapeDamping: 0.68, widthLead: 0.35, contentDamping: 0.78),
        "corners": OpenMotion(shapeResponse: 0.52, shapeDamping: 0.85, widthLead: 0.6, contentDelay: 0.08),
    ]
}

/// The panel's outline at any point of the opening. Progress 0 is the closed notch (its
/// bottom corners at the hardware notch's corners), 1 the open panel. The width runs ahead
/// of the height by `widthLead`, so the corners first slide outward, then pour down.
struct RevealShape: Shape {
    var progress: CGFloat
    var closed: CGSize
    var open: CGSize
    var earRadius: CGFloat
    var closedRadius: CGFloat
    var openRadius: CGFloat
    var widthLead: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        // The spring may overshoot past 1: let the size follow (a soft bounce) but not the corners.
        let p = progress
        let lead = max(0, min(widthLead, 0.9))
        let pw = lead > 0 ? min(p / (1 - lead), max(1, p)) : p       // width finishes early
        let ph = p <= lead * 0.4 ? 0 : (p - lead * 0.4) / (1 - lead * 0.4) // height starts a bit later
        let w = closed.width + (open.width - closed.width) * pw
        let h = closed.height + (open.height - closed.height) * max(0, ph)
        let r = closedRadius + (openRadius - closedRadius) * max(0, min(1, p))
        let frame = CGRect(x: rect.midX - w / 2, y: rect.minY, width: w, height: max(h, closed.height))
        return NotchShape(earRadius: earRadius, bottomRadius: r).path(in: frame)
    }
}


/// Sets what `.primary`, `.secondary` and `.tertiary` resolve to inside the panel.
struct NativeTextLevels: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on {
            content.foregroundStyle(Color.white, Color.white.opacity(0.92), Color.white.opacity(0.75))
        } else {
            content
        }
    }
}


/// How the glass panel meets the black camera notch. `feather` ships (Louis's pick); the others stay for
/// side-by-side checks (debug hook "blend:<none|feather|ink>").
enum NotchBlend: String {
    /// Clear glass right up to the notch's hard edge (the old look).
    case none
    /// A soft black glow under the notch, fading into the glass.
    case feather
    /// The feather, plus the panel grows out of the notch black and clears to glass.
    case ink

    nonisolated(unsafe) static var current = NotchBlend.feather
    /// How far below and beside the notch the black dissolves, in points, and how dark it starts.
    nonisolated(unsafe) static var featherReach: CGFloat = 26
    nonisolated(unsafe) static var featherStrength: Double = 0.9
}

/// A blurred copy of the notch's outline, centred under the real one. The core sits behind
/// the hardware notch; what shows is the falloff, which takes the notch's own shape (flat top,
/// rounded bottom) instead of a generic ellipse.
struct NotchFeather: View {
    let notch: CGSize
    let reach: CGFloat
    let strength: Double

    var body: some View {
        // Taller than the notch so the blur has dark to spread past its bottom edge.
        UnevenRoundedRectangle(bottomLeadingRadius: notch.height * 0.6,
                               bottomTrailingRadius: notch.height * 0.6, style: .continuous)
            .fill(Color.black.opacity(strength))
            .frame(width: notch.width + reach * 0.5, height: notch.height + reach * 0.35)
            .blur(radius: reach * 0.55)
            // Room for the blur to spread without being cut at a frame edge.
            .padding(reach)
            .padding(.top, -reach)
            .frame(maxWidth: .infinity, alignment: .top)
            .drawingGroup()
    }
}
