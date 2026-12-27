import XCTest
import Darwin
import ImageIO
import CoreGraphics
import AVFoundation
@testable import MantleSystem
@testable import MantleCore

final class PortScannerTests: XCTestCase {
    /// Opens a real listening socket on 127.0.0.1 and checks lsof sees it as ours.
    func testFindsOwnListener() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThan(fd, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(fd, 1), 0)
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        let port = Int(UInt16(bigEndian: addr.sin_port))

        let found = try PortScanner.scan().first { $0.port == port }
        XCTAssertNotNil(found, "lsof should list port \(port)")
        XCTAssertEqual(found?.pid, getpid())
        XCTAssertEqual(found?.isLocalOnly, true)
        XCTAssertNotNil(PortScanner.workingDirectory(getpid()))
        XCTAssertFalse(PortScanner.isSystemProcess(getpid()))
    }

    func testRefusesToStopItselfOrSystem() {
        XCTAssertEqual(PortScanner.stop(getpid()), .refused)
        XCTAssertEqual(PortScanner.stop(1), .refused)
    }

    func testStopsAChildProcess() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["30"]
        try p.run()
        XCTAssertEqual(PortScanner.stop(p.processIdentifier, grace: 2), .stopped)
        p.waitUntilExit()
        XCTAssertFalse(p.isRunning)
    }
}

final class FileConverterTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mantle-convert-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    /// A 400×200 PNG, half transparent.
    func makePNG() throws -> URL {
        let ctx = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        let url = dir.appendingPathComponent("shot.png")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    func pixelSize(_ url: URL) -> (Int, Int) {
        let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
        let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as! [CFString: Any]
        return (p[kCGImagePropertyPixelWidth] as! Int, p[kCGImagePropertyPixelHeight] as! Int)
    }

    func testPNGToJPEGOnWhiteAndResized() async throws {
        let png = try makePNG()
        XCTAssertEqual(FileConverter.options(for: png).prefix(2), [.jpeg, .png])
        let out = try await FileConverter.convert(png, ConvertRequest(target: .jpeg, size: ConvertSize(maxSide: 100)))
        XCTAssertEqual(out.url.lastPathComponent, "shot.jpg")
        XCTAssertTrue(pixelSize(out.url) == (100, 50))
        XCTAssertGreaterThan(out.bytes, 0)
        // The transparent half became white, not black.
        let img = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(out.url as CFURL, nil)!, 0, nil)!
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: -95, y: -25, width: 100, height: 50))
        XCTAssertGreaterThan(px[0], 230)
        XCTAssertGreaterThan(px[1], 230)
    }

    func testSameFormatKeepsOriginal() async throws {
        let png = try makePNG()
        let before = try Data(contentsOf: png)
        let out = try await FileConverter.convert(png, ConvertRequest(target: .png, size: ConvertSize(maxSide: 200)))
        XCTAssertEqual(out.url.lastPathComponent, "shot (converted).png")
        XCTAssertEqual(try Data(contentsOf: png), before, "the original is never changed")
        XCTAssertTrue(pixelSize(out.url) == (200, 100))
    }

    func testRejectsNonImages() async throws {
        let txt = dir.appendingPathComponent("a.png")
        try Data("not an image".utf8).write(to: txt)
        do {
            _ = try await FileConverter.convert(txt, ConvertRequest(target: .jpeg))
            XCTFail("should throw")
        } catch {}
    }

    /// Writes a 1.5 s, 160×120 H.264 movie of changing colors.
    func makeMovie() async throws -> URL {
        let url = dir.appendingPathComponent("clip.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 120])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 160,
            kCVPixelBufferHeightKey as String: 120])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for i in 0..<45 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let b = buffer!
            CVPixelBufferLockBaseAddress(b, [])
            memset(CVPixelBufferGetBaseAddress(b), Int32(i * 5), CVPixelBufferGetDataSize(b))
            CVPixelBufferUnlockBaseAddress(b, [])
            adaptor.append(b, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    func testMovieToGIF() async throws {
        let movie = try await makeMovie()
        XCTAssertEqual(FileConverter.options(for: movie), [.mp4, .gif])
        let out = try await FileConverter.convert(movie, ConvertRequest(target: .gif, size: ConvertSize(maxSide: 80)))
        XCTAssertEqual(out.url.pathExtension, "gif")
        let src = CGImageSourceCreateWithURL(out.url as CFURL, nil)!
        let seconds = try await AVURLAsset(url: movie).load(.duration).seconds
        XCTAssertEqual(CGImageSourceGetCount(src), FileConversion.gifFrames(duration: seconds).times.count)
        XCTAssertGreaterThan(CGImageSourceGetCount(src), 10)
        XCTAssertLessThanOrEqual(pixelSize(out.url).0, 80)
    }

    func testPlacingNeverReplacesAFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mantle-place-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let work = folder.appendingPathComponent(".work"), taken = folder.appendingPathComponent("a.jpg"), free = folder.appendingPathComponent("b.jpg")
        try Data("new".utf8).write(to: work); try Data("old".utf8).write(to: taken)
        var names = [taken, free]   // someone took the first name after it was picked
        XCTAssertEqual(try FileConverter.place(work) { names.removeFirst() }, free)
        XCTAssertEqual(try String(contentsOf: taken, encoding: .utf8), "old")
        XCTAssertEqual(try String(contentsOf: free, encoding: .utf8), "new")
    }

    func testMovieToSmallerMP4() async throws {
        let movie = try await makeMovie()
        let out = try await FileConverter.convert(movie, ConvertRequest(target: .mp4, size: ConvertSize(maxSide: 1280)))
        XCTAssertEqual(out.url.lastPathComponent, "clip.mp4")
        let duration = try await AVURLAsset(url: out.url).load(.duration).seconds
        XCTAssertEqual(duration, 1.5, accuracy: 0.1)
    }
}

