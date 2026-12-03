#!/bin/bash
# One-time: creates a local self-signed code-signing identity in the login keychain.
# build.sh signs with it, so the app keeps a stable identity and macOS keeps its microphone and notification permissions across rebuilds.
set -euo pipefail
NAME="AssistBar Local Signing"
KC="$HOME/Library/Keychains/login.keychain-db"
if security find-identity -v -p codesigning | grep -q "$NAME"; then echo "Already installed."; exit 0; fi

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/o.cnf" <<CNF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$NAME
[ext]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CNF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$T/o.cnf" -keyout "$T/k.pem" -out "$T/c.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$T/k.pem" -in "$T/c.pem" -out "$T/id.p12" -passout pass:havb
security import "$T/id.p12" -k "$KC" -P havb -T /usr/bin/codesign >/dev/null
security add-trusted-cert -p codeSign -k "$KC" "$T/c.pem"   # macOS asks for your password here
security find-identity -v -p codesigning | grep "$NAME"
