#!/bin/bash
# usage: cert.sh <out dir> <crl|nocrl>
set -euo pipefail
export MSYS_NO_PATHCONV=1
mkdir -p "$1"; cd "$1"
cat > ca.cnf <<C
[ca]
default_ca=d
[d]
database=index.txt
crlnumber=crlnumber
default_md=sha256
default_crl_days=7
[req]
distinguished_name=dn
prompt=no
x509_extensions=v3
[dn]
CN=gas install test CA
[v3]
basicConstraints=critical,CA:TRUE
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
C
: > index.txt; echo 01 > crlnumber
openssl req -x509 -newkey rsa:2048 -nodes -days 7 -config ca.cnf -keyout ca.key -out ca.pem 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj "/CN=api.github.com" -config ca.cnf -keyout server.key -out server.csr 2>/dev/null
{ echo "subjectAltName=DNS:api.github.com,DNS:github.com,DNS:release-assets.githubusercontent.com,DNS:eu.i.posthog.com"
  echo "extendedKeyUsage=serverAuth"; echo "basicConstraints=CA:FALSE"
  [ "$2" = nocrl ] || echo "crlDistributionPoints=URI:http://127.0.0.1:8080/ca.crl"; } > ext.cnf
openssl x509 -req -in server.csr -CA ca.pem -CAkey ca.key -set_serial 2 -days 7 -sha256 -extfile ext.cnf -out server.pem 2>/dev/null
openssl ca -gencrl -config ca.cnf -keyfile ca.key -cert ca.pem -out crl.pem 2>/dev/null
openssl crl -in crl.pem -outform DER -out ca.crl
rm ca.key
