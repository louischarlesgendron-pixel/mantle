import Foundation

/// An app using the microphone.
public struct SensorUser: Identifiable, Equatable, Sendable {
    /// Bundle ID, or a fixed key for shared groups ("Web pages").
    public var id: String
    public var name: String
    /// The app's own pid, for its icon.
    public var appPID: Int32?
    public init(id: String, name: String, appPID: Int32? = nil) {
        self.id = id; self.name = name; self.appPID = appPID
    }
}

/// Who is using the microphone and whether the camera is on.
public struct PrivacyState: Equatable, Sendable {
    public var micInUse: Bool
    /// The apps recording. Can be empty while `micInUse` (macOS before 14.2 doesn't say who).
    public var micUsers: [SensorUser]
    public var cameraInUse: Bool

    public static let idle = PrivacyState(micInUse: false, micUsers: [], cameraInUse: false)

    public init(micInUse: Bool, micUsers: [SensorUser], cameraInUse: Bool) {
        self.micInUse = micInUse || !micUsers.isEmpty
        self.micUsers = micUsers
        self.cameraInUse = cameraInUse
    }

    public var isActive: Bool { micInUse || cameraInUse }

    /// "Zoom is using the microphone", "Zoom and Slack are using…", "The microphone is on".
    public var micText: String? {
        guard micInUse else { return nil }
        let names = micUsers.map(\.name)
        switch names.count {
        case 0: return "The microphone is on"
        case 1: return "\(names[0]) is using the microphone"
        case 2: return "\(names[0]) and \(names[1]) are using the microphone"
        default: return "\(names[0]), \(names[1]) and \(names.count - 2) more are using the microphone"
        }
    }

    public var cameraText: String? { cameraInUse ? "The camera is on" : nil }

    /// A notice worth showing when the state changes.
    public enum Notice: Equatable, Sendable {
        case micStarted(names: [String])
        case cameraStarted
    }

    /// What just started: the mic going on, a new app joining it, the camera going on.
    /// Stopping is shown by the light going out, not with a notice.
    public static func notices(from old: PrivacyState, to new: PrivacyState) -> [Notice] {
        var out: [Notice] = []
        let oldIDs = Set(old.micUsers.map(\.id))
        let joined = new.micUsers.filter { !oldIDs.contains($0.id) }.map(\.name)
        if !joined.isEmpty {
            out.append(.micStarted(names: joined))
        } else if new.micInUse && !old.micInUse {
            out.append(.micStarted(names: []))
        }
        if new.cameraInUse && !old.cameraInUse { out.append(.cameraStarted) }
        return out
    }
}

extension PrivacyState.Notice {
    public var title: String {
        switch self {
        case .micStarted(let names):
            switch names.count {
            case 0: return "Microphone on"
            case 1: return "\(names[0]) is using the mic"
            default: return "\(names[0]) and \(names.count - 1) more are using the mic"
            }
        case .cameraStarted: return "Camera on"
        }
    }
}

public enum PrivacyGrouping {
    /// The apps recording, grouped the same way as the Volume Mixer (helpers join their app,
    /// web pages are one row). `processes[i].isPlaying` must carry "is recording".
    /// Apple's own background services are left out: Siri listens for "Hey Siri" all day, and
    /// macOS doesn't light its own indicator for that either.
    public static func micUsers(_ processes: [AudioProcessInfo], apps: [MixerGrouping.RunningApp],
                                ownBundleID: String?) -> [SensorUser] {
        MixerGrouping.group(processes, apps: apps, ownBundleID: ownBundleID)
            .filter(\.isPlaying)
            .filter { $0.appPID != nil || $0.id == MixerGrouping.webContentID || !$0.id.hasPrefix("com.apple.") }
            .map { SensorUser(id: $0.id, name: $0.name, appPID: $0.appPID) }
    }
}
