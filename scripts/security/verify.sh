#!/usr/bin/env bash
# ATLAS — verify an image digest's signature and attestations against the ATLAS public key.
#   scripts/security/verify.sh registry/repo@sha256:... [public-key]
# Default key: ATLAS_PUBLIC_KEY, else $ATLAS_KEY_DIR/cosign.pub, else supply-chain/signing/cosign.pub.
# Exit 0 only if the signature AND every required attestation verify.
#
# --insecure-ignore-tlog: the local demo key signs offline (no public Rekor upload, by design;
# see init-signing-key.sh). Keyless CI signatures are verified WITH the transparency log.
#
# Keyless (CI-signed) images: set ATLAS_VERIFY_IDENTITY to the exact signing workflow identity,
#   https://github.com/<owner>/<repo>/.github/workflows/supply-chain.yml@refs/heads/main
# The certificate must carry that identity AND the GitHub Actions OIDC issuer, and the
# signature must be in Rekor. The SLSA provenance is a GitHub artifact attestation in that
# mode; verify it with `gh attestation verify` (see docs/ci/CI_PIPELINE.md).
set -euo pipefail
ATLAS_TOOL=atlas-verify
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require cosign jq

REF="${1:-}"
PUB="${2:-$(signing_public_key)}"   # see signing_public_key in lib/common.sh
[[ "$REF" == *@sha256:* ]] || fail "an immutable digest reference is required (repo@sha256:...)" 2
TYPES=(spdxjson slsaprovenance1 "https://atlas.local/attestations/vuln-gate/v1")
if [[ -n "${ATLAS_VERIFY_IDENTITY:-}" ]]; then
  ID=(--certificate-identity "$ATLAS_VERIFY_IDENTITY"
      --certificate-oidc-issuer "${ATLAS_VERIFY_ISSUER:-https://token.actions.githubusercontent.com}")
  V=(cosign verify "${ID[@]}"); VA=(cosign verify-attestation "${ID[@]}")
  TYPES=(spdxjson "https://atlas.local/attestations/vuln-gate/v1")
  log "keyless: identity $ATLAS_VERIFY_IDENTITY, transparency log required"
else
  [[ -f "$PUB" ]] || fail "public key not found: $PUB" 2
  V=(cosign verify --key "$PUB" --insecure-ignore-tlog=true)
  VA=(cosign verify-attestation --key "$PUB" --insecure-ignore-tlog=true)
fi
status=0

if out=$("${V[@]}" "$REF" 2>&1); then
  log "PASS signature  $(echo "$out" | grep -o '"docker-manifest-digest":"[^"]*"' | head -1)"
else
  log "FAIL signature  $(echo "$out" | grep -iE 'error|no signatures|no matching' | head -1)"; status=1
fi

for type in "${TYPES[@]}"; do
  if out=$("${VA[@]}" --type "$type" "$REF" 2>&1); then
    extra=""
    if [[ "$type" == https://atlas.local/* ]]; then
      verdict=$(echo "$out" | grep '^{' | head -1 | jq -r '.payload' | base64 -d | jq -r '.predicate.verdict')
      extra=" verdict=$verdict"
      [[ "$verdict" == "PASS" ]] || { log "FAIL attestation $type: attested gate verdict is $verdict"; status=1; continue; }
    fi
    log "PASS attestation $type$extra"
  else
    log "FAIL attestation $type  $(echo "$out" | grep -iE 'error|no matching|none' | head -1)"; status=1
  fi
done

[[ $status -eq 0 ]] && log "VERIFIED $REF" || log "NOT VERIFIED $REF"
exit $status
