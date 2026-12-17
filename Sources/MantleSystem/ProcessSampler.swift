import Foundation
import Darwin
import IOKit
import MantleCore

/// Per-process counters, read the way Activity Monitor does, without special permissions:
/// `proc_pid_rusage` for CPU time, memory footprint and energy, and the GPU driver's
/// per-client `AppUsage` records in the I/O Registry for GPU time.
public enum ProcessSampler {
    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(max(info.numer, 1)), UInt64(max(info.denom, 1)))
    }()

    /// rusage CPU times are in Mach ticks on Apple Silicon.
    private static func nanoseconds(_ ticks: UInt64) -> UInt64 {
        ticks.multipliedReportingOverflow(by: timebase.numer).overflow
            ? ticks / timebase.denom * timebase.numer
            : ticks * timebase.numer / timebase.denom
    }

    public static func snapshot() -> [ProcessSample] {
        let gpu = gpuTimeByPID()
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }

        var out: [ProcessSample] = []
        out.reserveCapacity(Int(filled))
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard ok == 0 else { continue }
            out.append(ProcessSample(pid: pid, name: name(of: pid),
                                     cpuTime: nanoseconds(info.ri_user_time &+ info.ri_system_time),
                                     memory: info.ri_phys_footprint,
                                     energy: info.ri_billed_energy,
                                     gpuTime: gpu[pid] ?? 0))
        }
        return out
    }

    public static func name(of pid: pid_t) -> String {
        if let app = NSRunningApplicationName(pid) { return app }
        var buffer = [CChar](repeating: 0, count: 256)
        let n = proc_name(pid, &buffer, UInt32(buffer.count))
        return n > 0 ? String(cString: buffer) : "pid \(pid)"
    }

    /// Overall GPU busy share, 0...1, from the GPU driver's statistics.
    public static func gpuUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
               let pct = (stats["Device Utilization %"] as? NSNumber)?.doubleValue {
                best = max(best ?? 0, pct / 100)
            }
        }
        return best
    }

    /// Accumulated GPU nanoseconds per process, summed over its GPU clients.
    static func gpuTimeByPID() -> [pid_t: UInt64] {
        var out: [pid_t: UInt64] = [:]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return out }
        defer { IOObjectRelease(iterator) }
        while case let accel = IOIteratorNext(iterator), accel != 0 {
            defer { IOObjectRelease(accel) }
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(accel, kIOServicePlane, &children) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(children) }
            while case let client = IOIteratorNext(children), client != 0 {
                defer { IOObjectRelease(client) }
                guard let creator = IORegistryEntryCreateCFProperty(client, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?
                        .takeRetainedValue() as? String,
                      let pid = parsePID(creator),
                      let usage = IORegistryEntryCreateCFProperty(client, "AppUsage" as CFString, kCFAllocatorDefault, 0)?
                        .takeRetainedValue() as? [[String: Any]]
                else { continue }
                let total = usage.reduce(UInt64(0)) { $0 &+ ((($1["accumulatedGPUTime"]) as? NSNumber)?.uint64Value ?? 0) }
                out[pid, default: 0] &+= total
            }
        }
        return out
    }

    /// "pid 480, WindowServer" -> 480
    static func parsePID(_ creator: String) -> pid_t? {
        guard creator.hasPrefix("pid ") else { return nil }
        let digits = creator.dropFirst(4).prefix { $0.isNumber }
        return pid_t(digits)
    }

    /// Asks a process to quit (SIGTERM). Only for the user's own processes; the system refuses others.
    @discardableResult
    public static func terminate(_ pid: pid_t) -> Bool { kill(pid, SIGTERM) == 0 }
}

#if canImport(AppKit)
import AppKit
private func NSRunningApplicationName(_ pid: pid_t) -> String? {
    NSRunningApplication(processIdentifier: pid)?.localizedName
}
#else
private func NSRunningApplicationName(_ pid: pid_t) -> String? { nil }
#endif
