import SwiftUI
import ImageIO
import MantleCore
import MantleSystem

struct ClipboardPage: View {
    @Environment(\.liquidLook) private var liquid
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    @State private var query = ""
    /// In the floating panel, clicking an item pastes it into the previous app.
    var compactRows: Bool
    var onPick: (() -> Void)? = nil

    init(compactRows: Bool, onPick: (() -> Void)? = nil) {
        self.compactRows = compactRows
        self.onPick = onPick
    }

    var body: some View {
        VStack(spacing: theme.cardSpacing) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(QuietText())
                TextField("Search clipboard", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(QuietText())
                }
            }
            .padding(liquid ? 11 : 8)
            .pageTile(radius: theme.cardCornerRadius * 0.7, fill: Color.primary.opacity(0.06))

            let items = model.clipboard.filtered(query)
            if items.isEmpty {
                Card {
                    Text(query.isEmpty ? "Copy something and it shows up here." : "No matches.")
                        .foregroundStyle(QuietText())
                        .frame(maxWidth: .infinity)
                }
            } else {
                LazyVStack(spacing: liquid ? 8 : 4) {
                    ForEach(items) { item in
                        ClipRow(item: item) { paste in
                            model.copyClip(item, paste: paste)
                            onPick?()
                        }
                    }
                }
            }

            if onPick == nil {
                HStack {
                    Button("Paste as Plain Text") { model.pasteAsPlainText() }
                    Spacer()
                    Button("Clear History", role: .destructive) { model.clearClipboardHistory() }
                }
                .buttonStyle(.borderless)
                .font(theme.font(0.88))
            }
        }
    }
}

private struct ClipRow: View {
    @Environment(\.liquidLook) private var liquid
    @EnvironmentObject private var model: AppModel
    @Environment(\.theme) private var theme
    let item: ClipItem
    let choose: (_ paste: Bool) -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(item.pinned ? theme.accentColor : .secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                if item.kind == .image, let url = model.clipboardImageURL(item) {
                    ClipThumbnail(url: url)
                }
                Text(item.preview).lineLimit(2).font(theme.font(0.95))
                HStack(spacing: 6) {
                    Text(item.date, style: .relative)
                    if let app = item.sourceApp { Text("· " + app) }
                }
                .font(theme.font(0.75))
                .foregroundStyle(QuietText())
            }
            Spacer(minLength: 0)
            if hovering || item.pinned {
                Button { model.togglePin(item.id) } label: {
                    Image(systemName: item.pinned ? "pin.fill" : "pin")
                }
                .buttonStyle(.borderless)
                .help(item.pinned ? "Unpin" : "Pin")
            }
        }
        .padding(liquid ? 12 : 8)
        .pageTile(radius: theme.cardCornerRadius * 0.7,
                  fill: hovering ? theme.accentColor.opacity(0.12) : Color.primary.opacity(0.04), hovered: hovering)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { choose(model.accessibilityGranted) }
        .contextMenu {
            Button("Copy") { choose(false) }
            if model.accessibilityGranted { Button("Paste") { choose(true) } }
            Button(item.pinned ? "Unpin" : "Pin") { model.togglePin(item.id) }
            if item.kind == .image, let url = model.clipboardImageURL(item) {
                Button("Open in Preview") { NSWorkspace.shared.open(url) }
            }
            if item.kind == .link, let cleaned = model.urlCleaner.cleanedClipboardText(item.content) {
                Button("Copy Clean Link") {
                    model.pasteboard.write(text: cleaned)
                    model.showToast("Copied clean link", page: .clipboard)
                }
            }
            Divider()
            Button("Delete", role: .destructive) { model.removeClip(item.id) }
        }
        .help("Click to paste. Right-click for more.")
    }

    private var icon: String {
        if item.pinned { return "pin.fill" }
        switch item.kind {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .files: return "doc"
        case .image: return "photo"
        }
    }
}

/// A small, rounded preview of a copied picture. Decoded at thumbnail size (not full
/// resolution) and cached, so a long history of screenshots stays light on memory.
private struct ClipThumbnail: View {
    let url: URL
    @Environment(\.theme) private var theme

    var body: some View {
        if let image = ThumbnailCache.shared.image(for: url) {
            // Sized to the picture itself, so the rounded outline hugs it (a flexible frame
            // left an empty outlined strip beside tall pictures).
            let size = Self.fitted(image.size, maxWidth: 240, maxHeight: 90)
            Image(nsImage: image)
                .resizable()
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: theme.cardCornerRadius * 0.5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: theme.cardCornerRadius * 0.5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                .accessibilityLabel("Copied image")
        } else {
            Label("Image file missing", systemImage: "exclamationmark.triangle")
                .font(theme.font(0.8)).foregroundStyle(QuietText())
        }
    }
}

extension ClipThumbnail {
    static func fitted(_ size: NSSize, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: maxHeight, height: maxHeight) }
        let scale = min(maxWidth / size.width, maxHeight / size.height, 1)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }
}

@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSURL, NSImage>()

    init() { cache.countLimit = 300 }

    func image(for url: URL) -> NSImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 360,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

/// Borderless panels can't take keyboard focus unless they say so.
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// A floating clipboard picker opened with a shortcut (⌃⌥V by default), near the pointer.
@MainActor
final class ClipboardPanelController: NSObject, NSWindowDelegate {
    static let shared = ClipboardPanelController()
    private var panel: NSPanel?

    func toggle() {
        if let panel, panel.isVisible { close(); return }
        show()
    }

    func show() {
        let model = AppModel.shared
        let theme = model.theme
        let liquid = model.settings.showsLiquidLook
        let root = ClipboardPage(compactRows: true, onPick: { [weak self] in self?.close() })
            .padding(theme.padding)
            .frame(width: theme.panelWidth, height: 460)
            .modifier(LiquidEnvironment(on: liquid, insideGlass: true))
            .panelSurface(theme, liquid: liquid)
            .environmentObject(model)
            .environment(\.theme, liquid ? theme.forGlassPage : theme)
            .preferredColorScheme(liquid ? .dark : theme.colorScheme)
            .font(theme.font())
            .tint(liquid ? .white : theme.accentColor)

        let panel = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: theme.panelWidth, height: 460),
                            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.contentView = NSHostingView(rootView: root)
        panel.delegate = self

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        var origin = NSPoint(x: mouse.x - theme.panelWidth / 2, y: mouse.y - 460 - 10)
        if let vf = screen?.visibleFrame {
            origin.x = min(max(origin.x, vf.minX + 8), vf.maxX - theme.panelWidth - 8)
            origin.y = min(max(origin.y, vf.minY + 8), vf.maxY - 460 - 8)
        }
        panel.setFrameOrigin(origin)
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }
}
