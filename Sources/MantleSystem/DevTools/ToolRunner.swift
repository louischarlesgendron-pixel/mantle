import Foundation

/// Runs a command-line tool without a shell and collects what it prints. Output is read while
/// the tool runs, so a chatty tool (brew cleanup) can't fill the pipe and stall.
public enum ToolRunner {
    public struct Result: Sendable {
        public var status: Int32
        public var output: String
        public var timedOut: Bool
    }

    public struct NotFound: Error, LocalizedError {
        public var tool: String
        public var errorDescription: String? { "\(tool) isn't installed." }
    }

    /// Finds a tool the way a login shell would, including Homebrew's folders (apps launched
    /// from Finder don't get the shell's PATH).
    public static func locate(_ tool: String) -> String? {
        if tool.hasPrefix("/") { return FileManager.default.isExecutableFile(atPath: tool) ? tool : nil }
        let env = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        let dirs = env + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
                          "/Applications/Docker.app/Contents/Resources/bin",
                          (NSHomeDirectory() as NSString).appendingPathComponent(".docker/bin")]
        for d in dirs {
            let p = (d as NSString).appendingPathComponent(tool)
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    /// Blocks the calling thread; call it off the main thread.
    public static func run(_ tool: String, _ arguments: [String], timeout: TimeInterval = 60) throws -> Result {
        guard let path = locate(tool) else { throw NotFound(tool: tool) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        // Tools started from an app see a bare PATH; give them Homebrew's too (brew calls git...).
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let collected = OutputBuffer()
        pipe.fileHandleForReading.readabilityHandler = { h in collected.append(h.availableData) }
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { usleep(20_000) }
        let timedOut = process.isRunning
        if timedOut { process.terminate(); process.waitUntilExit() }
        pipe.fileHandleForReading.readabilityHandler = nil
        collected.append(pipe.fileHandleForReading.readDataToEndOfFile())
        return Result(status: process.terminationStatus, output: collected.text, timedOut: timedOut)
    }
}

private final class OutputBuffer: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}
