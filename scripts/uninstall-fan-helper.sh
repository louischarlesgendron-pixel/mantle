#!/usr/bin/env bash
# Removes the fan helper. Fans return to automatic control when it stops.
set -euo pipefail
LABEL="app.mantle.fanhelper"
if [[ $EUID -ne 0 ]]; then
  echo "Run this with sudo: sudo $0" >&2
  exit 1
fi
launchctl bootout "system/$LABEL" 2>/dev/null || true
rm -f "/Library/LaunchDaemons/$LABEL.plist" "/Library/PrivilegedHelperTools/$LABEL"
echo "Fan helper removed. Fans are back under macOS control."
