# ATLAS — shared helpers for the supply-chain scripts. Source it; do not execute.
# shellcheck shell=bash

ATLAS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ATLAS_REGISTRY="${ATLAS_REGISTRY:-localhost:5001}"
ATLAS_KEY_DIR="${ATLAS_KEY_DIR:-$HOME/.atlas-keys}"
ATLAS_OUT_ROOT="${ATLAS_OUT_ROOT:-$ATLAS_ROOT/build/supply-chain}"

log()  { printf '[%s] %s\n' "${ATLAS_TOOL:-atlas}" "$*" >&2; }
fail() { printf '[%s] ERROR: %s\n' "${ATLAS_TOOL:-atlas}" "$1" >&2; exit "${2:-1}"; }

require() { for c in "$@"; do command -v "$c" >/dev/null || fail "missing prerequisite: $c" 2; done; }

# Resolve any reference (tag or digest) to an immutable repo@sha256:... reference.
resolve_digest() {
  local ref=$1 repo digest
  repo=${ref%@*}; repo=${repo%:*}
  [[ "$ref" == *@sha256:* ]] && repo=${ref%@*}
  digest=$(docker buildx imagetools inspect "$ref" --format '{{json .Manifest.Digest}}' 2>/dev/null | tr -d '"') \
    || fail "cannot resolve digest for $ref (is it pushed to a registry?)"
  [[ "$digest" == sha256:* ]] || fail "unexpected digest for $ref: $digest"
  echo "${repo}@${digest}"
}

# Output directory for one image digest: build/supply-chain/<first 12 hex chars>
out_dir_for() {
  local d=${1##*@sha256:}
  local dir="$ATLAS_OUT_ROOT/${d:0:12}"
  mkdir -p "$dir"
  echo "$dir"
}
