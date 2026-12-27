import XCTest
@testable import MantleCore

final class ListeningPortsTests: XCTestCase {
    // Real `lsof +c 0 -nP -iTCP -sTCP:LISTEN -FpcLn` output shape.
    let sample = """
    p812
    cControl\\x20Center
    Llouis
    f9
    n*:7000
    f10
    n*:7000
    f11
    n*:5000
    p4410
    cnode
    Llouis
    f23
    n127.0.0.1:5173
    f24
    n[::1]:5173
    p5120
    cpostgres
    Llouis
    f7
    n[::1]:5432
    f8
    n127.0.0.1:5432
    p6001
    cPython
    Llouis
    f3
    n*:8000
    """

    func testParsesMergesAndSorts() {
        let ports = ListeningPorts.parse(sample)
        XCTAssertEqual(ports.map(\.port), [5000, 5173, 5432, 7000, 8000])
        let vite = ports.first { $0.port == 5173 }!
        XCTAssertEqual(vite.pid, 4410)
        XCTAssertEqual(vite.command, "node")
        XCTAssertEqual(vite.user, "louis")
        XCTAssertEqual(vite.addresses, ["127.0.0.1", "::1"], "IPv4 and IPv6 sockets are one entry")
        XCTAssertTrue(vite.isLocalOnly)
        XCTAssertEqual(vite.kind, .vite)
        XCTAssertEqual(vite.browserURL.absoluteString, "http://localhost:5173")
        let airplay = ports.first { $0.port == 7000 }!
        XCTAssertEqual(airplay.command, "Control Center", "lsof's \\x20 escapes are decoded")
        XCTAssertEqual(airplay.addresses, ["*"])
        XCTAssertFalse(airplay.isLocalOnly)
        XCTAssertEqual(ports.first { $0.port == 5432 }!.kind, .postgres)
        XCTAssertFalse(ports.first { $0.port == 5432 }!.kind.servesWeb)
        XCTAssertEqual(ports.first { $0.port == 8000 }!.kind, .python)
    }

    func testEmptyAndJunkInput() {
        XCTAssertEqual(ListeningPorts.parse(""), [])
        XCTAssertEqual(ListeningPorts.parse("p12\ncfoo\nnnot-an-address\nn*:99999\n"), [])
        XCTAssertEqual(ListeningPorts.parse("n*:3000\n"), [], "an address before any process is ignored")
    }

    func testAddressSplitting() {
        XCTAssertEqual(ListeningPorts.splitAddress("*:3000")?.0, "*")
        XCTAssertEqual(ListeningPorts.splitAddress("[fe80::1%lo0]:631")?.0, "fe80::1%lo0")
        XCTAssertEqual(ListeningPorts.splitAddress("[fe80::1%lo0]:631")?.1, 631)
        XCTAssertEqual(ListeningPorts.splitAddress("10.0.0.2:22->10.0.0.9:5555")?.1, 22)
        XCTAssertNil(ListeningPorts.splitAddress("localhost"))
    }

    func testKindGuesses() {
        XCTAssertEqual(ListeningPort.Kind.guess(command: "node", port: 9229), .debugger)
        XCTAssertEqual(ListeningPort.Kind.guess(command: "node", port: 3000), .node)
        XCTAssertEqual(ListeningPort.Kind.guess(command: "redis-server", port: 6380), .redis)
        XCTAssertEqual(ListeningPort.Kind.guess(command: "com.docker.backend", port: 8080), .docker)
        XCTAssertEqual(ListeningPort.Kind.guess(command: "Python", port: 8888), .jupyter)
        XCTAssertEqual(ListeningPort.Kind.guess(command: "mystery", port: 27017), .mongo)
        XCTAssertEqual(ListeningPort.Kind.guess(command: "mystery", port: 1234), .other)
    }

