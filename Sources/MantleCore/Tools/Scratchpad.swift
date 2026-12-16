import Foundation

public struct NoteTab: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var text: String
    public var modified: Date
    /// A name the user typed. nil means "use the first line".
    public var customTitle: String?

    public init(id: UUID = UUID(), text: String = "", modified: Date = Date(), customTitle: String? = nil) {
        self.id = id
        self.text = text
        self.modified = modified
        self.customTitle = customTitle
    }

    public var title: String {
        if let t = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let cleaned = first.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces))
        if cleaned.isEmpty { return "Untitled" }
        return cleaned.count > 30 ? String(cleaned.prefix(30)) + "…" : cleaned
    }
}

public struct Scratchpad: Codable, Equatable, Sendable {
    public private(set) var tabs: [NoteTab]
    public private(set) var selectedID: UUID
    public static let maxTabs = 20

    public init() {
        let first = NoteTab()
        tabs = [first]
        selectedID = first.id
    }

    public var selected: NoteTab {
        tabs.first { $0.id == selectedID } ?? tabs[0]
    }

    @discardableResult
    public mutating func addTab(now: Date = Date()) -> UUID? {
        guard tabs.count < Self.maxTabs else { return nil }
        let tab = NoteTab(modified: now)
        tabs.append(tab)
        selectedID = tab.id
        return tab.id
    }

    /// Closing the last tab leaves one empty tab, so there is always somewhere to type.
    public mutating func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: index)
        if tabs.isEmpty {
            let tab = NoteTab()
            tabs = [tab]
            selectedID = tab.id
        } else if selectedID == id {
            selectedID = tabs[min(index, tabs.count - 1)].id
        }
    }

    public mutating func select(_ id: UUID) {
        if tabs.contains(where: { $0.id == id }) { selectedID = id }
    }

    public mutating func updateText(_ text: String, for id: UUID, now: Date = Date()) {
        guard let i = tabs.firstIndex(where: { $0.id == id }), tabs[i].text != text else { return }
        tabs[i].text = text
        tabs[i].modified = now
    }

    public mutating func rename(_ id: UUID, to title: String?) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[i].customTitle = title
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decoded = (try? c.decode([NoteTab].self, forKey: .tabs)) ?? []
        tabs = decoded.isEmpty ? [NoteTab()] : Array(decoded.prefix(Self.maxTabs))
        let sel = try? c.decode(UUID.self, forKey: .selectedID)
        selectedID = tabs.contains { $0.id == sel } ? sel! : tabs[0].id
    }
}
