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

    static let openSpring = Animation.spring(response: 0.5, dampingFraction: 0.66)
    static let closeSpring = Animation.spring(response: 0.3, dampingFraction: 0.92)

    var body: some View {
        let theme = model.theme
        let style = model.settings.panelStyle
        Group {
            if style == .island { island(theme) } else { glassNotch(theme) }
        }
        .environment(\.theme, theme)
        // Island is always black. Otherwise follow the theme, and with no theme preference,
        // the Mac's own light or dark mode (forcing dark here made it look grey on a light Mac).
        .modifier(ForcedScheme(scheme: style == .island ? .dark : theme.colorScheme))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(notch.isOpen ? Self.openSpring : Self.closeSpring, value: notch.isOpen)
    }

    /// Nothing at all while closed (see `contentMounted`).
    @ViewBuilder
    private var panel: some View {
        if notch.contentMounted { PanelView(inNotch: true) } else { Color.clear }
    }

    private var notchSize: CGSize { notch.geometry?.notch.size ?? NotchGeometry.standInSize }

    private func glassNotch(_ theme: Theme) -> some View {
        let open = notch.isOpen
        let full = notch.openSize
        let closed = CGSize(width: notchSize.width + 2 * NotchController.earRadius, height: notchSize.height)
        let shape = NotchShape(earRadius: NotchController.earRadius,
                               bottomRadius: open ? theme.panelCornerRadius + 6 : notchSize.height / 3)

        return panel
            .frame(width: theme.panelWidth, height: full.height - notchSize.height)
            .padding(.top, notchSize.height)
            .opacity(open ? 1 : 0)
            .scaleEffect(open ? 1 : 0.82, anchor: .top)
            .animation(open ? .spring(response: 0.5, dampingFraction: 0.62).delay(0.06) : .easeOut(duration: 0.1), value: open)
            // Width: looser spring, so the sides overshoot a touch and settle (the wobble).
            .frame(width: open ? full.width : closed.width, alignment: .top)
            .animation(open ? .spring(response: 0.46, dampingFraction: 0.55) : .spring(response: 0.28, dampingFraction: 0.9), value: open)
            // Height: a little slower and firmer, so it pours down after the sides spread.
            .frame(height: open ? full.height : closed.height, alignment: .top)
            .animation(open ? .spring(response: 0.56, dampingFraction: 0.7) : .spring(response: 0.3, dampingFraction: 0.92), value: open)
            .background { Color.clear.mantleGlass(in: shape) }
            .clipShape(shape)
            .shadow(color: .black.opacity(open ? 0.2 : 0), radius: 24, y: 12)
            .opacity(open ? 1 : 0)
            .animation(open ? .easeOut(duration: 0.08) : .easeIn(duration: 0.18).delay(0.12), value: open)
            .allowsHitTesting(open)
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

/// Applies a color scheme only when there is one; nil leaves the system's.
struct ForcedScheme: ViewModifier {
    var scheme: ColorScheme?
    func body(content: Content) -> some View {
        if let scheme { content.environment(\.colorScheme, scheme) } else { content }
    }
}
