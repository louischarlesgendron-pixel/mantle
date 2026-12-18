#!/usr/bin/env bash
# Checks that people who update from the published release to this build keep their macOS
# permissions and fan helper. Fails if macOS or the helper would see a different app.
#
#   ./scripts/check-update-identity.sh path/to/new/Mantle.app [owner/repo]
#   OLD_APP=path/to/old/Mantle.app ./scripts/check-update-identity.sh path/to/new/Mantle.app
set -euo pipefail
NEW="${1:?usage: $0 path/to/Mantle.app [owner/repo]}"
REPO="${2:-louischarlesgendron-pixel/mantle}"
OLD="${OLD_APP:-}"
if [[ -z "$OLD" ]]; then
  WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
  curl -fsSL -o "$WORK/Mantle.zip" "https://github.com/$REPO/releases/latest/download/Mantle.zip" \
    || { echo "error: couldn't download the published release to compare with." >&2; exit 1; }
  ditto -x -k "$WORK/Mantle.zip" "$WORK/old"
  OLD="$WORK/old/Mantle.app"
fi
team() { codesign -dvv "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'; }
OLD_REQ="$(codesign -d -r- "$OLD" 2>/dev/null | sed -n 's/^#* *designated => //p')"
[[ -n "$OLD_REQ" ]] || { echo "error: couldn't read the published release's identity." >&2; exit 1; }
OK=0
if codesign --verify -R="$OLD_REQ" "$NEW" 2>/dev/null; then
  echo "==> Permissions carry over from the published release."
else
  echo "error: macOS would treat this build as a new app: everyone must allow Mantle again." >&2; OK=1
fi
TEAM="$(team "$NEW")"
if [[ "$TEAM" =~ ^[A-Z0-9]{10}$ && "$TEAM" == "$(team "$OLD")" ]]; then
  echo "==> The installed fan helper keeps accepting Mantle (team $TEAM)."
else
  echo "error: the installed fan helper would refuse this build: everyone must install it again." >&2; OK=1
fi
exit $OK
