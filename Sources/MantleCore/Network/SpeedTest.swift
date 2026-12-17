import Foundation

/// The result of macOS's built-in `networkQuality` test (Apple's own servers, no third party).
public struct SpeedTestResult: Equatable, Sendable {
    /// Bits per second.
    public var download: Double
    public var upload: Double
    /// Round trips per minute under load ("RPM"); higher is better. Nil on older macOS.
    public var responsiveness: Double?
    /// Idle round-trip time in milliseconds.
    public var idleLatency: Double?
    public var interface: String?
    public var date: Date

    public init(download: Double, upload: Double, responsiveness: Double? = nil,
                idleLatency: Double? = nil, interface: String? = nil, date: Date = Date()) {
        self.download = download; self.upload = upload; self.responsiveness = responsiveness
        self.idleLatency = idleLatency; self.interface = interface; self.date = date
    }

    /// Apple's own words for responsiveness bands (from `networkQuality -v`).
    public var responsivenessRating: String? {
        guard let rpm = responsiveness else { return nil }
        switch rpm {
        case ..<200: return "Low"
        case ..<800: return "Medium"
        default: return "High"
        }
    }

    /// Reads `networkQuality -c` output. Key names changed across macOS versions
    /// (`responsiveness` vs `dl_responsiveness`), so a few spellings are accepted.
    /// Returns nil when there's no download figure (the test failed or was cut short).
    public static func parse(_ data: Data, date: Date = Date()) -> SpeedTestResult? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func number(_ keys: String...) -> Double? {
            for k in keys {
                if let n = obj[k] as? NSNumber { return n.doubleValue }
                if let s = obj[k] as? String, let d = Double(s) { return d }
            }
            return nil
        }
        guard let down = number("dl_throughput"), down > 0 else { return nil }
        return SpeedTestResult(download: down,
                               upload: number("ul_throughput") ?? 0,
                               responsiveness: number("responsiveness", "dl_responsiveness"),
                               idleLatency: number("base_rtt"),
                               interface: obj["interface_name"] as? String,
                               date: date)
    }

    /// "412 Mbps", "38.5 Mbps", "1.2 Gbps", "640 kbps".
    public static func format(bitsPerSecond bps: Double) -> String {
        switch bps {
        case 1e9...: return String(format: "%.1f Gbps", bps / 1e9)
        case 1e8...: return String(format: "%.0f Mbps", bps / 1e6)
        case 1e6...: return String(format: "%.1f Mbps", bps / 1e6)
        default: return String(format: "%.0f kbps", max(0, bps) / 1e3)
        }
    }
}

/// Which mounted volumes "Eject All" should touch: removable or ejectable ones,
/// never the startup disk, never system volumes under /System or /private.
public enum EjectPlanner {
    public struct Volume: Equatable, Sendable {
        public var path: String
        public var name: String
        public var isEjectable: Bool
        public var isRemovable: Bool
        public var isInternal: Bool
        public init(path: String, name: String, isEjectable: Bool, isRemovable: Bool, isInternal: Bool) {
            self.path = path; self.name = name; self.isEjectable = isEjectable
            self.isRemovable = isRemovable; self.isInternal = isInternal
        }
    }

    public static func ejectable(_ volumes: [Volume]) -> [Volume] {
        volumes.filter { v in
            guard v.path != "/", !v.path.hasPrefix("/System"), !v.path.hasPrefix("/private") else { return false }
            // Disk images and external drives say ejectable; SD cards say removable.
            // An internal, fixed partition (a second APFS volume) is left alone.
            return v.isEjectable || v.isRemovable
        }
    }

    /// "Ejected 2 disks", "Ejected “Backup”", "No disks to eject".
    public static func summary(ejected: [String], failed: [String]) -> (title: String, detail: String?) {
        if ejected.isEmpty && failed.isEmpty { return ("No disks to eject", nil) }
        let title: String
        switch ejected.count {
        case 0: title = "Couldn't eject"
        case 1: title = "Ejected “\(ejected[0])”"
        default: title = "Ejected \(ejected.count) disks"
        }
        let detail = failed.isEmpty ? nil : "In use: " + failed.joined(separator: ", ")
        return (title, detail)
    }
}
