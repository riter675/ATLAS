#!/usr/bin/env bash
# ATLAS — private CA and TLS certificate for the local registry. Idempotent.
#   scripts/setup/init-registry-tls.sh
#
# Why: Kyverno fetches OCI 1.1 referrers (where cosign v3 stores signatures and attestations)
# over HTTPS only, whatever its allowInsecure setting says, so a plain-HTTP registry makes
# every signature look "missing". Serving TLS from a private CA is also what a real platform
# does, and it lets every client keep certificate verification ON.
#
# Produces (never committed):
#   ~/.atlas-keys/registry-tls/ca.key           CA private key, 0600, stays with the user
#   ~/.atlas-keys/registry-tls/ca.crt           CA certificate, distributed to every client
#   /etc/atlas/registry-tls/{tls.crt,tls.key}   server certificate, root-owned (the registry
#                                               container runs as root with all capabilities
#                                               dropped, so it can only read root-owned files)
# Trust is installed for: the VM system store (cosign, syft, grype, curl), Docker
# (/etc/docker/certs.d), and — by create-cluster.sh / install-kyverno.sh — kind and Kyverno.
set -euo pipefail
ATLAS_TOOL=atlas-registry-tls
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require openssl sudo

DIR="$ATLAS_KEY_DIR/registry-tls"
SRV=/etc/atlas/registry-tls
PORT="${ATLAS_REGISTRY_PORT:-5001}"
umask 077; mkdir -p "$DIR"

if [[ ! -f "$DIR/ca.key" ]]; then
  openssl ecparam -name prime256v1 -genkey -noout -out "$DIR/ca.key"
  openssl req -x509 -new -key "$DIR/ca.key" -sha256 -days 397 -out "$DIR/ca.crt" \
    -subj "/O=ATLAS lab/CN=ATLAS local registry CA" \
    -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
    -addext "keyUsage=critical,keyCertSign,cRLSign"
  log "CA created"
fi

if ! sudo test -f "$SRV/tls.crt" || ! sudo openssl x509 -in "$SRV/tls.crt" -noout -checkend 2592000 >/dev/null; then
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
  openssl ecparam -name prime256v1 -genkey -noout -out "$tmp/tls.key"
  openssl req -new -key "$tmp/tls.key" -subj "/O=ATLAS lab/CN=atlas-registry" -out "$tmp/tls.csr"
  printf '%s\n' "basicConstraints=critical,CA:FALSE" "keyUsage=critical,digitalSignature" \
    "extendedKeyUsage=serverAuth" "subjectAltName=DNS:atlas-registry,DNS:localhost,IP:127.0.0.1" > "$tmp/ext"
  openssl x509 -req -in "$tmp/tls.csr" -CA "$DIR/ca.crt" -CAkey "$DIR/ca.key" -CAcreateserial \
    -CAserial "$DIR/ca.srl" -days 90 -sha256 -extfile "$tmp/ext" -out "$tmp/tls.crt" 2>/dev/null
  sudo install -d -m 0700 -o root -g root "$SRV"
  sudo install -m 0644 -o root -g root "$tmp/tls.crt" "$SRV/tls.crt"
  sudo install -m 0600 -o root -g root "$tmp/tls.key" "$SRV/tls.key"
  log "server certificate issued (90 days; SAN atlas-registry, localhost, 127.0.0.1)"
fi

# Trust: system store (Go and curl clients) and Docker's per-registry store.
sudo install -m 0644 "$DIR/ca.crt" /usr/local/share/ca-certificates/atlas-registry-ca.crt
sudo update-ca-certificates >/dev/null
for host in "localhost:$PORT" "127.0.0.1:$PORT"; do
  sudo install -d -m 0755 "/etc/docker/certs.d/$host"
  sudo install -m 0644 "$DIR/ca.crt" "/etc/docker/certs.d/$host/ca.crt"
done
log "CA trusted by the system store and Docker; fingerprint $(openssl x509 -in "$DIR/ca.crt" -noout -fingerprint -sha256 | cut -d= -f2)"
