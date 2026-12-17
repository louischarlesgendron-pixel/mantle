import SwiftUI
import MantleCore
import MantleSystem

/// The panel, from the menu bar icon or the notch. Three designs share one structure:
/// a home screen with everything at a glance, and a page per feature you drill into.
struct PanelView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    /// Shown inside the notch panel, which draws its own glass and shape.
    var inNotch = false

    @State private var page: PanelPage? = AppModel.shared.pageToRestore()
    @State private var islandTab: PanelPage = .overview

    private var style: PanelStyle { model.settings.panelStyle }

    var body: some View {
        VStack(spacing: 0) {
            // Glass List keeps its controls in a footer, so its home has no header.
            if style == .glassList && page == nil {
                Color.clear.frame(height: theme.padding)
            } else {
                header
            }
            if PreviewRenderer.isRendering {
                paddedContent // offscreen renders can't draw scroll views
            } else {
                // The reader sits inside the scroll view: wrapped around it, it left the menu-bar
                // window (which sizes itself to the panel) with no height, an empty strip.
                ScrollView {
                    ScrollViewReader { proxy in
                        paddedContent
                            // A widget added in edit mode may land out of view: bring it in.
                            .onChange(of: model.homeHighlight) { _, w in
                                guard let w else { return }
                                withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { proxy.scrollTo(w) }
                            }
                    }
                }
                .scrollIndicators(.never)
                .frame(maxHeight: inNotch ? .infinity : 560)
            }
        }
        .frame(width: theme.panelWidth)
        .font(theme.font())
        .tint(theme.accentColor)
        .environment(\.panelStyle, style)
        .modifier(PanelChrome(theme: theme, style: style, enabled: !inNotch))
        .onReceive(NotificationCenter.default.publisher(for: .mantleOpenPage)) { note in
            if let p = note.object as? PanelPage {
                // Handled here, so it mustn't also reopen this page the next time the panel opens.
                model.requestedPage = nil
                go(p)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .mantleGoBack)) { _ in
            if style == .island {
                // Island shows pages as tabs: Back (and Esc) returns to its Overview tab.
                if islandTab != .overview { islandTab = .overview }
                model.currentPage = "overview"
            } else if page != nil {
                go(nil)
            }
        }
        // Island tabs change from their own buttons too; keep Esc's notion of "inside a page" in step.
        .onChange(of: islandTab) { _, tab in
            if style == .island { model.currentPage = tab.rawValue }
        }
        // The notch panel exists only while open; the menu bar one stays loaded, so it
        // watches its window instead.
        .onAppear {
            model.currentPage = page?.rawValue ?? "overview"
            if inNotch { model.panelAppeared(true) }
        }
        .onDisappear {
            model.rememberPage(page)
            if inNotch { model.panelAppeared(false) }
        }
        .background {
            if !inNotch && !PreviewRenderer.isRendering {
                WindowVisibilityReader { model.panelAppeared($0) }
            }
        }
        .modifier(ForcedScheme(scheme: style == .island ? .dark : nil))
    }

    private var paddedContent: some View {
        content
            .padding(.horizontal, theme.padding)
            .padding(.bottom, theme.padding)
            .padding(.top, 4)
    }

    @ViewBuilder
    private var content: some View {
        if style == .island {
            IslandHome(tab: $islandTab)
        } else if let page {
            page.content
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .trailing).combined(with: .opacity)))
        } else {
            Group {
                switch style {
                case .classic: ClassicHome(open: go)
                case .glassList: GlassListHome(open: go)
                default: ControlCenterHome(open: go)
                }
            }
            .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
        }
    }

    private func go(_ p: PanelPage?) {
        model.currentPage = p?.rawValue ?? "overview"
        if style == .island, let p { islandTab = p; return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { page = p }
    }

    /// Back on the left when you're inside a page (where you'd look for it), the panel's
    /// controls on the right, the same in every style.
    private var header: some View {
        HStack(spacing: 8) {
            if let page, style != .island {
                // Chevron and title are one big target: the old 28-point circle was easy to miss.
                Button { go(nil) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
                            .frame(width: 28, height: 28)
                            .tileSurface(Circle())
                        Text(page.title).font(theme.font(1.1, weight: .bold)).foregroundStyle(Color.primary)
                    }
                    .frame(minHeight: 36)
                    .padding(.trailing, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .help("Back (Esc)")
                .keyboardShortcut("[", modifiers: .command)
            } else {
                Text(style == .island ? islandTab.title : "Mantle").font(theme.font(1.1, weight: .bold))
            }
            Spacer()
            if style != .glassList { UpdatePill() }  // Glass List shows it in its footer
            if style == .controlCenter && page == nil { editButton }
            Button { SettingsWindowController.shared.show() } label: {
                Image(systemName: "gearshape.fill").font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .tileSurface(Circle())
            }
            .buttonStyle(PressStyle())
            .help("Settings")
            Menu {
                Button("Settings…") { SettingsWindowController.shared.show() }
                Divider()
                Button("Quit Mantle") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .tileSurface(Circle())
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            .help("More")
        }
        .padding(.horizontal, theme.padding)
        .padding(.top, inNotch && style == .island ? 6 : theme.padding)
        .padding(.bottom, 8)
        .animation(.smooth(duration: 0.2), value: page)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: model.editingHome)
    }

    /// Control Center's home: the grid button starts editing it (like Glass List's footer button);
    /// while editing it turns into Done.
    @ViewBuilder
    private var editButton: some View {
        if model.editingHome {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { model.editingHome = false }
            } label: {
                Text("Done").font(theme.font(0.9, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 28)
                    .background(Capsule().fill(theme.accentColor))
            }
            .buttonStyle(PressStyle())
            .keyboardShortcut(.defaultAction)
            .help("Done editing")
            .transition(.scale.combined(with: .opacity))
        } else {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { model.editingHome = true }
            } label: {
                Image(systemName: "square.grid.2x2").font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .tileSurface(Circle())
            }
            .buttonStyle(PressStyle())
            .help("Edit Home: add, remove and move controls. You can also hold any control.")
            .accessibilityLabel("Edit Home")
            .transition(.scale.combined(with: .opacity))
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
    let style: PanelStyle
    let enabled: Bool
    func body(content: Content) -> some View {
        if !enabled {
            content
        } else if style == .island {
            let shape = RoundedRectangle(cornerRadius: theme.panelCornerRadius, style: .continuous)
            content.background(shape.fill(.black)).clipShape(shape)
        } else {
            content.panelSurface(theme)
        }
    }
}

extension Notification.Name {
    /// Step back out of the current page (Esc, the mouse's Back button).
    static let mantleGoBack = Notification.Name("app.mantle.goBack")
    /// Any view can ask the panel to show a page (for example "Apps ›" on a System card).
    static let mantleOpenPage = Notification.Name("app.mantle.openPage")
}
