#!/usr/bin/env bash
# ATLAS — run unit tests and the security-tooling tests inside the same pinned Python
# (the Dockerfile's builder image), so results do not depend on the host's Python.
#   scripts/build/unit-tests.sh          (from the repository root, on the VM or in CI)
set -euo pipefail

cd "$(dirname "$0")/../.."
BUILDER_IMAGE=$(sed -n 's/^ARG BUILDER_IMAGE=//p' application/Dockerfile)
[[ -n "$BUILDER_IMAGE" ]] || { echo "cannot read BUILDER_IMAGE from application/Dockerfile" >&2; exit 2; }

docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -e PIP_DISABLE_PIP_VERSION_CHECK=1 \
  -v "$PWD":/src:ro -w /src --entrypoint sh "$BUILDER_IMAGE" -euc '
    python --version
    python -m venv /tmp/venv
    /tmp/venv/bin/pip install -q --require-hashes --no-deps -r application/requirements.txt -r application/requirements-dev.txt
    cd application && /tmp/venv/bin/python -m pytest -p no:cacheprovider
    cd /src && /tmp/venv/bin/python -m pytest -q -p no:cacheprovider tests/security
    python scripts/security/check_dockerfile.py application/Dockerfile
  '
