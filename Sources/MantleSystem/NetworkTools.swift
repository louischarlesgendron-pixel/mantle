import AppKit
import MantleCore

public enum SpeedTestError: Error, CustomStringConvertible {
    case unavailable, failed(String), cancelled
    public var description: String {
        switch self {
        case .unavailable: return "This Mac has no networkQuality tool (needs macOS 12 or later)."
        case .failed(let why): return why
        case .cancelled: return "Stopped"
        }
    }
}

/// Runs `/usr/bin/networkQuality -c`, which measures against Apple's servers and prints JSON.
/// Takes 10 to 20 seconds; it runs off the main thread and can be cancelled.
public final class SpeedTestRunner: @unchecked Sendable {
    public static let toolPath = "/usr/bin/networkQuality"
    private let lock = NSLock()
    private var process: Process?

    public init() {}

    public func run() async throws -> SpeedTestResult {
        guard FileManager.default.isExecutableFile(atPath: Self.toolPath) else { throw SpeedTestError.unavailable }
        return try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: Self.toolPath)
            p.arguments = ["-c"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = Pipe()
            p.terminationHandler = { [weak self] proc in
                let data = out.fileHandleForReading.readDataToEndOfFile()
                self?.lock.withLock { self?.process = nil }
                if proc.terminationReason == .uncaughtSignal {
                    cont.resume(throwing: SpeedTestError.cancelled)
                } else if let result = SpeedTestResult.parse(data) {
                    cont.resume(returning: result)
                } else {
                    cont.resume(throwing: SpeedTestError.failed("The test couldn't reach Apple's servers."))
                }
            }
            do {
                try p.run()
                lock.withLock { process = p }
            } catch {
                cont.resume(throwing: SpeedTestError.failed(error.localizedDescription))
            }
        }
    }

    public func cancel() {
        lock.withLock { process }?.terminate()
    }
}

/// Unmounts and ejects external drives, SD cards and disk images.
public enum DiskEjector {
    public static func mountedVolumes() -> [EjectPlanner.Volume] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                                         options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return EjectPlanner.Volume(path: url.path, name: v.volumeName ?? url.lastPathComponent,
                                       isEjectable: v.volumeIsEjectable ?? false,
                                       isRemovable: v.volumeIsRemovable ?? false,
                                       isInternal: v.volumeIsInternal ?? false)
        }
    }

    /// Ejects every ejectable volume. Slow (each disk flushes), so call it off the main thread.
    public static func ejectAll() -> (ejected: [String], failed: [String]) {
        var ejected: [String] = [], failed: [String] = []
        for v in EjectPlanner.ejectable(mountedVolumes()) {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: v.path))
                ejected.append(v.name)
            } catch {
                failed.append(v.name)
            }
        }
        return (ejected, failed)
    }
}
