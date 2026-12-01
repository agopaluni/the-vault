#!/bin/bash
# Fetch Sparkle (the app's updater) into ThirdParty/Sparkle, once.
#
# Uses the official binary release from github.com/sparkle-project/Sparkle and
# checks it against the SHA-256 GitHub publishes for that asset. The folder is
# gitignored; this script recreates it on a fresh checkout.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="2.10.1"
SHA256="1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27"
DEST="ThirdParty/Sparkle"

if [ -f "$DEST/.version" ] && [ "$(cat "$DEST/.version")" = "$VERSION" ]; then
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
echo "Downloading Sparkle $VERSION..."
curl -fsSL -o "$TMP/sparkle.tar.xz" \
  "https://github.com/sparkle-project/Sparkle/releases/download/$VERSION/Sparkle-$VERSION.tar.xz"
echo "$SHA256  $TMP/sparkle.tar.xz" | shasum -a 256 -c - >/dev/null || {
  echo "error: Sparkle download didn't match its published checksum." >&2; exit 1; }

mkdir -p "$TMP/x"
tar -xJf "$TMP/sparkle.tar.xz" -C "$TMP/x"
rm -rf "$DEST"
mkdir -p "$DEST"
# The framework the app links and embeds, the release tools, and the license.
cp -R "$TMP/x/Sparkle.framework" "$DEST/"
cp -R "$TMP/x/bin" "$DEST/"
cp "$TMP/x/LICENSE" "$DEST/LICENSE" 2>/dev/null || true
echo "$VERSION" > "$DEST/.version"
echo "Sparkle $VERSION is in $DEST."
