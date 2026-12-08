#!/usr/bin/env bash
# ATLAS — push a locally built image to the local registry and print its immutable reference.
#   scripts/build/push-image.sh [local-image:tag]     (default: the last image built)
# stdout: localhost:5001/<name>@sha256:...   (everything downstream uses this digest)
set -euo pipefail
ATLAS_TOOL=atlas-push
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require docker

SRC="${1:-$(cat "$ATLAS_ROOT/.atlas-last-image" 2>/dev/null || true)}"
[[ -n "$SRC" ]] || fail "no image given and no .atlas-last-image found" 2
DEST="$ATLAS_REGISTRY/${SRC##*/}"

docker tag "$SRC" "$DEST"
docker push -q "$DEST" >/dev/null || fail "push failed: $DEST"
ref=$(resolve_digest "$DEST")
log "pushed $DEST -> $ref"
echo "$ref" | tee "$ATLAS_ROOT/.atlas-last-ref"