    func testSystemExecutablesAreProtected() {
        XCTAssertTrue(ListeningPorts.isSystemExecutable("/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter"))
        XCTAssertTrue(ListeningPorts.isSystemExecutable("/usr/libexec/rapportd"))
        XCTAssertFalse(ListeningPorts.isSystemExecutable("/opt/homebrew/bin/node"))
        XCTAssertFalse(ListeningPorts.isSystemExecutable("/usr/local/bin/postgres"))
        XCTAssertFalse(ListeningPorts.isSystemExecutable(nil))
    }
}

final class FileConversionTests: XCTestCase {
    func testSourcesAndTargets() {
        XCTAssertEqual(ConvertSource(url: URL(fileURLWithPath: "/a/Shot.PNG")), .image)
        XCTAssertEqual(ConvertSource(url: URL(fileURLWithPath: "/a/Recording.mov")), .video)
        XCTAssertNil(ConvertSource(url: URL(fileURLWithPath: "/a/notes.pdf")))
        let all: Set<String> = ["public.jpeg", "public.png", "public.heic", "org.webmproject.webp"]
        XCTAssertEqual(ConvertTarget.options(for: .image, writableImageTypes: all), [.jpeg, .png, .heic, .webp])
        XCTAssertEqual(ConvertTarget.options(for: .image, writableImageTypes: ["public.jpeg", "public.png"]), [.jpeg, .png],
                       "formats this Mac can't write aren't offered")
        XCTAssertEqual(ConvertTarget.options(for: .video, writableImageTypes: []), [.mp4, .gif])
    }

    func testFittedNeverEnlargesAndKeepsShape() {
        XCTAssertTrue(FileConversion.fitted(width: 4000, height: 3000, maxSide: 2048) == (2048, 1536))
        XCTAssertTrue(FileConversion.fitted(width: 1000, height: 3000, maxSide: 1280) == (427, 1280))
        XCTAssertTrue(FileConversion.fitted(width: 800, height: 600, maxSide: 2048) == (800, 600))
        XCTAssertTrue(FileConversion.fitted(width: 800, height: 600, maxSide: nil) == (800, 600))
        XCTAssertTrue(FileConversion.fitted(width: 1921, height: 1081, maxSide: nil, even: true) == (1920, 1080))
        XCTAssertTrue(FileConversion.fitted(width: 5000, height: 1, maxSide: 100) == (100, 1))
    }

    func testOutputNamesNeverOverwrite() {
        let png = URL(fileURLWithPath: "/Users/me/Desktop/Shot.png")
        var taken: Set<String> = []
        XCTAssertEqual(FileConversion.outputURL(for: png, target: .jpeg, exists: { taken.contains($0) }).path, "/Users/me/Desktop/Shot.jpg")
        taken.insert("/Users/me/Desktop/Shot.jpg")
        XCTAssertEqual(FileConversion.outputURL(for: png, target: .jpeg, exists: { taken.contains($0) }).lastPathComponent, "Shot (converted).jpg")
        taken.insert("/Users/me/Desktop/Shot (converted).jpg")
        XCTAssertEqual(FileConversion.outputURL(for: png, target: .jpeg, exists: { taken.contains($0) }).lastPathComponent, "Shot (converted 2).jpg")
        // Resizing a PNG to PNG must not write over the original, even if exists() says no.
        XCTAssertEqual(FileConversion.outputURL(for: png, target: .png, exists: { _ in false }).lastPathComponent, "Shot (converted).png")
        let jpeg = URL(fileURLWithPath: "/tmp/p.jpeg")
        XCTAssertEqual(FileConversion.outputURL(for: jpeg, target: .jpeg, exists: { _ in false }).lastPathComponent, "p.jpg",
                       ".jpeg → .jpg is a different file")
        XCTAssertEqual(FileConversion.outputURL(for: png, target: .gif, in: URL(fileURLWithPath: "/Users/me/Downloads"), exists: { _ in false }).path,
                       "/Users/me/Downloads/Shot.gif")
    }

