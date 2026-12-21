#!/usr/bin/env bash
# Local code-signing identity for development builds of Crosspad.app.
# macOS ties the Accessibility permission to the signature. Ad-hoc signatures change with every
# build, so the permission is lost each time; a fixed self-signed certificate keeps it.
# It needs no Apple account and lives in its own keychain, apart from any other certificate.
#
#   ./signing-identity.sh create   make the certificate (once per Mac)
#   ./signing-identity.sh sign APP sign with it; exits with 3 when there is no certificate
#   ./signing-identity.sh remove   delete the certificate and its keychain
set -euo pipefail

NAME="Crosspad Local Signing"
KEYCHAIN="$HOME/Library/Keychains/crosspad-signing.keychain-db"
# The keychain's random password is kept in the login keychain, never in a file.
PASSWORD_SERVICE="app.crosspad.local-signing"

keychain_password() { security find-generic-password -s "$PASSWORD_SERVICE" -w; }

create() {
  if [[ -e "$KEYCHAIN" ]]; then
    echo "The certificate already exists: $KEYCHAIN" >&2
    exit 1
  fi
  local password
  # Global on purpose: the EXIT trap runs after this function, and it must delete the key.
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  password="$(/usr/bin/openssl rand -hex 24)"
  cat > "$work/cert.conf" <<CONF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONF
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/cert.conf" \
    -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
  PASS="$password" /usr/bin/openssl pkcs12 -export -name "$NAME" -passout env:PASS \
    -inkey "$work/key.pem" -in "$work/cert.pem" -out "$work/identity.p12"
  security create-keychain -p "$password" "$KEYCHAIN"
  security set-keychain-settings "$KEYCHAIN"
  security import "$work/identity.p12" -k "$KEYCHAIN" -P "$password" -T /usr/bin/codesign >/dev/null
  # Lets codesign use the key without a dialog on every build.
  security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$KEYCHAIN" >/dev/null
  security add-generic-password -U -a "$USER" -s "$PASSWORD_SERVICE" -w "$password"
  echo "Created \"$NAME\" in $KEYCHAIN"
}

sign() {
  [[ -e "$KEYCHAIN" ]] || exit 3
  security unlock-keychain -p "$(keychain_password)" "$KEYCHAIN"
  local hash app entitlements appex
  hash="$(security find-certificate -c "$NAME" -Z "$KEYCHAIN" | awk '/SHA-1/{print $3; exit}')"
  app="$1"
  entitlements="$(cd "$(dirname "$0")" && pwd)/Controls/CrosspadControls.entitlements"
  # Nested code is signed first. --deep would rewrite those signatures and drop the sandbox.
  if [[ -d "$app/Contents/PlugIns" ]]; then
    for appex in "$app/Contents/PlugIns/"*.appex; do
      [[ -d "$appex" ]] || continue
      codesign --force --sign "$hash" --keychain "$KEYCHAIN" --entitlements "$entitlements" \
        --identifier app.crosspad.mac.controls "$appex"
    done
  fi
  codesign --force --sign "$hash" --keychain "$KEYCHAIN" --identifier app.crosspad.mac "$app"
}

remove() {
  security delete-keychain "$KEYCHAIN"
  security delete-generic-password -s "$PASSWORD_SERVICE" >/dev/null
}

case "${1:-}" in
  create) create ;;
  sign) sign "${2:?app path}" ;;
  remove) remove ;;
  *) sed -n '2,10p' "$0"; exit 64 ;;
esac
