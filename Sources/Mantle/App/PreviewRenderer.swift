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
            model.refreshControls(full: true)
            try? await Task.sleep(for: .seconds(2.5))
            let jobs: [(PanelStyle, ColorScheme, Bool)] = PanelStyle.allCases.map { ($0, .dark, false) }
                + [(.glassList, .light, false), (.glassList, .light, true), (.controlCenter, .dark, true)]
            for (style, scheme, edit) in jobs {
                model.settings.panelStyle = style
                model.editingHome = edit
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
                    try? png.write(to: url.appendingPathComponent("\(style.rawValue)\(light ? "-light" : "")\(edit ? "-edit" : "").png"))
                }
            }
            model.editingHome = false
            model.settings.panelStyle = .glassList
            model.countdown.start(25 * 60)
            model.countdown.pause(at: Date().addingTimeInterval(7 * 60 + 18))
            // Feature pages, light mode.
            let savedColors = model.settings.colorHistory
            for hex in ["#FF9F0A", "#30D158", "#64D2FF", "#BF5AF2", "#FF375F", "#1C1C1E", "#F2F2F7", "#0A84FF", "#3A7BD5"] {
                if let c = RGBA(hex: hex) { model.settings.colorHistory.add(c) }
            }
            model.watchProcesses(true)
            try? await Task.sleep(for: .seconds(3))
            model.sampleProcesses()
            let pages: [(String, AnyView)] = [("page-colors", AnyView(ColorsPage())),
                                             ("page-activity-cpu", AnyView(ActivityPage())),
                                             ("page-timer", AnyView(TimerPage()))]
            for (name, page) in pages {
                let view = ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.78, green: 0.84, blue: 0.95), Color(red: 0.98, green: 0.88, blue: 0.82)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    page
                        .padding(model.theme.padding)
                        .frame(width: model.theme.panelWidth)
                        .background { Color.clear.mantleGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous)) }
                        .environmentObject(model)
                        .environment(\.theme, model.theme)
                        .environment(\.panelStyle, .glassList)
                        .padding(30)
                }
                .frame(width: model.theme.panelWidth + 60)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.colorScheme, .light)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: url.appendingPathComponent("\(name).png"))
                }
            }
            model.watchProcesses(false)
            model.countdown.cancel()
            model.settings.colorHistory = savedColors
            model.settings.panelStyle = original
            NSApp.terminate(nil)
        }
    }
}
