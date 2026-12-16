import Foundation

public enum ColorFormat: String, CaseIterable, Codable, Sendable, Identifiable {
    case hex, rgb, hsl, swiftUI

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hex: return "HEX"
        case .rgb: return "RGB"
        case .hsl: return "HSL"
        case .swiftUI: return "SwiftUI"
        }
    }

    /// Components are sRGB, 0...1.
    public func string(red: Double, green: Double, blue: Double) -> String {
        let r = clamp(red), g = clamp(green), b = clamp(blue)
        switch self {
        case .hex:
            return RGBA(red: r, green: g, blue: b).hexString
        case .rgb:
            return "rgb(\(byte(r)), \(byte(g)), \(byte(b)))"
        case .hsl:
            let (h, s, l) = ColorFormat.hsl(r, g, b)
            return "hsl(\(Int(h.rounded())), \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
        case .swiftUI:
            return String(format: "Color(red: %.3f, green: %.3f, blue: %.3f)", r, g, b)
        }
    }

    public static func hsl(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let maxV = max(r, g, b), minV = min(r, g, b)
        let l = (maxV + minV) / 2
        let d = maxV - minV
        guard d > 0 else { return (0, 0, l) }
        let s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV)
        var h: Double
        if maxV == r { h = (g - b) / d + (g < b ? 6 : 0) }
        else if maxV == g { h = (b - r) / d + 2 }
        else { h = (r - g) / d + 4 }
        h *= 60
        return (h, s, l)
    }

    private func clamp(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
    private func byte(_ v: Double) -> Int { Int((v * 255).rounded()) }
}
