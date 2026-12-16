import SwiftUI
import MantleCore
import MantleSystem

/// The window that drops down from the menu bar icon.
struct PanelView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    /// Shown inside the notch panel, which draws its own glass and shape.
    var inNotch = false

    var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            Divider().opacity(0.4)
            ScrollView {
                page(model.selectedFeature)
                    .padding(theme.padding)
            }
            .frame(maxHeight: 560)
        }
        .frame(width: theme.panelWidth)
        .font(theme.font())
        .tint(theme.accentColor)
        .modifier(PanelChrome(theme: theme, enabled: !inNotch))
        .overlay(alignment: .bottom) { toast }
    }

    private var header: some View {
        HStack {
            Text(model.selectedFeature.isToolFeature ? "Tools" : model.selectedFeature.title).font(theme.font(1.15, weight: .bold))
            Spacer()
            Button {
                SettingsWindowController.shared.show()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")
            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.borderless)
            .help("Quit Mantle")
        }
        .padding(.horizontal, theme.padding)
        .padding(.top, theme.padding)
        .padding(.bottom, 6)
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(tabs) { feature in
                Button {
                    withAnimation(.snappy(duration: 0.2)) { model.selectedFeature = feature }
                } label: {
                    Image(systemName: feature.isToolFeature ? "wrench.and.screwdriver" : feature.symbol)
                        .font(.system(size: theme.baseFontSize * 1.1))
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .foregroundStyle(isSelected(feature) ? theme.accentColor : .secondary)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected(feature) ? theme.accentColor.opacity(0.15) : .clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(feature.isToolFeature ? "Tools" : feature.title)
            }
        }
        .padding(.horizontal, theme.padding - 4)
        .padding(.bottom, 8)
    }

    /// One tab per big feature, plus a single Tools tab for the small ones.
    private var tabs: [FeatureID] {
        var out: [FeatureID] = []
        for f in model.settings.orderedEnabledFeatures where f != .alerts {
            if f.isToolFeature {
                if !out.contains(where: \.isToolFeature) { out.append(f) }
            } else {
                out.append(f)
            }
        }
        return out
    }

    private func isSelected(_ f: FeatureID) -> Bool {
        f == model.selectedFeature || (f.isToolFeature && model.selectedFeature.isToolFeature)
    }

    @ViewBuilder
    private func page(_ feature: FeatureID) -> some View {
        switch feature {
        case .system: SystemPage()
        case .fans: FansPage()
        case .clipboard: ClipboardPage(compactRows: false)
        case .windows: WindowsPage()
        case .scratchpad: ScratchpadPage()
        case .keepAwake, .toggles, .quitApps, .colorPicker, .cleanURL, .alerts: ToolsPage()
        }
    }

    @ViewBuilder
    private var toast: some View {
        if let text = model.toast {
            Text(text)
                .font(theme.font(0.9, weight: .medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .shadow(radius: 6, y: 2)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .animation(.snappy, value: model.toast)
        }
    }
}

extension FeatureID {
    var isToolFeature: Bool {
        switch self {
        case .keepAwake, .toggles, .quitApps, .colorPicker, .cleanURL: return true
        default: return false
        }
    }
}

private struct PanelChrome: ViewModifier {
    let theme: Theme
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.panelSurface(theme) } else { content }
    }
}
