import XCTest
import CoreImage
import CoreText
@testable import MantleSystem

final class ImageReadingTests: XCTestCase {
    private func render(_ lines: [String]) -> CGImage {
        let w = 900, h = 120 * lines.count + 40
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Helvetica" as CFString, 56, nil)
        for (i, line) in lines.enumerated() {
            let attr = NSAttributedString(string: line, attributes: [.init(kCTFontAttributeName as String): font,
                                                                    .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)])
            ctx.textPosition = CGPoint(x: 30, y: h - 100 - i * 120)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        return ctx.makeImage()!
    }

    func testReadsTextTopToBottom() {
        let text = ImageReading.text(in: render(["Hello Mantle", "Second line 42"]))
        XCTAssertEqual(text.components(separatedBy: "\n"), ["Hello Mantle", "Second line 42"])
    }

    func testReadsQRCode() throws {
        let filter = CIFilter(name: "CIQRCodeGenerator")!
        filter.setValue(Data("https://example.com/mantle".utf8), forKey: "inputMessage")
        let qr = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let padded = qr.composited(over: CIImage(color: .white).cropped(to: qr.extent.insetBy(dx: -60, dy: -60)))
        let image = CIContext().createCGImage(padded, from: padded.extent)!
        XCTAssertEqual(ImageReading.codes(in: image), ["https://example.com/mantle"])
    }
}
