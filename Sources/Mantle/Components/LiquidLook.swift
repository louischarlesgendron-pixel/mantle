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
// Every page follows the same rules. The look this replaced is a panel style of its own, "Frost".

private struct LiquidLookKey: EnvironmentKey { static let defaultValue = false }
private struct InsideGlassKey: EnvironmentKey { static let defaultValue = false }
private struct GlassPressedKey: EnvironmentKey { static let defaultValue = false }
private struct LiquidPageKey: EnvironmentKey { static let defaultValue = false }
private struct JiggleKey: EnvironmentKey { static let defaultValue: Jiggle? = nil }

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
    /// Inside an open page of the Control Center look, whose glass holds small text.
    var liquidPage: Bool {
        get { self[LiquidPageKey.self] }
        set { self[LiquidPageKey.self] = newValue }
    }
    /// The home screen is being edited: this piece of glass shakes.
    var jiggle: Jiggle? {
        get { self[JiggleKey.self] }
        set { self[JiggleKey.self] = newValue }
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

extension Theme {
    /// How wide the controls are, the same on the home screen and on every page. A little less
    /// than in the other styles, so the round controls stay close to Control Center's 64 points.
    var controlsWidth: CGFloat { panelWidth - 2 * padding - LiquidTuning.trim }
    /// One square of the Liquid Glass home screen: Control Center's four across, scaled to fill
    /// that width. On a very wide panel the controls stop growing and spread out instead.
    var liquidCell: CGFloat { min(88, ((controlsWidth - 3 * LiquidTuning.gap) / 4).rounded(.down)) }
}

/// Numbers measured from Control Center (macOS 27.3, sRGB, over plain white, grey and black).
enum LiquidTuning {
    /// Control Center's grid is 64-point controls, 12 points apart, four across. That is narrow
    /// next to the other styles, so the controls sit a little further apart here.
    static let cell: CGFloat = 64
    static let gap: CGFloat = 16
    static let trim: CGFloat = 32
    /// Corners of a page's cards and of the rows between them.
    static let cardRadius: CGFloat = 26, rowRadius: CGFloat = 20
    /// Black under the clear glass. With the dim below, white reads as 189, mid grey as 111
    /// and black as 32; Control Center measures 189, 112 and 33.
    static let shade = 0.29
    /// The same with Increase Contrast on.
    static let shadeHighContrast = 0.6
    /// On a page, whose glass holds small text and long lists.
    static let pageShade = 0.42
    /// How much the desktop behind the controls darkens and blurs.
    static let dim = 0.1
    /// With text on the desktop itself (names under the icons, a page's title): dark enough that
    /// white reads over a white window as well as Control Center's own text does.
    static let dimBehindText = 0.26
    static let blur: CGFloat = 1.4
    static let blurBehindText: CGFloat = 2.4
    /// How far past the controls the softening reaches. Control Center's fades over 150 points,
    /// which is why you never see where it starts.
    static let reach: CGFloat = 150
    /// How much of the blur and the dim is left at a distance from the controls' edge (negative:
    /// inside), measured on Control Center over fine stripes.
    static let blurFade: [(distance: CGFloat, amount: CGFloat)] = [
        (-40, 1), (-17, 0.9), (0, 0.66), (15, 0.36), (30, 0.21), (45, 0.13), (60, 0.09), (90, 0.05), (120, 0.02), (150, 0)]
    static let dimFade: [(distance: CGFloat, amount: CGFloat)] = [
        (-40, 1), (0, 0.82), (15, 0.73), (30, 0.61), (45, 0.49), (60, 0.37), (75, 0.26), (90, 0.18), (120, 0.06), (150, 0)]
    /// How strongly the glass bends and enlarges what's behind it near its edges: 1 is Apple's
    /// own clear glass (how it looked at first), 0 none.
    nonisolated(unsafe) static var lens: CGFloat = 0.65
    /// A pressed control: how much white it gains and how far each edge moves out.
    static let pressLight = 0.13
    static let pressGrow: CGFloat = 2
    static let pressIn = Animation.easeOut(duration: 0.1)
    static let pressOut = Animation.easeOut(duration: 0.32)
    /// The panel fades in place, settling by a few points.
    static let fadeIn = 0.26, fadeOut = 0.22
    static let settle: CGFloat = 3

    /// Clear glass needs macOS 26; before that the style draws Frost.
    static var isSupported: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }
}

