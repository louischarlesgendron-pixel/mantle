import XCTest
@testable import MantleCore

final class ClipboardTests: XCTestCase {
    func testNewestFirstAndDedupe() {
        var h = ClipboardHistory()
        h.add(.fromText("one"))
        h.add(.fromText("two"))
        h.add(.fromText("one"))
        XCTAssertEqual(h.items.map(\.content), ["one", "two"])
    }

    func testDedupeKeepsPinAndID() {
        var h = ClipboardHistory()
        h.add(.fromText("keep"))
        let id = h.items[0].id
        h.togglePin(id)
        h.add(.fromText("other"))
        h.add(.fromText("keep"))
        XCTAssertEqual(h.items[0].id, id)
        XCTAssertTrue(h.items[0].pinned)
        XCTAssertEqual(h.items.count, 2)
    }

    func testIgnoresEmptyAndHuge() {
        var h = ClipboardHistory()
        XCTAssertFalse(h.add(.fromText("   \n ")))
        XCTAssertFalse(h.add(.fromText(String(repeating: "x", count: ClipboardHistory.maxContentLength + 1))))
        XCTAssertTrue(h.items.isEmpty)
    }

    func testTrimNeverDropsPinned() {
        var h = ClipboardHistory(maxItems: 3)
        h.add(.fromText("pinned"))
        h.togglePin(h.items[0].id)
        for i in 0..<10 { h.add(.fromText("item \(i)")) }
        XCTAssertEqual(h.items.count, 3)
        XCTAssertTrue(h.items.contains { $0.content == "pinned" && $0.pinned })
        XCTAssertEqual(h.items.filter { !$0.pinned }.map(\.content), ["item 9", "item 8"])
    }

    func testLoweringMaxItemsTrims() {
        var h = ClipboardHistory(maxItems: 50)
        for i in 0..<20 { h.add(.fromText("\(i)")) }
        h.maxItems = 5
        XCTAssertEqual(h.items.count, 5)
        XCTAssertEqual(h.items.first?.content, "19")
    }

    func testSearchIgnoresCaseAndAccentsAndNeedsAllWords() {
        var h = ClipboardHistory()
        h.add(.fromText("Café au lait recipe"))
        h.add(.fromText("Meeting notes"))
        XCTAssertEqual(h.filtered("cafe RECIPE").map(\.content), ["Café au lait recipe"])
        XCTAssertTrue(h.filtered("cafe meeting").isEmpty)
        XCTAssertEqual(h.filtered("").count, 2)
    }

    func testPinnedSortFirstInResults() {
        var h = ClipboardHistory()
        h.add(.fromText("old pinned"))
        h.togglePin(h.items[0].id)
        h.add(.fromText("new"))
        XCTAssertEqual(h.filtered("").map(\.content), ["old pinned", "new"])
    }

    func testClearUnpinned() {
        var h = ClipboardHistory()
        h.add(.fromText("a")); h.add(.fromText("b"))
        h.togglePin(h.items[1].id)
        h.clearUnpinned()
        XCTAssertEqual(h.items.map(\.content), ["a"])
    }

    func testLinkDetection() {
        XCTAssertEqual(ClipItem.fromText(" https://apple.com/mac ").kind, .link)
        XCTAssertEqual(ClipItem.fromText("https://apple.com and more").kind, .text)
        XCTAssertEqual(ClipItem.fromText("apple.com").kind, .text)
    }

    func testPreview() {
        let item = ClipItem.fromText("  line one\n\n   line two  ")
        XCTAssertEqual(item.preview, "line one line two")
        let files = ClipItem(kind: .files, content: "/a/b/one.txt\n/a/two.png")
        XCTAssertEqual(files.preview, "2 files: one.txt, two.png")
    }

