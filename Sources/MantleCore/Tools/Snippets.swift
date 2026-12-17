import Foundation

/// Saved bits of text you paste often (an address, a reply, a command).
public struct Snippet: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var text: String

    public init(id: UUID = UUID(), title: String, text: String) {
        self.id = id; self.title = title; self.text = text
    }

    /// The title, or the start of the text when there's no title.
    public var label: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return first.isEmpty ? "Untitled" : String(first.prefix(40))
    }
}

public struct SnippetList: Codable, Equatable, Sendable {
    public private(set) var items: [Snippet]
    public static let maxCount = 100

    public init(items: [Snippet] = []) { self.items = Array(items.prefix(Self.maxCount)) }

    /// Adds at the top. Ignores empty text and an exact duplicate.
    @discardableResult
    public mutating func add(title: String = "", text: String) -> Snippet? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !items.contains(where: { $0.text == text }), items.count < Self.maxCount else { return nil }
        let s = Snippet(title: title, text: text)
        items.insert(s, at: 0)
        return s
    }

    public mutating func update(_ id: UUID, title: String, text: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].title = title; items[i].text = text
    }

    public mutating func remove(_ id: UUID) { items.removeAll { $0.id == id } }

    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.sorted().map { items[$0] }
        var rest = items.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let before = source.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: min(max(destination - before, 0), rest.count))
        items = rest
    }
}