extension AppSettings {
    /// Whether to draw the Control Center look.
    var showsLiquidLook: Bool { panelStyle == .liquidGlass && LiquidTuning.isSupported }
}

/// Tilts a shape inside its frame. Glass can't be turned with `rotationEffect`: the system draws
/// it in the box around the turned control, so circles stretched into eggs while shaking.
private struct TiltedShape<S: Shape>: Shape {
    let shape: S
    var degrees: Double
    var animatableData: Double {
        get { degrees }
        set { degrees = newValue }
    }
    func path(in rect: CGRect) -> Path {
        // A circle looks the same turned; and untouched shapes keep the system's exact corners.
        if degrees == 0 || shape is Circle { return shape.path(in: rect) }
        return shape.rotation(.degrees(degrees)).path(in: rect)
    }
}

/// One control: clear glass over a dark shade. Lights up and grows while pressed.
struct LiquidTile<S: Shape>: ViewModifier {
    @Environment(\.insideGlass) private var inside
    @Environment(\.glassPressed) private var pressed
    @Environment(\.liquidPage) private var page
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.jiggle) private var jiggle
    @State private var pressedInside = false
    @State private var swung = false
    let base: S
    let highlighted: Bool

    init(shape: S, highlighted: Bool = false) {
        base = shape
        self.highlighted = highlighted
    }

    func body(content: Content) -> some View {
        let tilt = jiggle.map { swung ? $0.degrees : -$0.degrees } ?? 0
        let shape = TiltedShape(shape: base, degrees: tilt)
        // On a page a card holds many buttons: only the pressed one reacts, not the whole card.
        let lit = pressed || (pressedInside && !page)
        let shade = page ? LiquidTuning.pageShade : LiquidTuning.shade
        content
            .environment(\.insideGlass, true)
            .environment(\.glassPressed, false)
            .environment(\.jiggle, nil)
            .rotationEffect(.degrees(tilt))
            .onPreferenceChange(GlassPressKey.self) { pressedInside = $0 }
            .transformPreference(GlassPressKey.self) { $0 = false }
            .background {
                ZStack {
                    if inside {
                        shape.fill(Color.white.opacity(0.1))
                    } else {
                        shape.fill(Color.black.opacity(contrast == .increased ? LiquidTuning.shadeHighContrast : shade))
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
            .animation(jiggle?.animation ?? Jiggle.settle, value: swung)
            .onChange(of: jiggle, initial: true) { _, j in swung = j != nil }
    }
}

/// What lies behind the floating controls and pages: the softened desktop.
struct LiquidSurface: ViewModifier {
    let floating: Bool
    /// Text sits on the desktop itself.
    let text: Bool
    /// The controls' width, and the empty space under the last one.
    let width: CGFloat
    let bottom: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if floating {
            content.background {
                LiquidBackdrop(dim: text ? LiquidTuning.dimBehindText : LiquidTuning.dim,
                               blur: text ? LiquidTuning.blurBehindText : LiquidTuning.blur)
                    .frame(width: width + 2 * LiquidTuning.reach)
                    .padding(.top, -LiquidTuning.reach)
                    .padding(.bottom, bottom - LiquidTuning.reach)
                    .background(GlassLens())
            }
        } else {
            content
        }
    }
}

/// Softens the lens of the clear glass in its window (`LiquidTuning.lens`). The system has no setting
/// for it, so this finds each glass layer before its first frame is drawn and scales the number
/// the system gives it (see `SoftLens`). If a macOS update renames things, nothing matches and
/// the glass is simply Apple's.
private struct GlassLens: NSViewRepresentable {
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) {}

    final class Finder: NSView {
        private var observer: CFRunLoopObserver?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { CFRunLoopObserverInvalidate(observer) }
            observer = nil
            guard window != nil else { return }
            // Ahead of Core Animation's own observer (order 2,000,000), which sends the frame.
            let o = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue,
                                                       true, 1_999_000) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    guard let window = self?.window, window.isVisible, let root = window.contentView?.layer else { return }
                    Self.visit(root)
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
            observer = o
        }

        private static func visit(_ layer: CALayer) {
            SoftLens.adopt(layer)
            for l in layer.sublayers ?? [] { visit(l) }
        }
    }
}

