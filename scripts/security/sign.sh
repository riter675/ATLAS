#!/usr/bin/env bash
# ATLAS — sign an APPROVED image digest and attach its attestations (local demo key).
#   scripts/security/sign.sh registry/repo@sha256:...
#
# Gate: refuses to sign unless the vulnerability gate recorded PASS for this exact digest.
# Signing says "this digest was approved by the ATLAS pipeline", which is different from
# proving the build was trustworthy (that is what provenance is for, and its strength
# depends on who generated it; see docs/security/SUPPLY_CHAIN.md).
#
# Attaches, all signed with the same key:
#   1. the image signature
#   2. an SPDX SBOM attestation              (predicate type https://spdx.dev/Document)
#   3. a SLSA v1 provenance attestation      (predicate type https://slsa.dev/provenance/v1)
#   4. the vulnerability-gate result         (predicate type https://atlas.local/attestations/vuln-gate/v1)
set -euo pipefail
ATLAS_TOOL=atlas-sign
source "$(dirname "$0")/../lib/common.sh"
require cosign jq python3

REF="${1:-}"
[[ "$REF" == *@sha256:* ]] || fail "an immutable digest reference is required (repo@sha256:...)" 2
OUT=$(out_dir_for "$REF")
KEY="$ATLAS_KEY_DIR/cosign.key"
CFG="$ATLAS_KEY_DIR/signing-config.json"
[[ -f "$KEY" && -f "$CFG" ]] || fail "signing key or config missing; run scripts/security/init-signing-key.sh" 2

# ---- approval gate ----------------------------------------------------------------------------
[[ -f "$OUT/gate.json" ]] || fail "no vulnerability gate result for $REF; run scan.sh first"
verdict=$(jq -r .verdict "$OUT/gate.json"); gated=$(jq -r .image "$OUT/gate.json")
[[ "$gated" == "$REF" ]] || fail "gate result belongs to $gated, not $REF"
[[ "$verdict" == "PASS" ]] || fail "vulnerability gate verdict is $verdict: refusing to sign"
[[ -f "$OUT/sbom.spdx.json" ]] || fail "no SBOM for $REF; run sbom.sh first"
log "gate PASS and SBOM present for $REF"

# The password is read from a 0600 file into the environment of cosign only; never printed.
export COSIGN_PASSWORD; COSIGN_PASSWORD=$(cat "$ATLAS_KEY_DIR/cosign.password")
COSIGN=(cosign --timeout 2m)
SIGN_OPTS=(--key "$KEY" --signing-config "$CFG" --yes)

# ---- provenance predicate -----------------------------------------------------------------------
config=$(image_config "$REF") || fail "cannot read the image config of $REF from the registry"
commit=$(jq -r '.config.Labels["org.opencontainers.image.revision"] // empty' <<<"$config")
created=$(jq -r '.config.Labels["org.opencontainers.image.created"] // empty' <<<"$config")
[[ -n "$commit" ]] || fail "image has no org.opencontainers.image.revision label: provenance would be incomplete"
# Run from the repository root so recorded paths are repository-relative.
(cd "$ATLAS_ROOT" && python3 scripts/security/provenance.py \
  --image "$REF" --commit "${commit:-unknown}" \
  --dockerfile application/Dockerfile --lockfile application/requirements.txt \
  --started "${created:-unknown}" --finished "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --source-uri "${ATLAS_SOURCE_URI:-git+file://atlas-node-01/home/atlasadmin/atlas}") > "$OUT/provenance.predicate.json"

# ---- sign + attest ------------------------------------------------------------------------------
"${COSIGN[@]}" sign "${SIGN_OPTS[@]}" "$REF" 2>"$OUT/cosign-sign.log" \
  || { cat "$OUT/cosign-sign.log" >&2; fail "cosign sign failed"; }
log "image signed"

attest() { # predicate-file type label
  "${COSIGN[@]}" attest "${SIGN_OPTS[@]}" --predicate "$1" --type "$2" "$REF" 2>>"$OUT/cosign-sign.log" \
    || { cat "$OUT/cosign-sign.log" >&2; fail "cosign attest ($3) failed"; }
  log "attestation attached: $3 ($2)"
}
attest "$OUT/sbom.spdx.json"            spdxjson                                   "SBOM (SPDX)"
attest "$OUT/provenance.predicate.json" slsaprovenance1                            "SLSA v1 provenance"
attest "$OUT/gate.json"                 "https://atlas.local/attestations/vuln-gate/v1" "vulnerability gate result"

jq -n --arg ref "$REF" --arg date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      --arg key_fpr "$(openssl pkey -pubin -in "$ATLAS_KEY_DIR/cosign.pub" -outform DER | sha256sum | cut -d' ' -f1)" \
      --arg cosign "$(cosign version 2>&1 | awk '/^GitVersion/{print $2}')" \
  '{image: $ref, signed_at: $date, key_sha256: $key_fpr, cosign: $cosign, tlog: "none (offline local demo key)",
    attestations: ["https://spdx.dev/Document", "https://slsa.dev/provenance/v1", "https://atlas.local/attestations/vuln-gate/v1"]}' \
  > "$OUT/signing.json"
log "done -> $OUT/signing.json"
