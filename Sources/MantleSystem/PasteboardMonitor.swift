import AppKit
import MantleCore

/// Watches a pasteboard for new copies. macOS has no change notification for the
/// pasteboard, so this polls `changeCount`, which is cheap.
@MainActor
public final class PasteboardMonitor {
    public let pasteboard: NSPasteboard
    public var onCopy: ((ClipItem) -> Void)?
    /// Any change at all, recorded or not.
    public var onChange: (() -> Void)?
    public var shouldRecord: (_ types: [String], _ sourceBundleID: String?) -> Bool = { _, _ in true }
    /// Set by the app; returns cleaned text to put back on the clipboard, or nil.
    public var transformText: ((String) -> String?)?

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
        // Every change counts for auto-clear, even ones not added to the history
        // (a password manager's concealed copy, Mantle's own paste).
        onChange?()
        if ownWrites.remove(count) != nil { return nil }

        let types = (pasteboard.types ?? []).map(\.rawValue)
        let source = NSWorkspace.shared.frontmostApplication
        guard shouldRecord(types, source?.bundleIdentifier) else { return nil }
        guard var item = PasteboardMonitor.read(pasteboard, sourceApp: source?.localizedName) else { return nil }

        if item.kind != .files, let transformed = transformText?(item.content) {
            write(text: transformed)
            item = ClipItem.fromText(transformed, sourceApp: item.sourceApp)
        }
        onCopy?(item)
        return item
    }

    public static func read(_ pb: NSPasteboard, sourceApp: String?) -> ClipItem? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return ClipItem(kind: .files, content: urls.map(\.path).joined(separator: "\n"), sourceApp: sourceApp)
        }
        if let text = pb.string(forType: .string), !text.isEmpty {
            return ClipItem.fromText(text, sourceApp: sourceApp)
        }
        return nil
    }

    /// Puts an item back on the pasteboard as plain data (no fonts or colors).
    public func copy(_ item: ClipItem) {
        switch item.kind {
        case .files:
            pasteboard.clearContents()
            let urls = item.filePaths.map { URL(fileURLWithPath: $0) as NSURL }
            pasteboard.writeObjects(urls)
            markOwnWrite()
        case .text, .link:
            write(text: item.content)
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
