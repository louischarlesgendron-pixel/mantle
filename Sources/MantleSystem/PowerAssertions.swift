import Foundation
import IOKit.pwr_mgt
import MantleCore

public struct PowerAssertionError: Error, CustomStringConvertible {
    public let code: Int32
    public var description: String { "macOS refused the keep-awake request (IOReturn \(code))." }
}

/// IOKit power assertions: the public, documented way to keep a Mac awake.
public final class IOKitPowerAssertions: PowerAssertionProviding {
    public init() {}

    public func acquire(preventDisplaySleep: Bool, reason: String) throws -> UInt32 {
        let type = preventDisplaySleep ? kIOPMAssertionTypePreventUserIdleDisplaySleep
                                       : kIOPMAssertionTypePreventUserIdleSystemSleep
        var id: IOPMAssertionID = 0
        let r = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                            reason as CFString, &id)
        guard r == kIOReturnSuccess else { throw PowerAssertionError(code: r) }
        return id
    }

    public func release(_ token: UInt32) {
        IOPMAssertionRelease(token)
    }

    /// Lists this process's active assertions (used by tests to prove the assertion is real).
    public static func ownAssertionCount() -> Int {
        var dict: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&dict) == kIOReturnSuccess,
              let byPid = dict?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return 0 }
        let mine = byPid[NSNumber(value: getpid())] ?? []
        return mine.count
    }
}
