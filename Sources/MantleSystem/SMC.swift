import Foundation
import CSMC
import MantleCore

public enum SMCError: Error, CustomStringConvertible {
    case unavailable
    case readFailed(String, Int32)
    case writeFailed(String, Int32)
    case unsupportedType(String, String)

    public var description: String {
        switch self {
        case .unavailable: return "The SMC could not be opened."
        case .readFailed(let k, let c): return "Reading \(k) failed (\(c))."
        case .writeFailed(let k, let c): return "Writing \(k) failed (\(c)). Writing needs root."
        case .unsupportedType(let k, let t): return "\(k) has unsupported type \(t)."
        }
    }
}

/// Swift wrapper around the AppleSMC connection. Not thread-safe: use one per thread or queue.
public final class SMCClient {
    private let connection: UInt32
    private var keyCache: [String]?

    public init() throws {
        let c = csmc_open()
        guard c != 0 else { throw SMCError.unavailable }
        connection = c
    }

    deinit { csmc_close(connection) }

    public struct Value {
        public let key: String
        public let type: FourCC
        public let bytes: [UInt8]
        public var number: Double? { SMCDecoder.decode(type: type, bytes: bytes) }
    }

    public func read(_ key: String) throws -> Value {
        var type: UInt32 = 0
        var size: UInt32 = 0
        var buffer = [UInt8](repeating: 0, count: 32)
        let r = buffer.withUnsafeMutableBufferPointer { ptr in
            csmc_read(connection, FourCC(key).rawValue, &type, &size, ptr.baseAddress)
        }
        guard r == 0 else { throw SMCError.readFailed(key, r) }
        return Value(key: key, type: FourCC(rawValue: type), bytes: Array(buffer.prefix(Int(size))))
    }

    public func number(_ key: String) -> Double? {
        try? read(key).number
    }

    public func exists(_ key: String) -> Bool {
        var type: UInt32 = 0, size: UInt32 = 0
        return csmc_key_info(connection, FourCC(key).rawValue, &type, &size) == 0 && size > 0
    }

    public func write(_ key: String, bytes: [UInt8]) throws {
        let r = bytes.withUnsafeBufferPointer { ptr in
            csmc_write(connection, FourCC(key).rawValue, ptr.baseAddress, UInt32(bytes.count))
        }
        guard r == 0 else { throw SMCError.writeFailed(key, r) }
    }

    /// Writes a number using the key's own type.
    public func write(_ key: String, number: Double) throws {
        let current = try read(key)
        guard let bytes = SMCDecoder.encode(type: current.type, value: number) else {
            throw SMCError.unsupportedType(key, current.type.description)
        }
        try write(key, bytes: bytes)
    }

    /// Every key name. Slow the first time (a thousand or so calls), cached afterwards.
    public func allKeys() -> [String] {
        if let keyCache { return keyCache }
        let count = csmc_key_count(connection)
        var keys: [String] = []
        keys.reserveCapacity(Int(count))
        for i in 0..<count {
            var k: UInt32 = 0
            if csmc_key_at_index(connection, i, &k) == 0 {
                keys.append(FourCC(rawValue: k).description)
            }
        }
        keyCache = keys
        return keys
    }

    // MARK: Temperatures

    private var temperatureKeys: [String]?

    /// Every plausible temperature sensor, or just the CPU's (all of them if none is known to
    /// be the CPU's). Each sensor is a call into the kernel, so ask for what you need.
    /// The list of keys is discovered once.
    public func temperatures(cpuOnly: Bool = false) -> [TemperatureReading] {
        if temperatureKeys == nil {
            temperatureKeys = allKeys().filter { key in
                guard key.hasPrefix("T"), let v = try? read(key) else { return false }
                let t = v.type.description
                guard t == "flt " || t == "sp78" else { return false }
                return v.number.map(TemperatureSensors.isPlausible) ?? false
            }
        }
        var keys = temperatureKeys ?? []
        if cpuOnly {
            let cpu = keys.filter { TemperatureSensors.group(forKey: $0) == .cpu }
            if !cpu.isEmpty { keys = cpu }
        }
        return keys.compactMap { key in
            guard let c = number(key), TemperatureSensors.isPlausible(c) else { return nil }
            return TemperatureReading(key: key, celsius: c)
        }
    }

