#!/usr/bin/env bash
# Builds build/Mantle.app from source. No Xcode project needed, only the Xcode
# command line tools (or full Xcode).
#
#   ./scripts/build-app.sh                 # release build, signed if possible
#   CONFIG=debug ./scripts/build-app.sh    # debug build
#   CODESIGN_IDENTITY="Apple Development: you@example.com (ABCDE12345)" ./scripts/build-app.sh
#
# Signing: if CODESIGN_IDENTITY is not set, the first "Apple Development" identity in your
# keychain is used. With one, macOS keeps Accessibility permission across rebuilds.
# Without one the app is ad-hoc signed and you must re-allow Accessibility after each rebuild.
# Release builds (scripts/release.sh) pass a "Developer ID Application" identity explicitly and get
# the hardened runtime plus a secure timestamp, which notarization requires.
#
# Optional env: VERSION (CFBundleShortVersionString), BUILD_NUMBER (CFBundleVersion).
set -euo pipefail
cd "$(dirname "$0")/.."

# SwiftUI's macros (@State and friends) ship with full Xcode, not the Command Line Tools.
# If the active developer dir is the CLT but Xcode is installed, use Xcode for this build only.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p 2>/dev/null)" == *CommandLineTools* ]]; then
  XCODE_APP="$(ls -d /Applications/Xcode*.app 2>/dev/null | head -1 || true)"
  if [[ -n "$XCODE_APP" ]]; then
    export DEVELOPER_DIR="$XCODE_APP/Contents/Developer"
    echo "==> Using $XCODE_APP for this build (Command Line Tools lack SwiftUI macros)"
  else
    echo "Mantle needs full Xcode (free on the Mac App Store); the Command Line Tools alone can't build SwiftUI apps." >&2
    exit 1
  fi
fi

CONFIG="${CONFIG:-release}"
APP="build/Mantle.app"

echo "==> Building ($CONFIG)"
swift build -c "$CONFIG" --product Mantle
swift build -c "$CONFIG" --product MantleFanHelper
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp "$BIN/Mantle" "$APP/Contents/MacOS/Mantle"
cp "$BIN/MantleFanHelper" "$APP/Contents/Helpers/app.mantle.fanhelper"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
if [[ -n "${BUILD_NUMBER:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
fi

# Builds from a clone report the release they came from (the newest vX.Y.Z tag), so the
# in-app updater only offers releases that are really newer.
if [[ -z "${VERSION:-}" ]]; then
  TAG="$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || true)"
  [[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] && VERSION="${TAG#v}"
fi
# Releases signed with a Developer ID record their team; the app then only accepts updates
# signed by that team. Ad-hoc releases and builds from a clone leave it empty.
if [[ -n "${UPDATE_TEAM:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Add :MantleUpdateTeam string $UPDATE_TEAM" "$APP/Contents/Info.plist"
fi

if [[ -n "${VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
fi

IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')"
fi
if [[ -z "$IDENTITY" ]]; then
  IDENTITY="-"
  echo "==> No Apple Development identity found: ad-hoc signing."
  echo "    (Accessibility permission will need to be granted again after every rebuild.)"
else
  echo "==> Signing with: $IDENTITY"
fi
cp scripts/install-fan-helper.sh "$APP/Contents/Resources/"
if [[ "$IDENTITY" == *"Developer ID Application"* ]]; then
  # Hardened runtime + secure timestamp: required for notarization.
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP/Contents/Helpers/app.mantle.fanhelper"
  codesign --force --options runtime --timestamp --entitlements Resources/Mantle.entitlements --sign "$IDENTITY" "$APP"
else
  codesign --force --sign "$IDENTITY" "$APP/Contents/Helpers/app.mantle.fanhelper"
  codesign --force --sign "$IDENTITY" "$APP"
fi

# macOS ties Accessibility, Screen Recording and audio permissions to the app's "designated
# requirement". By default that names this one certificate, so renewing it (or moving to a
# Developer ID) would make every user allow Mantle again. Name the developer team instead: it
# stays the same for every certificate the team ever uses. The fan helper trusts the same team.
TEAM="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]]; then
  REQ="designated => identifier \"app.mantle.Mantle\" and anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\""
  RESIGN=(--force --sign "$IDENTITY" "-r=$REQ")
  if [[ "$IDENTITY" == *"Developer ID Application"* ]]; then
    RESIGN+=(--options runtime --timestamp --entitlements Resources/Mantle.entitlements)
  fi
  codesign "${RESIGN[@]}" "$APP"
fi
codesign --verify --strict "$APP"
echo "==> Done: $APP"
