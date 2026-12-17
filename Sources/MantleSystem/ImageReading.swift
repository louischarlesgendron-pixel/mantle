import Foundation
import CoreGraphics
import Vision
import ImageIO

/// Reads text and codes out of an image, on the Mac itself (Vision), nothing sent anywhere.
public enum ImageReading {
    /// Text in reading order, one line per line found.
    public static func text(in image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let lines = (request.results ?? [])
            .compactMap { obs -> (CGRect, String)? in obs.topCandidates(1).first.map { (obs.boundingBox, $0.string) } }
            // Top to bottom, then left to right (Vision's origin is bottom-left).
            .sorted { a, b in abs(a.0.midY - b.0.midY) > 0.01 ? a.0.midY > b.0.midY : a.0.minX < b.0.minX }
            .map(\.1)
        return lines.joined(separator: "\n")
    }

    /// Every QR code (and other barcode) payload found.
    public static func codes(in image: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        var seen = Set<String>()
        return (request.results ?? []).compactMap(\.payloadStringValue).filter { seen.insert($0).inserted }
    }

    public static func load(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}