/// Scales the lens of one glass layer whenever the system writes it. While controls shake or move,
/// that happens for every frame and off the main thread, so correcting it afterwards would be too
/// late: the layer gets a subclass of its own that scales the number on the way in.
private enum SoftLens {
    private static let filter = "glassBackground", amount = "inputInnerRefractionAmount"
    private static let path = "filters.\(filter).\(amount)"
    nonisolated(unsafe) private static var mark: UInt8 = 0

    /// What the system last asked for, and what was written instead.
    private final class Last { var system = 0.0, written = 0.0, scale = 1.0 }

    @MainActor static func adopt(_ layer: CALayer) {
        if let last = objc_getAssociatedObject(layer, &mark) as? Last {
            // Only the debug hook changes the strength of glass that is already on screen.
            if last.scale != Double(LiquidTuning.lens) { layer.setValue(last.system, forKeyPath: path) }
            return
        }
        guard let now = glass(in: layer.filters)?.value(forKey: amount) as? NSNumber,
              let soft = subclass(of: type(of: layer)) else { return }
        objc_setAssociatedObject(layer, &mark, Last(), .OBJC_ASSOCIATION_RETAIN)
        object_setClass(layer, soft)
        layer.setValue(now, forKeyPath: path)
    }

    private static func glass(in filters: [Any]?) -> NSObject? {
        (filters as? [NSObject])?.first { ($0.value(forKey: "name") as? String) == filter }
    }

    private static func scaled(_ value: Double, for layer: CALayer) -> Double {
        guard let last = objc_getAssociatedObject(layer, &mark) as? Last else { return value }
        // Our own number handed back unchanged isn't a new wish.
        if abs(value - last.written) < 0.0001, last.scale == Double(LiquidTuning.lens) { return value }
        last.system = value
        last.scale = Double(LiquidTuning.lens)
        last.written = value * last.scale
        return last.written
    }

    private static func subclass(of base: AnyClass) -> AnyClass? {
        let name = "MantleSoftLens_\(NSStringFromClass(base))"
        if let made = NSClassFromString(name) { return made }
        let setPath = #selector(NSObject.setValue(_:forKeyPath:)), setFilters = #selector(setter: CALayer.filters)
        guard let made = objc_allocateClassPair(base, name, 0),
              let pathMethod = class_getInstanceMethod(base, setPath),
              let filtersMethod = class_getInstanceMethod(base, setFilters) else { return nil }
        typealias SetPath = @convention(c) (CALayer, Selector, Any?, NSString) -> Void
        typealias SetFilters = @convention(c) (CALayer, Selector, NSArray?) -> Void
        let superPath = unsafeBitCast(method_getImplementation(pathMethod), to: SetPath.self)
        let superFilters = unsafeBitCast(method_getImplementation(filtersMethod), to: SetFilters.self)
        let onPath: @convention(block) (CALayer, Any?, NSString) -> Void = { layer, value, key in
            if key as String == path, let v = value as? NSNumber {
                superPath(layer, setPath, NSNumber(value: scaled(v.doubleValue, for: layer)), key)
            } else {
                superPath(layer, setPath, value, key)
            }
        }
        let onFilters: @convention(block) (CALayer, NSArray?) -> Void = { layer, filters in
            if let list = filters as? [NSObject], let i = list.firstIndex(where: { ($0.value(forKey: "name") as? String) == filter }),
               let v = list[i].value(forKey: amount) as? NSNumber, let copy = list[i].copy() as? NSObject {
                copy.setValue(scaled(v.doubleValue, for: layer), forKey: amount)
                var changed = list
                changed[i] = copy
                superFilters(layer, setFilters, changed as NSArray)
            } else {
                superFilters(layer, setFilters, filters)
            }
        }
        class_addMethod(made, setPath, imp_implementationWithBlock(onPath), method_getTypeEncoding(pathMethod))
        class_addMethod(made, setFilters, imp_implementationWithBlock(onFilters), method_getTypeEncoding(filtersMethod))
        objc_registerClassPair(made)
        return made
    }
}

