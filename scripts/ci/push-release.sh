#!/usr/bin/env bash
# ATLAS — push the release image and print its immutable digest (sha256:...) on stdout.
#   scripts/ci/push-release.sh <repo:tag>
# Used by the release job of .github/workflows/supply-chain.yml. GHCR sometimes fails a push or a
# read right after it ("unknown blob"), so both are retried a bounded number of times, and
# every error stays visible in the log. A push is idempotent: layers already there are skipped.
#
# The digest read back from the registry must be the one the push announced. A re-run of the same
# commit moves the same tag, and a lagging registry could still answer with the previous image.
set -euo pipefail
ATLAS_TOOL=atlas-push
# shellcheck source=scripts/lib/common.sh
source "$(cd "$(dirname "$0")/../lib" && pwd)/common.sh"

IMAGE=${1:?usage: push-release.sh <repo:tag>}
ATTEMPTS=${ATLAS_PUSH_ATTEMPTS:-4}
DELAY=${ATLAS_PUSH_DELAY:-5}      # seconds, doubled after each failure
require docker

# retry <what> <function>: run the function until it succeeds, at most ATTEMPTS times.
retry() {
  local what=$1 fn=$2 n delay=$DELAY
  for ((n = 1; n <= ATTEMPTS; n++)); do
    if "$fn"; then return 0; fi
    log "$what failed (attempt $n/$ATTEMPTS)"
    if ((n < ATTEMPTS)); then sleep "$delay"; delay=$((delay * 2)); fi
  done
  fail "$what failed after $ATTEMPTS attempts: $IMAGE"
}

pushed=""
push_image() {
  local out rc=0
  out=$(docker push "$IMAGE" 2>&1) || rc=$?
  printf '%s\n' "$out" >&2
  ((rc == 0)) || return 1
  pushed=$(sed -n 's/^.*digest: \(sha256:[0-9a-f]\{64\}\).*$/\1/p' <<<"$out" | tail -n 1)
  [[ -n "$pushed" ]] || { log "the push announced no digest"; return 1; }
}

read_back() {
  local got
  got=$(docker buildx imagetools inspect "$IMAGE" --format '{{json .Manifest.Digest}}' | tr -d '"') || return 1
  [[ "$got" == "$pushed" ]] || { log "registry answers '$got', the push announced $pushed"; return 1; }
}

retry "push" push_image
retry "digest read-back" read_back
log "pushed ${IMAGE%:*}@$pushed"
echo "$pushed"
