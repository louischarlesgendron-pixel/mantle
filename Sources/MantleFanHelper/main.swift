import Foundation
import Security
import MantleCore
import MantleSystem

// Root helper that writes fan speeds to the SMC. Installed by scripts/install-fan-helper.sh
// as a LaunchDaemon. Safety rules (FanSafetyPolicy):
//  - only RPMs inside each fan's own min...max range are accepted;
//  - if the app stops sending heartbeats, fans go back to automatic;
//  - if the hottest sensor can't be read, automatic;
//  - at the emergency temperature, every forced fan at full speed (never slower; version 4);
//  - on exit (SIGTERM from launchd, uninstall, shutdown), automatic.

final class FanHelper: NSObject, FanHelperProtocol, NSXPCListenerDelegate {
    private let queue = DispatchQueue(label: "app.mantle.fanhelper")
    private var smc: SMCClient?
    private var lastHeartbeat: Date?
    private var manual = false
    private let policy = FanSafetyPolicy()

    override init() {
        super.init()
        smc = try? SMCClient()
    }

    /// Who may connect. With a team ID: Mantle signed by that same team (FanHelperAccess).
    /// Without one (ad-hoc copies): only the requirement the root installer wrote to
    /// FanHelperTrustFile.path, and only if that file and its directory are root-owned and
    /// not writable by anyone else. Otherwise nobody.
    private let callerRequirement: String? = FanHelper.loadCallerRequirement()

    private static func loadCallerRequirement() -> String? {
        if let team = ownTeamID() {
            return FanHelperAccess.requirement(teamID: team)
        }
        return requirementFromTrustFile()
    }

    private static func stat(of st: Darwin.stat, directory: Bool) -> FanHelperTrustFile.Stat {
        let type = st.st_mode & S_IFMT
        return FanHelperTrustFile.Stat(ownerUID: UInt32(st.st_uid), mode: UInt16(st.st_mode & 0o7777),
                                       isRegularFile: type == (directory ? S_IFDIR : S_IFREG))
    }

    private static func requirementFromTrustFile() -> String? {
        // The directory is checked with lstat, so a symlink in its place is refused.
        var dirStat = Darwin.stat()
        guard lstat(FanHelperTrustFile.directory, &dirStat) == 0 else { return nil }
        // Open without following a symlink, then check the file we actually hold (fstat),
        // so it can't be swapped between the check and the read.
        let fd = open(FanHelperTrustFile.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var fileStat = Darwin.stat()
        guard fstat(fd, &fileStat) == 0, fileStat.st_size >= 0,
              fileStat.st_size <= off_t(FanHelperTrustFile.maxBytes) else { return nil }
        var buffer = [UInt8](repeating: 0, count: FanHelperTrustFile.maxBytes + 1)
        let n = read(fd, &buffer, buffer.count)
        guard n > 0, n <= FanHelperTrustFile.maxBytes,
              let text = String(bytes: buffer[0..<n], encoding: .utf8) else { return nil }
        guard let requirement = FanHelperTrustFile.trustedRequirement(
            file: stat(of: fileStat, directory: false),
            directory: stat(of: dirStat, directory: true),
            contents: text) else { return nil }
        // It must also be a requirement the system can parse.
        var parsed: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &parsed) == errSecSuccess,
              parsed != nil else { return nil }
        return requirement
    }

