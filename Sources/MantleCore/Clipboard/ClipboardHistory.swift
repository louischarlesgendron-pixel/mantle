import Foundation

public enum ClipKind: String, Codable, Sendable {
    case text, link, files
    /// A copied picture. `content` is the name of its PNG file in the clipboard image folder.
    case image
}

public struct ClipItem: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var kind: ClipKind
    /// The text, the link, or the file paths joined by newlines (for search and comparing;
    /// `paths` is the real list, because a path may itself contain a newline).
    public var content: String
    /// Copied files. Nil in histories saved before this existed.
    public var paths: [String]?
    public var date: Date
    public var pinned: Bool
    public var sourceApp: String?
    /// Pixel size, for images only.
    public var imageWidth: Int?
    public var imageHeight: Int?

    public init(id: UUID = UUID(), kind: ClipKind, content: String, date: Date = Date(),
                pinned: Bool = false, sourceApp: String? = nil,
                imageWidth: Int? = nil, imageHeight: Int? = nil, paths: [String]? = nil) {
        self.id = id
        self.kind = kind
        self.content = content
        self.date = date
        self.pinned = pinned
        self.sourceApp = sourceApp
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.paths = paths
    }

    public static func files(_ paths: [String], date: Date = Date(), sourceApp: String? = nil) -> ClipItem {
        ClipItem(kind: .files, content: paths.joined(separator: "\n"), date: date, sourceApp: sourceApp, paths: paths)
    }

    /// An image item for a PNG saved under `fileName` (named after its content hash,
    /// so copying the same picture twice finds the existing entry).
    public static func image(fileName: String, width: Int, height: Int, date: Date = Date(),
                             sourceApp: String? = nil) -> ClipItem {
        ClipItem(kind: .image, content: fileName, date: date, sourceApp: sourceApp,
                 imageWidth: width, imageHeight: height)
    }

    /// The PNG file name, for images only.
    public var imageFileName: String? { kind == .image ? content : nil }

    /// Classifies plain copied text: a single http(s) link becomes `.link`.
    public static func fromText(_ text: String, date: Date = Date(), sourceApp: String? = nil) -> ClipItem {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLink = !trimmed.contains(where: \.isWhitespace)
            && (trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://"))
            && URL(string: trimmed)?.host != nil
        return ClipItem(kind: isLink ? .link : .text, content: isLink ? trimmed : text,
                        date: date, sourceApp: sourceApp)
    }

    public var filePaths: [String] {
        kind == .files ? paths ?? content.split(separator: "\n").map(String.init) : []
    }

    /// One line for list rows.
    public var preview: String {
        switch kind {
        case .files:
            let names = filePaths.map { ($0 as NSString).lastPathComponent }
            return names.count == 1 ? names[0] : "\(names.count) files: " + names.prefix(3).joined(separator: ", ")
        case .image:
            if let w = imageWidth, let h = imageHeight { return "Image, \(w) × \(h)" }
            return "Image"
        case .text, .link:
            let collapsed = content
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            return collapsed.count > 200 ? String(collapsed.prefix(200)) + "…" : collapsed
        }
    }

    func sameContent(as other: ClipItem) -> Bool {
        kind == other.kind && content == other.content
    }
}

/// The clipboard history list. Newest first, pinned items are never trimmed.
public struct ClipboardHistory: Codable, Equatable, Sendable {
    public private(set) var items: [ClipItem]
    public var maxItems: Int {
        didSet { maxItems = max(1, min(maxItems, 5000)); trim() }
    }
    /// Text longer than this is not stored, so one giant copy can't bloat the file.
    public static let maxContentLength = 200_000

    public init(items: [ClipItem] = [], maxItems: Int = 200) {
        self.items = items
        self.maxItems = max(1, min(maxItems, 5000))
        trim()
    }

    /// Adds an item at the top. A copy of something already in the list moves that
    /// entry to the top instead of duplicating it, and keeps its pin.
    /// Returns false when the item was ignored (empty or too large).
    @discardableResult
    public mutating func add(_ item: ClipItem) -> Bool {
        guard !item.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              item.content.count <= Self.maxContentLength else { return false }
        var new = item
        if let index = items.firstIndex(where: { $0.sameContent(as: item) }) {
            new.pinned = items[index].pinned
            new.id = items[index].id
            items.remove(at: index)
        }
        items.insert(new, at: 0)
        trim()
        return true
    }

