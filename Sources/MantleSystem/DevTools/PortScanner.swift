import Foundation
import Darwin
import MantleCore

/// Lists the TCP ports processes on this Mac listen on, and stops those processes.
public enum PortScanner {
    /// Your own processes' listening ports. Without admin rights lsof can't see other users'
    /// (root) sockets, which are system services anyway.
    public static func scan() throws -> [ListeningPort] {
        let r = try ToolRunner.run("/usr/sbin/lsof", ListeningPorts.lsofArguments, timeout: 10)
        // lsof exits 1 when nothing matched.
        if r.status != 0 && !r.output.contains("\np") && !r.output.hasPrefix("p") { return [] }
        return ListeningPorts.parse(r.output)
    }

    public static func executablePath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let n = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return n > 0 ? String(cString: buffer) : nil
    }

    /// Part of macOS (AirPlay Receiver, rapportd...): Mantle won't stop these.
    public static func isSystemProcess(_ pid: Int32) -> Bool {
        ListeningPorts.isSystemExecutable(executablePath(pid))
    }

    public static func isRunning(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    public enum StopResult: Equatable, Sendable { case stopped, forced, refused, notRunning }

    /// Asks the process to quit (SIGTERM, like Ctrl-C's polite cousin), waits up to `grace`
    /// seconds, then forces it (SIGKILL) if `force`. Blocks; call off the main thread.
    public static func stop(_ pid: Int32, grace: TimeInterval = 3, force: Bool = true) -> StopResult {
        guard pid > 1, pid != getpid() else { return .refused }
        guard !isSystemProcess(pid) else { return .refused }
        if kill(pid, SIGTERM) != 0 { return errno == ESRCH ? .notRunning : .refused }
        let deadline = Date().addingTimeInterval(grace)
        while Date() < deadline {
            if kill(pid, 0) != 0 && errno == ESRCH { return .stopped }
            usleep(50_000)
        }
        guard force else { return .refused }
        if kill(pid, SIGKILL) != 0 { return errno == ESRCH ? .stopped : .refused }
        usleep(100_000)
        return .forced
    }
}

extension PortScanner {
    /// The folder a process was started from, e.g. the project a `node` dev server runs in.
    public static func workingDirectory(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return path.isEmpty || path == "/" ? nil : path
    }
}
