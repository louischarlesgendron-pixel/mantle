#!/usr/bin/env bash
# Removes the fan helper. Fans return to automatic control when it stops.
set -euo pipefail
LABEL="app.mantle.fanhelper"
if [[ $EUID -ne 0 ]]; then
  echo "Run this with sudo: sudo $0" >&2
  exit 1
fi
launchctl bootout "system/$LABEL" 2>/dev/null || true
rm -f "/Library/LaunchDaemons/$LABEL.plist" "/Library/PrivilegedHelperTools/$LABEL" "/Library/Application Support/Mantle/fanhelper-requirement.txt"
rmdir "/Library/Application Support/Mantle" 2>/dev/null || true
echo "Fan helper removed. Fans are back under macOS control."
