import Foundation

/// A place to park files while you work: drop them on the shelf, drag them out later.
/// Holds references (paths), never copies, so nothing is duplicated or moved.
public struct ShelfItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var path: String
    public var addedAt: Date

    public init(id: UUID = UUID(), path: String, addedAt: Date = Date()) {
        self.id = id; self.path = path; self.addedAt = addedAt
    }

    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { url.lastPathComponent }
}

public struct FileShelf: Codable, Equatable, Sendable {
    public private(set) var items: [ShelfItem]
    public static let maxCount = 50

    public init(items: [ShelfItem] = []) { self.items = items }

    /// Adds files at the end, skipping ones already there. Returns how many were added.
    @discardableResult
    public mutating func add(_ urls: [URL], now: Date = Date()) -> Int {
        var added = 0
        for url in urls where url.isFileURL {
            let path = url.standardizedFileURL.path
            guard !items.contains(where: { $0.path == path }), items.count < Self.maxCount else { continue }
            items.append(ShelfItem(path: path, addedAt: now))
            added += 1
        }
        return added
    }

    public mutating func remove(_ id: UUID) { items.removeAll { $0.id == id } }
    public mutating func clear() { items = [] }

    /// Drops files that no longer exist (moved or deleted since).
    public mutating func pruneMissing(exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        items.removeAll { !exists($0.path) }
    }
}
