import AppKit
import CryptoKit
import MantleCore

/// Watches a pasteboard for new copies. macOS has no change notification for the
/// pasteboard, so this polls `changeCount`, which is cheap.
@MainActor
public final class PasteboardMonitor {
    public let pasteboard: NSPasteboard
    public var onCopy: ((ClipItem) -> Void)?
    /// Every copy by another app, recorded or not (auto-clear must also time copies from
    /// excluded apps such as password managers, which are never recorded).
    public var onAnyChange: (() -> Void)?
    public var shouldRecord: (_ types: [String], _ sourceBundleID: String?) -> Bool = { _, _ in true }
    /// Set by the app; returns cleaned text to put back on the clipboard, or nil.
    public var transformText: ((String) -> String?)?
    /// Where copied images are saved as PNG files (and read back from when re-copied).
    public var imageDirectory: URL?
    /// Record new image copies. Off doesn't affect images already in history.
    public var recordImages = true

    private var lastChangeCount: Int
    private var timer: Timer?
    /// Change counts caused by our own writes, which must not be recorded again.
    private var ownWrites: Set<Int> = []

    public init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        self.lastChangeCount = pasteboard.changeCount
    }

    public func start(interval: TimeInterval = 0.4) {
        stop()
        lastChangeCount = pasteboard.changeCount
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { () -> Void in _ = self?.poll() }
        }
        t.tolerance = interval / 2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Checks once. Public so tests can drive it without waiting for the timer.
    @discardableResult
    public func poll() -> ClipItem? {
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return nil }
        lastChangeCount = count
        if ownWrites.remove(count) != nil { return nil }

        onAnyChange?()
        let types = (pasteboard.types ?? []).map(\.rawValue)
        let source = NSWorkspace.shared.frontmostApplication
        guard shouldRecord(types, source?.bundleIdentifier) else { return nil }
        guard var item = PasteboardMonitor.read(pasteboard, sourceApp: source?.localizedName,
                                                imageDirectory: recordImages ? imageDirectory : nil) else { return nil }

        if item.kind == .text || item.kind == .link, let transformed = transformText?(item.content) {
            write(text: transformed)
            item = ClipItem.fromText(transformed, sourceApp: item.sourceApp)
        }
        onCopy?(item)
        return item
    }

    /// Reads what's on the pasteboard. Files win, then text (rich text often carries a
    /// picture of itself too), then a picture, which is saved into `imageDirectory`.
    public static func read(_ pb: NSPasteboard, sourceApp: String?, imageDirectory: URL? = nil) -> ClipItem? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return ClipItem(kind: .files, content: urls.map(\.path).joined(separator: "\n"), sourceApp: sourceApp)
        }
        if let text = pb.string(forType: .string), !text.isEmpty {
            return ClipItem.fromText(text, sourceApp: sourceApp)
        }
        if let imageDirectory, let saved = saveImage(from: pb, to: imageDirectory) {
            return ClipItem.image(fileName: saved.name, width: saved.width, height: saved.height, sourceApp: sourceApp)
        }
        return nil
    }

    /// Saves the pasteboard's picture as "<sha256>.png". The same picture copied twice
    /// maps to the same file, so it's written once.
    static func saveImage(from pb: NSPasteboard, to directory: URL) -> (name: String, width: Int, height: Int)? {
        let raw = pb.data(forType: .png) ?? pb.data(forType: .tiff)
        guard let raw, raw.count <= ClipImageFiles.maxBytes,
              let rep = NSBitmapImageRep(data: raw), rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
        let png: Data
        if pb.data(forType: .png) != nil {
            png = raw
        } else {
            guard let converted = rep.representation(using: .png, properties: [:]) else { return nil }
            png = converted
        }
        guard png.count <= ClipImageFiles.maxBytes else { return nil }
        let name = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined() + ".png"
        let url = directory.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try png.write(to: url, options: [.atomic])
            } catch {
                NSLog("Mantle: couldn't save copied image: \(error)")
                return nil
            }
        }
        return (name, rep.pixelsWide, rep.pixelsHigh)
    }

    /// Puts an item back on the pasteboard as plain data (no fonts or colors).
    /// Returns false when the item couldn't be put back (an image whose file is gone).
    @discardableResult
    public func copy(_ item: ClipItem) -> Bool {
        switch item.kind {
        case .files:
            pasteboard.clearContents()
            let urls = item.filePaths.map { URL(fileURLWithPath: $0) as NSURL }
            pasteboard.writeObjects(urls)
            markOwnWrite()
            return true
        case .text, .link:
            write(text: item.content)
            return true
        case .image:
            guard let dir = imageDirectory,
                  let png = try? Data(contentsOf: dir.appendingPathComponent(item.content)) else { return false }
            pasteboard.clearContents()
            // PNG for modern apps, TIFF for older ones that only read that.
            pasteboard.setData(png, forType: .png)
            if let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation {
                pasteboard.setData(tiff, forType: .tiff)
            }
            markOwnWrite()
            return true
        }
    }

    public func write(text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        markOwnWrite()
    }

    /// Replaces rich text on the pasteboard with its plain-text version.
    @discardableResult
    public func convertToPlainText() -> Bool {
        guard let text = pasteboard.string(forType: .string) else { return false }
        write(text: text)
        return true
    }

    public func clear() {
        pasteboard.clearContents()
        markOwnWrite()
    }

    private func markOwnWrite() {
        ownWrites.insert(pasteboard.changeCount)
        lastChangeCount = pasteboard.changeCount
    }
}
