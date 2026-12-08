#!/usr/bin/env bash
# ATLAS — create the LOCAL DEMO signing key and an offline Sigstore signing config. Idempotent.
#
# - The private key and its password live in ~/.atlas-keys (mode 700), never in the repository.
# - The repository is NOT modified. Deployment renders the Kyverno policy with the public key
#   from this key directory (scripts/deploy/render.sh). To make your key the published
#   reference, copy it to supply-chain/signing/cosign.pub and commit that change deliberately.
#   (Writing it automatically made the working tree dirty, and build-image.sh then labels
#   images "<sha>-dirty", which sign.sh rightly refuses: found by the Phase 7 reproduction.)
# - The signing config removes Fulcio, Rekor and the TSA. Local signatures are therefore not
#   uploaded to the PUBLIC Sigstore transparency log: that would publish this lab's image
#   digests and registry names. Verification consequently uses --insecure-ignore-tlog.
#   This is acceptable only for the local demo; CI uses keyless signing with Rekor (Phase 6).
set -euo pipefail

KEY_DIR="${ATLAS_KEY_DIR:-$HOME/.atlas-keys}"
REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PUB_IN_REPO="$REPO_ROOT/supply-chain/signing/cosign.pub"

umask 077
install -d -m 0700 "$KEY_DIR"

if [[ ! -f "$KEY_DIR/cosign.key" ]]; then
  # 32 random bytes, base64: generated here, never printed, never committed.
  head -c 32 /dev/urandom | base64 > "$KEY_DIR/cosign.password"
  ( cd "$KEY_DIR" && COSIGN_PASSWORD="$(cat cosign.password)" cosign generate-key-pair >/dev/null )
  echo "[atlas-key] generated new ECDSA P-256 key pair in $KEY_DIR"
else
  echo "[atlas-key] key pair already present in $KEY_DIR"
fi

if [[ ! -f "$KEY_DIR/signing-config.json" ]]; then
  cosign signing-config create --no-default-fulcio --no-default-rekor --no-default-tsa \
    --no-default-oidc --out "$KEY_DIR/signing-config.json"
  echo "[atlas-key] offline signing config written (no Fulcio / Rekor / TSA)"
fi

echo "[atlas-key] public key: $KEY_DIR/cosign.pub"
if ! cmp -s "$KEY_DIR/cosign.pub" "$PUB_IN_REPO"; then
  echo "[atlas-key] note: differs from the committed reference key ($PUB_IN_REPO); deployments use yours"
fi
echo "[atlas-key] fingerprint (SHA256 of DER): $(openssl pkey -pubin -in "$KEY_DIR/cosign.pub" -outform DER | sha256sum | cut -d' ' -f1)"
ls -l "$KEY_DIR" | sed 's/^/  /'