final class DevCleanerTests: XCTestCase {
    var root: String!

    override func setUpWithError() throws {
        // Inside the home folder, because the cleaner refuses to touch anything outside it.
        root = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Caches/mantle-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: root) }

    func write(_ rel: String, bytes: Int) throws {
        let p = (root as NSString).appendingPathComponent(rel)
        try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: URL(fileURLWithPath: p))
    }

    func testSizeAndClearContents() throws {
        try write("cache/a.bin", bytes: 100_000)
        try write("cache/deep/b.bin", bytes: 50_000)
        let cache = (root as NSString).appendingPathComponent("cache")
        let size = try DevCleaner.size(of: cache)
        XCTAssertGreaterThanOrEqual(size, 150_000)
        XCTAssertEqual(try DevCleaner.size(of: (root as NSString).appendingPathComponent("missing")), 0)
        // A symlink inside the cache pointing outside it: the link goes, its target stays.
        let outside = (root as NSString).appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: URL(fileURLWithPath: outside))
        try FileManager.default.createSymbolicLink(atPath: (cache as NSString).appendingPathComponent("link"), withDestinationPath: outside)

        try DevCleaner.deleteContents(of: cache)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache), "the folder itself stays")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside))
    }

    func testRefusesCacheThatIsALink() throws {
        try write("precious/file.txt", bytes: 10)
        let link = (root as NSString).appendingPathComponent("cache")
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: (root as NSString).appendingPathComponent("precious"))
        XCTAssertThrowsError(try DevCleaner.deleteContents(of: link))
        XCTAssertTrue(FileManager.default.fileExists(atPath: (root as NSString).appendingPathComponent("precious/file.txt")))
    }

    func testRefusesOutsideHome() {
        XCTAssertThrowsError(try DevCleaner.deleteContents(of: "/private/tmp"))
        XCTAssertThrowsError(try DevCleaner.deleteNodeModules("/tmp/x/node_modules"))
    }

    func testFindsAndDeletesNodeModules() throws {
        try write("projects/web/package.json", bytes: 10)
        try write("projects/web/node_modules/react/index.js", bytes: 80_000)
        try write("projects/web/node_modules/react/node_modules/x/i.js", bytes: 10)
        try write("projects/api/node_modules/express/index.js", bytes: 20_000)
        try write("projects/.hidden/node_modules/a.js", bytes: 10)
        let found = DevCleaner.findNodeModules(in: [(root as NSString).appendingPathComponent("projects")])
        XCTAssertEqual(found.map(\.projectName), ["web", "api"], "largest first, nested and hidden ones skipped")
        XCTAssertGreaterThanOrEqual(found[0].bytes, 80_000)
        try DevCleaner.deleteNodeModules(found[0].path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: found[0].path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: (found[0].projectPath as NSString).appendingPathComponent("package.json")))
    }
}