    /// Hottest CPU (or, failing that, any) sensor. Used by fan curves and the safety check.
    public func hottestCelsius() -> Double? {
        let all = temperatures()
        let cpu = all.filter { $0.group == .cpu }.map(\.celsius)
        return (cpu.isEmpty ? all.map(\.celsius) : cpu).max()
    }

    // MARK: Fans

    public var fanCount: Int { Int(number("FNum") ?? 0) }

    /// Whether this Mac has fans, from the SMC's keys (see `FanHardware`).
    public var fanHardware: FanHardware {
        FanHardware(fnumExists: exists("FNum"), fnum: number("FNum"), firstFanExists: exists("F0Ac"))
    }

    public func modeKey(for index: Int) -> String? {
        ["F\(index)Md", "F\(index)md"].first(where: exists)
    }

    public var isAppleSiliconStyle: Bool { modeKey(for: 0) != nil }

    public func fans() -> [FanInfo] {
        (0..<fanCount).compactMap { i in
            guard let current = number("F\(i)Ac") else { return nil }
            let minRPM = number("F\(i)Mn") ?? 0
            let maxRPM = number("F\(i)Mx") ?? max(current, minRPM)
            var manual = false
            if let mode = modeKey(for: i) {
                manual = (number(mode) ?? 0) == 1
            } else if let forced = number("FS! ") {
                manual = (Int(forced) >> i) & 1 == 1
            }
            return FanInfo(index: i, currentRPM: max(0, current), minRPM: minRPM, maxRPM: maxRPM,
                           targetRPM: number("F\(i)Tg"), isManual: manual)
        }
    }

    // MARK: Fan writes (root only)

    /// Puts one fan in manual mode at a target RPM. The RPM is clamped to the fan's range.
    public func setFan(_ index: Int, rpm: Double) throws {
        guard let fan = fans().first(where: { $0.index == index }) else {
            throw SMCError.readFailed("F\(index)Ac", -1)
        }
        // Refuse on unknown hardware rather than writing to keys we don't recognize.
        guard exists("F\(index)Tg"), fan.maxRPM > fan.minRPM else {
            throw SMCError.unsupportedType("F\(index)Tg", "missing")
        }
        let target = fan.clampedRPM(rpm)
        if let mode = modeKey(for: index) {
            if exists("Ftst") { try? write("Ftst", bytes: [1]) }
            var lastError: Error?
            for _ in 0..<5 {
                do {
                    try write(mode, bytes: [1])
                    if number(mode) == 1 { lastError = nil; break }
                } catch { lastError = error }
                usleep(100_000)
            }
            if let lastError { throw lastError }
            try write("F\(index)Tg", number: target)
        } else {
            let forced = Int(number("FS! ") ?? 0) | (1 << index)
            try write("FS! ", bytes: [UInt8((forced >> 8) & 0xFF), UInt8(forced & 0xFF)])
            try write("F\(index)Tg", number: target)
        }
    }

    /// Hands one fan back to macOS, leaving the others as they are.
    public func setFanAutomatic(_ index: Int) throws {
        if let mode = modeKey(for: index) {
            try write(mode, bytes: [0])
        } else if exists("FS! ") {
            let forced = Int(number("FS! ") ?? 0) & ~(1 << index)
            try write("FS! ", bytes: [UInt8((forced >> 8) & 0xFF), UInt8(forced & 0xFF)])
        }
    }

    /// Hands every fan back to macOS.
    public func setAllAutomatic() throws {
        var firstError: Error?
        for i in 0..<fanCount {
            do {
                if let mode = modeKey(for: i) { try write(mode, bytes: [0]) }
            } catch { firstError = firstError ?? error }
        }
        if exists("FS! ") {
            do { try write("FS! ", bytes: [0, 0]) } catch { firstError = firstError ?? error }
        }
        if exists("Ftst") { try? write("Ftst", bytes: [0]) }
        if let firstError { throw firstError }
    }
}
