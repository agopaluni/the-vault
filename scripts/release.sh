#!/bin/bash
# Publish a new version of The Vault: build and sign the DMG, create the
# GitHub release, then announce it in the update feed so installed copies
# offer it (The Vault > Check for Updates, and the daily check).
#
# Usage:
#   1. Bump VERSION and BUILD_NUMBER at the top of gen_pbxproj.py
#      (BUILD_NUMBER must go up every release, or the updater ignores it).
#   2. Write the release notes as plain text, e.g. notes.txt:
#        • Needs Your Eye: click a clip to check it in the side panel.
#        • Fixed …
#   3. scripts/release.sh notes.txt
#
# Needs: the release keys (scripts/setup_signing.sh), gh logged in, and a
# clean site/ folder (the feed is committed and pushed to gh-pages).
set -euo pipefail
cd "$(dirname "$0")/.."

NOTES="${1:?usage: scripts/release.sh release-notes.txt}"
[ -f "$NOTES" ] || { echo "error: no notes file at $NOTES" >&2; exit 1; }
DIR="${THEVAULT_RELEASE_DIR:-$HOME/Library/Application Support/TheVault-Release}"
EDKEY="$DIR/sparkle_ed25519.key"
[ -f "$EDKEY" ] || { echo "error: no update-signing key ($EDKEY). Run scripts/setup_signing.sh." >&2; exit 1; }
REPO="agopaluni/the-vault"

VERSION="$(python3 -c 'import re;print(re.search(r"^VERSION = \"(.*)\"",open("gen_pbxproj.py").read(),re.M).group(1))')"
BUILD="$(python3 -c 'import re;print(re.search(r"^BUILD_NUMBER = (\d+)",open("gen_pbxproj.py").read(),re.M).group(1))')"
TAG="v$VERSION"

if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  echo "error: release $TAG already exists. Bump VERSION/BUILD_NUMBER in gen_pbxproj.py." >&2; exit 1
fi
if grep -q "<sparkle:version>$BUILD</sparkle:version>" site/appcast.xml; then
  echo "error: build $BUILD is already in the update feed. Bump BUILD_NUMBER." >&2; exit 1
fi

echo "== The Vault $VERSION (build $BUILD) =="
# SKIP_BUILD=1 reuses a DMG make_dmg.sh just built for this version.
[ -n "${SKIP_BUILD:-}" ] || ./make_dmg.sh
DMG="dist/TheVault-$VERSION.dmg"
MOUNT="$(hdiutil attach -nobrowse -readonly "$DMG" | tail -1 | cut -f3-)"
SIGNER="$(codesign -dvv "$MOUNT/The Vault.app" 2>&1 || true)"
SHIPPED="$(plutil -extract CFBundleVersion raw "$MOUNT/The Vault.app/Contents/Info.plist")"
hdiutil detach "$MOUNT" -quiet
if ! printf '%s\n' "$SIGNER" | grep -Eq "^Authority=(The Vault Release Signing|Developer ID Application)"; then
  echo "error: the app in the DMG isn't release-signed." >&2; exit 1
fi
[ "$SHIPPED" = "$BUILD" ] || { echo "error: the DMG holds build $SHIPPED, not $BUILD." >&2; exit 1; }

STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
cp "$DMG" "$STAGE/TheVault.dmg"
( cd "$STAGE" && shasum -a 256 TheVault.dmg > TheVault.dmg.sha256 )
SIG="$(ThirdParty/Sparkle/bin/sign_update --ed-key-file "$EDKEY" "$STAGE/TheVault.dmg")"
URL="https://github.com/$REPO/releases/download/$TAG/TheVault.dmg"

echo
echo "About to publish $TAG to github.com/$REPO and announce it to installed copies."
if [ -z "${YES:-}" ]; then
  read -r -p "Publish? [y/N] " ok; [ "$ok" = "y" ] || { echo "Stopped; nothing published."; exit 1; }
fi

# 1. The download first, so the feed never points at a missing file.
{ cat "$NOTES"; echo; echo "Download The Vault.dmg below. Already have The Vault 1.1 or later? It offers this update itself (The Vault > Check for Updates)."; } > "$STAGE/body.md"
gh release create "$TAG" --repo "$REPO" --title "The Vault $VERSION" --notes-file "$STAGE/body.md" \
  "$STAGE/TheVault.dmg" "$STAGE/TheVault.dmg.sha256"

# 2. The update feed (newest first).
python3 - "$VERSION" "$BUILD" "$URL" "$SIG" "$NOTES" <<'EOF'
import sys, email.utils, html
version, build, url, sig, notes_path = sys.argv[1:]
notes = open(notes_path).read().strip().replace("]]>", "]] >")
item = f'''    <item>
      <title>The Vault {html.escape(version)}</title>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <description sparkle:format="plain-text"><![CDATA[{notes}]]></description>
      <enclosure url="{url}" {sig} type="application/octet-stream"/>
    </item>
'''
p = "site/appcast.xml"
s = open(p).read()
marker = "    <!-- releases, newest first -->\n"
assert marker in s, "site/appcast.xml is missing the releases marker"
open(p, "w").write(s.replace(marker, marker + item, 1))
EOF

git add site/appcast.xml
git commit -q -m "Update feed: The Vault $VERSION"
git subtree split --prefix site -b gh-pages >/dev/null
git push -q origin gh-pages
echo "Published $TAG. The feed goes live when GitHub Pages rebuilds (a minute or two)."
