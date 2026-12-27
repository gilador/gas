#!/bin/bash
# Makes a throwaway certificate authority and a server certificate for the hosts gas talks to. Only a test machine may trust it.
set -euo pipefail
# Git Bash would turn "/CN=…" into a Windows path.
export MSYS_NO_PATHCONV=1

[ $# -eq 1 ] || { echo "usage: scripts/e2e/make-feed-cert.sh <out dir>" >&2; exit 2; }
mkdir -p "$1"
OUT=$(cd "$1" && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/gas-cert.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

cat > ca.cnf <<'CNF'
[ca]
default_ca = authority
[authority]
database = index.txt
crlnumber = crlnumber
default_md = sha256
default_crl_days = 7
[req]
distinguished_name = name
prompt = no
x509_extensions = extensions
[name]
CN = gas installer test
[extensions]
basicConstraints = critical,CA:TRUE
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
CNF
# Windows refuses a certificate that names no revocation list.
cat > server.cnf <<'CNF'
subjectAltName = DNS:api.github.com,DNS:github.com,DNS:release-assets.githubusercontent.com,DNS:eu.i.posthog.com
extendedKeyUsage = serverAuth
basicConstraints = CA:FALSE
crlDistributionPoints = URI:http://127.0.0.1:8080/ca.crl
CNF
: > index.txt
echo 01 > crlnumber

quiet() { "$@" 2> openssl.log || { cat openssl.log >&2; exit 1; }; }
quiet openssl req -x509 -newkey rsa:2048 -nodes -days 7 -config ca.cnf -keyout ca.key -out ca.pem
quiet openssl req -newkey rsa:2048 -nodes -subj "/CN=api.github.com" -config ca.cnf -keyout server.key -out server.csr
quiet openssl x509 -req -in server.csr -CA ca.pem -CAkey ca.key -set_serial 2 -days 7 -sha256 -extfile server.cnf -out server.pem
quiet openssl ca -gencrl -config ca.cnf -keyfile ca.key -cert ca.pem -out crl.pem
quiet openssl crl -in crl.pem -outform DER -out ca.crl
cp ca.pem ca.crl server.pem server.key "$OUT/"
