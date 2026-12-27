#!/usr/bin/env bash
# Fails if a built Mantle.app lacks the protections every build must have.
#   ./scripts/check-hardening.sh path/to/Mantle.app [release|debug]
set -euo pipefail
APP="${1:?usage: $0 path/to/Mantle.app [release|debug]}"
CONFIG="${2:-release}"
for f in "$APP" "$APP/Contents/Helpers/app.mantle.fanhelper"; do
  # Read it all first: `grep -q` closing the pipe early would fail under pipefail.
  INFO="$(codesign -dvv "$f" 2>&1)"
  if ! grep -Eq '^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*runtime' <<<"$INFO"; then
    echo "error: $f is signed without the hardened runtime." >&2; exit 1
  fi
done
if [[ "$CONFIG" == "release" ]] && LC_ALL=C grep -aqE 'MANTLE_DEBUG_HOOKS|MANTLE_UPDATE_URL' "$APP/Contents/MacOS/Mantle"; then
  echo "error: this release build contains the debug hooks." >&2; exit 1
fi
echo "==> Hardening checks passed."
