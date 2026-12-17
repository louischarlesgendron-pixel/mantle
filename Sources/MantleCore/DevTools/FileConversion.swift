import Foundation

/// What a file on the shelf can be turned into. The work itself (ImageIO, AVFoundation)
/// lives in MantleSystem; this decides formats, sizes, names and frame timing.
public enum ConvertSource: String, Sendable {
    case image, video

    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp", "avif"]
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    public init?(fileExtension ext: String) {
        let e = ext.lowercased()
        if Self.imageExtensions.contains(e) { self = .image }
        else if Self.videoExtensions.contains(e) { self = .video }
        else { return nil }
    }

    public init?(url: URL) { self.init(fileExtension: url.pathExtension) }
}

public enum ConvertTarget: String, CaseIterable, Identifiable, Codable, Sendable {
    case jpeg, png, heic, webp, gif, mp4

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .jpeg: return "JPEG"
        case .png: return "PNG"
        case .heic: return "HEIC"
        case .webp: return "WebP"
        case .gif: return "GIF"
        case .mp4: return "Smaller MP4"
        }
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .webp: return "webp"
        case .gif: return "gif"
        case .mp4: return "mp4"
        }
    }

    /// The Uniform Type Identifier ImageIO writes it with (nil for video).
    public var imageTypeIdentifier: String? {
        switch self {
        case .jpeg: return "public.jpeg"
        case .png: return "public.png"
        case .heic: return "public.heic"
        case .webp: return "org.webmproject.webp"
        case .gif: return "com.compuserve.gif"
        case .mp4: return nil
        }
    }

    /// Lossy formats get a quality setting.
    public var isLossy: Bool { self == .jpeg || self == .heic || self == .webp }

    /// The extensions that already are this format (converting to it would only resize).
    var sameFormatExtensions: Set<String> {
        switch self {
        case .jpeg: return ["jpg", "jpeg"]
        case .heic: return ["heic", "heif"]
        case .mp4: return ["mp4", "m4v"]
        default: return [fileExtension]
        }
    }

    /// Targets offered for a source. WebP only when this Mac's ImageIO can write it
    /// (`writableImageTypes`), since some macOS versions only read it.
    public static func options(for source: ConvertSource, writableImageTypes: Set<String>) -> [ConvertTarget] {
        switch source {
        case .image:
            return [.jpeg, .png, .heic, .webp].filter { t in
                t.imageTypeIdentifier.map(writableImageTypes.contains) ?? false
            }
        case .video:
            return [.mp4, .gif]
        }
    }
}

/// How big the result should be: its longest side, in pixels (nil keeps the original size).
public struct ConvertSize: Hashable, Identifiable, Sendable {
    public var maxSide: Int?
    public init(maxSide: Int?) { self.maxSide = maxSide }
    public var id: Int { maxSide ?? 0 }
    public var title: String { maxSide.map { "\($0) px" } ?? "Original size" }

    public static let original = ConvertSize(maxSide: nil)

    public static func presets(for target: ConvertTarget) -> [ConvertSize] {
        switch target {
        case .gif: return [ConvertSize(maxSide: 480), ConvertSize(maxSide: 640), ConvertSize(maxSide: 800)]
        case .mp4: return [ConvertSize(maxSide: 1920), ConvertSize(maxSide: 1280)]
        default: return [.original, ConvertSize(maxSide: 2048), ConvertSize(maxSide: 1280), ConvertSize(maxSide: 800)]
        }
    }

    public static func standard(for target: ConvertTarget) -> ConvertSize {
        switch target {
        case .gif: return ConvertSize(maxSide: 640)
        case .mp4: return ConvertSize(maxSide: 1920)
        default: return .original
        }
    }
}

public struct ConvertRequest: Equatable, Sendable {
    public var target: ConvertTarget
    public var size: ConvertSize
    /// 0...1, for lossy formats.
    public var quality: Double

    public init(target: ConvertTarget, size: ConvertSize? = nil, quality: Double = 0.82) {
        self.target = target
        self.size = size ?? .standard(for: target)
        self.quality = min(1, max(0.1, quality))
    }
}

public enum FileConversion {
    /// Scales (width, height) so the longest side is at most `maxSide`, keeping the shape.
    /// Never enlarges. Odd sizes are rounded to even numbers when `even` (video encoders need it).
    public static func fitted(width: Int, height: Int, maxSide: Int?, even: Bool = false) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (max(width, 0), max(height, 0)) }
        var w = Double(width), h = Double(height)
        if let m = maxSide, m > 0, max(w, h) > Double(m) {
            let s = Double(m) / max(w, h)
            w = (w * s).rounded(); h = (h * s).rounded()
        }
        var iw = max(1, Int(w)), ih = max(1, Int(h))
        if even { iw = max(2, iw - iw % 2); ih = max(2, ih - ih % 2) }
        return (iw, ih)
    }

    /// Where the result goes: next to the original, with the new extension. When that name is
    /// taken (or is the original itself) it becomes "name (converted).ext", "name (converted 2).ext"...
    public static func outputURL(for input: URL, target: ConvertTarget, in folder: URL? = nil,
                                 exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        let dir = folder ?? input.deletingLastPathComponent()
        let base = input.deletingPathExtension().lastPathComponent
        let ext = target.fileExtension
        let plain = dir.appendingPathComponent(base).appendingPathExtension(ext)
        let sameFile = target.sameFormatExtensions.contains(input.pathExtension.lowercased())
            && plain.standardizedFileURL.path == input.standardizedFileURL.path
        if !sameFile && !exists(plain.path) { return plain }
        var n = 1
        while true {
            let name = n == 1 ? "\(base) (converted)" : "\(base) (converted \(n))"
            let url = dir.appendingPathComponent(name).appendingPathExtension(ext)
            if !exists(url.path) { return url }
            n += 1
        }
    }

    /// Frame times for a GIF: `fps` frames a second, but never more than `maxFrames` (a long
    /// clip gets fewer frames a second instead of a huge file). Each frame shows for `delay`.
    public static func gifFrames(duration: Double, fps: Double = 12, maxFrames: Int = 240) -> (times: [Double], delay: Double) {
        guard duration > 0, fps > 0, maxFrames > 0 else { return ([0], 0.1) }
        let rate = min(fps, Double(maxFrames) / duration)
        let count = max(1, Int((duration * rate).rounded(.down)))
        let step = duration / Double(count)
        return ((0..<count).map { Double($0) * step }, step)
    }

    /// "68% smaller", "12% larger", "Same size".
    public static func sizeChange(from original: Int64, to result: Int64) -> String {
        guard original > 0 else { return "" }
        let change = Double(result - original) / Double(original)
        let pct = Int((abs(change) * 100).rounded())
        if pct == 0 { return "Same size" }
        return change < 0 ? "\(pct)% smaller" : "\(pct)% larger"
    }
}
