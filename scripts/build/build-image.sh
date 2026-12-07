#!/usr/bin/env bash
# ATLAS — build the demonstration image with traceable metadata.
#   ATLAS_GIT_COMMIT=<sha> scripts/build/build-image.sh [image-repo]
# GIT_COMMIT comes from ATLAS_GIT_COMMIT, else from `git rev-parse HEAD` when a .git directory
# exists. BUILD_DATE is the commit time when known (stable across rebuilds of one commit).
set -euo pipefail

cd "$(dirname "$0")/../.."
REPO="${1:-atlas-demo-api}"
VERSION=$(sed -n 's/^version = "\(.*\)"/\1/p' application/pyproject.toml)

COMMIT="${ATLAS_GIT_COMMIT:-$(git rev-parse HEAD 2>/dev/null || echo unknown)}"
BUILD_DATE="${ATLAS_BUILD_DATE:-$(git show -s --format=%cI HEAD 2>/dev/null || date -u +%Y-%m-%dT%H:%M:%SZ)}"
TAG="${VERSION}-${COMMIT:0:12}"

echo "[atlas-build] policy check"
python3 scripts/security/check_dockerfile.py application/Dockerfile

echo "[atlas-build] building ${REPO}:${TAG} (commit ${COMMIT}, date ${BUILD_DATE})"
docker build \
  --build-arg APP_VERSION="$VERSION" \
  --build-arg GIT_COMMIT="$COMMIT" \
  --build-arg BUILD_DATE="$BUILD_DATE" \
  --tag "${REPO}:${TAG}" \
  application/

image_id=$(docker image inspect --format '{{.Id}}' "${REPO}:${TAG}")
echo "[atlas-build] built ${REPO}:${TAG}  image-id=${image_id}"
echo "${REPO}:${TAG}" > .atlas-last-image
