import Foundation

/// Four-character SMC codes, such as "F0Ac" or "flt ".
public struct FourCC: Hashable, Sendable, CustomStringConvertible, ExpressibleByStringLiteral {
    public let rawValue: UInt32

    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public init(_ string: String) {
        var value: UInt32 = 0
        let bytes = Array(string.utf8.prefix(4))
        for i in 0..<4 {
            value = (value << 8) | UInt32(i < bytes.count ? bytes[i] : 0x20)
        }
        rawValue = value
    }

    public init(stringLiteral value: String) { self.init(value) }

    public var description: String {
        let bytes = [24, 16, 8, 0].map { UInt8((rawValue >> UInt32($0)) & 0xFF) }
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// Decodes the raw bytes the SMC returns into a number.
/// Apple Silicon mostly uses little-endian "flt "; Intel Macs use fixed-point types.
public enum SMCDecoder {
    public static func decode(type: FourCC, bytes: [UInt8]) -> Double? {
        switch type.description {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            let value = Double(Float(bitPattern: bits))
            return value.isFinite ? value : nil
        case "ui8 ":
            return bytes.first.map(Double.init)
        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
        case "ui32":
            guard bytes.count >= 4 else { return nil }
            return Double(UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3]))
        case "si8 ":
            return bytes.first.map { Double(Int8(bitPattern: $0)) }
        case "si16":
            guard bytes.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1])))
        case "fpe2":
            // Unsigned fixed point, 14 integer bits and 2 fraction bits. Intel fan speeds.
            guard bytes.count >= 2 else { return nil }
            return Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4
        case "sp78":
            // Signed fixed point, 8 fraction bits. Intel temperatures.
            guard bytes.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256
        default:
            return nil
        }
    }

    public static func encode(type: FourCC, value: Double) -> [UInt8]? {
        guard value.isFinite else { return nil }
        switch type.description {
        case "flt ":
            let bits = Float(value).bitPattern
            return [UInt8(bits & 0xFF), UInt8((bits >> 8) & 0xFF), UInt8((bits >> 16) & 0xFF), UInt8(bits >> 24)]
        case "ui8 ":
            return [UInt8(min(max(value.rounded(), 0), 255))]
        case "fpe2":
            let raw = UInt16(min(max((value * 4).rounded(), 0), Double(UInt16.max)))
            return [UInt8(raw >> 8), UInt8(raw & 0xFF)]
        default:
            return nil
        }
    }
}

public enum SensorGroup: String, Codable, CaseIterable, Sendable {
    case cpu = "CPU"
    case gpu = "GPU"
    case memory = "Memory"
    case storage = "Storage"
    case battery = "Battery"
    case airflow = "Airflow"
    case other = "Other"
}

public struct TemperatureReading: Hashable, Sendable, Identifiable {
    public var id: String { key }
    public let key: String
    public let celsius: Double
    public var group: SensorGroup { TemperatureSensors.group(forKey: key) }

    public init(key: String, celsius: Double) {
        self.key = key
        self.celsius = celsius
    }
}

/// Sorting raw SMC temperature keys into readable groups.
/// The key names are a public community convention, not Apple documentation,
/// so unknown keys fall into `.other` instead of being guessed.
public enum TemperatureSensors {
    public static func group(forKey key: String) -> SensorGroup {
        guard key.count == 4, key.hasPrefix("T") else { return .other }
        let p2 = String(key.prefix(2))
        switch p2 {
        case "Tp", "Te", "TC", "Tc": return .cpu
        case "Tg", "TG": return .gpu
        case "Tm", "TM": return .memory
        case "TH", "Th": return .storage
        case "TB": return .battery
        case "TA", "Ta", "TW": return .airflow
        default: return .other
        }
    }

    /// Plausible range for a die or surface temperature. Rejects unpopulated sensors
    /// (often 0 or negative) and garbage values.
    public static func isPlausible(_ celsius: Double) -> Bool {
        celsius.isFinite && celsius > 5 && celsius < 130
    }

    public struct Summary: Equatable, Sendable {
        public let group: SensorGroup
        public let average: Double
        public let maximum: Double
        public let count: Int
    }

    public static func summarize(_ readings: [TemperatureReading]) -> [Summary] {
        let valid = readings.filter { isPlausible($0.celsius) }
        let grouped = Dictionary(grouping: valid, by: \.group)
        return SensorGroup.allCases.compactMap { group in
            guard let list = grouped[group], !list.isEmpty else { return nil }
            let values = list.map(\.celsius)
            return Summary(group: group, average: values.reduce(0, +) / Double(values.count),
                           maximum: values.max() ?? 0, count: values.count)
        }
    }
}
