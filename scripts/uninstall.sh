#!/usr/bin/env bash
# Removes Mantle.
#   ./scripts/uninstall.sh            # the app only
#   ./scripts/uninstall.sh --purge    # also settings, clipboard history and notes
set -euo pipefail

PURGE=0
[[ "${1:-}" == "--purge" ]] && PURGE=1
if [[ $# -gt 0 && $PURGE -eq 0 ]]; then
  echo "Usage: $0 [--purge]" >&2
  exit 2
fi

if pgrep -x Mantle >/dev/null 2>&1; then
  echo "==> Quitting Mantle"
  osascript -e 'quit app "Mantle"' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x Mantle >/dev/null 2>&1 || break
    sleep 0.5
  done
  pgrep -x Mantle >/dev/null 2>&1 && pkill -x Mantle || true
fi

for dir in /Applications "$HOME/Applications"; do
  if [[ -e "$dir/Mantle.app" ]]; then
    rm -rf "$dir/Mantle.app"
    echo "==> Removed $dir/Mantle.app"
  fi
done

if [[ $PURGE -eq 1 ]]; then
  rm -rf "$HOME/Library/Application Support/Mantle"
  defaults delete app.mantle.Mantle 2>/dev/null || true
  rm -f "$HOME/Library/Preferences/app.mantle.Mantle.plist"
  tccutil reset All app.mantle.Mantle >/dev/null 2>&1 || true
  echo "==> Removed settings, clipboard history and notes"
fi

if [[ -e /Library/LaunchDaemons/app.mantle.fanhelper.plist ]]; then
  echo
  echo "The fan helper is still installed. To remove it (needs your admin password), run:"
  echo "  sudo launchctl bootout system/app.mantle.fanhelper"
  echo "  sudo rm -f /Library/LaunchDaemons/app.mantle.fanhelper.plist /Library/PrivilegedHelperTools/app.mantle.fanhelper"
  echo "Fans go back to macOS control as soon as it stops."
fi
echo "Mantle removed."
