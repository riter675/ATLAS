#!/usr/bin/env bash
# ATLAS — scan the repository for secrets with gitleaks (threat T14).
#   scripts/security/secret-scan.sh            whole git history (needs a .git directory)
#   scripts/security/secret-scan.sh --dir      working tree only (e.g. the VM copy, no .git)
#
# gitleaks runs from its container image pinned by digest (the project publishes checksums
# but no signatures, so the digest recorded on 2026-12-22 is the trust anchor). Findings are
# redacted in the output, so a leaked value is never printed into a CI log. Allow-listed
# patterns, reviewed one by one, are in .gitleaks.toml.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GITLEAKS_IMAGE="${ATLAS_GITLEAKS_IMAGE:-ghcr.io/gitleaks/gitleaks:v8.30.1@sha256:c00b6bd0aeb3071cbcb79009cb16a60dd9e0a7c60e2be9ab65d25e6bc8abbb7f}"

mode=git
[[ "${1:-}" == --dir ]] && mode=dir
if [[ "$mode" == git && ! -d "$ROOT/.git" ]]; then
  echo "[atlas-secrets] no .git directory: scanning the working tree instead" >&2; mode=dir
fi

# The config is passed explicitly: in a pull request it is the reviewed version from the
# checked-out tree, and any change to it shows in the diff.
docker run --rm -u "$(id -u):$(id -g)" -v "$ROOT":/repo:ro "$GITLEAKS_IMAGE" \
  "$mode" /repo --config /repo/.gitleaks.toml --redact --verbose --no-banner --exit-code 1 \
  && echo "[atlas-secrets] no secret found ($mode scan)"
