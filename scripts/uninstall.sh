#!/usr/bin/env bash
# Removes Mantle and its data. Run the fan helper uninstaller separately if you installed it.
set -euo pipefail
pkill -x Mantle 2>/dev/null || true
rm -rf /Applications/Mantle.app
rm -rf "$HOME/Library/Application Support/Mantle"
defaults delete app.mantle.Mantle 2>/dev/null || true
tccutil reset All app.mantle.Mantle 2>/dev/null || true
echo "Mantle removed."
[[ -f /Library/PrivilegedHelperTools/app.mantle.fanhelper ]] && echo "The fan helper is still installed: sudo ./scripts/uninstall-fan-helper.sh"
exit 0
