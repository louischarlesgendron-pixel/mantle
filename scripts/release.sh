#!/usr/bin/env bash
# Builds, signs (Developer ID), notarizes and packages a Mantle release. Run on the maintainer's Mac.
#
#   ./scripts/release.sh 0.2.0              # build everything, print the publish commands
#   ./scripts/release.sh 0.2.0 --publish    # ...and push the tag and create the GitHub release
#   ./scripts/release.sh 0.2.0 --adhoc      # no Developer ID: signed with your Apple Development
#                                           # certificate, not notarized
#                                           # (works with the curl install; see README)
#
# Env: CODESIGN_IDENTITY (default: first "Developer ID Application" identity in the keychain)
#      NOTARY_PROFILE    (default: mantle-notary)
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="louischarlesgendron-pixel/mantle"
VERSION="${1:-}"
PUBLISH=0
ADHOC=0
shift || true
for arg in "$@"; do
  case "$arg" in
    --publish) PUBLISH=1 ;;
    --adhoc) ADHOC=1 ;;
    *) echo "Usage: $0 X.Y.Z [--publish] [--adhoc]" >&2; exit 2 ;;
  esac
done
if [[ -z "$VERSION" ]]; then
  echo "Usage: $0 X.Y.Z [--publish] [--adhoc]" >&2
  exit 2
fi
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Version must look like 1.2.3 (got '$VERSION')." >&2
  exit 2
fi
TAG="v$VERSION"
NOTARY_PROFILE="${NOTARY_PROFILE:-mantle-notary}"

die() { echo "error: $*" >&2; exit 1; }

# The installer and the in-app updater only accept builds signed by this team.
OFFICIAL_TEAM="$(sed -nE 's/.*officialTeamID = "([A-Z0-9]{10})".*/\1/p' Sources/MantleCore/Update/UpdateTrust.swift)"
[[ -n "$OFFICIAL_TEAM" ]] || die "couldn't read officialTeamID from UpdateTrust.swift."
grep -q "^TEAM=\"$OFFICIAL_TEAM\"$" scripts/install.sh || die "scripts/install.sh expects a different developer team."

# ---- Checks (nothing is changed until all of them pass) ----
[[ -z "$(git status --porcelain)" ]] || die "working tree is not clean. Commit or stash first."
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
[[ "$BRANCH" == "main" ]] || die "releases are cut from main (you are on '$BRANCH')."
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then die "tag $TAG already exists."; fi

if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p 2>/dev/null)" == *CommandLineTools* ]]; then
  XCODE_APP="$(ls -d /Applications/Xcode*.app 2>/dev/null | head -1 || true)"
  [[ -n "$XCODE_APP" ]] && export DEVELOPER_DIR="$XCODE_APP/Contents/Developer"
fi

IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ $ADHOC -eq 1 ]]; then
  # No Developer ID: still sign with a real certificate when there is one. macOS ties
  # Accessibility, Screen Recording and audio permissions to the signature; an ad-hoc
  # signature changes with every build, so every update would silently lose them
  # (System Settings keeps showing the old copy switched on). An "Apple Development"
  # signature stays the same from one release to the next.
  if [[ -z "$IDENTITY" ]]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')"
  fi
  if [[ -z "$IDENTITY" ]]; then
    echo "error: no Apple Development certificate found. Nothing was changed." >&2
    echo "  Mantle only installs updates signed by its own developer team." >&2
    echo "  Add it in Xcode > Settings > Accounts > Manage Certificates > + > Apple Development." >&2
    exit 1
  fi
elif [[ -z "$IDENTITY" ]]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/ {print $2; exit}')"
fi
HAVE_PROFILE=1
[[ $ADHOC -eq 1 ]] || xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 || HAVE_PROFILE=0

if [[ -z "$IDENTITY" || $HAVE_PROFILE -eq 0 ]]; then
  echo "Release signing is not set up on this Mac yet. Nothing was changed." >&2
  echo >&2
  if [[ -z "$IDENTITY" ]]; then
    echo "Missing: a \"Developer ID Application\" certificate." >&2
    echo "  1. Open Xcode > Settings > Accounts and select the Cipher and Row team." >&2
    echo "  2. Click Manage Certificates, click +, choose Developer ID Application." >&2
    echo "     (Only the account holder of the Apple Developer account can create this one.)" >&2
    echo >&2
  fi
  if [[ $HAVE_PROFILE -eq 0 ]]; then
    echo "Missing: notarization credentials stored as keychain profile \"$NOTARY_PROFILE\"." >&2
    echo "  1. Create an app-specific password at https://account.apple.com (Sign-In and Security)." >&2
    echo "  2. Run:" >&2
    echo "       xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <apple id email> --team-id <TEAM ID>" >&2
    echo "     and paste the app-specific password when asked." >&2
    echo "     (Your Team ID is under Membership details at https://developer.apple.com/account.)" >&2
    echo >&2
  fi
  echo "Then run this script again." >&2
  echo "(Or publish without the developer account: add --adhoc. See README > Releasing.)" >&2
  exit 1
