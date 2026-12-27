import AppKit
import XCTest
@testable import MantleCore
@testable import MantleSystem

/// These run against the real macOS APIs on the CI runner (a real Mac VM).
final class SamplerIntegrationTests: XCTestCase {
    func testCPUTicksAdvanceAndUsageIsSane() throws {
        let a = try XCTUnwrap(SystemSampler.cpuTicks())
        // Burn a little CPU so the counters move.
        var x = 0.0
        for i in 0..<3_000_000 { x += sin(Double(i)) }
        XCTAssertNotEqual(x, 1)
        // The kernel refreshes these counters on its own schedule, not on every read: on
        // Louis's Mac a read 0.3 s later returned exactly the same numbers. Wait (up to 3 s)
        // for the next refresh instead of assuming one landed in a fixed gap.
        var b = try XCTUnwrap(SystemSampler.cpuTicks())
        let deadline = Date().addingTimeInterval(3)
        while b.total == a.total, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
            b = try XCTUnwrap(SystemSampler.cpuTicks())
        }
        XCTAssertGreaterThan(b.total, a.total)
        let u = CPUUsage.between(a, b)
        XCTAssertGreaterThan(u.total, 0)
        XCTAssertLessThanOrEqual(u.total, 1)
    }

    func testMemoryMatchesPhysicalRAM() throws {
        let m = try XCTUnwrap(SystemSampler.memory())
        XCTAssertEqual(m.total, ProcessInfo.processInfo.physicalMemory)
        XCTAssertGreaterThan(m.used, 0)
        XCTAssertLessThanOrEqual(m.used, m.total)
        XCTAssertGreaterThan(m.wired, 0)
    }

    func testDisk() throws {
        let d = try XCTUnwrap(SystemSampler.disk())
        XCTAssertGreaterThan(d.total, 1_000_000_000)
        XCTAssertGreaterThan(d.available, 0)
        XCTAssertLessThanOrEqual(d.available, d.total)
    }

    func testNetworkCountersAreMonotonic() throws {
        let a = try XCTUnwrap(SystemSampler.networkCounters())
        // Generate a little traffic on the loopback-excluded path is not guaranteed in CI,
        // so only check that counters never go backwards and parsing produced numbers.
        Thread.sleep(forTimeInterval: 0.2)
        let b = try XCTUnwrap(SystemSampler.networkCounters())
        XCTAssertGreaterThanOrEqual(b.bytesIn, a.bytesIn)
        XCTAssertGreaterThanOrEqual(b.bytesOut, a.bytesOut)
        XCTAssertGreaterThan(a.bytesIn + a.bytesOut, 0, "a CI runner that checked out code has received bytes")
        let rate = NetworkRate.between(a, b)
        XCTAssertGreaterThanOrEqual(rate.inPerSecond, 0)
    }

    func testLocalIPLooksLikeIPv4WhenPresent() {
        guard let ip = SystemSampler.localIPv4() else { return }
        let parts = ip.split(separator: ".")
        XCTAssertEqual(parts.count, 4)
        XCTAssertTrue(parts.allSatisfy { Int($0).map { (0...255).contains($0) } ?? false })
        XCTAssertFalse(ip.hasPrefix("127."))
    }

    func testBatteryDoesNotCrash() {
        // CI machines have no battery; on a MacBook this returns real data.
        if let b = SystemSampler.battery() {
            XCTAssertTrue((0...100).contains(b.percent))
        }
    }
}

final class PowerIntegrationTests: XCTestCase {
    func testAssertionIsReallyCreatedAndReleased() throws {
        let power = IOKitPowerAssertions()
        let before = IOKitPowerAssertions.ownAssertionCount()
        let token = try power.acquire(preventDisplaySleep: false, reason: "Mantle test")
        XCTAssertEqual(IOKitPowerAssertions.ownAssertionCount(), before + 1)
        power.release(token)
        XCTAssertEqual(IOKitPowerAssertions.ownAssertionCount(), before)
    }

    func testKeepAwakeControllerWithRealIOKit() {
        let power = IOKitPowerAssertions()
        let before = IOKitPowerAssertions.ownAssertionCount()
        let k = KeepAwakeController(provider: power)
        XCTAssertTrue(k.start(.minutes(1), now: Date()))
        XCTAssertEqual(IOKitPowerAssertions.ownAssertionCount(), before + 1)
        XCTAssertTrue(k.tick(now: Date().addingTimeInterval(61)))
        XCTAssertEqual(IOKitPowerAssertions.ownAssertionCount(), before)
    }
}

@MainActor
final class PasteboardIntegrationTests: XCTestCase {
    var pb: NSPasteboard!

    override func setUp() async throws {
        pb = NSPasteboard(name: NSPasteboard.Name("app.mantle.tests.\(UUID().uuidString)"))
    }

    override func tearDown() async throws {
        pb.releaseGlobally()
    }

