import Foundation

/// The code-signing requirement an update must meet: signed by Apple-anchored certificates
/// whose leaf belongs to our team. A copy signed by anyone else is rejected.
public enum UpdateTrust {
    /// The developer team that signs every published Mantle. scripts/install.sh and
    /// scripts/release.sh use the same value; release.sh stops if they ever differ.
    /// A fork that publishes its own updates changes this along with `Updater.repo`.
    public static let officialTeamID = "ASN538CTQA"

    /// What a published Mantle must satisfy: our app, signed by our team.
    public static let officialRequirement = "identifier \"app.mantle.Mantle\" and anchor apple generic and certificate leaf[subject.OU] = \"\(officialTeamID)\""

    /// Swaps the app as root, for people who can't write to /Applications.
    /// $1 the downloaded app, $2 where Mantle is, $3 the signature it must have.
    /// The download sits in a folder the user's other programs can change, so it is copied to
    /// a root-only folder first, and it is that copy that is checked and installed.
    public static let privilegedSwapScript = """
    set -euo pipefail
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    umask 022
    src="$1"; dst="$2"; req="$3"; old="$dst.mantle-old"
    stage="$(mktemp -d /Library/.mantle-update.XXXXXX)"
    trap 'rm -rf "$stage"' EXIT
    ditto "$src" "$stage/Mantle.app"
    codesign --verify --deep --strict "-R=$req" "$stage/Mantle.app"
    chown -Rh root:wheel "$stage/Mantle.app"
    rm -rf "$old"
    mv "$dst" "$old"
    if mv "$stage/Mantle.app" "$dst"; then
      rm -rf "$old"
    else
      rm -rf "$dst"
      mv "$old" "$dst"
      exit 1
    fi
    """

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
