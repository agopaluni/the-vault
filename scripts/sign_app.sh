#!/bin/bash
# Sign a built "The Vault.app" (and the Sparkle updater inside it) with the
# release certificate from scripts/setup_signing.sh.
#
# Usage: scripts/sign_app.sh "/path/to/The Vault.app"
#
# Every release must be signed with the same certificate: macOS then treats an
# update as the same app (Keychain access carries over) and Sparkle accepts it.
# Without the release keys (e.g. someone building from source) the app keeps
# Xcode's ad-hoc signature and still runs, but can't update itself.
#
# With DEVELOPER_ID="Developer ID Application: Name (TEAMID)" it signs with
# that instead, from the login keychain, with a secure timestamp (needed for
# notarization). Switching certificates means installed copies refuse the
# next update (Sparkle checks the new app has the same signer), so that
# switch needs a one-time manual download.
set -euo pipefail

APP="$1"
DIR="${THEVAULT_RELEASE_DIR:-$HOME/Library/Application Support/TheVault-Release}"
KC="$DIR/signing.keychain-db"
IDENTITY="The Vault Release Signing"
TIMESTAMP="--timestamp=none"

if [ -n "${DEVELOPER_ID:-}" ]; then
  IDENTITY="$DEVELOPER_ID"
  TIMESTAMP="--timestamp"
elif [ ! -f "$KC" ] || [ ! -f "$DIR/keychain-password" ]; then
  echo "warning: release signing keys not found in $DIR; leaving the ad-hoc signature." >&2
  echo "         (Run scripts/setup_signing.sh on the release Mac.)" >&2
  exit 0
fi

if [ -z "${DEVELOPER_ID:-}" ]; then
  security unlock-keychain -p "$(cat "$DIR/keychain-password")" "$KC"

  # codesign only finds identities in keychains on the search list; add ours
  # for the duration and put the list back afterwards.
  ORIGINAL=()
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"; line="${line%\"}"; line="${line#\"}"
    [ -n "$line" ] && ORIGINAL+=("$line")
  done < <(security list-keychains -d user)
  restore() { security list-keychains -d user -s "${ORIGINAL[@]}"; }
  trap restore EXIT
  security list-keychains -d user -s "${ORIGINAL[@]}" "$KC"
fi

# The app's entitlements as Xcode expanded them ($(PRODUCT_BUNDLE_IDENTIFIER)).
ENT="$(mktemp)"
codesign -d --entitlements :- "$APP" > "$ENT" 2>/dev/null

sign() { codesign --force "$TIMESTAMP" --options runtime --sign "$IDENTITY" "$@"; }

FW="$APP/Contents/Frameworks/Sparkle.framework"
if [ -d "$FW" ]; then
  B="$FW/Versions/B"
  sign "$B/XPCServices/Installer.xpc"
  sign --preserve-metadata=entitlements "$B/XPCServices/Downloader.xpc"
  sign "$B/Autoupdate"
  sign "$B/Updater.app"
  sign "$FW"
fi
sign --entitlements "$ENT" "$APP"
rm -f "$ENT"

codesign --verify --deep --strict "$APP"
echo "Signed with \"$IDENTITY\": $(codesign -dr - "$APP" 2>&1 | tail -1 | sed 's/^designated => //')"
