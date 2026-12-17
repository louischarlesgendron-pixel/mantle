import Foundation
import Security
import MantleCore
import MantleSystem

// Root helper that writes fan speeds to the SMC. Installed by scripts/install-fan-helper.sh
// as a LaunchDaemon. Safety rules (FanSafetyPolicy):
//  - only RPMs inside each fan's own min...max range are accepted;
//  - if the app stops sending heartbeats, fans go back to automatic;
//  - if the hottest sensor reaches the emergency temperature or can't be read, automatic;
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

    /// Only Mantle signed by the same team as this helper may connect (see FanHelperAccess).
    private let callerRequirement: String? = FanHelperAccess.requirement(teamID: FanHelper.ownTeamID())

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
            NSLog("mantle-fanhelper: refusing connection: helper is not signed with a developer team")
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
            if case .revertToAutomatic(let why) = self.policy.evaluate(lastHeartbeat: Date(), now: Date(), hottestCelsius: hot) {
                self.releaseAll(smc)
                return reply("Refused: \(why)")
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

    func watchdog() {
        queue.async {
            guard self.manual, let smc = self.smc else { return }
            let decision = self.policy.evaluate(lastHeartbeat: self.lastHeartbeat, now: Date(),
                                                hottestCelsius: smc.hottestCelsius())
            if case .revertToAutomatic(let why) = decision {
                NSLog("mantle-fanhelper: returning fans to automatic (\(why))")
                self.releaseAll(smc)
            }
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
