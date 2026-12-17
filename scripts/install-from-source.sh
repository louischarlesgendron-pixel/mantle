#!/usr/bin/env bash
# Builds Mantle from source, installs it to /Applications, then opens it.
# (Most people want scripts/install.sh instead, which downloads a release.)
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh

DEST="/Applications/Mantle.app"
if pgrep -x Mantle >/dev/null; then
  echo "==> Quitting the running Mantle"
  osascript -e 'tell application id "app.mantle.Mantle" to quit' || pkill -x Mantle || true
  sleep 1
fi
echo "==> Installing to $DEST"
rm -rf "$DEST"
ditto build/Mantle.app "$DEST"
open "$DEST"
echo "==> Mantle is running. Look for its icon in the menu bar."
