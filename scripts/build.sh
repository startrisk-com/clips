#!/bin/bash
# Builds "Perdura Clips.app" into ./build for trying out locally. Signed with your
# "Apple Development" certificate if you have one, otherwise ad hoc. A development build
# never updates itself (only Developer ID release builds do); see scripts/release.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
APP="build/Perdura Clips.app"

if [[ -z "${CODESIGN_IDENTITY:-}" ]]; then
  if security find-identity -v -p codesigning 2>/dev/null | grep -q "Apple Development"; then
    CODESIGN_IDENTITY="Apple Development"
  else
    CODESIGN_IDENTITY="-"
  fi
fi

swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/PerduraClips"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PerduraClips"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --timestamp=none --sign "$CODESIGN_IDENTITY" "$APP"

echo "Built $APP (signed with: $CODESIGN_IDENTITY)"
