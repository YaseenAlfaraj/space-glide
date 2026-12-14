#!/bin/bash
# One-time setup: creates a self-signed code-signing identity named
# "Space Glide Local Signing" in your login keychain.
#
# Why: macOS ties the Accessibility permission to an app's signature. Ad-hoc
# signatures change on every build, so each build needs permission again.
# Builds signed with one stable certificate keep the permission.
#
# macOS asks for your password once to trust the certificate for code signing.
# To undo: open Keychain Access and delete "Space Glide Local Signing".
set -euo pipefail

NAME="Space Glide Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
    echo "\"$NAME\" already exists and is valid for code signing."
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PASS="$(uuidgen)"   # only protects the temporary .p12 file

cat > "$WORK/cert.cnf" <<EOF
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
EOF

/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -config "$WORK/cert.cnf" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "$NAME" -out "$WORK/identity.p12" -passout "pass:$PASS"

security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK/cert.pem"

if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
    echo "Created \"$NAME\". Run 'make build'; grant Accessibility once more, then it sticks."
else
    echo "The certificate was imported but is not valid for code signing yet." >&2
    echo "Open Keychain Access, find \"$NAME\" and set Code Signing to Always Trust." >&2
    exit 1
fi
