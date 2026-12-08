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
#   ~/.atlas-keys/registry-tls/server.crt       public copy of the server certificate (expiry checks)
#   /etc/atlas/registry-tls/{tls.crt,tls.key}   server certificate, root-owned (the registry
#                                               container runs as root with all capabilities
#                                               dropped, so it can only read root-owned files)
# Trust is installed for: the VM system store (cosign, syft, grype, curl), Docker
# (/etc/docker/certs.d), and — by create-cluster.sh / install-kyverno.sh — kind and Kyverno.
set -euo pipefail
ATLAS_TOOL=atlas-registry-tls
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require openssl

DIR="$ATLAS_TLS_DIR"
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

# sudo is used only when something must change, so a configured node runs the demo without
# any privilege. A public copy of the server certificate (no key) lets us check its expiry
# without reading root-owned files.
PUBCOPY="$DIR/server.crt"
if [[ ! -f "$PUBCOPY" ]] && sudo -n test -f "$SRV/tls.crt" 2>/dev/null; then
  # One-time migration from earlier installs; the redirect writes a user-owned file on purpose.
  # shellcheck disable=SC2024
  sudo -n cat "$SRV/tls.crt" > "$PUBCOPY"
fi
if [[ ! -f "$PUBCOPY" ]] || ! openssl x509 -in "$PUBCOPY" -noout -checkend 2592000 >/dev/null \
   || ! openssl verify -CAfile "$DIR/ca.crt" "$PUBCOPY" >/dev/null 2>&1; then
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
  cp "$tmp/tls.crt" "$PUBCOPY"
  log "server certificate issued (90 days; SAN atlas-registry, localhost, 127.0.0.1); restart the registry to serve it"
fi

# Trust: system store (Go and curl clients) and Docker's per-registry store. Only if missing.
SYS_CA=/usr/local/share/ca-certificates/atlas-registry-ca.crt
if ! cmp -s "$DIR/ca.crt" "$SYS_CA"; then
  sudo install -m 0644 "$DIR/ca.crt" "$SYS_CA"
  sudo update-ca-certificates >/dev/null
  log "CA added to the system trust store"
fi
for host in "localhost:$PORT" "127.0.0.1:$PORT"; do
  if ! cmp -s "$DIR/ca.crt" "/etc/docker/certs.d/$host/ca.crt"; then
    sudo install -d -m 0755 "/etc/docker/certs.d/$host"
    sudo install -m 0644 "$DIR/ca.crt" "/etc/docker/certs.d/$host/ca.crt"
    log "CA trusted by Docker for $host"
  fi
done
log "registry TLS ready; CA fingerprint $(openssl x509 -in "$DIR/ca.crt" -noout -fingerprint -sha256 | cut -d= -f2)"