    private static func ownTeamID() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess, let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        guard let requirement = callerRequirement else {
            NSLog("mantle-fanhelper: refusing connection: no team ID and no trusted requirement file")
            return false
        }
        // The system checks every message against this and drops callers that don't match.
        c.setCodeSigningRequirement(requirement)
        c.exportedInterface = NSXPCInterface(with: FanHelperProtocol.self)
        c.exportedObject = self
        c.resume()
        return true
    }

    func version(reply: @escaping (String) -> Void) {
        reply(FanHelperInfo.version)
    }

    func heartbeat() {
        queue.async { self.lastHeartbeat = Date() }
    }

    func setFan(index: Int, rpm: Double, reply: @escaping (String?) -> Void) {
        queue.async {
            guard let smc = self.smc else { return reply("SMC unavailable") }
            let hot = smc.hottestCelsius()
            switch self.policy.evaluate(lastHeartbeat: Date(), now: Date(), hottestCelsius: hot) {
            case .revertToAutomatic(let why):
                self.releaseAll(smc)
                return reply("Refused: \(why)")
            case .fullSpeed:
                // Too hot for anything slower: every fan at its maximum, whatever was asked.
                self.lastHeartbeat = Date()
                self.forceMax(smc)
                return reply(nil)
            case .keep:
                break
            }
            // The SMC write switches the fan to manual before it sets the target, so it may
            // be forced even if a later step throws. Mark it manual first, so the watchdog
            // always watches it, and hand the fans back to macOS if the write fails.
            self.manual = true
            self.lastHeartbeat = Date()
            do {
                try smc.setFan(index, rpm: rpm)  // clamps to the fan's range
                reply(nil)
            } catch {
                self.releaseAll(smc)
                reply(String(describing: error))
            }
        }
    }

    func setFanAutomatic(index: Int, reply: @escaping (String?) -> Void) {
        queue.async {
            do { try self.smc?.setFanAutomatic(index); reply(nil) } catch { reply(String(describing: error)) }
        }
    }

    func setAutomatic(reply: @escaping (String?) -> Void) {
        queue.async {
            self.manual = false
            do { try self.smc?.setAllAutomatic(); reply(nil) } catch { reply(String(describing: error)) }
        }
    }

    func setLowPowerMode(_ on: Bool, reply: @escaping (String?) -> Void) {
        // A fixed tool with fixed arguments: the caller only chooses on or off.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-a", "lowpowermode", on ? "1" : "0"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            reply(p.terminationStatus == 0 ? nil : "pmset failed (\(p.terminationStatus))")
        } catch {
            reply(String(describing: error))
        }
    }

    func watchdog() {
        queue.async {
            guard self.manual, let smc = self.smc else { return }
            let decision = self.policy.evaluate(lastHeartbeat: self.lastHeartbeat, now: Date(),
                                                hottestCelsius: smc.hottestCelsius())
            switch decision {
            case .revertToAutomatic(let why):
                NSLog("mantle-fanhelper: returning fans to automatic (\(why))")
                self.releaseAll(smc)
            case .fullSpeed(let why):
                self.forceMax(smc, why: why)
            case .keep:
                break
            }
        }
    }

    /// Every fan at its own maximum. If that fails, hands them to macOS rather than leave a
    /// fan forced at a slow speed.
    private func forceMax(_ smc: SMCClient, why: String? = nil) {
        let fans = smc.fans()
        if let why, fans.contains(where: { !$0.isManual || ($0.targetRPM ?? 0) < $0.maxRPM - 50 }) {
            NSLog("mantle-fanhelper: full speed (\(why))")
        }
        manual = true
        do {
            for fan in fans where !fan.isManual || (fan.targetRPM ?? 0) < fan.maxRPM - 50 {
                try smc.setFan(fan.index, rpm: fan.maxRPM)
            }
        } catch {
            NSLog("mantle-fanhelper: could not set full speed: \(error)")
            releaseAll(smc)
        }
    }

    /// Hands every fan back to macOS. Only disarms the watchdog once that worked: if the
    /// release fails, a fan may still be forced, so the watchdog keeps trying every 2 s.
    private func releaseAll(_ smc: SMCClient) {
        do {
            try smc.setAllAutomatic()
            manual = false
        } catch {
            NSLog("mantle-fanhelper: could not return fans to automatic: \(error)")
            manual = true
        }
    }

    func shutdown() {
        queue.sync { try? self.smc?.setAllAutomatic() }
    }
}

var _signalSources: [DispatchSourceSignal] = []
let helper = FanHelper()

// Always start from a known-safe state.
helper.setAutomatic { _ in }

for sig in [SIGTERM, SIGINT, SIGHUP] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    source.setEventHandler {
        helper.shutdown()
        exit(0)
    }
    source.resume()
    _signalSources.append(source)
}

let watchdog = DispatchSource.makeTimerSource(queue: .main)
watchdog.schedule(deadline: .now() + 2, repeating: 2)
watchdog.setEventHandler { helper.watchdog() }
watchdog.resume()

let listener = NSXPCListener(machServiceName: FanHelperInfo.machServiceName)
listener.delegate = helper
listener.resume()
dispatchMain()
