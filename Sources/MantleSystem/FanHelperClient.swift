import Foundation
import MantleCore

/// The XPC interface of the root fan helper. Kept tiny on purpose: the helper can only
/// set a fan inside its own hardware range, or give control back to macOS.
@objc public protocol FanHelperProtocol {
    func version(reply: @escaping (String) -> Void)
    func setFan(index: Int, rpm: Double, reply: @escaping (String?) -> Void)
    func setAutomatic(reply: @escaping (String?) -> Void)
    /// Hands one fan back to macOS (version 2 and later).
    func setFanAutomatic(index: Int, reply: @escaping (String?) -> Void)
    func heartbeat()
    /// Turns macOS Low Power Mode on or off for every power source (version 3 and later).
    /// Runs only `/usr/bin/pmset -a lowpowermode 0|1`.
    func setLowPowerMode(_ on: Bool, reply: @escaping (String?) -> Void)
}

public enum FanHelperInfo {
    public static let machServiceName = "app.mantle.fanhelper"
    /// 4: holds fans at full speed at the emergency temperature instead of handing them to macOS.
    public static let version = "4"
    /// Fan control works with any helper from this version on; only Low Power Mode needs 3.
    public static let minimumForFans = 2
    public static let minimumForLowPower = 3

    /// "3" → 3; anything unreadable counts as 0.
    public static func number(_ version: String?) -> Int { version.flatMap { Int($0) } ?? 0 }
    public static let installedPath = "/Library/PrivilegedHelperTools/app.mantle.fanhelper"
    public static var isInstalled: Bool { FileManager.default.fileExists(atPath: installedPath) }
}

/// What the app can tell about the helper right now.
public enum FanHelperStatus: Equatable, Sendable {
    /// No helper file on disk.
    case notInstalled
    /// The file is there but the connection failed: usually the helper is refusing this copy
    /// of Mantle (it changed since the helper was installed), or it isn't running.
    case installedButRefusing
    case running(version: String)

    public var version: String? {
        if case .running(let v) = self { return v }
        return nil
    }
}

/// App side of the helper connection. Sends a heartbeat every few seconds while fans
/// are in manual mode; if the app dies, the helper stops hearing it and resets the fans.
public final class FanHelperClient {
    private var connection: NSXPCConnection?
    private var heartbeatTimer: Timer?
    public private(set) var lastError: String?

    public init() {}

    deinit {
        heartbeatTimer?.invalidate()
        connection?.invalidate()
    }

    private func proxy(onError: @escaping (String) -> Void) -> FanHelperProtocol? {
        if connection == nil {
            let c = NSXPCConnection(machServiceName: FanHelperInfo.machServiceName, options: .privileged)
            c.remoteObjectInterface = NSXPCInterface(with: FanHelperProtocol.self)
            c.invalidationHandler = { [weak self] in self?.connection = nil }
            c.interruptionHandler = { [weak self] in self?.connection = nil }
            c.resume()
            connection = c
        }
        return connection?.remoteObjectProxyWithErrorHandler { error in
            onError(error.localizedDescription)
        } as? FanHelperProtocol
    }

    /// Calls back with the helper version, or nil if it isn't reachable.
    public func checkVersion(_ done: @escaping (String?) -> Void) {
        guard FanHelperInfo.isInstalled, let p = proxy(onError: { _ in done(nil) }) else { return done(nil) }
        p.version { done($0) }
    }

    /// Like `checkVersion`, but says why there's no answer.
    public func checkStatus(_ done: @escaping (FanHelperStatus) -> Void) {
        guard FanHelperInfo.isInstalled else { return done(.notInstalled) }
        let lock = NSLock()
        var finished = false
        let once: (FanHelperStatus) -> Void = { status in
            lock.lock(); let first = !finished; finished = true; lock.unlock()
            if first { done(status) }
        }
        guard let p = proxy(onError: { _ in once(.installedButRefusing) }) else { return once(.installedButRefusing) }
        p.version { once(.running(version: $0)) }
    }

    /// `automatic` lists fans to hand back to macOS while the others in `targets` are forced.
    public func apply(targets: [Int: Double]?, automatic: [Int] = [], done: @escaping (String?) -> Void) {
        guard let p = proxy(onError: { [weak self] in self?.lastError = $0; done($0) }) else {
            return done("The fan helper isn't installed.")
        }
        guard let targets, !targets.isEmpty else {
            stopHeartbeat()
            p.setAutomatic { [weak self] err in self?.lastError = err; done(err) }
            return
        }
        startHeartbeat()
        let group = DispatchGroup()
        var firstError: String?
        let lock = NSLock()
        for (index, rpm) in targets.sorted(by: { $0.key < $1.key }) {
            group.enter()
            p.setFan(index: index, rpm: rpm) { err in
                lock.lock(); if firstError == nil { firstError = err }; lock.unlock()
                group.leave()
            }
        }
        for index in automatic where targets[index] == nil {
            group.enter()
            p.setFanAutomatic(index: index) { err in
                lock.lock(); if firstError == nil { firstError = err }; lock.unlock()
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.lastError = firstError
            done(firstError)
        }
    }

    public func setLowPowerMode(_ on: Bool, done: @escaping (String?) -> Void) {
        guard let p = proxy(onError: { done($0) }) else { return done("The helper isn't installed.") }
        p.setLowPowerMode(on) { err in DispatchQueue.main.async { done(err) } }
    }

    private func startHeartbeat() {
        guard heartbeatTimer == nil else { return }
        let t = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
            self?.proxy(onError: { _ in })?.heartbeat()
        }
        RunLoop.main.add(t, forMode: .common)
        heartbeatTimer = t
        proxy(onError: { _ in })?.heartbeat()
    }

    private func stopHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
    }
}
