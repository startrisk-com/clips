#!/bin/bash
# Builds a signed, notarised, universal "Perdura Clips.app" and publishes it as a GitHub
# release (on PCReleasesRepo in Resources/Info.plist, this repo). The repo is public, so the
# app's updater and the download link need no login.
# The release carries the zip twice: Perdura-Clips-<version>.zip (what the updater fetches) and
# Perdura-Clips.zip, so .../releases/latest/download/Perdura-Clips.zip always gets the newest.
#
# One-time setup:
#   1. A "Developer ID Application" certificate in your keychain.
#   2. Notarisation credentials in the keychain under the profile "perdura":
#        xcrun notarytool store-credentials perdura --key <AuthKey.p8> --key-id <ID> --issuer <UUID>
#      (or, as in CI, NOTARY_KEY=<path to .p8> NOTARY_KEY_ID=<ID> NOTARY_ISSUER=<UUID> in the env)
#   3. gh signed in with access to the releases repo.
#
# Usage: bump CFBundleShortVersionString (and CFBundleVersion) in Resources/Info.plist, then
#        scripts/release.sh            # build, notarise, publish
#        DRY_RUN=1 scripts/release.sh  # everything except notarising and publishing
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
REPO=$(/usr/libexec/PlistBuddy -c "Print :PCReleasesRepo" Resources/Info.plist)
IDENTITY="${CODESIGN_IDENTITY:-Developer ID Application}"
PROFILE="${NOTARY_PROFILE:-perdura}"
OUT="build/release"
APP="$OUT/Perdura Clips.app"
ZIP="$OUT/Perdura-Clips-$VERSION.zip"

echo "==> Perdura Clips $VERSION -> $REPO"
if [[ -z "${DRY_RUN:-}" ]] && gh release view "v$VERSION" --repo "$REPO" >/dev/null 2>&1; then
  echo "v$VERSION is already released; bump CFBundleShortVersionString in Resources/Info.plist." >&2
  exit 1
fi

echo "==> Testing"
swift test

echo "==> Building universal binary (Apple Silicon + Intel)"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/PerduraClips"
lipo -info "$BIN"

rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PerduraClips"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

echo "==> Signing with $IDENTITY (hardened runtime)"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

if [[ -n "${DRY_RUN:-}" ]]; then
  echo "==> Dry run: skipping notarisation and publishing. App at $APP"
  exit 0
fi

echo "==> Notarising (this takes a few minutes)"
ditto -c -k --keepParent "$APP" "$OUT/notarise.zip"
if [[ -n "${NOTARY_KEY:-}" ]]; then
  xcrun notarytool submit "$OUT/notarise.zip" --key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER" --wait
else
  xcrun notarytool submit "$OUT/notarise.zip" --keychain-profile "$PROFILE" --wait
fi
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose=2 "$APP"

echo "==> Packaging"
ditto -c -k --keepParent "$APP" "$ZIP"
shasum -a 256 "$ZIP"
LATEST="$OUT/Perdura-Clips.zip"
cp "$ZIP" "$LATEST"

echo "==> Publishing release v$VERSION on $REPO"
gh release create "v$VERSION" "$ZIP" "$LATEST" --repo "$REPO" --target main --title "Perdura Clips $VERSION" --notes-file - <<NOTES
Download \`Perdura-Clips.zip\`, unzip, and move **Perdura Clips.app** to Applications. It's signed
and notarised by Apple and runs on macOS 13 or later (Apple Silicon and Intel). Once installed it
updates itself from here.
NOTES

git fetch -q --tags origin || true
echo "==> Done: https://github.com/$REPO/releases/tag/v$VERSION"
