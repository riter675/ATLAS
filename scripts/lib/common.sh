# ATLAS — shared helpers for the supply-chain scripts. Source it; do not execute.
# shellcheck shell=bash

ATLAS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ATLAS_REGISTRY="${ATLAS_REGISTRY:-localhost:5001}"
ATLAS_KEY_DIR="${ATLAS_KEY_DIR:-$HOME/.atlas-keys}"
ATLAS_OUT_ROOT="${ATLAS_OUT_ROOT:-$ATLAS_ROOT/build/supply-chain}"
# Registry CA: platform infrastructure, kept apart from the signing identity (ATLAS_KEY_DIR) so
# a different signer can use the same registry.
ATLAS_TLS_DIR="${ATLAS_TLS_DIR:-$HOME/.atlas-keys/registry-tls}"
# Image references produced by one run (app.ref, vulnerable.ref, tampered.ref).
ATLAS_STATE_DIR="${ATLAS_STATE_DIR:-$ATLAS_ROOT/build/state}"
# Registry name as seen from inside the kind cluster.
ATLAS_REGISTRY_INTERNAL="${ATLAS_REGISTRY_INTERNAL:-atlas-registry:5000}"

# Messages go to stderr; when ATLAS_LOG is set (the bin/atlas-* commands set it), they are
# also appended there with a UTC timestamp, so a run leaves an action log behind.
_atlas_logline() {
  printf '[%s] %s\n' "${ATLAS_TOOL:-atlas}" "$1" >&2
  [[ -z "${ATLAS_LOG:-}" ]] || printf '%s [%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${ATLAS_TOOL:-atlas}" "$1" >> "$ATLAS_LOG"
}
log()  { _atlas_logline "$*"; }
fail() { _atlas_logline "ERROR: $1"; exit "${2:-1}"; }

require() { for c in "$@"; do command -v "$c" >/dev/null || fail "missing prerequisite: $c" 2; done; }

# The public key that verifies local signatures: ATLAS_PUBLIC_KEY if set, else the key next to
# the private key that signs (ATLAS_KEY_DIR), else the one committed in the repository.
signing_public_key() {
  local k
  for k in "${ATLAS_PUBLIC_KEY:-}" "$ATLAS_KEY_DIR/cosign.pub" "$ATLAS_ROOT/supply-chain/signing/cosign.pub"; do
    [[ -n "$k" && -f "$k" ]] && { echo "$k"; return 0; }
  done
  fail "no signing public key found (run scripts/security/init-signing-key.sh)" 2
}
key_fingerprint() { openssl pkey -pubin -in "$1" -outform DER | sha256sum | cut -d' ' -f1; }

# State files shared by the atlas-* commands.
state_set() { mkdir -p "$ATLAS_STATE_DIR"; echo "$2" > "$ATLAS_STATE_DIR/$1"; }
state_get() {
  local v; v=$(cat "$ATLAS_STATE_DIR/$1" 2>/dev/null || true)
  [[ -n "$v" ]] || fail "no $1 recorded in $ATLAS_STATE_DIR (run the step that produces it first)" 2
  echo "$v"
}

# localhost:5001/repo@sha256:x  ->  atlas-registry:5000/repo@sha256:x  (same bytes, cluster name)
in_cluster_ref() { echo "$ATLAS_REGISTRY_INTERNAL/${1#*/}"; }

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

# Anonymous pull token for a public registry that answers 401 with a Bearer challenge
# (cgr.dev, ghcr.io, Docker Hub). Prints nothing when the registry needs no token.
registry_token() {
  local host=$1 name=$2 challenge realm service
  challenge=$(curl -sI --proto '=https' --tlsv1.2 -H "Accept: $OCI_ACCEPT" \
                "https://$host/v2/$name/manifests/latest" 2>/dev/null \
              | tr -d '\r' | awk 'tolower($1)=="www-authenticate:"{sub(/^[^:]*: */,""); print}')
  [[ "$challenge" == Bearer* ]] || return 0
  realm=$(sed -n 's/.*realm="\([^"]*\)".*/\1/p' <<<"$challenge")
  service=$(sed -n 's/.*service="\([^"]*\)".*/\1/p' <<<"$challenge")
  [[ "$realm" == https://* ]] || return 0
  curl -fsSL --proto '=https' --tlsv1.2 -G "$realm" --data-urlencode "service=$service" \
    --data-urlencode "scope=repository:$name:pull" | jq -r '.token // .access_token // empty'
}

# Resolve any reference (tag or digest) to an immutable repo@sha256:... reference.
# Works for the ATLAS registry (no auth) and for public registries (anonymous token).
resolve_digest() {
  local ref=$1 host name tagdig digest token auth=()
  read -r host name tagdig < <(oci_split "$ref")
  token=$(registry_token "$host" "$name" 2>/dev/null) || true
  [[ -n "$token" ]] && auth=(-H "Authorization: Bearer $token")
  digest=$(oci_curl -I "${auth[@]}" "https://$host/v2/$name/manifests/$tagdig" 2>/dev/null \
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
