#!/usr/bin/env bash
# Installs the root fan helper as a LaunchDaemon. Run once:
#   ./scripts/build-app.sh            (as yourself, not with sudo)
#   sudo ./scripts/install-fan-helper.sh
#
# The helper only changes fan speeds when Mantle asks, only inside each fan's own limits,
# and hands control back to macOS if Mantle stops responding, quits, or the Mac gets too hot.
set -euo pipefail
cd "$(dirname "$0")/.."

LABEL="app.mantle.fanhelper"
SRC="build/Mantle.app/Contents/Helpers/$LABEL"
[[ -f "$SRC" ]] || SRC="/Applications/Mantle.app/Contents/Helpers/$LABEL"
DEST="/Library/PrivilegedHelperTools/$LABEL"
PLIST="/Library/LaunchDaemons/$LABEL.plist"

if [[ $EUID -ne 0 ]]; then
  echo "Run this with sudo: sudo $0" >&2
  exit 1
fi
if [[ ! -f "$SRC" ]]; then
  echo "Helper binary not found. Build first (without sudo): ./scripts/build-app.sh" >&2
  exit 1
fi

TEAM="$(codesign -dv "$SRC" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [[ -z "$TEAM" || "$TEAM" == "not set" ]]; then
  echo "The helper is not signed with an Apple Development certificate (ad-hoc build)." >&2
  echo "It only trusts Mantle signed by the same developer team, so it would refuse every request." >&2
  echo "Build on a Mac with your Apple Development certificate in the keychain, then run this again." >&2
  exit 1
fi
echo "==> Helper will only accept Mantle signed by team $TEAM."

launchctl bootout "system/$LABEL" 2>/dev/null || true

mkdir -p /Library/PrivilegedHelperTools
install -o root -g wheel -m 755 "$SRC" "$DEST"

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$DEST</string>
    </array>
    <key>MachServices</key>
    <dict>
        <key>$LABEL</key>
        <true/>
    </dict>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
</dict>
</plist>
PLIST
chown root:wheel "$PLIST"
chmod 644 "$PLIST"

launchctl bootstrap system "$PLIST"
sleep 1
if launchctl print "system/$LABEL" >/dev/null 2>&1; then
  echo "Fan helper installed and running. In Mantle: Settings > Fans > Check Again."
else
  echo "The helper did not start. Check: log show --last 5m --predicate 'process == \"$LABEL\"'" >&2
  exit 1
fi
