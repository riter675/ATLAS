#!/usr/bin/env bash
# ATLAS — verify an image digest's signature and attestations against the ATLAS public key.
#   scripts/security/verify.sh registry/repo@sha256:... [public-key]
# Exit 0 only if the signature AND every required attestation verify.
#
# --insecure-ignore-tlog: the local demo key signs offline (no public Rekor upload, by design;
# see init-signing-key.sh). Keyless CI signatures are verified WITH the transparency log.
set -euo pipefail
ATLAS_TOOL=atlas-verify
source "$(dirname "$0")/../lib/common.sh"
require cosign jq

REF="${1:-}"
PUB="${2:-$ATLAS_ROOT/supply-chain/signing/cosign.pub}"
[[ "$REF" == *@sha256:* ]] || fail "an immutable digest reference is required (repo@sha256:...)" 2
[[ -f "$PUB" ]] || fail "public key not found: $PUB" 2

V=(cosign verify --key "$PUB" --insecure-ignore-tlog=true)
VA=(cosign verify-attestation --key "$PUB" --insecure-ignore-tlog=true)
status=0

if out=$("${V[@]}" "$REF" 2>&1); then
  log "PASS signature  $(echo "$out" | grep -o '"docker-manifest-digest":"[^"]*"' | head -1)"
else
  log "FAIL signature  $(echo "$out" | grep -iE 'error|no signatures|no matching' | head -1)"; status=1
fi

for type in spdxjson slsaprovenance1 "https://atlas.local/attestations/vuln-gate/v1"; do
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
