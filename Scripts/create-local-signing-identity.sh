#!/usr/bin/env bash
# Creates a self-signed code-signing identity "MenuTuck Local Signing" in the login keychain.
#
# Why: macOS ties Accessibility / Screen Recording grants to an app's signature. Ad-hoc
# signatures change on every build, so every rebuild loses the grants. A stable certificate keeps
# the designated requirement constant, so grants survive rebuilds.
#
# The certificate is only for local development. It is not trusted by Gatekeeper and cannot be
# used to distribute the app. Remove it any time in Keychain Access (search "MenuTuck").
set -euo pipefail

NAME="${NAME:-MenuTuck Local Signing}"
KEYCHAIN="${KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "Identity \"$NAME\" already exists."
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PASS="$(/usr/bin/openssl rand -hex 16)"  # transient: protects the .p12 until it is imported

cat >"$WORK/openssl.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

# /usr/bin/openssl (LibreSSL) writes a PKCS#12 that `security import` accepts.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -config "$WORK/openssl.cnf" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -name "$NAME" -passout "pass:$PASS" -out "$WORK/identity.p12" 2>/dev/null

# -T lets codesign use the key without a prompt each time.
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null
echo "Created \"$NAME\" in $KEYCHAIN"
security find-identity -p codesigning "$KEYCHAIN" | grep "$NAME" || true
