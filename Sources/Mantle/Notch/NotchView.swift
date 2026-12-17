import SwiftUI
import MantleCore

/// Closed: a black shape exactly over the camera notch, so nothing shows.
/// Open: the shape springs down and out into the panel and the content follows a beat
/// later. Only cheap properties animate (shape size, opacity, a small scale): no blur, and
/// the window never resizes, so the spring stays smooth at 120 Hz.
struct NotchRootView: View {
    @ObservedObject var notch: NotchController
    @EnvironmentObject private var model: AppModel

    static let openSpring = Animation.spring(response: 0.42, dampingFraction: 0.8)
    static let closeSpring = Animation.spring(response: 0.3, dampingFraction: 1)

    var body: some View {
        let theme = model.theme
        let style = model.settings.panelStyle
        let open = notch.isOpen
        let notchSize = notch.geometry?.notch.size ?? NotchGeometry.standInSize
        let openSize = notch.openSize
        let size = open ? openSize : CGSize(width: notchSize.width + 2 * NotchController.earRadius,
                                            height: notchSize.height)
        let shape = NotchShape(earRadius: open ? NotchController.earRadius : 6,
                               bottomRadius: open ? theme.panelCornerRadius + 6 : 10)

        ZStack(alignment: .top) {
            body(style: style, shape: shape, open: open, notchHeight: notchSize.height, openHeight: openSize.height)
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
        .environment(\.theme, theme)
        // Island is always black. Otherwise follow the theme, and with no theme preference,
        // the Mac's own light or dark mode (forcing dark here made it look grey on a light Mac).
        .modifier(ForcedScheme(scheme: style == .island ? .dark : theme.colorScheme))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(open ? Self.openSpring : Self.closeSpring, value: open)
    }

    @ViewBuilder
    private func body(style: PanelStyle, shape: NotchShape, open: Bool, notchHeight: CGFloat, openHeight: CGFloat) -> some View {
        if style == .island {
            shape.fill(Color.black)
        } else {
            // Glass, with black only right under the camera so it still melts into the notch.
            Color.clear
                .mantleGlass(in: shape)
                .overlay {
                    shape.fill(LinearGradient(
                        stops: [.init(color: .black, location: 0),
                                .init(color: .black, location: open ? notchHeight / openHeight : 1),
                                .init(color: .black.opacity(open ? 0 : 1), location: open ? (notchHeight + 14) / openHeight : 1)],
                        startPoint: .top, endPoint: .bottom))
                }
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
