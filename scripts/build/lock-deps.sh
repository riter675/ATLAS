#!/usr/bin/env bash
# ATLAS — regenerate the hash-pinned dependency locks with the SAME Python as the image
# (the Dockerfile's builder image). Run after changing requirements*.in or the base image.
#   scripts/build/lock-deps.sh
set -euo pipefail

cd "$(dirname "$0")/../.."
BUILDER_IMAGE=$(sed -n 's/^ARG BUILDER_IMAGE=//p' application/Dockerfile)
# pip-tools is a lock-generation tool only; it never enters the image.
PIP_TOOLS_VERSION="${PIP_TOOLS_VERSION:-7.7.0}"

docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -e PIP_DISABLE_PIP_VERSION_CHECK=1 \
  -v "$PWD/application":/w -w /w --entrypoint sh "$BUILDER_IMAGE" -euc "
    python -m venv /tmp/tools
    /tmp/tools/bin/pip install -q pip-tools==$PIP_TOOLS_VERSION
    for f in requirements requirements-dev; do
      /tmp/tools/bin/pip-compile -q --generate-hashes --strip-extras --allow-unsafe --upgrade -o \$f.txt \$f.in
    done
    python --version
  "
grep -E '^[a-z]' application/requirements.txt | sed 's/ \\$//' | sed 's/^/  runtime: /'
grep -E '^[a-z]' application/requirements-dev.txt | sed 's/ \\$//' | sed 's/^/  dev:     /'
