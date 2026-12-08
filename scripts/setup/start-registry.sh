#!/usr/bin/env bash
# ATLAS — local OCI registry for signed images (signatures and attestations are stored next
# to the image, so signing needs a registry; the local Docker image store is not enough).
# Bound to 127.0.0.1 only. Idempotent.
set -euo pipefail

NAME=atlas-registry
PORT="${ATLAS_REGISTRY_PORT:-5001}"
# registry:3, multi-arch index digest resolved 2026-12-08
IMAGE="registry:3@sha256:29172d09b5bc18e830ee72cb587f969766f6305b479daacab52575e1bbc27469"

if [[ "$(docker inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null)" == "true" ]]; then
  echo "[atlas-registry] already running on 127.0.0.1:${PORT}"
else
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker run -d --restart=always --name "$NAME" \
    -p "127.0.0.1:${PORT}:5000" \
    --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges:true \
    -v atlas-registry-data:/var/lib/registry \
    "$IMAGE" >/dev/null
  echo "[atlas-registry] started on 127.0.0.1:${PORT}"
fi
for _ in $(seq 1 20); do curl -fs "http://127.0.0.1:${PORT}/v2/" >/dev/null && break; sleep 1; done
curl -fs "http://127.0.0.1:${PORT}/v2/" >/dev/null || { echo "[atlas-registry] ERROR: registry not answering" >&2; exit 1; }
echo "[atlas-registry] healthy: http://localhost:${PORT}/v2/"
