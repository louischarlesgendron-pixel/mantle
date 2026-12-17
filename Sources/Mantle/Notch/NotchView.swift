import SwiftUI
import MantleCore

/// Two ways to open, by style:
///  - Island: a black shape grows out of the camera notch, like a Dynamic Island.
///  - Glass styles: a glass card drops from just under the notch, like Control Center
///    drops from the menu bar. It starts as a sliver the notch's width and springs out to
///    full size, with the content fading in a beat later. Nothing black sits beside the
///    notch, so there's no black-to-glass seam.
/// Only cheap properties animate and the window never resizes, so it stays smooth.
struct NotchRootView: View {
    @ObservedObject var notch: NotchController
    @EnvironmentObject private var model: AppModel

    static let openSpring = Animation.spring(response: 0.42, dampingFraction: 0.8)
    static let closeSpring = Animation.spring(response: 0.3, dampingFraction: 1)

    var body: some View {
        let theme = model.theme
        let style = model.settings.panelStyle
        Group {
            if style == .island { island(theme) } else { glassCard(theme) }
        }
        .environment(\.theme, theme)
        // Island is always black. Otherwise follow the theme, and with no theme preference,
        // the Mac's own light or dark mode (forcing dark here made it look grey on a light Mac).
        .modifier(ForcedScheme(scheme: style == .island ? .dark : theme.colorScheme))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(notch.isOpen ? Self.openSpring : Self.closeSpring, value: notch.isOpen)
    }

    private var notchSize: CGSize { notch.geometry?.notch.size ?? NotchGeometry.standInSize }

    /// Gap between the bottom of the menu bar and the card.
    static let cardGap: CGFloat = 6

    private func glassCard(_ theme: Theme) -> some View {
        let open = notch.isOpen
        let full = CGSize(width: theme.panelWidth, height: notch.openSize.height - notchSize.height - Self.cardGap)
        let sliver = CGSize(width: notchSize.width * 0.7, height: 14)
        let size = open ? full : sliver
        let card = RoundedRectangle(cornerRadius: open ? theme.panelCornerRadius + 4 : sliver.height / 2, style: .continuous)

        return PanelView(inNotch: true)
            .frame(width: full.width, height: full.height)
            .opacity(open ? 1 : 0)
            .scaleEffect(open ? 1 : 0.96, anchor: .top)
            .animation(open ? .easeOut(duration: 0.22).delay(0.08) : .easeOut(duration: 0.1), value: open)
            .frame(width: size.width, height: size.height, alignment: .top)
            .background { Color.clear.mantleGlass(in: card) }
            .clipShape(card)
            .shadow(color: .black.opacity(open ? 0.22 : 0), radius: 24, y: 12)
            .opacity(open ? 1 : 0)
            .allowsHitTesting(open)
            .padding(.top, notchSize.height + Self.cardGap)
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
            PanelView(inNotch: true)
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
