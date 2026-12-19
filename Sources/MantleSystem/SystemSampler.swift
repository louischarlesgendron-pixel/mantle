import Foundation
import Darwin
import IOKit
import IOKit.ps
import MantleCore

/// Reads live numbers from macOS using public interfaces (Mach host statistics,
/// sysctl, IOPowerSources, file system resource values).
public enum SystemSampler {
    // MARK: CPU

    public static func cpuTicks() -> CPUTicks? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks
        return CPUTicks(user: UInt64(t.0), system: UInt64(t.1), idle: UInt64(t.2), nice: UInt64(t.3))
    }

    public static var coreCount: Int { ProcessInfo.processInfo.activeProcessorCount }

    // MARK: Memory

    public static func memory() -> MemoryStats? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        return MemoryStats.fromPages(
            pageSize: UInt64(pageSize),
            total: ProcessInfo.processInfo.physicalMemory,
            free: UInt64(stats.free_count),
            wired: UInt64(stats.wire_count),
            compressed: UInt64(stats.compressor_page_count),
            internal: UInt64(stats.internal_page_count),
            purgeable: UInt64(stats.purgeable_count),
            external: UInt64(stats.external_page_count)
        )
    }

    // MARK: Disk

    public static func disk(at url: URL = URL(fileURLWithPath: "/")) -> DiskStats? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                         .volumeAvailableCapacityKey]
        guard let values = try? url.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity else { return nil }
        // "Important usage" includes purgeable space macOS can free, which matches Finder.
        let available = values.volumeAvailableCapacityForImportantUsage
            ?? values.volumeAvailableCapacity.map(Int64.init) ?? 0
        return DiskStats(total: Int64(total), available: available)
    }

    // MARK: Network

    /// 64-bit byte counters summed over physical interfaces (loopback excluded),
    /// read through sysctl NET_RT_IFLIST2 so they don't wrap at 4 GB.
    public static func networkCounters(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> NetworkCounters? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return nil }

        var bytesIn: UInt64 = 0
        var bytesOut: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let msgLen = Int(header.ifm_msglen)
                guard msgLen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let h2 = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    let isLoopback = (h2.ifm_flags & IFF_LOOPBACK) != 0
                    var nameBuffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    let name = if_indextoname(UInt32(h2.ifm_index), &nameBuffer).map { String(cString: $0) } ?? ""
                    if !isLoopback, NetworkCounters.countsTowardThroughput(interface: name) {
                        bytesIn &+= h2.ifm_data.ifi_ibytes
                        bytesOut &+= h2.ifm_data.ifi_obytes
                    }
                }
                offset += msgLen
            }
        }
        return NetworkCounters(bytesIn: bytesIn, bytesOut: bytesOut, time: now)
    }

    /// The first IPv4 address on an active, non-loopback interface (Wi-Fi or Ethernet first).
    public static func localIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var candidates: [(name: String, ip: String)] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            defer { ptr = p.pointee.ifa_next }
            let flags = Int32(p.pointee.ifa_flags)
            guard let addr = p.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                candidates.append((String(cString: p.pointee.ifa_name), String(cString: host)))
            }
        }
        return (candidates.first { $0.name.hasPrefix("en") } ?? candidates.first)?.ip
    }

    // MARK: Battery

    /// Cycle count and health change over weeks: read them at most once a minute.
    nonisolated(unsafe) private static var slowBattery: (at: TimeInterval, cycles: Int?, health: Int?)?

    /// Whether the Mac runs on its battery right now (false on desktops and when unknown).
    /// One cheap call, for the fan moods' battery rule.
    public static func isOnBattery() -> Bool {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(blob)?.takeUnretainedValue() else { return false }
        return (type as String) == "Battery Power"
    }

    public static func battery() -> BatteryInfo? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  var info = BatteryInfo.parse(desc) else { continue }
            let now = ProcessInfo.processInfo.systemUptime
            if let cached = slowBattery, now - cached.at < 60 {
                info.cycleCount = cached.cycles
                info.healthPercent = cached.health
            } else {
                // One registry read for every battery number, instead of one per key.
                let props = smartBatteryProperties() ?? [:]
                let data = props["BatteryData"] as? [String: Any] ?? [:]
                func int(_ k: String) -> Int? { (props[k] as? NSNumber)?.intValue }
                func dataInt(_ k: String) -> Int? { (data[k] as? NSNumber)?.intValue }
                info.cycleCount = int("CycleCount")
                let design = int("DesignCapacity") ?? dataInt("DesignCapacity")
                let maxCap = int("AppleRawMaxCapacity") ?? int("NominalChargeCapacity")
                    ?? dataInt("FccComp1") ?? dataInt("MaximumFCC")
                if let design, design > 0, let maxCap, maxCap > 0 {
                    info.healthPercent = min(100, Int((Double(maxCap) / Double(design) * 100).rounded()))
                }
                slowBattery = (now, info.cycleCount, info.healthPercent)
            }
            return info
        }
        return nil
    }

    /// Every property of the battery's registry entry, in one call.
    static func smartBatteryProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else { return nil }
        return dict
    }

    // MARK: Power flow

    /// Watts in from the charger, used by the Mac, and in or out of the battery. Nil on a Mac
    /// without a battery. Reads the registry once; call it only while someone is looking.
    public static func powerFlow() -> PowerFlow? {
        guard let props = smartBatteryProperties() else { return nil }
        func int64(_ k: String) -> Int64? { (props[k] as? NSNumber)?.int64Value }
        let onAdapter = (props["ExternalConnected"] as? NSNumber)?.boolValue ?? false
        let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]
        // "InstantAmperage" follows the load more closely than the averaged "Amperage".
        let amps = int64("InstantAmperage") ?? int64("Amperage")
        return PowerFlow.make(telemetry: props["PowerTelemetryData"] as? [String: Any],
                              amperageMA: amps.map(signed16), voltageMV: int64("Voltage"),
                              adapter: adapter, onAdapter: onAdapter)
    }

    /// Some Macs report a negative current as a large unsigned number.
    /// (A laptop battery never carries more than about 10 A, so those ranges can't be real.)
    static func signed16(_ v: Int64) -> Int64 {
        if (32_768...65_535).contains(v) { return v - 65_536 }
        if (2_147_483_648...4_294_967_295).contains(v) { return v - 4_294_967_296 }
        return v
    }

    // MARK: Uptime

    public static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
}
