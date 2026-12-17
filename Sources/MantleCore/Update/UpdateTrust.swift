import Foundation

/// The code-signing requirement an update must meet: signed by Apple-anchored certificates
/// whose leaf belongs to our team. A copy signed by anyone else is rejected.
public enum UpdateTrust {
    /// Team IDs are 10 uppercase letters/digits. Anything else is refused so a odd value can't
    /// break out of the quoted requirement string.
    public static func isValidTeamID(_ id: String) -> Bool {
        id.count == 10 && id.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
    }

    public static func requirement(teamID: String) -> String? {
        guard isValidTeamID(teamID) else { return nil }
        return "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
    }
}
