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
            let jobs: [(PanelStyle, ColorScheme)] = PanelStyle.allCases.map { ($0, .dark) } + [(.glassList, .light)]
            for (style, scheme) in jobs {
                model.settings.panelStyle = style
                let light = scheme == .light
                let view = ZStack(alignment: .top) {
                    LinearGradient(colors: light
                                   ? [Color(red: 0.78, green: 0.84, blue: 0.95), Color(red: 0.93, green: 0.88, blue: 0.92), Color(red: 0.98, green: 0.88, blue: 0.82)]
                                   : [Color(red: 0.16, green: 0.22, blue: 0.42), Color(red: 0.42, green: 0.25, blue: 0.45), Color(red: 0.85, green: 0.5, blue: 0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    PanelView()
                        .environmentObject(model)
                        .environment(\.theme, model.theme)
                        .environment(\.colorScheme, scheme)
                        .padding(30)
                }
                .frame(width: model.theme.panelWidth + 60)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: url.appendingPathComponent("\(style.rawValue)\(light ? "-light" : "").png"))
                }
            }
            model.settings.panelStyle = original
            NSApp.terminate(nil)
        }
    }
}
