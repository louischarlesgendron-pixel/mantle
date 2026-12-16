import SwiftUI
import MantleCore

/// Closed: a black shape exactly over the camera notch, so nothing shows.
/// Open: the same shape springs down and out into a Liquid Glass panel, and the
/// content fades and scales in from under the notch.
struct NotchRootView: View {
    @ObservedObject var notch: NotchController
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let theme = model.theme
        let open = notch.isOpen
        let notchSize = notch.geometry?.notch.size ?? NotchGeometry.standInSize
        let openSize = notch.openSize
        let size = open ? openSize : CGSize(width: notchSize.width + 2 * NotchController.earRadius,
                                            height: notchSize.height)
        let shape = NotchShape(earRadius: open ? NotchController.earRadius : 6,
                               bottomRadius: open ? theme.panelCornerRadius + 4 : 10)

        ZStack(alignment: .top) {
            // Glass body, with black at the top so it melts into the hardware notch.
            Color.clear
                .mantleGlass(in: shape)
                .overlay {
                    shape.fill(LinearGradient(
                        stops: [.init(color: .black, location: 0),
                                .init(color: .black, location: open ? notchSize.height / openSize.height : 1),
                                .init(color: .black.opacity(open ? 0 : 1), location: open ? (notchSize.height + 28) / openSize.height : 1)],
                        startPoint: .top, endPoint: .bottom))
                }
                .frame(width: size.width, height: size.height)
                .shadow(color: .black.opacity(open ? 0.35 : 0), radius: 18, y: 8)

            PanelView(inNotch: true)
                .frame(width: theme.panelWidth, height: openSize.height - notchSize.height)
                .padding(.top, notchSize.height)
                .opacity(open ? 1 : 0)
                .scaleEffect(open ? 1 : 0.6, anchor: .top)
                .blur(radius: open ? 0 : 10)
                .allowsHitTesting(open)
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(shape)
        }
        .environment(\.theme, theme)
        // Dark, like the notch it grows out of.
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(open ? .spring(response: 0.42, dampingFraction: 0.78)
                        : .spring(response: 0.32, dampingFraction: 0.9), value: open)
    }
}
