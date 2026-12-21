#!/usr/bin/env bash
# Local code-signing identity for development builds of Crosspad.app.
# macOS ties the Accessibility permission to the signature. Ad-hoc signatures change with every
# build, so the permission is lost each time; a fixed self-signed certificate keeps it.
# It needs no Apple account and lives in its own keychain, apart from any other certificate.
# Whoever can use this key can sign a program that inherits Crosspad's Accessibility permission, so
# macOS asks the person each time it is used. Answer "Allow", not "Always Allow".
#
#   ./signing-identity.sh create   make the certificate (once per Mac)
#   ./signing-identity.sh sign APP sign with it (macOS asks first); exits with 3 without a certificate
#   ./signing-identity.sh protect  make an older certificate ask too
#   ./signing-identity.sh remove   delete the certificate and its keychain
set -euo pipefail

NAME="Crosspad Local Signing"
KEYCHAIN="$HOME/Library/Keychains/crosspad-signing.keychain-db"
# The keychain's random password is kept in the login keychain, never in a file.
PASSWORD_SERVICE="app.crosspad.local-signing"

# Commands with a password go through stdin: arguments are visible to every process.
store_password() {
  security delete-generic-password -s "$PASSWORD_SERVICE" >/dev/null 2>&1 || true
  # -T "" trusts no program, not even this one, so each read needs the person's approval.
  printf 'add-generic-password -a "%s" -s "%s" -T "" -w "%s"\n' "$USER" "$PASSWORD_SERVICE" "$1" | security -i
  security set-keychain-settings -l -u -t 300 "$KEYCHAIN"
  security lock-keychain "$KEYCHAIN"
}

open_keychain() { printf 'unlock-keychain -p "%s" "%s"\n' "$1" "$KEYCHAIN" | security -i; }

# Asking "security" about a locked keychain opens a dialog; this only reads its state.
keychain_is_open() {
  swift -e 'import Security
var keychain: SecKeychain?; var status = SecKeychainStatus()
let found = SecKeychainOpen(CommandLine.arguments[1], &keychain) == errSecSuccess
    && SecKeychainGetStatus(keychain, &status) == errSecSuccess
print(found && status & SecKeychainStatus(kSecUnlockStateStatus) != 0 ? "open" : "locked")' "$KEYCHAIN" 2>/dev/null | grep -qx open
}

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
  security import "$work/identity.p12" -k "$KEYCHAIN" -P "$password" -T /usr/bin/codesign >/dev/null
  # Lets codesign use the key without a dialog on every build.
  security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$KEYCHAIN" >/dev/null
  store_password "$password"
  # A password that does not open the keychain would only be noticed at the next build.
  if ! open_keychain "$password"; then
    remove
    echo "The certificate could not be opened after creating it; nothing was kept" >&2
    exit 1
  fi
  echo "It stays open for 5 minutes, so the first build does not ask."
  echo "Created \"$NAME\" in $KEYCHAIN"
}

sign() {
  [[ -e "$KEYCHAIN" ]] || exit 3
  trap 'security lock-keychain "$KEYCHAIN"' EXIT
  if ! keychain_is_open; then
    local password
    if ! password="$(keychain_password)"; then
      echo "The certificate was not used: macOS did not get your approval" >&2
      exit 1
    fi
    if ! open_keychain "$password"; then
      echo "The certificate does not open. Make a new one: remove, then create" >&2
      exit 1
    fi
  fi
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

protect() {
  local password
  password="$(keychain_password)"
  store_password "$password"
}

remove() {
  security delete-keychain "$KEYCHAIN"
  security delete-generic-password -s "$PASSWORD_SERVICE" >/dev/null
}

case "${1:-}" in
  create) create ;;
  sign) sign "${2:?app path}" ;;
  protect) protect ;;
  remove) remove ;;
  *) sed -n '2,13p' "$0"; exit 64 ;;
esac
