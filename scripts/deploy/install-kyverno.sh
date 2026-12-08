#!/usr/bin/env bash
# ATLAS — install Kyverno from a chart whose signature is verified first. Idempotent.
#   scripts/deploy/install-kyverno.sh
set -euo pipefail
ATLAS_TOOL=atlas-kyverno
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require helm cosign kubectl curl

KYVERNO_VERSION=1.20.0
CHART_VERSION=3.10.0
CHART_SHA256=55961392dc0821eb367323f0e9585c061dd4407ef7ada921bd56ea1642c2a301   # recorded 2026-12-08
SIGNER="https://github.com/kyverno/kyverno/.github/workflows/release-publish.yaml@refs/tags/v${KYVERNO_VERSION}"
WORK="$ATLAS_ROOT/build/kyverno-chart"; mkdir -p "$WORK"
TGZ="$WORK/kyverno-${CHART_VERSION}.tgz"

if [[ ! -f "$TGZ" ]]; then
  helm repo add kyverno https://kyverno.github.io/kyverno/ >/dev/null 2>&1 || true
  helm repo update kyverno >/dev/null
  helm pull kyverno/kyverno --version "$CHART_VERSION" -d "$WORK"
fi
echo "$CHART_SHA256  $TGZ" | sha256sum -c --quiet || fail "chart SHA256 mismatch"
curl -sSfL -o "$TGZ.sigstore.json" \
  "https://github.com/kyverno/kyverno/releases/download/v${KYVERNO_VERSION}/kyverno-${CHART_VERSION}.tgz.sigstore.json"
cosign verify-blob --bundle "$TGZ.sigstore.json" --certificate-identity "$SIGNER" \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com "$TGZ" >/dev/null 2>&1 \
  || fail "chart signature verification failed"
log "chart ${CHART_VERSION}: sha256 OK, signature OK (signer ${SIGNER})"

# The ATLAS registry CA replaces the controllers' CA bundle: Kyverno only needs to reach
# atlas-registry:5000, and trusting nothing else is the narrower choice.
CA="$ATLAS_KEY_DIR/registry-tls/ca.crt"
[[ -f "$CA" ]] || fail "registry CA missing: run scripts/setup/init-registry-tls.sh"
helm upgrade --install kyverno "$TGZ" --namespace kyverno --create-namespace \
  -f "$ATLAS_ROOT/infrastructure/kyverno/values.yaml" \
  --set-file global.caCertificates.data="$CA" --wait --timeout 10m
kubectl -n kyverno get deploy
