#!/bin/bash
# Creates a self-signed code-signing identity in your login keychain. build-app.sh signs with it
# when present, so every rebuild keeps the same identity and the Keychain's "Always Allow" sticks.
# (Ad-hoc signed builds look like a new app to the Keychain after each rebuild.)
set -euo pipefail
NAME="S3 Backup Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning "$KEYCHAIN" | grep -q "$NAME"; then
    echo "Identity \"$NAME\" already exists."
    exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/openssl.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
CNF

# macOS's own LibreSSL writes a PKCS#12 that `security import` understands.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/openssl.cnf" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$NAME" -out "$TMP/identity.p12" -passout pass:s3backup
security import "$TMP/identity.p12" -k "$KEYCHAIN" -P s3backup -T /usr/bin/codesign

echo "Created \"$NAME\"."
security find-identity -p codesigning "$KEYCHAIN" | grep "$NAME" || true
