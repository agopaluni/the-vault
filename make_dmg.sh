#!/bin/bash
# Build The Vault (Release) and package it as a drag-to-install DMG in dist/.
#
# Usage:
#   ./make_dmg.sh                         # unsigned (ad-hoc) DMG
#   DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)" \
#   NOTARY_PROFILE=thevault ./make_dmg.sh # signed + notarized + stapled
#
# Signing needs an Apple Developer Program membership and a "Developer ID
# Application" certificate in your keychain. NOTARY_PROFILE is a keychain
# profile made once with:
#   xcrun notarytool store-credentials thevault --apple-id you@example.com --team-id TEAMID
# Without them the DMG still works, but people have to allow it once in
# System Settings ▸ Privacy & Security (the website explains how).
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="The Vault.app"
DIST_DIR="${DIST_DIR:-dist}"
BUILD_DIR="$(mktemp -d)"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR" "$STAGE_DIR"' EXIT

# --- Full Xcode (same lookup as build_and_install.sh) -----------------------
if [ -z "${DEVELOPER_DIR:-}" ]; then
  selected="$(xcode-select -p 2>/dev/null || true)"
  if [ -n "$selected" ] && [ -d "$selected/usr/bin" ] && [[ "$selected" != *CommandLineTools* ]]; then
    DEVELOPER_DIR="$selected"
  else
    for candidate in /Applications/Xcode*.app "$HOME"/Applications/Xcode*.app; do
      if [ -d "$candidate/Contents/Developer" ]; then DEVELOPER_DIR="$candidate/Contents/Developer"; break; fi
    done
  fi
fi
if [ -z "${DEVELOPER_DIR:-}" ] || [ ! -d "$DEVELOPER_DIR" ]; then
  echo "error: full Xcode not found (see README)." >&2; exit 1
fi
export DEVELOPER_DIR

echo "Regenerating Xcode project..."
python3 gen_pbxproj.py

echo "Building whisper.cpp (first time only)..."
./scripts/build_whisper.sh

echo "Building (Release, universal)..."
xcodebuild -project TheVault.xcodeproj -target "The Vault" -configuration Release \
  SYMROOT="$BUILD_DIR" ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO build >/dev/null
APP="$BUILD_DIR/Release/$APP_NAME"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
BUILD="$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")"

# A shipped build must not allow debugger attach (notarization rejects it).
if codesign -d --entitlements - "$APP" 2>/dev/null | grep -q get-task-allow; then
  echo "error: Release build still has get-task-allow." >&2; exit 1
fi

if [ -n "${DEVELOPER_ID:-}" ]; then
  echo "Signing with: $DEVELOPER_ID"
  codesign --force --options runtime --timestamp \
    --entitlements TheVault/TheVault.entitlements --sign "$DEVELOPER_ID" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
else
  echo "No DEVELOPER_ID set: shipping the ad-hoc signed build (unsigned for Gatekeeper)."
fi

echo "Staging DMG contents..."
cp -R "$APP" "$STAGE_DIR/"
ln -s /Applications "$STAGE_DIR/Applications"
cp LICENSE.md "$STAGE_DIR/License.md"
cp THIRD_PARTY_NOTICES.md "$STAGE_DIR/Third-Party Notices.md"
cat > "$STAGE_DIR/Read Me First.txt" <<EOF
The Vault $VERSION

1. Drag "The Vault" onto the Applications folder.
2. Open it from Applications.

The Vault isn't notarized by Apple yet, so the first time you open it macOS
says it can't check it for malicious software. Click Done, open System
Settings > Privacy & Security, scroll down and click "Open Anyway" next to
The Vault, then confirm. You only do this once.

The Vault never changes your footage. It reads only folders you pick, and runs
in the macOS App Sandbox. AI features are optional and need your own Claude,
GPT or Gemini API key (Settings > AI).

More: the project website, or https://github.com/agopaluni/the-vault
EOF

mkdir -p "$DIST_DIR"
DMG="$DIST_DIR/TheVault-$VERSION.dmg"
rm -f "$DMG"
echo "Creating $DMG..."
hdiutil create -volname "The Vault $VERSION" -srcfolder "$STAGE_DIR" \
  -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null

if [ -n "${DEVELOPER_ID:-}" ]; then
  codesign --force --timestamp --sign "$DEVELOPER_ID" "$DMG"
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    echo "Notarizing (this can take a few minutes)..."
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    spctl -a -t open --context context:primary-signature -vv "$DMG" || true
  fi
fi

shasum -a 256 "$DMG" | tee "$DMG.sha256"
echo "Done: $DMG (version $VERSION, build $BUILD)"
