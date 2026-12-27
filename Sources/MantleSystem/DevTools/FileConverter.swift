import Foundation
import ImageIO
import CoreGraphics
import AVFoundation
import UniformTypeIdentifiers
import MantleCore

/// Converts images (ImageIO) and screen recordings (AVFoundation) dropped on the shelf.
/// Results go next to the original; the original is never changed.
public enum FileConverter {
    public struct Failure: Error, LocalizedError {
        public var message: String
        public var errorDescription: String? { message }
    }

    public struct Output: Sendable {
        public var url: URL
        public var bytes: Int64
        public var originalBytes: Int64
    }

    /// Image types this Mac's ImageIO can write (WebP writing depends on the macOS version).
    public static let writableImageTypes: Set<String> = {
        Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
    }()

    public static func options(for url: URL) -> [ConvertTarget] {
        guard let source = ConvertSource(url: url) else { return [] }
        return ConvertTarget.options(for: source, writableImageTypes: writableImageTypes)
    }

    /// Converts `input`. If the folder next to it can't be written (a read-only disk, a mail
    /// attachment), the result goes to Downloads instead.
    public static func convert(_ input: URL, _ request: ConvertRequest, progress: (@Sendable (Double) -> Void)? = nil) async throws -> Output {
        let fm = FileManager.default
        var folder = input.deletingLastPathComponent()
        if !fm.isWritableFile(atPath: folder.path) {
            folder = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        }
        // Made under a name nobody else uses, then moved into place without ever replacing a
        // file: two conversions running at once can want the same name.
        let work = folder.appendingPathComponent(".mantle-\(UUID().uuidString)").appendingPathExtension(request.target.fileExtension)
        defer { try? fm.removeItem(at: work) }
        switch request.target {
        case .mp4: try await exportMovie(input, to: work, request, progress: progress)
        case .gif where ConvertSource(url: input) == .video: try await makeGIF(input, to: work, request, progress: progress)
        default: try convertImage(input, to: work, request)
        }
        let out = try place(work) { FileConversion.outputURL(for: input, target: request.target, in: folder) }
        return Output(url: out, bytes: fileSize(out), originalBytes: fileSize(input))
    }

    /// Moves `work` to the first name `next` offers that is still free.
    static func place(_ work: URL, next: () -> URL) throws -> URL {
        for _ in 0..<100 {
            let out = next()
            if renamex_np(work.path, out.path, UInt32(RENAME_EXCL)) == 0 { return out }
            let code = errno
            if code == EEXIST { continue }
            // Some disks (exFAT, network shares) can't do that; moveItem also refuses to replace.
            if code == ENOTSUP || code == EINVAL {
                do { try FileManager.default.moveItem(at: work, to: out); return out }
                catch CocoaError.fileWriteFileExists { continue }
            }
            throw Failure(message: "Couldn't save \(out.lastPathComponent): \(String(cString: strerror(code))).")
        }
        throw Failure(message: "Couldn't find a free name for the converted file.")
    }

    static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    // MARK: Images

