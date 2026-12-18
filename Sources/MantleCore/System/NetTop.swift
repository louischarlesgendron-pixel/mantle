import Foundation

/// One process's network byte counters, as Apple's `nettop` prints them.
public struct NetTopSample: Equatable, Sendable {
    public var pid: Int32
    public var name: String
    public var bytesIn: UInt64
    public var bytesOut: UInt64
    public init(pid: Int32, name: String, bytesIn: UInt64, bytesOut: UInt64) {
        self.pid = pid; self.name = name; self.bytesIn = bytesIn; self.bytesOut = bytesOut
    }
}

/// How fast one app is downloading and uploading.
public struct AppNetRate: Equatable, Sendable {
    public var pid: Int32
    public var name: String
    public var inPerSecond: Double
    public var outPerSecond: Double
    public var total: Double { inPerSecond + outPerSecond }
    public init(pid: Int32, name: String, inPerSecond: Double, outPerSecond: Double) {
        self.pid = pid; self.name = name; self.inPerSecond = inPerSecond; self.outPerSecond = outPerSecond
    }
}

/// Reads per-app traffic from `nettop`, which ships with macOS and needs no permission.
public enum NetTop {
    public static let path = "/usr/bin/nettop"
    /// One sample (-L 1), one line per process (-P), raw numbers (-x), no DNS lookups (-n).
    public static let arguments = ["-P", "-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"]

    /// Parses nettop's CSV. The header names the byte columns; the process column is the
    /// one with an empty heading, holding "name.pid" (names can contain dots and spaces).
    public static func parse(_ text: String) -> [NetTopSample] {
        var header: [String]?
        var nameIndex = 0, inIndex = 0, outIndex = 0
        var byPID: [Int32: NetTopSample] = [:]
        var order: [Int32] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let fields = raw.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if header == nil {
                guard let i = fields.firstIndex(of: "bytes_in"), let o = fields.firstIndex(of: "bytes_out") else { continue }
                header = fields
                inIndex = i; outIndex = o
                nameIndex = fields[..<min(i, o)].firstIndex(of: "") ?? max(0, min(i, o) - 1)
                continue
            }
            // A second header (nettop repeats it per sample) is skipped.
            if fields.contains("bytes_in") { continue }
            guard fields.count > max(nameIndex, inIndex, outIndex),
                  let (name, pid) = splitNamePID(fields[nameIndex]),
                  let bin = UInt64(fields[inIndex]), let bout = UInt64(fields[outIndex]) else { continue }
            if var s = byPID[pid] {
                s.bytesIn &+= bin; s.bytesOut &+= bout
                byPID[pid] = s
            } else {
                byPID[pid] = NetTopSample(pid: pid, name: name, bytesIn: bin, bytesOut: bout)
                order.append(pid)
            }
        }
        return order.compactMap { byPID[$0] }
    }

    /// "Google Chrome H.1234" → ("Google Chrome H", 1234).
    static func splitNamePID(_ field: String) -> (String, Int32)? {
        guard let dot = field.lastIndex(of: "."), let pid = Int32(field[field.index(after: dot)...]), pid >= 0 else { return nil }
        let name = String(field[..<dot])
        return name.isEmpty ? nil : (name, pid)
    }

    /// Rates between two snapshots. A process seen only once has no rate yet; counters that
    /// went backwards (a connection closed, a reused pid) count as zero.
    public static func rates(_ previous: [NetTopSample], _ current: [NetTopSample],
                             interval: TimeInterval) -> [AppNetRate] {
        let old = Dictionary(previous.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        let dt = max(interval, 0.001)
        return current.compactMap { s in
            guard let p = old[s.pid], p.name == s.name else { return nil }
            let din = s.bytesIn >= p.bytesIn ? Double(s.bytesIn - p.bytesIn) : 0
            let dout = s.bytesOut >= p.bytesOut ? Double(s.bytesOut - p.bytesOut) : 0
            return AppNetRate(pid: s.pid, name: s.name, inPerSecond: din / dt, outPerSecond: dout / dt)
        }
    }
}
