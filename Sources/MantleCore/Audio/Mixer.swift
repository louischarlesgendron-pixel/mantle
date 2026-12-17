import Foundation

/// One process that Core Audio knows about (from kAudioHardwarePropertyProcessObjectList).
public struct AudioProcessInfo: Equatable, Sendable {
    public var objectID: UInt32
    public var pid: Int32
    public var bundleID: String?
    public var isPlaying: Bool
    public init(objectID: UInt32, pid: Int32, bundleID: String?, isPlaying: Bool) {
        self.objectID = objectID; self.pid = pid; self.bundleID = bundleID; self.isPlaying = isPlaying
    }
}

/// A row in the mixer: an app and all its helper processes (Chrome plays sound from a
/// helper, Safari from a WebKit process), so one slider controls everything it plays.
public struct MixerApp: Identifiable, Equatable, Sendable {
    /// The app's bundle ID, or a fixed key for shared groups such as web content.
    public var id: String
    public var name: String
    /// The pid of the app itself, for its icon. Nil for shared groups.
    public var appPID: Int32?
    public var processObjectIDs: [UInt32]
    public var isPlaying: Bool

    public init(id: String, name: String, appPID: Int32?, processObjectIDs: [UInt32], isPlaying: Bool) {
        self.id = id; self.name = name; self.appPID = appPID
        self.processObjectIDs = processObjectIDs; self.isPlaying = isPlaying
    }
}

public enum MixerGrouping {
    public static let webContentID = "com.apple.WebKit"

    /// A running app: bundle ID, name and pid. `isRegular` is false for helpers, agents and
    /// daemons (anything without a Dock icon).
    public struct RunningApp: Equatable, Sendable {
        public var bundleID: String
        public var name: String
        public var pid: Int32
        public var isRegular: Bool
        public init(bundleID: String, name: String, pid: Int32, isRegular: Bool = true) {
            self.bundleID = bundleID; self.name = name; self.pid = pid; self.isRegular = isRegular
        }
    }

    /// Groups audio processes under the app they belong to. A helper whose bundle ID starts
    /// with an app's ID ("com.google.Chrome.helper") joins that app; WebKit processes form
    /// one "Web pages" row. Any other background process (a daemon such as assistantd, an
    /// agent such as Control Center) only gets a row while it is playing, so the list isn't
    /// full of system services that merely opened an audio connection. Mantle never lists
    /// itself. Rows that are playing come first, then by name.
    public static func group(_ processes: [AudioProcessInfo], apps: [RunningApp], ownBundleID: String?) -> [MixerApp] {
        let byPID = Dictionary(apps.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        // Longest IDs first, so "com.foo.app.pro" beats "com.foo.app". Only real apps adopt helpers.
        let byID = apps.filter(\.isRegular).sorted { $0.bundleID.count > $1.bundleID.count }
        var rows: [String: MixerApp] = [:]
        var order: [String] = []

        for p in processes {
            let key: String, name: String, appPID: Int32?
            let running = byPID[p.pid]
            let bid = p.bundleID ?? running?.bundleID
            if let app = running, app.isRegular {
                (key, name, appPID) = (app.bundleID, displayName(app.name, bundleID: app.bundleID), app.pid)
            } else if let bid, bid.hasPrefix(webContentID) {
                (key, name, appPID) = (webContentID, "Web pages", nil)
            } else if let bid, let parent = byID.first(where: { bid.hasPrefix($0.bundleID + ".") }) {
                (key, name, appPID) = (parent.bundleID, displayName(parent.name, bundleID: parent.bundleID), parent.pid)
            } else if let bid, !bid.isEmpty, p.isPlaying || rows[bid] != nil {
                (key, name, appPID) = (bid, displayName(running?.name, bundleID: bid), nil)
            } else {
                continue // a silent background process, or nothing a person would recognise
            }
            if key == ownBundleID { continue }
            if rows[key] == nil {
                rows[key] = MixerApp(id: key, name: name, appPID: appPID, processObjectIDs: [], isPlaying: false)
                order.append(key)
            }
            rows[key]!.processObjectIDs.append(p.objectID)
            rows[key]!.isPlaying = rows[key]!.isPlaying || p.isPlaying
            if rows[key]!.appPID == nil, let appPID { rows[key]!.appPID = appPID }
        }
        return order.compactMap { rows[$0] }.sorted {
            $0.isPlaying != $1.isPlaying ? $0.isPlaying : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// The app's own name, unless it is blank or only invisible marks (some system agents
    /// report "\u{200E}"); then a name made from the bundle ID.
    static func displayName(_ name: String?, bundleID: String) -> String {
        let invisible = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200E}\u{200F}\u{200B}\u{FEFF}"))
        let clean = (name ?? "").trimmingCharacters(in: invisible)
        return clean.isEmpty ? prettyName(bundleID) : clean
    }

    /// "com.apple.Music" → "Music", "org.mozilla.firefox" → "Firefox".
    static func prettyName(_ bundleID: String) -> String {
        let last = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        return last.prefix(1).uppercased() + last.dropFirst()
    }
}

/// Volume levels: 0 is silent, 1 is as the app plays it, up to 2 (a boost for quiet apps).
public enum MixerLevel {
    public static let range: ClosedRange<Double> = 0...2

    public static func clamp(_ g: Double) -> Double { min(max(g, range.lowerBound), range.upperBound) }

    /// At 100% Mantle stays out of the audio path entirely.
    public static func isNeutral(_ g: Double) -> Bool { abs(g - 1) < 0.005 }

    /// "65%", "100%", "150%".
    public static func label(_ g: Double) -> String { "\(Int((clamp(g) * 100).rounded()))%" }

    /// Snaps to 100% near it, so the slider can land exactly on "unchanged".
    public static func snapped(_ g: Double) -> Double { abs(g - 1) < 0.04 ? 1 : clamp(g) }

    /// Scales samples by a gain that moves smoothly from `from` to `to` across the buffer
    /// (no clicks when a slider moves), and keeps boosted audio inside -1...1 with a soft
    /// knee instead of harsh clipping.
    public static func apply(_ samples: UnsafeMutableBufferPointer<Float>, from: Float, to: Float) {
        let n = samples.count
        guard n > 0 else { return }
        let step = (to - from) / Float(n)
        var g = from
        for i in 0..<n {
            g += step
            samples[i] = softLimit(samples[i] * g)
        }
    }

    /// Unchanged below 0.8; above it, eases toward 1 and never passes it.
    @inline(__always)
    public static func softLimit(_ x: Float) -> Float {
        let a = abs(x)
        guard a > 0.8 else { return x }
        let over = a - 0.8
        let limited = 0.8 + 0.2 * (over / (over + 0.2))
        return x < 0 ? -limited : limited
    }
}