fi
command -v gh >/dev/null || [[ $PUBLISH -eq 0 ]] || die "--publish needs the GitHub CLI (brew install gh, then gh auth login)."

echo "==> Releasing Mantle $VERSION"
echo "    Identity: $IDENTITY"
echo "    Notary profile: $NOTARY_PROFILE"

# ---- Version, commit (the tag is created after the build is verified) ----
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Resources/Info.plist
if [[ -n "$(git status --porcelain)" ]]; then
  git add Resources/Info.plist
  git commit -q -m "Release $VERSION"
else
  echo "==> Info.plist already says $VERSION; the tag will go on the current commit."
fi

# ---- Build ----
OUT="build/release"
rm -rf "$OUT"
mkdir -p "$OUT"
CONFIG=release CODESIGN_IDENTITY="$IDENTITY" VERSION="$VERSION" BUILD_NUMBER="$(git rev-list --count HEAD)" ./scripts/build-app.sh
# Read from the finished signature: the code in an Apple Development certificate's name is not the team.
codesign --verify --deep --strict "-R=identifier \"app.mantle.Mantle\" and anchor apple generic and certificate leaf[subject.OU] = \"$OFFICIAL_TEAM\"" build/Mantle.app \
  || die "this build isn't signed by team $OFFICIAL_TEAM, so nobody could install it."
rm -rf "$OUT/Mantle.app"
ditto build/Mantle.app "$OUT/Mantle.app"
cd "$OUT"

if [[ $ADHOC -eq 1 ]]; then
  # No notarization: the curl installer downloads without macOS's quarantine flag, so the
  # app still opens. Browser downloads of this zip will be blocked by Gatekeeper.
  ditto -c -k --keepParent Mantle.app Mantle.zip
  SHA="$(shasum -a 256 Mantle.zip | awk '{print $1}')"
  echo "$SHA" > Mantle.zip.sha256
  codesign --verify --deep --strict Mantle.app
else
# ---- Notarize ----
echo "==> Submitting to Apple for notarization (usually a few minutes)"
ditto -c -k --keepParent Mantle.app Mantle-notarize.zip
if ! xcrun notarytool submit Mantle-notarize.zip --keychain-profile "$NOTARY_PROFILE" --wait | tee notarize.log; then
  echo "Notarization failed. Get the details with:" >&2
  echo "  xcrun notarytool log <submission id above> --keychain-profile $NOTARY_PROFILE" >&2
  exit 1
fi
if ! grep -q "status: Accepted" notarize.log; then
  ID="$(awk '/^ *id:/ {print $2; exit}' notarize.log)"
  echo "Notarization was not accepted. Get the details with:" >&2
  echo "  xcrun notarytool log ${ID:-<submission id>} --keychain-profile $NOTARY_PROFILE" >&2
  exit 1
fi
rm -f Mantle-notarize.zip

# ---- Staple, package, checksum ----
xcrun stapler staple Mantle.app
rm -f Mantle.zip Mantle.zip.sha256
ditto -c -k --keepParent Mantle.app Mantle.zip
SHA="$(shasum -a 256 Mantle.zip | awk '{print $1}')"
echo "$SHA" > Mantle.zip.sha256

# ---- Verify ----
echo "==> Verifying with Gatekeeper"
SPCTL="$(spctl -a -vvv -t exec Mantle.app 2>&1 || true)"
echo "$SPCTL"
if ! grep -q "Notarized Developer ID" <<<"$SPCTL"; then
  die "Gatekeeper does not report Notarized Developer ID. Do not publish this build."
fi
fi
cd - >/dev/null

# ---- Will people who update keep their permissions and fan helper? ----
./scripts/check-update-identity.sh "$OUT/Mantle.app" "$REPO" || {
  [[ "${ALLOW_IDENTITY_CHANGE:-}" == "1" ]] || die "not tagged or published. To release anyway: ALLOW_IDENTITY_CHANGE=1."
}
git tag -a "$TAG" -m "Mantle $VERSION"

echo
echo "==> Built $OUT/Mantle.zip (sha256 $SHA)"
PUSH="git push origin main $TAG"
REL="gh release create $TAG $OUT/Mantle.zip $OUT/Mantle.zip.sha256 --title \"Mantle $VERSION\" --generate-notes"
if [[ $PUBLISH -eq 1 ]]; then
  echo "==> Publishing"
  git push origin main "$TAG"
  gh release create "$TAG" "$OUT/Mantle.zip" "$OUT/Mantle.zip.sha256" --title "Mantle $VERSION" --generate-notes --repo "$REPO"
  echo "==> Published: https://github.com/$REPO/releases/tag/$TAG"
else
  echo "To publish, run:"
  echo "  $PUSH"
  echo "  $REL"
fi
echo
echo "For the Homebrew cask (packaging/homebrew/mantle.rb), set:"
echo "  version \"$VERSION\""
echo "  sha256  \"$SHA\""
