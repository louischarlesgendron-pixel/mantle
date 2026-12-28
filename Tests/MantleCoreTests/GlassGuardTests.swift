import XCTest

/// Guards against a look regression that only shows when the panel gets focus: clear Liquid
/// Glass turns almost see-through in a focused window, so a click on Back (or any field)
/// made the panel wash out. All glass must go through `mantleGlass`, which is regular only.
/// The one exception is `mantleClearGlass`, which only `LiquidTile` may use, over its dark shade.
final class GlassGuardTests: XCTestCase {
    func testNoClearGlassAndNoDirectGlassEffect() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources/Mantle")
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty, "couldn't find the app's sources")
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let name = file.lastPathComponent
            for (i, line) in text.components(separatedBy: "\n").enumerated() {
                let code = line.components(separatedBy: "//").first ?? ""
                if name == "Glass.swift", code.contains("self.glassEffect(.clear, in: shape)") { continue }
                XCTAssertTrue(!code.contains(".mantleClearGlass(") || name == "LiquidLook.swift",
                              "\(name):\(i + 1) uses clear glass without the shade that keeps text readable")
                XCTAssertFalse(code.contains("Glass.clear") || code.range(of: #"Glass\s*=\s*\.clear"#, options: .regularExpression) != nil
                               || code.contains("glassEffect(.clear"),
                               "\(name):\(i + 1) uses clear glass, which washes out when the panel is focused")
                if name != "Glass.swift" {
                    XCTAssertFalse(code.contains(".glassEffect("),
                                   "\(name):\(i + 1) calls glassEffect directly; use mantleGlass(in:)")
                }
            }
        }
    }
}