    static func convertImage(_ input: URL, to out: URL, _ request: ConvertRequest) throws {
        guard let type = request.target.imageTypeIdentifier, writableImageTypes.contains(type) else {
            throw Failure(message: "This Mac can't write \(request.target.title) files.")
        }
        guard let src = CGImageSourceCreateWithURL(input as CFURL, nil), CGImageSourceGetCount(src) > 0 else {
            throw Failure(message: "\(input.lastPathComponent) isn't an image Mantle can read.")
        }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let target = FileConversion.fitted(width: w, height: h, maxSide: request.size.maxSide)
        // A thumbnail at full size is how ImageIO applies the photo's orientation and scales well.
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(target.width, target.height, 1),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            throw Failure(message: "Couldn't read \(input.lastPathComponent).")
        }
        // JPEG has no transparency: put see-through parts on white, not black.
        if request.target == .jpeg, hasAlpha(image), let flat = flatten(image) { image = flat }
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, type as CFString, 1, nil) else {
            throw Failure(message: "Couldn't create the \(request.target.title) file.")
        }
        var destProps: [CFString: Any] = [:]
        if request.target.isLossy { destProps[kCGImageDestinationLossyCompressionQuality] = request.quality }
        // Keep the color profile and capture date, drop GPS.
        if let exif = props[kCGImagePropertyExifDictionary] { destProps[kCGImagePropertyExifDictionary] = exif }
        CGImageDestinationAddImage(dest, image, destProps as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw Failure(message: "Couldn't write the \(request.target.title) file.")
        }
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    static func flatten(_ image: CGImage) -> CGImage? {
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    // MARK: Video

    /// Re-encodes a recording smaller: HEVC at 1080p, or H.264 at 720p (plays everywhere).
    static func exportMovie(_ input: URL, to out: URL, _ request: ConvertRequest, progress: (@Sendable (Double) -> Void)?) async throws {
        let asset = AVURLAsset(url: input)
        let preset = (request.size.maxSide ?? 1920) <= 1280 ? AVAssetExportPreset1280x720 : AVAssetExportPresetHEVC1920x1080
        guard try await asset.load(.isExportable),
              let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw Failure(message: "\(input.lastPathComponent) can't be re-encoded.")
        }
        session.outputURL = out
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        let box = SessionBox(session)
        let ticker = Task { [box] in
            while !Task.isCancelled {
                progress?(Double(box.session.progress))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            box.session.exportAsynchronously { c.resume() }
        }
        ticker.cancel()
        if box.session.status != .completed {
            throw Failure(message: box.session.error?.localizedDescription ?? "Re-encoding failed.")
        }
        progress?(1)
    }

    /// Turns a clip into a looping GIF: frames sampled evenly, scaled to the chosen width.
    static func makeGIF(_ input: URL, to out: URL, _ request: ConvertRequest, progress: (@Sendable (Double) -> Void)?) async throws {
        let asset = AVURLAsset(url: input)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw Failure(message: "\(input.lastPathComponent) has no video.") }
        let plan = FileConversion.gifFrames(duration: duration)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let side = CGFloat(request.size.maxSide ?? 640)
        generator.maximumSize = CGSize(width: side, height: side)
        let tolerance = CMTime(seconds: plan.delay / 2, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, plan.times.count, nil) else {
            throw Failure(message: "Couldn't create the \(request.target.title) file.")
        }
        let fileProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
        CGImageDestinationSetProperties(dest, fileProps)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: plan.delay,
                                                          kCGImagePropertyGIFUnclampedDelayTime: plan.delay]] as CFDictionary
        // The destination expects exactly `count` frames: a frame that can't be decoded repeats
        // the one before it (or the next good one, at the very start).
        var added = 0
        var last: CGImage?
        var missingAtStart = 0
        for (i, t) in plan.times.enumerated() {
            try Task.checkCancellation()
            if let frame = try? await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)).image {
                for _ in 0..<missingAtStart { CGImageDestinationAddImage(dest, frame, frameProps); added += 1 }
                missingAtStart = 0
                CGImageDestinationAddImage(dest, frame, frameProps)
                added += 1
                last = frame
            } else if let last {
                CGImageDestinationAddImage(dest, last, frameProps)
                added += 1
            } else {
                missingAtStart += 1
            }
            progress?(Double(i + 1) / Double(plan.times.count))
        }
        guard added == plan.times.count, CGImageDestinationFinalize(dest) else {
            throw Failure(message: "Couldn't make a GIF from \(input.lastPathComponent).")
        }
    }
}

/// AVAssetExportSession isn't Sendable; it is only read from the progress ticker.
private final class SessionBox: @unchecked Sendable {
    let session: AVAssetExportSession
    init(_ s: AVAssetExportSession) { session = s }
}