    func testRecordsNewTextCopy() {
        let monitor = PasteboardMonitor(pasteboard: pb)
        var received: [ClipItem] = []
        monitor.onCopy = { received.append($0) }
        XCTAssertNil(monitor.poll(), "nothing changed yet")
        pb.clearContents()
        pb.setString("hello from a test", forType: .string)
        XCTAssertEqual(monitor.poll()?.content, "hello from a test")
        XCTAssertNil(monitor.poll(), "same change must not be recorded twice")
        XCTAssertEqual(received.count, 1)
    }

    func testSkipsConcealedCopies() {
        let monitor = PasteboardMonitor(pasteboard: pb)
        monitor.shouldRecord = { types, source, _ in
            ClipboardPolicy.shouldRecord(types: types, sourceBundleID: source, excludedApps: [], ownBundleID: nil)
        }
        pb.clearContents()
        pb.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")], owner: nil)
        pb.setString("hunter2", forType: .string)
        XCTAssertNil(monitor.poll())
    }

    func testOwnWritesAreNotRecorded() {
        let monitor = PasteboardMonitor(pasteboard: pb)
        monitor.write(text: "written by Mantle")
        XCTAssertNil(monitor.poll())
        XCTAssertEqual(pb.string(forType: .string), "written by Mantle")
    }

    func testRemembersAppsThatLeftTheFrontUntilTheNextPoll() {
        let monitor = PasteboardMonitor(pasteboard: pb)
        var seen: [[String]] = []
        monitor.shouldRecord = { _, _, recent in seen.append(recent); return recent.isEmpty }
        monitor.appLeftFront("com.bitwarden.desktop")
        pb.clearContents(); pb.setString("hunter2", forType: .string)
        XCTAssertNil(monitor.poll())
        pb.clearContents(); pb.setString("later", forType: .string)
        XCTAssertEqual(monitor.poll()?.content, "later")
        XCTAssertEqual(seen, [["com.bitwarden.desktop"], []])
    }

    func testOwnCopiesAreReportedButClearingIsNot() {
        let monitor = PasteboardMonitor(pasteboard: pb)
        var count = 0
        monitor.onOwnCopy = { count += 1 }
        monitor.write(text: "secret"); monitor.copy(.fromText("again"))
        XCTAssertEqual(count, 2)
        monitor.clear()
        XCTAssertEqual(count, 2)
    }

    func testFileCopies() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mantle-test-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let monitor = PasteboardMonitor(pasteboard: pb)
        pb.clearContents()
        pb.writeObjects([url as NSURL])
        let item = try XCTUnwrap(monitor.poll())
        XCTAssertEqual(item.kind, .files)
        XCTAssertEqual(item.filePaths.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
                       [url.resolvingSymlinksInPath().path])
        // Copying it back puts a file URL on the pasteboard.
        monitor.copy(item)
        let back = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(back?.count, 1)
    }

    func testImageCopiesAreSavedOnceAndCopyBack() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mantle-img-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 6, pixelsHigh: 4,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0))
        let tiff = try XCTUnwrap(rep.tiffRepresentation)
        let monitor = PasteboardMonitor(pasteboard: pb)
        monitor.imageDirectory = dir

        pb.clearContents()
        pb.setData(tiff, forType: .tiff)
        let item = try XCTUnwrap(monitor.poll())
        XCTAssertEqual(item.kind, .image)
        XCTAssertEqual(item.imageWidth, 6)
        XCTAssertEqual(item.imageHeight, 4)
        let name = try XCTUnwrap(item.imageFileName)
        XCTAssertTrue(ClipImageFiles.isOwnFileName(name))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path))

        // The same picture again maps to the same file.
        pb.clearContents()
        pb.setData(tiff, forType: .tiff)
        XCTAssertEqual(try XCTUnwrap(monitor.poll()).imageFileName, name)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 1)

        // Copying it back puts a PNG on the pasteboard and isn't recorded again.
        pb.clearContents()
        pb.setString("something else", forType: .string)
        _ = monitor.poll()
        XCTAssertTrue(monitor.copy(item))
        XCTAssertNotNil(pb.data(forType: .png))
        XCTAssertNil(monitor.poll())

        // Turning capture off keeps saved pictures usable, and stops new ones.
        monitor.recordImages = false
        XCTAssertTrue(monitor.copy(item))
        pb.clearContents()
        pb.setData(tiff, forType: .tiff)
        XCTAssertNil(monitor.poll())
        monitor.recordImages = true

        // A picture whose file was deleted can't be copied back.
        try FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        XCTAssertFalse(monitor.copy(item))
    }

    func testImagesIgnoredWithoutFolderAndTextWins() throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0))
        let monitor = PasteboardMonitor(pasteboard: pb)
        pb.clearContents()
        pb.setData(try XCTUnwrap(rep.tiffRepresentation), forType: .tiff)
        XCTAssertNil(monitor.poll(), "no image folder set: pictures aren't recorded")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mantle-img-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        monitor.imageDirectory = dir
        pb.clearContents()
        pb.declareTypes([.string, .tiff], owner: nil)
        pb.setString("caption", forType: .string)
        pb.setData(try XCTUnwrap(rep.tiffRepresentation), forType: .tiff)
        XCTAssertEqual(monitor.poll()?.kind, .text)
    }

    func testAutoCleanLinkTransform() {
        let monitor = PasteboardMonitor(pasteboard: pb)
        let cleaner = URLCleaner()
        monitor.transformText = { cleaner.cleanedClipboardText($0) }
        pb.clearContents()
        pb.setString("https://example.com/a?utm_source=news&id=7", forType: .string)
        XCTAssertEqual(monitor.poll()?.content, "https://example.com/a?id=7")
        XCTAssertEqual(pb.string(forType: .string), "https://example.com/a?id=7")
        XCTAssertNil(monitor.poll(), "the cleaned write must not loop back as a new copy")
    }

    func testConvertToPlainTextDropsFormatting() throws {
        let monitor = PasteboardMonitor(pasteboard: pb)
        let rich = NSAttributedString(string: "Bold text", attributes: [.font: NSFont.boldSystemFont(ofSize: 20)])
        let rtf = try rich.data(from: NSRange(location: 0, length: rich.length),
                                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        pb.clearContents()
        pb.setData(rtf, forType: .rtf)
        pb.setString("Bold text", forType: .string)
        XCTAssertTrue(monitor.convertToPlainText())
        XCTAssertNil(pb.data(forType: .rtf))
        XCTAssertEqual(pb.string(forType: .string), "Bold text")
    }

    func testClear() {
        let monitor = PasteboardMonitor(pasteboard: pb)
        monitor.write(text: "secret")
        monitor.clear()
        XCTAssertNil(pb.string(forType: .string))
        XCTAssertNil(monitor.poll())
    }
}

