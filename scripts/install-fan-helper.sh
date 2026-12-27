#!/usr/bin/env bash
# Installs (or removes) the root fan helper as a LaunchDaemon. Needs root.
#
#   sudo ./install-fan-helper.sh [path/to/Mantle.app [signature requirement]]
#   sudo ./install-fan-helper.sh --uninstall
#
# Without a path it uses, in order: the app this script lives in (when run from
# Contents/Resources of an app bundle), build/Mantle.app, /Applications/Mantle.app,
# ~/Applications/Mantle.app. Mantle's Settings > Fans runs this for you, with a password prompt.
#
# The helper only changes fan speeds when Mantle asks, only inside each fan's own limits,
# and hands control back to macOS if Mantle stops responding, quits, or the Mac gets too hot.
#
# Who may talk to the helper: a Mantle signed by the same developer team as the helper. For a
# build with no team (ad-hoc), this script writes the exact build's CDHash to
# /Library/Application Support/Mantle/fanhelper-requirement.txt (root-owned) and the helper
# trusts only that. A rebuilt ad-hoc app has a new CDHash, so run this again after updating.
#
# Everything is checked on, and installed from, a copy in a root-only folder: the app itself sits
# where the user's other programs may be able to swap files between a check and the install.
# The optional requirement is a code-signing requirement the app must meet (Mantle passes its own).
set -euo pipefail

LABEL="app.mantle.fanhelper"
BUNDLE_ID="app.mantle.Mantle"
DEST="/Library/PrivilegedHelperTools/$LABEL"
PLIST="/Library/LaunchDaemons/$LABEL.plist"
REQ_DIR="/Library/Application Support/Mantle"
REQ_FILE="$REQ_DIR/fanhelper-requirement.txt"

if [[ $EUID -ne 0 ]]; then
  echo "Run this with sudo: sudo $0 $*" >&2
  exit 1
fi
# Predictable PATH and permissions, whatever the caller's environment.
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"
umask 022

if [[ "${1:-}" == "--uninstall" ]]; then
  launchctl bootout "system/$LABEL" 2>/dev/null || true
  rm -f -- "$DEST" "$PLIST" "$REQ_FILE"
  rmdir -- "$REQ_DIR" 2>/dev/null || true
  echo "Fan helper removed. Fans are back under macOS control."
  exit 0
fi

if [[ $# -gt 2 ]]; then
  echo "Usage: sudo $0 [path/to/Mantle.app [requirement]] | --uninstall" >&2
  exit 1
fi

# --- Find the app -----------------------------------------------------------------------
APP="${1:-}"
if [[ -z "$APP" ]]; then
  SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
  CANDIDATES=()
  if [[ "$SELF_DIR" == */Contents/Resources ]]; then
    CANDIDATES+=("${SELF_DIR%/Contents/Resources}")
  fi
  CANDIDATES+=("$SELF_DIR/../build/Mantle.app" "/Applications/Mantle.app")
  # Under sudo, ~ is root's home; use the invoking user's.
  if [[ -n "${SUDO_USER:-}" ]]; then
    USER_HOME="$(dscl . -read "/Users/$SUDO_USER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
    [[ -n "$USER_HOME" ]] && CANDIDATES+=("$USER_HOME/Applications/Mantle.app")
  fi
  for c in "${CANDIDATES[@]}"; do
    if [[ -f "$c/Contents/Helpers/$LABEL" ]]; then APP="$c"; break; fi
  done
  if [[ -z "$APP" ]]; then
    echo "Couldn't find Mantle.app. Pass its path: sudo $0 /path/to/Mantle.app" >&2
    exit 1
  fi
fi
APP="$(cd "$APP" 2>/dev/null && pwd -P)" || { echo "Not a folder: ${1:-}" >&2; exit 1; }

# --- Copy it where only root can write ---------------------------------------------------
if [[ "$APP" != *.app ]]; then
  echo "Not an app bundle (the name must end in .app): $APP" >&2; exit 1
fi
mkdir -p -- /Library/PrivilegedHelperTools
STAGE="$(mktemp -d /Library/PrivilegedHelperTools/.mantle-install.XXXXXX)"
trap 'rm -rf -- "$STAGE"' EXIT
COPY="$STAGE/Mantle.app"
ditto "$APP" "$COPY"

# --- Validate the copy ------------------------------------------------------------------
SRC="$COPY/Contents/Helpers/$LABEL"
if [[ ! -f "$SRC" || -L "$SRC" ]]; then
  echo "No fan helper inside $APP (expected Contents/Helpers/$LABEL)." >&2; exit 1
fi
FOUND_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$COPY/Contents/Info.plist" 2>/dev/null || true)"
if [[ "$FOUND_ID" != "$BUNDLE_ID" ]]; then
  echo "$APP is not Mantle (bundle id '$FOUND_ID', expected '$BUNDLE_ID')." >&2; exit 1
fi
if ! codesign --verify --deep --strict "$COPY" >/dev/null 2>&1; then
  echo "Mantle's code signature is not valid. Rebuild or reinstall it first." >&2; exit 1
fi
if [[ -n "${2:-}" ]] && ! codesign --verify --strict "-R=$2" "$COPY" >/dev/null 2>&1; then
  echo "$APP isn't the Mantle that asked for this. Reinstall Mantle first." >&2; exit 1
fi

# --- Decide who the helper will trust ---------------------------------------------------
# Read the app's signature, not just the helper's: the app is what connects.
SIGINFO="$(codesign -dvvv "$COPY" 2>&1 || true)"
TEAM="$(printf '%s\n' "$SIGINFO" | sed -n 's/^TeamIdentifier=//p' | head -1)"
if [[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]]; then
  REQUIREMENT="identifier \"$BUNDLE_ID\" and anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\""
  if ! codesign --verify --strict "-R=anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\"" "$SRC" >/dev/null 2>&1; then
    echo "The fan helper isn't signed by the same team as Mantle. Reinstall Mantle first." >&2; exit 1
  fi
  echo "==> The helper will accept Mantle signed by team $TEAM."
else
  CDHASH="$(printf '%s\n' "$SIGINFO" | sed -n 's/^CDHash=//p' | head -1)"
  if [[ ! "$CDHASH" =~ ^[0-9a-fA-F]{40}$ ]]; then
    echo "Couldn't read a valid CDHash from $APP." >&2; exit 1
  fi
  CDHASH="$(printf '%s' "$CDHASH" | tr 'A-F' 'a-f')"
  REQUIREMENT="identifier \"$BUNDLE_ID\" and cdhash H\"$CDHASH\""
  echo "==> This copy of Mantle has no developer team, so the helper will accept only this exact build."
  echo "    After you update Mantle, install the fan helper again."
fi

# --- Install ----------------------------------------------------------------------------
launchctl bootout "system/$LABEL" 2>/dev/null || true

install -o root -g wheel -m 755 -- "$SRC" "$DEST"

# The helper reads this only if it is root-owned and not writable by anyone else.
mkdir -p -- "$REQ_DIR"
chown root:wheel "$REQ_DIR"
chmod 755 "$REQ_DIR"
TMP_REQ="$(mktemp "$REQ_DIR/.requirement.XXXXXX")"
printf '%s\n' "$REQUIREMENT" > "$TMP_REQ"
chown root:wheel "$TMP_REQ"
chmod 644 "$TMP_REQ"
mv -f -- "$TMP_REQ" "$REQ_FILE"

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
