import SwiftUI
import MantleCore

/// `--render-previews <folder>` draws the panel in each style to PNGs and quits. Used to check
/// layouts on a Mac without Screen Recording permission. Glass is painted, not sampled.
@MainActor
enum PreviewRenderer {
    static var isRendering = false

    static func run(to folder: String) {
        isRendering = true
        let model = AppModel.shared
        let original = model.settings.panelStyle
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        Task { @MainActor in
            // Let the first samples arrive so the numbers are real.
            try? await Task.sleep(for: .seconds(2.5))
            for style in PanelStyle.allCases {
                model.settings.panelStyle = style
                let view = ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.16, green: 0.22, blue: 0.42), Color(red: 0.42, green: 0.25, blue: 0.45),
                                            Color(red: 0.85, green: 0.5, blue: 0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    PanelView()
                        .environmentObject(model)
                        .environment(\.theme, model.theme)
                        .environment(\.colorScheme, .dark)
                        .padding(30)
                }
                .frame(width: model.theme.panelWidth + 60)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.colorScheme, .dark)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: url.appendingPathComponent("\(style.rawValue).png"))
                }
            }
            model.settings.panelStyle = original
            NSApp.terminate(nil)
        }
    }
}