    public mutating func togglePin(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].pinned.toggle()
    }

    public mutating func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
    }

    /// Clears everything except pinned items.
    public mutating func clearUnpinned() {
        items.removeAll { !$0.pinned }
    }

    public mutating func clearAll() {
        items.removeAll()
    }

    /// Pinned first, then newest. Search ignores case and accents, and every word must match.
    public func filtered(_ query: String) -> [ClipItem] {
        let words = query
            .split(whereSeparator: \.isWhitespace)
            .map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let matches = words.isEmpty ? items : items.filter { item in
            // An image's file name is a hash: search its description instead.
            let body = item.kind == .image ? item.preview : item.content
            let hay = (body + " " + (item.sourceApp ?? ""))
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return words.allSatisfy { hay.contains($0) }
        }
        return matches.filter(\.pinned) + matches.filter { !$0.pinned }
    }

    /// Forgets unpinned items copied more than `days` ago. 0 keeps everything.
    /// Returns whether anything was removed.
    @discardableResult
    public mutating func removeExpired(days: Int, now: Date = Date()) -> Bool {
        guard days > 0 else { return false }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let before = items.count
        items.removeAll { !$0.pinned && $0.date < cutoff }
        return items.count != before
    }

    /// PNG files that items still point to. Any other file in the image folder can go.
    public var imageFileNames: Set<String> {
        Set(items.compactMap(\.imageFileName))
    }

    private mutating func trim() {
        guard items.count > maxItems else { return }
        var unpinnedSeen = 0
        let unpinnedAllowed = max(0, maxItems - items.filter(\.pinned).count)
        items = items.filter { item in
            if item.pinned { return true }
            unpinnedSeen += 1
            return unpinnedSeen <= unpinnedAllowed
        }
    }
}

/// Housekeeping for the folder of copied images.
public enum ClipImageFiles {
    /// Bigger pictures are skipped, so one huge copy can't fill the disk.
    public static let maxBytes = 30_000_000

    /// Files in the folder that no history item uses any more. Only Mantle's own
    /// hash-named PNGs are ever listed, so a stray file someone put there is left alone.
    public static func orphans(in fileNames: [String], referenced: Set<String>) -> [String] {
        fileNames.filter { isOwnFileName($0) && !referenced.contains($0) }.sorted()
    }

    /// "<64 hex characters>.png", the name Mantle gives a saved image.
    public static func isOwnFileName(_ name: String) -> Bool {
        guard name.hasSuffix(".png") else { return false }
        let stem = name.dropLast(4)
        return stem.count == 64 && stem.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}

/// Decides whether a pasteboard change should be recorded.
public enum ClipboardPolicy {
    /// Types that password managers and other apps set to say "don't keep this".
    /// See nspasteboard.org.
    public static let privateMarkerTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
        "com.typeit4me.clipping",
        "de.petermaurer.TransientPasteboardType",
        "Pasteboard generator type",
        "com.apple.is-remote-clipboard.no", // placeholder never set by Apple; harmless
    ]

    public static let defaultExcludedApps: Set<String> = [
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
    ]

    /// `recentBundleIDs`: apps that were in front at some point since the last check. The copy
    /// may have come from any of them, so an ignored one there counts too.
    public static func shouldRecord(types: [String], sourceBundleID: String?, recentBundleIDs: [String] = [],
                                    excludedApps: Set<String>, ownBundleID: String?) -> Bool {
        if types.isEmpty { return false }
        if types.contains(where: privateMarkerTypes.contains) { return false }
        if recentBundleIDs.contains(where: excludedApps.contains) { return false }
        if let source = sourceBundleID {
            if excludedApps.contains(source) { return false }
            if let own = ownBundleID, source == own { return false }
        }
        return true
    }
}

/// Auto-clear: when should the system clipboard be wiped?
public struct AutoClearPolicy: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// Seconds after the last copy. 0 means "only on sleep or lock".
    public var delay: TimeInterval
    public var onSleepOrLock: Bool

    public init(enabled: Bool = false, delay: TimeInterval = 120, onSleepOrLock: Bool = true) {
        self.enabled = enabled
        self.delay = max(0, delay)
        self.onSleepOrLock = onSleepOrLock
    }

    public func shouldClear(lastCopy: Date?, now: Date) -> Bool {
        guard enabled, delay > 0, let lastCopy else { return false }
        return now.timeIntervalSince(lastCopy) >= delay
    }
}

/// Saves and loads history as JSON with atomic writes.
public struct JSONFileStore<Value: Codable> {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Value.self, from: data)
    }

    public func save(_ value: Value) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: [.atomic])
        // Private data: readable by this user only, also in backups and copies that keep modes.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