    func testGIFFramePlan() {
        let short = FileConversion.gifFrames(duration: 2, fps: 12, maxFrames: 240)
        XCTAssertEqual(short.times.count, 24)
        XCTAssertEqual(short.delay, 2.0 / 24, accuracy: 1e-9)
        XCTAssertEqual(short.times.first, 0)
        XCTAssertLessThan(short.times.last!, 2)
        let long = FileConversion.gifFrames(duration: 120, fps: 12, maxFrames: 240)
        XCTAssertEqual(long.times.count, 240, "long clips get fewer frames a second, not a huge file")
        XCTAssertEqual(long.delay, 0.5, accuracy: 1e-9)
        XCTAssertEqual(FileConversion.gifFrames(duration: 0).times, [0])
        XCTAssertEqual(FileConversion.gifFrames(duration: 0.01).times.count, 1)
    }

    func testRequestAndSizes() {
        XCTAssertEqual(ConvertRequest(target: .gif).size.maxSide, 640)
        XCTAssertEqual(ConvertRequest(target: .png).size, .original)
        XCTAssertEqual(ConvertRequest(target: .jpeg, quality: 7).quality, 1)
        XCTAssertTrue(ConvertSize.presets(for: .mp4).contains(.standard(for: .mp4)))
        XCTAssertEqual(FileConversion.sizeChange(from: 1000, to: 320), "68% smaller")
        XCTAssertEqual(FileConversion.sizeChange(from: 1000, to: 1120), "12% larger")
        XCTAssertEqual(FileConversion.sizeChange(from: 1000, to: 1001), "Same size")
        XCTAssertEqual(FileConversion.sizeChange(from: 0, to: 10), "")
    }
}

final class DevCleanupTests: XCTestCase {
    let home = "/Users/me"

    func testCatalogIsSane() {
        XCTAssertEqual(Set(DevCleanup.catalog.map(\.id)).count, DevCleanup.catalog.count, "no duplicate ids")
        XCTAssertEqual(Set(DevCleanup.catalog.map(\.id)), Set(CleanupTarget.ID.allCases))
        for t in DevCleanup.catalog where t.method == .deleteContents {
            for p in t.resolvedPaths(home: home) {
                XCTAssertTrue(DevCleanup.isSafeToDelete(p, home: home), "\(t.title): \(p) must be clearable")
            }
        }
        XCTAssertEqual(DevCleanup.target(.derivedData).resolvedPaths(home: home), ["/Users/me/Library/Developer/Xcode/DerivedData"])
    }

    func testDeleteSafety() {
        let ok = ["/Users/me/Library/Developer/Xcode/DerivedData/App-abc", "/Users/me/.npm/_cacache",
                  "/Users/me/Coding Projects/app/node_modules"]
        for p in ok { XCTAssertTrue(DevCleanup.isSafeToDelete(p, home: home), p) }
        let refused = ["/Users/me", "/Users/me/", "/Users/me/Library", "/Users/me/Library/Caches", "/Users/me/Documents",
                       "/Users/me/Coding Projects", "/Users/me/.ssh", "/Users/meg/Library/Caches/x", "/Library/Caches/x",
                       "/", "relative/path", "/Users/me/Library/Caches/../..", "/Users/me/Library/Developer",
                       "/Users/other/Library/Caches/pip"]
        for p in refused { XCTAssertFalse(DevCleanup.isSafeToDelete(p, home: home), p) }
        XCTAssertFalse(DevCleanup.isSafeToDelete("/Users/me/x/y", home: "/"), "a root home folder is never trusted")
    }

    func testNodeModulesRules() {
        XCTAssertTrue(DevCleanup.isDeletableNodeModules("/Users/me/code/app/node_modules", home: home))
        XCTAssertFalse(DevCleanup.isDeletableNodeModules("/Users/me/code/app/node_modules/left-pad/node_modules", home: home),
                       "nested node_modules go with their parent")
        XCTAssertFalse(DevCleanup.isDeletableNodeModules("/Users/me/code/app/src", home: home))
        XCTAssertFalse(DevCleanup.isDeletableNodeModules("/Users/me/node_modules", home: home), "too close to home")
        XCTAssertFalse(DevCleanup.isDeletableNodeModules("/opt/app/node_modules", home: home))
        XCTAssertTrue(DevCleanup.skipWhileScanning(".git"))
        XCTAssertTrue(DevCleanup.skipWhileScanning("Library"))
        XCTAssertFalse(DevCleanup.skipWhileScanning("web"))
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        XCTAssertTrue(DevCleanup.isStale(lastUsed: now.addingTimeInterval(-31 * 86_400), now: now))
        XCTAssertFalse(DevCleanup.isStale(lastUsed: now.addingTimeInterval(-29 * 86_400), now: now))
    }

