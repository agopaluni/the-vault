#!/bin/bash
# One-time setup of The Vault's release keys. Run once per release Mac.
#
# Creates, outside the repo, in $THEVAULT_RELEASE_DIR
# (default ~/Library/Application Support/TheVault-Release):
#
#   signing.keychain-db   a private keychain holding "The Vault Release Signing",
#                         a self-signed code-signing certificate. Signing every
#                         release with the same certificate is what lets macOS
#                         treat an update as the same app (Keychain "Always
#                         Allow" carries over) and lets Sparkle accept it.
#   keychain-password     that keychain's password (random; only scripts use it)
#   sparkle_ed25519.key   the private EdDSA key Sparkle uses to sign updates.
#                         Its public half is SUPublicEDKey in TheVault/Info.plist.
#
# BACK UP THIS FOLDER (e.g. to your password manager). If it's lost, people's
# copies of The Vault can't accept future updates; they'd have to reinstall by
# hand once, and you'd ship a new public key.
#
# Safe to re-run: it never replaces keys that already exist.
set -euo pipefail
cd "$(dirname "$0")/.."

DIR="${THEVAULT_RELEASE_DIR:-$HOME/Library/Application Support/TheVault-Release}"
KC="$DIR/signing.keychain-db"
PWFILE="$DIR/keychain-password"
EDKEY="$DIR/sparkle_ed25519.key"
CN="The Vault Release Signing"

mkdir -p "$DIR"
chmod 700 "$DIR"

# --- code-signing certificate ----------------------------------------------
if [ ! -f "$KC" ]; then
  echo "Creating the signing keychain and certificate..."
  umask 077
  /usr/bin/openssl rand -base64 30 | tr -d '\n' > "$PWFILE"
  PW="$(cat "$PWFILE")"
  TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
  cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $CN
O = Atharv Gopaluni
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF
  /usr/bin/openssl req -x509 -newkey rsa:3072 -sha256 -days 7300 -nodes \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null
  P12PW="$(/usr/bin/openssl rand -hex 16)"
  /usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$CN" -out "$TMP/id.p12" -passout "pass:$P12PW" 2>/dev/null \
    || /usr/bin/openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
         -name "$CN" -out "$TMP/id.p12" -passout "pass:$P12PW"
  security create-keychain -p "$PW" "$KC"
  security set-keychain-settings "$KC"            # no auto-lock
  security unlock-keychain -p "$PW" "$KC"
  security import "$TMP/id.p12" -k "$KC" -P "$P12PW" -T /usr/bin/codesign >/dev/null
  # Let codesign use the key without a prompt.
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PW" "$KC" >/dev/null
  cp "$TMP/cert.pem" "$DIR/release-signing-cert.pem"
  echo "Created \"$CN\"."
else
  echo "Signing keychain already exists."
fi

# --- Sparkle update-signing key --------------------------------------------
if [ ! -f "$EDKEY" ]; then
  ./scripts/fetch_sparkle.sh
  echo "Creating the Sparkle update-signing key..."
  ACCOUNT="thevault-$(openssl rand -hex 4)"
  OUT="$(ThirdParty/Sparkle/bin/generate_keys --account "$ACCOUNT")"
  echo "$OUT" | sed -n 's:.*<string>\(.*\)</string>.*:\1:p' | head -1 > "$DIR/sparkle_public_key.txt"
  ( umask 077; ThirdParty/Sparkle/bin/generate_keys --account "$ACCOUNT" -x "$EDKEY" >/dev/null )
  # The file is the copy the release scripts use; drop the login-keychain one.
  security delete-generic-password -s "https://sparkle-project.org" -a "$ACCOUNT" >/dev/null 2>&1 || true
fi

echo
echo "Public EdDSA key (SUPublicEDKey): $(cat "$DIR/sparkle_public_key.txt")"
echo
echo "Keys are in: $DIR"
echo "Back this folder up. Without it, installed copies can't accept updates."
