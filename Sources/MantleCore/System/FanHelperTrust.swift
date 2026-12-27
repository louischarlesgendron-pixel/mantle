import Foundation

/// The fallback trust rule for copies of Mantle with no developer team (ad-hoc or self-built).
///
/// The installer, which runs as root, writes one code-signing requirement to
/// `FanHelperTrustFile.path`. The root helper reads it at startup and only then accepts
/// callers matching it. This file holds the pure decisions (unit tested); the helper does the
/// actual `lstat` and reading.
public enum FanHelperTrustFile {
    public static let directory = "/Library/Application Support/Mantle"
    public static let path = directory + "/fanhelper-requirement.txt"
    /// Real requirements are about 120 bytes. Anything bigger is not ours.
    public static let maxBytes = 1024

    /// What `lstat` said about the file or directory.
    public struct Stat: Sendable, Equatable {
        public var ownerUID: UInt32
        public var mode: UInt16        // permission bits, e.g. 0o644
        public var isRegularFile: Bool // for the directory: "is a directory"
        public init(ownerUID: UInt32, mode: UInt16, isRegularFile: Bool) {
            self.ownerUID = ownerUID
            self.mode = mode
            self.isRegularFile = isRegularFile
        }
    }

    /// Root-owned, a real file or directory (not a symlink), and nobody but root can write it.
    public static func isRootOnlyWritable(_ s: Stat) -> Bool {
        s.ownerUID == 0 && s.isRegularFile && (s.mode & 0o022) == 0
    }

    /// The requirement to enforce, or nil if the file must not be trusted. `contents` is
    /// the file's text. The file and its directory must be root-only writable, and the text
    /// must be exactly one of the two requirement shapes this app writes.
    public static func trustedRequirement(file: Stat, directory: Stat, contents: String) -> String? {
        guard isRootOnlyWritable(file), isRootOnlyWritable(directory) else { return nil }
        guard contents.utf8.count <= maxBytes else { return nil }
        let line = contents.trimmingCharacters(in: .whitespacesAndNewlines)
        return FanHelperAccess.isAcceptedRequirement(line) ? line : nil
    }
}

extension FanHelperAccess {
    /// Requirement for an ad-hoc signed Mantle: this exact build, by identifier and CDHash.
    /// A rebuilt app has a new CDHash, so the helper has to be reinstalled after each update.
    public static func requirement(cdhash: String, appIdentifier: String = appIdentifier) -> String? {
        guard isValidCDHash(cdhash) else { return nil }
        return "identifier \"\(appIdentifier)\" and cdhash H\"\(cdhash.lowercased())\""
    }

    /// A CDHash is 20 bytes, written as 40 hex digits.
    public static func isValidCDHash(_ s: String) -> Bool {
        s.utf8.count == 40 && s.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) || ($0 >= 0x41 && $0 <= 0x46) }
    }

    /// True only for text this app itself generates: the team form or the cdhash form.
    /// Rebuilds the requirement from the parsed value and compares, so no other text passes.
    public static func isAcceptedRequirement(_ s: String) -> Bool {
        let teamPrefix = "identifier \"\(appIdentifier)\" and anchor apple generic and certificate leaf[subject.OU] = \""
        let hashPrefix = "identifier \"\(appIdentifier)\" and cdhash H\""
        if s.hasPrefix(teamPrefix), s.hasSuffix("\"") {
            let team = String(s.dropFirst(teamPrefix.count).dropLast())
            return requirement(teamID: team) == s
        }
        if s.hasPrefix(hashPrefix), s.hasSuffix("\"") {
            let hash = String(s.dropFirst(hashPrefix.count).dropLast())
            return requirement(cdhash: hash) == s
        }
        return false
    }
}

/// Builds AppleScript source safely from untrusted strings (file paths).
public enum AppleScriptQuoting {
    /// An AppleScript string literal for `s`, or nil if it holds control characters
    /// (a newline would end the literal early). Backslashes and quotes are escaped.
    public static func literal(_ s: String) -> String? {
        guard !s.isEmpty, !s.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return nil }
        let escaped = s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + escaped + "\""
    }

    /// `do shell script` source that runs `source` in bash as administrator, with `arguments`
    /// as $1, $2... The script travels inside the command (base64, so nothing in it needs
    /// quoting) instead of as a file path: a file could be swapped by another program while
    /// the password prompt is open. Arguments go through AppleScript's `quoted form of`.
    public static func adminInlineScript(source: String, arguments: [String]) -> String? {
        let encoded = Data(source.utf8).base64EncodedString()
        guard !encoded.isEmpty else { return nil }
        var parts = ["\"/bin/bash -c \\\"$(printf %s \(encoded) | /usr/bin/base64 -D)\\\" mantle\""]
        for a in arguments {
            guard let l = literal(a) else { return nil }
            parts.append("\" \" & quoted form of \(l)")
        }
        return "do shell script " + parts.joined(separator: " & ") + " with administrator privileges"
    }
}
