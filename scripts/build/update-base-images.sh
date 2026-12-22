#!/usr/bin/env bash
# ATLAS — keep the pinned base images fresh.
#   scripts/build/update-base-images.sh --check   exit 0: up to date, 10: newer digests exist
#   scripts/build/update-base-images.sh --apply   pin the newer digests in application/Dockerfile
#
# Why this exists: the Dockerfile pins Chainguard's "latest" and "latest-dev" tags by digest.
# Chainguard rebuilds them daily, but Dependabot cannot propose those updates: it acts on the
# tag string, and "latest" never changes. Without this, the base image silently ages: by
# 2026-12-22 the digest pinned on 2026-12-08 carried glibc High CVEs that Chainguard had
# already fixed, and the gate blocked every pull request.
#
# --apply verifies Chainguard's keyless signature on every new digest BEFORE writing it, with
# the same signer identity build-image.sh checks. Nothing is written if any check fails.
# The weekly workflow .github/workflows/rescan.yml runs --check and opens an issue.
set -euo pipefail
ATLAS_TOOL=atlas-base-images
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require curl jq

MODE="${1:---check}"
[[ "$MODE" == --check || "$MODE" == --apply ]] || fail "usage: $0 --check|--apply"
DF="$ATLAS_ROOT/application/Dockerfile"
SIGNER="${ATLAS_BASE_SIGNER_IDENTITY:-https://github.com/chainguard-images/images/.github/workflows/release.yaml@refs/heads/main}"
ISSUER="https://token.actions.githubusercontent.com"

stale=0; changes=()
while IFS= read -r line; do
  var=${line%%=*}; var=${var#ARG }; pinned=${line#*=}
  [[ "$pinned" == *:*@sha256:* ]] || fail "$var is not pinned as image:tag@sha256:... ($pinned)"
  tagged=${pinned%@*}
  current=$(resolve_digest "$tagged"); current_digest=${current##*@}
  if [[ "${pinned##*@}" == "$current_digest" ]]; then
    log "up to date: $tagged"
  else
    log "newer digest: $tagged  ${pinned##*@} -> $current_digest"
    stale=1; changes+=("$var|$pinned|$tagged@$current_digest")
  fi
done < <(grep -E '^ARG [A-Z_]+_IMAGE=' "$DF")

if [[ "$MODE" == --check ]]; then
  for c in "${changes[@]}"; do IFS='|' read -r var _ new <<<"$c"; echo "$var=$new"; done
  [[ $stale -eq 0 ]] && exit 0 || exit 10
fi

[[ $stale -eq 1 ]] || { log "nothing to update"; exit 0; }
require cosign
mkdir -p "$ATLAS_ROOT/build"
for c in "${changes[@]}"; do
  IFS='|' read -r var _ new <<<"$c"
  cosign verify "$new" --certificate-identity "$SIGNER" --certificate-oidc-issuer "$ISSUER" \
    >/dev/null 2>"$ATLAS_ROOT/build/base-verify.err" \
    || { cat "$ATLAS_ROOT/build/base-verify.err" >&2; fail "signature check failed for $new: nothing written"; }
  log "signature OK: $new"
done
tmp=$(mktemp); cp "$DF" "$tmp"
for c in "${changes[@]}"; do
  IFS='|' read -r var old new <<<"$c"
  sed -i "s|^ARG $var=${old//|/\\|}\$|ARG $var=$new|" "$tmp"
  grep -qxF "ARG $var=$new" "$tmp" || { rm -f "$tmp"; fail "could not rewrite $var"; }
done
sed -i "s|pinned by digest (resolved [0-9-]*)|pinned by digest (resolved $(date -u +%F))|" "$tmp"
mv "$tmp" "$DF"
log "Dockerfile updated: rebuild, scan and commit (scripts/build/build-image.sh, atlas-scan)"
