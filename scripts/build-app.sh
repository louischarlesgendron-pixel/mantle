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
set -euo pipefail
cd "$(dirname "$0")/.."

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
if [[ -n "${BUILD_NUMBER:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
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
codesign --force --sign "$IDENTITY" "$APP/Contents/Helpers/app.mantle.fanhelper"
codesign --force --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "==> Done: $APP"