    func testExpand() {
        XCTAssertEqual(DevCleanup.expand("~/Coding Projects", home: home), "/Users/me/Coding Projects")
        XCTAssertEqual(DevCleanup.expand("~", home: home), home)
        XCTAssertEqual(DevCleanup.expand("/abs", home: home), "/abs")
    }

    func testSimctlParsing() {
        let json = """
        {"devices":{
          "com.apple.CoreSimulator.SimRuntime.iOS-17-0":[
            {"udid":"AAA","name":"iPhone 15","isAvailable":false,"dataPath":"/Users/me/Library/Developer/CoreSimulator/Devices/AAA/data"}],
          "com.apple.CoreSimulator.SimRuntime.iOS-26-0":[
            {"udid":"BBB","name":"iPhone 17","isAvailable":true,"dataPath":"/x/BBB/data"},
            {"udid":"CCC","name":"iPad","isAvailable":false}]
        }}
        """
        let gone = DevCleanup.unavailableSimulators(json: Data(json.utf8))
        XCTAssertEqual(gone.map(\.udid), ["AAA", "CCC"])
        XCTAssertEqual(gone.first?.dataPath, "/Users/me/Library/Developer/CoreSimulator/Devices/AAA/data")
        XCTAssertTrue(DevCleanup.unavailableSimulators(json: Data("nope".utf8)).isEmpty)
    }

    func testDockerParsing() {
        XCTAssertEqual(DevCleanup.parseDockerSize("0B"), 0)
        XCTAssertEqual(DevCleanup.parseDockerSize("512kB"), 512_000)
        XCTAssertEqual(DevCleanup.parseDockerSize("1.25GB"), 1_250_000_000)
        XCTAssertEqual(DevCleanup.parseDockerSize("3.4TB"), 3_400_000_000_000)
        XCTAssertNil(DevCleanup.parseDockerSize("lots"))
        let df = "Images\t12.5GB\t8GB (64%)\nContainers\t300MB\t300MB (100%)\nLocal Volumes\t2GB\t1GB (50%)\nBuild Cache\t4GB\t4GB\n"
        let usage = DevCleanup.dockerUsage(df)
        XCTAssertEqual(usage?.total, 18_800_000_000)
        XCTAssertEqual(usage?.reclaimable, 12_300_000_000, "volumes aren't pruned, so they don't count")
        XCTAssertNil(DevCleanup.dockerUsage("Cannot connect to the Docker daemon"))
        let prune = "Deleted build cache objects:\nabc\n\nTotal reclaimed space: 2.1GB\n"
        XCTAssertEqual(DevCleanup.dockerReclaimed(prune), 2_100_000_000)
        XCTAssertNil(DevCleanup.dockerReclaimed("nothing"))
    }

    func testRefusesCacheFolderThatIsALink() {
        let home = "/Users/me", cache = "/Users/me/Library/Caches/Yarn"
        XCTAssertTrue(DevCleanup.isInPlace(cache, resolved: cache, home: home, resolvedHome: home))
        XCTAssertFalse(DevCleanup.isInPlace(cache, resolved: "/Users/me/Library/Keychains", home: home, resolvedHome: home))
        XCTAssertFalse(DevCleanup.isInPlace("/tmp/x", resolved: "/tmp/x", home: home, resolvedHome: home))
        // A home folder that is itself reached through a link is fine.
        XCTAssertTrue(DevCleanup.isInPlace(cache, resolved: "/Volumes/Big/me/Library/Caches/Yarn", home: home, resolvedHome: "/Volumes/Big/me"))
    }
}