/// On an open page, cards fade as they scroll under the title and off the bottom.
/// (Also while the home screen is edited. The rest of the time its rows fade on their own.)
struct LiquidPageEdges: ViewModifier {
    static let top: CGFloat = 10, bottom: CGFloat = 26
    let floating: Bool
    let on: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if floating {
            // Always there, only out of the way when off: adding or removing it would rebuild
            // everything inside.
            content.mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.top)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.bottom)
                }
                .padding(.horizontal, -40)
                .padding(.vertical, on ? 0 : -200)
            }
        } else {
            content
        }
    }
}

/// A row, field or box standing on its own on a page: glass in the Control Center look, a flat
/// fill in the others.
private struct PageTile<S: Shape>: ViewModifier {
    @Environment(\.liquidLook) private var liquid
    let shape: S
    let fill: Color
    let hovered: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if liquid {
            content
                .background(shape.fill(Color.white.opacity(hovered ? 0.12 : 0)).animation(.easeOut(duration: 0.15), value: hovered))
                .modifier(LiquidTile(shape: shape))
        } else {
            content.background(shape.fill(fill))
        }
    }
}

/// A full-width button standing on its own on a page: glass in the Control Center look, the
/// system's button in the others.
struct PageButton: View {
    @Environment(\.liquidLook) private var liquid
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        if liquid {
            Button(action: action) {
                Label(title, systemImage: symbol).fontWeight(.semibold)
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                    .pageTile(Capsule(), fill: .clear)
                    .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
        } else {
            Button(action: action) { Label(title, systemImage: symbol).frame(maxWidth: .infinity) }
                .controlSize(.large)
        }
    }
}

private struct RoundedPageTile: ViewModifier {
    @Environment(\.liquidLook) private var liquid
    let radius: CGFloat
    let fill: Color
    let hovered: Bool
    func body(content: Content) -> some View {
        content.pageTile(RoundedRectangle(cornerRadius: liquid ? LiquidTuning.rowRadius : radius, style: .continuous), fill: fill, hovered: hovered)
    }
}

