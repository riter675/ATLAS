# ATLAS — shared helpers for the supply-chain scripts. Source it; do not execute.
# shellcheck shell=bash

ATLAS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ATLAS_REGISTRY="${ATLAS_REGISTRY:-localhost:5001}"
ATLAS_KEY_DIR="${ATLAS_KEY_DIR:-$HOME/.atlas-keys}"
ATLAS_OUT_ROOT="${ATLAS_OUT_ROOT:-$ATLAS_ROOT/build/supply-chain}"

log()  { printf '[%s] %s\n' "${ATLAS_TOOL:-atlas}" "$*" >&2; }
fail() { printf '[%s] ERROR: %s\n' "${ATLAS_TOOL:-atlas}" "$1" >&2; exit "${2:-1}"; }

require() { for c in "$@"; do command -v "$c" >/dev/null || fail "missing prerequisite: $c" 2; done; }

# ---- minimal OCI distribution client (HTTPS only, certificate always verified) ---------------
# `docker buildx imagetools` hard-codes plain HTTP for localhost registries and ignores the
# ATLAS CA, so registry reads go through curl and the system trust store instead.
OCI_ACCEPT='application/vnd.oci.image.index.v1+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.list.v2+json,application/vnd.docker.distribution.manifest.v2+json'

# "host/repo/name:tag", "host/repo/name@sha256:x" or "host/repo/name:tag@sha256:x"
#   -> "host repo/name reference" (a digest wins over a tag)
oci_split() {
  local ref=$1 host rest name tagdig
  host=${ref%%/*}; rest=${ref#*/}
  if [[ "$rest" == *@sha256:* ]]; then name=${rest%@*}; name=${name%:*}; tagdig=${rest##*@}
  elif [[ "${rest##*/}" == *:* ]]; then name=${rest%:*}; tagdig=${rest##*:}
  else name=$rest; tagdig=latest; fi
  printf '%s %s %s\n' "$host" "$name" "$tagdig"
}

oci_curl() { curl -fsSL --proto '=https' --tlsv1.2 -H "Accept: $OCI_ACCEPT" "$@"; }

# Resolve any reference (tag or digest) to an immutable repo@sha256:... reference.
resolve_digest() {
  local ref=$1 host name tagdig digest
  read -r host name tagdig < <(oci_split "$ref")
  digest=$(oci_curl -I "https://$host/v2/$name/manifests/$tagdig" 2>/dev/null \
            | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}' | tr -d '\r') || true
  [[ "$digest" == sha256:* ]] || fail "cannot resolve digest for $ref (is it pushed? is the registry CA trusted?)"
  echo "${host}/${name}@${digest}"
}

# Print the OCI image config (JSON) of a reference; for an index, the linux/amd64 image.
image_config() {
  local ref=$1 host name tagdig manifest sub cfg
  read -r host name tagdig < <(oci_split "$ref")
  manifest=$(oci_curl "https://$host/v2/$name/manifests/$tagdig") || return 1
  if jq -e '.manifests' >/dev/null <<<"$manifest"; then
    sub=$(jq -r '[.manifests[] | select(.platform.os=="linux" and .platform.architecture=="amd64")][0].digest // empty' <<<"$manifest")
    [[ -n "$sub" ]] || return 1
    manifest=$(oci_curl "https://$host/v2/$name/manifests/$sub") || return 1
  fi
  cfg=$(jq -r '.config.digest // empty' <<<"$manifest"); [[ -n "$cfg" ]] || return 1
  oci_curl "https://$host/v2/$name/blobs/$cfg"
}

# Parse an image argument for sbom.sh / scan.sh. Sets three globals:
#   IMG_SOURCE  what syft/grype read ("registry:repo@sha256:..." or "docker:image:tag")
#   IMG_KEY     repo@sha256:... used for the output directory and recorded in reports
#   IMG_SCOPE   repository name, matched against policy exception scopes
# "docker:<image>" is a local pre-merge scan (pull requests: nothing is pushed). Its gate result
# names the local image, never a registry digest, so sign.sh can never sign on its basis.
# shellcheck disable=SC2034  # IMG_* are read by the calling script
parse_image_arg() {
  local ref=$1 name id
  if [[ "$ref" == docker:* ]]; then
    name=${ref#docker:}
    id=$(docker image inspect -f '{{.Id}}' "$name" 2>/dev/null) || fail "local image not found: $name" 2
    IMG_SOURCE="$ref"; IMG_KEY="$ref@$id"; IMG_SCOPE="$name"
    if [[ "${IMG_SCOPE##*/}" == *:* ]]; then IMG_SCOPE="${IMG_SCOPE%:*}"; fi
  elif [[ "$ref" == *@sha256:* ]]; then
    IMG_SOURCE="registry:$ref"; IMG_KEY="$ref"; IMG_SCOPE="${ref%@*}"
    # drop a tag (a colon in the LAST path segment), never the registry port
    if [[ "${IMG_SCOPE##*/}" == *:* ]]; then IMG_SCOPE="${IMG_SCOPE%:*}"; fi
  else
    fail "an immutable digest reference (repo@sha256:...) or docker:<image> is required, got '${ref:-nothing}'" 2
  fi
}

# Output directory for one image digest: build/supply-chain/<first 12 hex chars>
out_dir_for() {
  local d=${1##*@sha256:}
  local dir="$ATLAS_OUT_ROOT/${d:0:12}"
  mkdir -p "$dir"
  echo "$dir"
}