final class ActionIntegrationTests: XCTestCase {
    func testAllQuickActionScriptsCompile() {
        for action in QuickAction.allCases {
            for state in [true, false] {
                guard case .appleScript(let source) = action.command(currentlyOn: state) else { continue }
                let script = NSAppleScript(source: source)
                var error: NSDictionary?
                XCTAssertTrue(script?.compileAndReturnError(&error) ?? false, "\(action): \(String(describing: error))")
            }
        }
    }

    func testProcessCommandsPointAtRealExecutables() {
        for action in QuickAction.allCases {
            let paths: [String]
            switch action.command(currentlyOn: false) {
            case .process(let p, _): paths = [p]
            case .processChain(let steps): paths = steps.map(\.path)
            case .appleScript: paths = []
            }
            for p in paths { XCTAssertTrue(FileManager.default.isExecutableFile(atPath: p), p) }
        }
    }

    func testRunProcess() throws {
        XCTAssertEqual(try ActionRunner.runProcess("/bin/echo", ["hi"]), "hi\n")
        XCTAssertThrowsError(try ActionRunner.runProcess("/usr/bin/false", []))
        XCTAssertThrowsError(try ActionRunner.runProcess("/bin/sleep", ["5"], timeout: 0.3))
    }

    func testReadingToggleStateDoesNotCrash() {
        for a in QuickAction.allCases where a.isToggle { _ = ActionRunner.isOn(a) }
    }
}

final class SMCIntegrationTests: XCTestCase {
    func testReadOnlySMCAccess() throws {
        guard let smc = try? SMCClient() else {
            throw XCTSkip("No AppleSMC on this machine (common on CI virtual machines).")
        }
        let keys = smc.allKeys()
        XCTAssertFalse(keys.isEmpty)
        XCTAssertTrue(keys.allSatisfy { $0.count == 4 })
        for t in smc.temperatures() {
            XCTAssertTrue(TemperatureSensors.isPlausible(t.celsius), "\(t.key) = \(t.celsius)")
        }
        // The quick read covers the same CPU sensors, and nothing else once there are some.
        let quick = smc.temperatures(cpuOnly: true)
        let all = smc.temperatures()
        XCTAssertEqual(quick.isEmpty, all.isEmpty)
        if all.contains(where: { $0.group == .cpu }) {
            XCTAssertTrue(quick.allSatisfy { $0.group == .cpu })
        }
        for f in smc.fans() {
            XCTAssertGreaterThanOrEqual(f.maxRPM, f.minRPM)
            XCTAssertGreaterThanOrEqual(f.currentRPM, 0)
        }
    }

    func testWritesAreRefusedWithoutRoot() throws {
        guard getuid() != 0 else { throw XCTSkip("running as root") }
        guard let smc = try? SMCClient(), smc.fanCount > 0 else {
            throw XCTSkip("No fans to test against on this machine.")
        }
        XCTAssertThrowsError(try smc.setFan(0, rpm: 2000), "a normal user must not be able to change fans")
    }
}
