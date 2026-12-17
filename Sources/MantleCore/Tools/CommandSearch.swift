import Foundation

/// One thing the command bar can do.
public struct CommandItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var symbol: String
    /// Other words that should find it ("lock" also finds "Lock Screen" via "secure").
    public var keywords: [String]

    public init(id: String, title: String, subtitle: String = "", symbol: String, keywords: [String] = []) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.symbol = symbol; self.keywords = keywords
    }
}

/// Ranks commands for what was typed. Best first: the title starts with it, then a word in
/// the title starts with it, then it appears anywhere, then its letters appear in order
/// ("lthrd" finds "Left Third"). Keywords count too, a little lower than the title.
public enum CommandSearch {
    public static func score(_ query: String, _ item: CommandItem) -> Int? {
        let q = normalize(query)
        guard !q.isEmpty else { return 0 }
        let title = score(q, in: normalize(item.title))
        let keyword = item.keywords.compactMap { score(q, in: normalize($0)) }.max().map { $0 - 15 }
        let subtitle = score(q, in: normalize(item.subtitle)).map { $0 - 30 }
        return [title, keyword, subtitle].compactMap { $0 }.max()
    }

    /// Matches, best first; ties keep their original order. An empty query returns all.
    public static func rank(_ items: [CommandItem], query: String, limit: Int = 50) -> [CommandItem] {
        let scored = items.enumerated().compactMap { i, item in score(query, item).map { (item, $0, i) } }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }.prefix(limit).map(\.0)
    }

    static func normalize(_ s: String) -> String {
        s.lowercased().folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
    }

    static func score(_ q: String, in text: String) -> Int? {
        guard !text.isEmpty else { return nil }
        if text == q { return 100 }
        if text.hasPrefix(q) { return 90 }
        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if words.contains(where: { $0.hasPrefix(q) }) { return 75 }
        // Initials: "lt" for "Left Third".
        let initials = String(words.compactMap(\.first))
        if q.count >= 2, initials.hasPrefix(q) { return 70 }
        if text.contains(q) { return 60 }
        // Letters in order, with a penalty for how spread out they are.
        var gaps = 0
        var idx = text.startIndex
        var last: String.Index?
        for ch in q where ch != " " {
            guard let found = text[idx...].firstIndex(of: ch) else { return nil }
            if let last { gaps += text.distance(from: last, to: found) - 1 }
            last = found
            idx = text.index(after: found)
        }
        return max(10, 50 - gaps * 2)
    }
}
