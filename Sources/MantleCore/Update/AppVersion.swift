import Foundation

/// A semantic version like 1.2.3 or v1.2.3-beta.1, for comparing the running app to a release.
public struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let numbers: [Int]
    /// Dot-separated pre-release identifiers ("beta", "1"); empty for a final release.
    public let preRelease: [String]

    public init?(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        // Build metadata (+abc) never affects ordering.
        if let plus = s.firstIndex(of: "+") { s = String(s[..<plus]) }
        var core = s
        var pre: [String] = []
        if let dash = s.firstIndex(of: "-") {
            core = String(s[..<dash])
            pre = s[s.index(after: dash)...].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            if pre.contains(where: \.isEmpty) { return nil }
        }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        var nums: [Int] = []
        for p in parts {
            guard !p.isEmpty, p.allSatisfy(\.isASCII), p.allSatisfy(\.isNumber), let n = Int(p) else { return nil }
            nums.append(n)
        }
        numbers = nums
        preRelease = pre
    }

    public var isPreRelease: Bool { !preRelease.isEmpty }
    public var description: String {
        numbers.map(String.init).joined(separator: ".") + (isPreRelease ? "-" + preRelease.joined(separator: ".") : "")
    }

    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        let n = max(a.numbers.count, b.numbers.count)
        for i in 0..<n {
            let x = i < a.numbers.count ? a.numbers[i] : 0
            let y = i < b.numbers.count ? b.numbers[i] : 0
            if x != y { return x < y }
        }
        // 1.2.3-beta is older than 1.2.3.
        if a.isPreRelease != b.isPreRelease { return a.isPreRelease }
        for (p, q) in zip(a.preRelease, b.preRelease) where p != q {
            switch (Int(p), Int(q)) {
            case let (i?, j?): return i < j
            case (.some, nil): return true   // numeric identifiers sort before text
            case (nil, .some): return false
            default: return p < q
            }
        }
        return a.preRelease.count < b.preRelease.count
    }

    /// 1.2 and 1.2.0 are the same release.
    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }
    public func hash(into h: inout Hasher) {
        var n = numbers
        while n.count > 1, n.last == 0 { n.removeLast() }
        h.combine(n); h.combine(preRelease)
    }
}
