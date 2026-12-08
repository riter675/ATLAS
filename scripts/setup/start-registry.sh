#!/usr/bin/env bash
# ATLAS — local OCI registry for signed images (signatures and attestations are stored next
# to the image, so signing needs a registry; the local Docker image store is not enough).
# Bound to 127.0.0.1 only, served over TLS from the ATLAS private CA
# (scripts/setup/init-registry-tls.sh). Idempotent.
set -euo pipefail

NAME=atlas-registry
PORT="${ATLAS_REGISTRY_PORT:-5001}"
TLS_DIR=/etc/atlas/registry-tls
# registry:3, multi-arch index digest resolved 2026-12-08
IMAGE="registry:3@sha256:29172d09b5bc18e830ee72cb587f969766f6305b479daacab52575e1bbc27469"

bash "$(dirname "$0")/init-registry-tls.sh"

running_tls=$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$NAME" 2>/dev/null \
  | grep -c '^REGISTRY_HTTP_TLS_CERTIFICATE=' || true)
if [[ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" == "true" && "$running_tls" == 1 ]]; then
  echo "[atlas-registry] already running (TLS) on 127.0.0.1:${PORT}"
else
  # Recreating the container keeps the data: images, signatures and attestations live in the
  # atlas-registry-data volume. Network attachments (kind) are restored by create-cluster.sh.
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker run -d --restart=always --name "$NAME" \
    -p "127.0.0.1:${PORT}:5000" \
    --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges:true \
    -v atlas-registry-data:/var/lib/registry \
    -v "$TLS_DIR:/certs:ro" \
    -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/tls.crt \
    -e REGISTRY_HTTP_TLS_KEY=/certs/tls.key \
    "$IMAGE" >/dev/null
  echo "[atlas-registry] started (TLS) on 127.0.0.1:${PORT}"
fi
for _ in $(seq 1 20); do curl -fs "https://localhost:${PORT}/v2/" >/dev/null && break; sleep 1; done
curl -fs "https://localhost:${PORT}/v2/" >/dev/null || { echo "[atlas-registry] ERROR: registry not answering over verified TLS" >&2; exit 1; }
echo "[atlas-registry] healthy: https://localhost:${PORT}/v2/ (certificate verified against the ATLAS CA)"