    func testPolicySkipsPasswordManagers() {
        XCTAssertFalse(ClipboardPolicy.shouldRecord(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"],
                                                    sourceBundleID: nil, excludedApps: [], ownBundleID: nil))
        XCTAssertFalse(ClipboardPolicy.shouldRecord(types: ["public.utf8-plain-text"], sourceBundleID: "com.bitwarden.desktop",
                                                    excludedApps: ClipboardPolicy.defaultExcludedApps, ownBundleID: nil))
        XCTAssertFalse(ClipboardPolicy.shouldRecord(types: ["public.utf8-plain-text"], sourceBundleID: "me",
                                                    excludedApps: [], ownBundleID: "me"))
        XCTAssertFalse(ClipboardPolicy.shouldRecord(types: [], sourceBundleID: nil, excludedApps: [], ownBundleID: nil))
        XCTAssertTrue(ClipboardPolicy.shouldRecord(types: ["public.utf8-plain-text"], sourceBundleID: "com.apple.Safari",
                                                   excludedApps: ClipboardPolicy.defaultExcludedApps, ownBundleID: "me"))
    }

    func testAutoClear() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let p = AutoClearPolicy(enabled: true, delay: 60)
        XCTAssertFalse(p.shouldClear(lastCopy: t0, now: t0.addingTimeInterval(59)))
        XCTAssertTrue(p.shouldClear(lastCopy: t0, now: t0.addingTimeInterval(60)))
        XCTAssertFalse(p.shouldClear(lastCopy: nil, now: t0))
        XCTAssertFalse(AutoClearPolicy(enabled: false, delay: 1).shouldClear(lastCopy: t0, now: t0.addingTimeInterval(100)))
        XCTAssertFalse(AutoClearPolicy(enabled: true, delay: 0).shouldClear(lastCopy: t0, now: t0.addingTimeInterval(100)))
    }

    func testPersistenceRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = JSONFileStore<ClipboardHistory>(url: dir.appendingPathComponent("sub/clip.json"))
        var h = ClipboardHistory(maxItems: 10)
        h.add(.fromText("hello"))
        h.add(ClipItem(kind: .files, content: "/tmp/x"))
        h.togglePin(h.items[1].id)
        try store.save(h)
        let loaded = try XCTUnwrap(store.load())
        XCTAssertEqual(loaded.items.map(\.content), h.items.map(\.content))
        XCTAssertEqual(loaded.items.map(\.pinned), [false, true])
        XCTAssertEqual(loaded.maxItems, 10)
        try? FileManager.default.removeItem(at: dir)
    }

    func testCorruptFileLoadsAsNil() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        try Data("not json".utf8).write(to: url)
        XCTAssertNil(JSONFileStore<ClipboardHistory>(url: url).load())
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: Images

    private let hashA = String(repeating: "a", count: 64) + ".png"
    private let hashB = String(repeating: "b", count: 64) + ".png"

    func testImageItemPreviewAndSearch() {
        let img = ClipItem.image(fileName: hashA, width: 1200, height: 800, sourceApp: "Preview")
        XCTAssertEqual(img.kind, .image)
        XCTAssertEqual(img.preview, "Image, 1200 × 800")
        XCTAssertEqual(img.imageFileName, hashA)
        XCTAssertNil(ClipItem.fromText("x").imageFileName)
        var h = ClipboardHistory()
        h.add(.fromText("aaaa text"))
        h.add(img)
        // The hash in the file name must not match a search for "aaa"; "image" must.
        XCTAssertEqual(h.filtered("aaa").map(\.kind), [.text])
        XCTAssertEqual(h.filtered("image").map(\.kind), [.image])
        XCTAssertEqual(h.filtered("preview").count, 1)
    }

    func testSameImageTwiceIsOneEntry() {
        var h = ClipboardHistory()
        h.add(.image(fileName: hashA, width: 10, height: 10))
        h.add(.fromText("between"))
        h.add(.image(fileName: hashA, width: 10, height: 10))
        XCTAssertEqual(h.items.count, 2)
        XCTAssertEqual(h.items.first?.kind, .image)
    }

    func testImageFilesInUseAndOrphans() {
        var h = ClipboardHistory()
        h.add(.image(fileName: hashA, width: 1, height: 1))
        h.add(.fromText("t"))
        XCTAssertEqual(h.imageFileNames, [hashA])
        let folder = [hashA, hashB, "notes.txt", "ABC.png", String(repeating: "A", count: 64) + ".png"]
        // Only Mantle-named PNGs that nothing uses get deleted; strays are left alone.
        XCTAssertEqual(ClipImageFiles.orphans(in: folder, referenced: h.imageFileNames), [hashB])
        h.clearAll()
        XCTAssertEqual(ClipImageFiles.orphans(in: folder, referenced: h.imageFileNames), [hashA, hashB])
    }

    func testImageItemsSurviveSaveAndOldFilesStillLoad() throws {
        let h = ClipboardHistory(items: [.image(fileName: hashA, width: 3, height: 4)])
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let back = try d.decode(ClipboardHistory.self, from: e.encode(h))
        XCTAssertEqual(back.items.first?.imageWidth, 3)
        XCTAssertEqual(back.items.first?.imageHeight, 4)
        // A history saved before images existed has no size fields.
        let old = #"{"items":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"text","content":"hi","date":"2026-12-01T00:00:00Z","pinned":false}],"maxItems":200}"#
        let loaded = try d.decode(ClipboardHistory.self, from: Data(old.utf8))
        XCTAssertEqual(loaded.items.first?.content, "hi")
        XCTAssertNil(loaded.items.first?.imageWidth)
    }

    // MARK: Security

    func testFilePathWithNewlineStaysOnePath() throws {
        let odd = "/Users/me/Downloads/report\n/Users/me/.ssh/id_ed25519"
        let item = ClipItem.files([odd, "/b"])
        XCTAssertEqual(item.filePaths, [odd, "/b"])
        let back = try JSONDecoder().decode(ClipItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(back.filePaths, [odd, "/b"])
        // Entries saved by older versions have no list.
        XCTAssertEqual(ClipItem(kind: .files, content: "/a\n/b").filePaths, ["/a", "/b"])
    }

    func testSkipsCopyMadeJustBeforeLeavingAnIgnoredApp() {
        let ignored = ClipboardPolicy.defaultExcludedApps
        func record(_ recent: [String]) -> Bool {
            ClipboardPolicy.shouldRecord(types: ["public.utf8-plain-text"], sourceBundleID: "com.apple.Safari",
                                         recentBundleIDs: recent, excludedApps: ignored, ownBundleID: "me")
        }
        XCTAssertFalse(record(["com.bitwarden.desktop"]))
        XCTAssertFalse(record(["com.apple.finder", "com.1password.1password"]))
        XCTAssertTrue(record(["com.apple.finder", "me"]))
        XCTAssertTrue(record([]))
    }

    func testForgetsOldItemsButNotPinnedOnes() {
        let now = Date(timeIntervalSince1970: 10_000_000)
        func item(_ s: String, days: Double, pinned: Bool = false) -> ClipItem {
            ClipItem(kind: .text, content: s, date: now.addingTimeInterval(-days * 86_400), pinned: pinned)
        }
        var h = ClipboardHistory(items: [item("new", days: 1), item("old", days: 8), item("kept", days: 90, pinned: true)])
        XCTAssertFalse(h.removeExpired(days: 0, now: now), "0 means never")
        XCTAssertEqual(h.items.count, 3)
        XCTAssertTrue(h.removeExpired(days: 7, now: now))
        XCTAssertEqual(h.items.map(\.content), ["new", "kept"])
        XCTAssertFalse(h.removeExpired(days: 7, now: now))
    }

    func testSavedFilesArePrivate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("clip.json")
        let store = JSONFileStore<ClipboardHistory>(url: url)
        for _ in 0..<2 {   // a new file, then a replaced one
            try store.save(ClipboardHistory())
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        }
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int, 0o700)
    }
}
