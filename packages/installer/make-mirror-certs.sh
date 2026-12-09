#!/bin/sh
# Generate the local CA and the github.com certificate used by the ZIM mirror.
# Runs inside an image that ships openssl (mysql:8.0) on the offline target.
set -eu
D=${1:-/pki}
cd "$D"
if [ -f ca.pem ] && [ -f github.pem ] && [ -f github.key ]; then
  exit 0
fi
openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days 3650 \
  -subj '/CN=NOMAD Local Content Mirror CA'
openssl req -newkey rsa:2048 -nodes -keyout github.key -out github.csr -subj '/CN=github.com'
printf 'subjectAltName=DNS:github.com\n' > san.cnf
openssl x509 -req -in github.csr -CA ca.pem -CAkey ca.key -CAcreateserial \
  -out github.pem -days 3650 -extfile san.cnf
rm -f github.csr san.cnf
chmod 644 ca.pem github.pem
chmod 600 ca.key github.key