extension View {
    func pageTile<S: Shape>(_ shape: S, fill: Color, hovered: Bool = false) -> some View {
        modifier(PageTile(shape: shape, fill: fill, hovered: hovered))
    }
    func pageTile(radius: CGFloat, fill: Color, hovered: Bool = false) -> some View {
        modifier(RoundedPageTile(radius: radius, fill: fill, hovered: hovered))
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
    /// them), so glass is never cut in half. Always there, only without effect when off: adding
    /// or removing it would rebuild every control, which showed as a blink when editing began.
    func liquidScrollEdge(_ on: Bool) -> some View {
        scrollTransition(.interactive(timingCurve: .easeOut)) { c, phase in
            c.opacity(!on || phase.isIdentity ? 1 : 0).scaleEffect(!on || phase.isIdentity ? 1 : 0.92)
        }
    }
}

// MARK: - The desktop behind the controls

/// Blurs and dims the desktop behind the controls. The view reaches `LiquidTuning.reach` past
/// them on every side, and both effects fade out over that distance the way Control Center's do.
struct LiquidBackdrop: View {
    var dim = LiquidTuning.dim
    var blur = LiquidTuning.blur
    var body: some View {
        SoftDesktop(dim: dim, blur: blur)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A plain, untinted blur of whatever is behind the window. macOS has no public way to get
/// one (every NSVisualEffectView material adds its own color, which is what made the old panel
/// look like a sheet), so this uses the layer those materials are built on. If a future macOS
/// drops it, the class lookup fails and only the dimming is left: nothing breaks.
private struct SoftDesktop: NSViewRepresentable {
    let dim: Double
    let blur: CGFloat

    func makeNSView(context: Context) -> SoftView { SoftView() }
    func updateNSView(_ view: SoftView, context: Context) {
        view.shade.opacity = Float(dim)
        view.radius = blur
    }

    final class SoftView: NSView {
        private let blur: CALayer = (NSClassFromString("CABackdropLayer") as? CALayer.Type)?.init() ?? CALayer()
        fileprivate let shade = CALayer()
        private var maskSize = CGSize.zero
        fileprivate var radius = LiquidTuning.blur {
            didSet { if radius != oldValue { maskSize = .zero; needsLayout = true } }
        }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            if NSClassFromString("CABackdropLayer") != nil { blur.setValue(true, forKey: "windowServerAware") }
            layer?.addSublayer(blur)
            layer?.addSublayer(shade)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            let size = bounds.size
            guard size.width > 1, size.height > 1, size != maskSize else { return }
            maskSize = size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            blur.frame = bounds
            shade.frame = bounds
            shade.contents = Self.fade(size: size, LiquidTuning.dimFade)
            let make = NSSelectorFromString("filterWithType:")
            if let type = NSClassFromString("CAFilter") as? NSObject.Type, type.responds(to: make),
               let filter = type.perform(make, with: "variableBlur")?.takeUnretainedValue() as? NSObject,
               let mask = Self.fade(size: size, LiquidTuning.blurFade) {
                filter.setValue(radius, forKey: "inputRadius")
                filter.setValue(mask, forKey: "inputMaskImage")
                filter.setValue(true, forKey: "inputNormalizeEdges")
                blur.filters = [filter]
            }
            CATransaction.commit()
        }

        /// Black whose opacity follows `fade` with the distance to the controls' edge. Drawn at
        /// a quarter of the size: it is smooth, and this runs again when the panel's size changes.
        private static func fade(size: CGSize, _ fade: [(distance: CGFloat, amount: CGFloat)]) -> CGImage? {
            let step: CGFloat = 4, corner: CGFloat = 32
            let w = max(2, Int(size.width / step)), h = max(2, Int(size.height / step))
            // The amounts at every whole point, so the loop only looks them up.
            let first = Int(fade.first!.distance), last = Int(fade.last!.distance)
            var table = [UInt8]()
            var i = 0
            for d in first...last {
                while i + 2 < fade.count, CGFloat(d) > fade[i + 1].distance { i += 1 }
                let a = fade[i], b = fade[i + 1]
                table.append(UInt8(255 * (a.amount + (b.amount - a.amount) * (CGFloat(d) - a.distance) / (b.distance - a.distance))))
            }
            let halfW = max(corner, size.width / 2 - LiquidTuning.reach), halfH = max(corner, size.height / 2 - LiquidTuning.reach)
            var px = [UInt8](repeating: 0, count: w * h * 4)
            for y in 0..<h {
                let qy = abs((CGFloat(y) + 0.5) * size.height / CGFloat(h) - size.height / 2) - halfH + corner
                for x in 0..<w {
                    let qx = abs((CGFloat(x) + 0.5) * size.width / CGFloat(w) - size.width / 2) - halfW + corner
                    let ox = max(qx, 0), oy = max(qy, 0)
                    let distance = (ox * ox + oy * oy).squareRoot() + min(max(qx, qy), 0) - corner
                    px[(y * w + x) * 4 + 3] = table[min(max(Int(distance.rounded()), first), last) - first]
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
