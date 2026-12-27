#!/usr/bin/env bash
# Installs the latest Mantle release. Run it with:
#   curl -fsSL https://raw.githubusercontent.com/louischarlesgendron-pixel/mantle/main/scripts/install.sh | bash
# Optional: MANTLE_VERSION=1.2.3 to install a specific version.
# (To build from source instead, see scripts/install-from-source.sh.)
set -euo pipefail

REPO="louischarlesgendron-pixel/mantle"
API="https://api.github.com/repos/$REPO/releases"
# Only an app signed by Mantle's own developer team is installed (same team as
# UpdateTrust.officialTeamID in the app).
TEAM="ASN538CTQA"

say() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# Prints the tag_name from a GitHub release JSON on stdin.
parse_tag() {
  local json tag
  json="$(cat)"
  tag="$(printf '%s' "$json" | /usr/bin/plutil -extract tag_name raw -o - - 2>/dev/null || true)"
  if [[ -z "$tag" ]]; then
    tag="$(printf '%s' "$json" | tr -d '\n' | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
  fi
  printf '%s' "$tag"
}

# Allow sourcing for tests: MANTLE_INSTALL_SOURCE_ONLY=1 source scripts/install.sh
if [[ -n "${MANTLE_INSTALL_SOURCE_ONLY:-}" ]]; then return 0 2>/dev/null || exit 0; fi

# Everything runs from main(), called on the very last line, so a download cut short
# halfway through `curl | bash` runs nothing at all instead of half the steps.
main() {

[[ "$(uname -s)" == "Darwin" ]] || die "Mantle only runs on macOS."
MACOS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
(( MACOS_MAJOR >= 14 )) || die "Mantle needs macOS 14 (Sonoma) or newer. You have $(sw_vers -productVersion)."

if [[ -n "${MANTLE_VERSION:-}" ]]; then
  [[ "$MANTLE_VERSION" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "MANTLE_VERSION must look like 1.2.3."
  TAG="v${MANTLE_VERSION#v}"
else
  say "Looking for the latest Mantle release"
  TAG="$(curl -fsSL -H "Accept: application/vnd.github+json" "$API/latest" | parse_tag)" \
    || die "Couldn't reach GitHub. Check your connection and try again."
  [[ -n "$TAG" ]] || die "Couldn't find a release. Has Mantle published one yet?"
fi
VERSION="${TAG#v}"
say "Installing Mantle $VERSION"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
BASE="https://github.com/$REPO/releases/download/$TAG"
curl -fL --progress-bar -o "$WORK/Mantle.zip" "$BASE/Mantle.zip" || die "Couldn't download $BASE/Mantle.zip"
curl -fsSL -o "$WORK/Mantle.zip.sha256" "$BASE/Mantle.zip.sha256" || die "Couldn't download the checksum file."

EXPECTED="$(tr -d '[:space:]' < "$WORK/Mantle.zip.sha256" | tr 'A-F' 'a-f')"
ACTUAL="$(shasum -a 256 "$WORK/Mantle.zip" | awk '{print $1}')"
[[ -n "$EXPECTED" && "$EXPECTED" == "$ACTUAL" ]] || die "Checksum mismatch. The download is damaged, so nothing was installed."

mkdir "$WORK/extracted"
ditto -x -k "$WORK/Mantle.zip" "$WORK/extracted"
NEW="$WORK/extracted/Mantle.app"
[[ -d "$NEW" ]] || die "The download didn't contain Mantle.app."
REQUIREMENT="identifier \"app.mantle.Mantle\" and anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\""
codesign --verify --deep --strict "-R=$REQUIREMENT" "$NEW" 2>/dev/null \
  || die "The app isn't signed by Mantle's developer, so nothing was installed. (Versions before 1.1.4 can't be installed this way.)"

# Pick where to install, never with sudo.
if [[ -w /Applications ]]; then
  DEST_DIR="/Applications"
else
  DEST_DIR="$HOME/Applications"
  mkdir -p "$DEST_DIR"
fi
DEST="$DEST_DIR/Mantle.app"

if pgrep -x Mantle >/dev/null 2>&1; then
  say "Quitting the running Mantle"
  osascript -e 'quit app "Mantle"' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x Mantle >/dev/null 2>&1 || break
    sleep 0.5
  done
  pgrep -x Mantle >/dev/null 2>&1 && pkill -x Mantle || true
fi

OLD=""
if [[ -e "$DEST" ]]; then
  OLD="$DEST_DIR/.Mantle-old-$$.app"
  mv "$DEST" "$OLD"
fi
if ! mv "$NEW" "$DEST"; then
  [[ -n "$OLD" ]] && mv "$OLD" "$DEST"
  die "Couldn't move Mantle into $DEST_DIR."
fi
[[ -n "$OLD" ]] && rm -rf "$OLD"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

open "$DEST"
say "Mantle $VERSION is installed in $DEST_DIR and running. Look for its icon in the menu bar."
echo "    Updates: Mantle checks for them itself (Settings > General > Updates), or re-run this command."
}

main "$@"
