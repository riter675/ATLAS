#!/usr/bin/env bash
# ATLAS — build the demonstration image with traceable metadata.
#   ATLAS_GIT_COMMIT=<sha> scripts/build/build-image.sh [image-repo]
# GIT_COMMIT comes from ATLAS_GIT_COMMIT, else from `git rev-parse HEAD` when a .git directory
# exists. BUILD_DATE is the commit time when known (stable across rebuilds of one commit).
# ATLAS_SOURCE_URL (optional) sets org.opencontainers.image.source; it overrides the base
# image's value, which otherwise points at the Chainguard repository.
set -euo pipefail

cd "$(dirname "$0")/../.."
REPO="${1:-atlas-demo-api}"
VERSION=$(sed -n 's/^version = "\(.*\)"/\1/p' application/pyproject.toml)

COMMIT="${ATLAS_GIT_COMMIT:-$(git rev-parse HEAD 2>/dev/null || echo unknown)}"
BUILD_DATE="${ATLAS_BUILD_DATE:-$(git show -s --format=%cI HEAD 2>/dev/null || date -u +%Y-%m-%dT%H:%M:%SZ)}"
TAG="${VERSION}-${COMMIT:0:12}"

echo "[atlas-build] policy check"
python3 scripts/security/check_dockerfile.py application/Dockerfile

# Verify the vendor signature of every pinned base image BEFORE using it (fail closed).
BASE_SIGNER_IDENTITY="${ATLAS_BASE_SIGNER_IDENTITY:-https://github.com/chainguard-images/images/.github/workflows/release.yaml@refs/heads/main}"
BASE_SIGNER_ISSUER="https://token.actions.githubusercontent.com"
for base in $(sed -n 's/^ARG [A-Z_]*_IMAGE=//p' application/Dockerfile); do
  cosign verify "$base" --certificate-identity "$BASE_SIGNER_IDENTITY" \
    --certificate-oidc-issuer "$BASE_SIGNER_ISSUER" >/dev/null 2>/tmp/atlas-base-verify.err \
    || { cat /tmp/atlas-base-verify.err >&2; echo "[atlas-build] ERROR: base image signature check failed: $base" >&2; exit 1; }
  echo "[atlas-build] base image signature OK: ${base%%@*}@${base##*@}"
done

echo "[atlas-build] building ${REPO}:${TAG} (commit ${COMMIT}, date ${BUILD_DATE})"
docker build \
  --build-arg APP_VERSION="$VERSION" \
  --build-arg GIT_COMMIT="$COMMIT" \
  --build-arg BUILD_DATE="$BUILD_DATE" \
  --build-arg SOURCE_URL="${ATLAS_SOURCE_URL:-unknown}" \
  --tag "${REPO}:${TAG}" \
  application/

image_id=$(docker image inspect --format '{{.Id}}' "${REPO}:${TAG}")
echo "[atlas-build] built ${REPO}:${TAG}  image-id=${image_id}"
echo "${REPO}:${TAG}" > .atlas-last-image
