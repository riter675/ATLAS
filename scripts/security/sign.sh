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
#
# Modes (ATLAS_SIGNING_MODE):
#   key      (default) local demo key in ~/.atlas-keys, offline: no Fulcio, no Rekor.
#   keyless  CI only: short-lived Fulcio certificate bound to the GitHub Actions workflow
#            identity (OIDC), every signature recorded in the public Rekor log. No key exists to
#            leak. Provenance (3.) is then NOT produced here: actions/attest-build-provenance
#            generates it from the runner's own OIDC claims, which a script cannot forge.
set -euo pipefail
ATLAS_TOOL=atlas-sign
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require cosign jq python3

REF="${1:-}"
[[ "$REF" == *@sha256:* ]] || fail "an immutable digest reference is required (repo@sha256:...)" 2
OUT=$(out_dir_for "$REF")
MODE="${ATLAS_SIGNING_MODE:-key}"
case "$MODE" in
  key)
    KEY="$ATLAS_KEY_DIR/cosign.key"; CFG="$ATLAS_KEY_DIR/signing-config.json"
    [[ -f "$KEY" && -f "$CFG" ]] || fail "signing key or config missing; run scripts/security/init-signing-key.sh" 2 ;;
  keyless)
    [[ "${GITHUB_ACTIONS:-}" == "true" && -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ]]       || fail "keyless mode needs a GitHub Actions job with 'id-token: write'" 2 ;;
  *) fail "unknown ATLAS_SIGNING_MODE '$MODE' (key|keyless)" 2 ;;
esac

# ---- approval gate ----------------------------------------------------------------------------
[[ -f "$OUT/gate.json" ]] || fail "no vulnerability gate result for $REF; run scan.sh first"
verdict=$(jq -r .verdict "$OUT/gate.json"); gated=$(jq -r .image "$OUT/gate.json")
[[ "$gated" == "$REF" ]] || fail "gate result belongs to $gated, not $REF"
[[ "$verdict" == "PASS" ]] || fail "vulnerability gate verdict is $verdict: refusing to sign"
[[ -f "$OUT/sbom.spdx.json" ]] || fail "no SBOM for $REF; run sbom.sh first"
log "gate PASS and SBOM present for $REF"

COSIGN=(cosign --timeout 2m)
if [[ "$MODE" == key ]]; then
  # The password is read from a 0600 file into the environment of cosign only; never printed.
  export COSIGN_PASSWORD; COSIGN_PASSWORD=$(cat "$ATLAS_KEY_DIR/cosign.password")
  SIGN_OPTS=(--key "$KEY" --signing-config "$CFG" --yes)
else
  # Public-good Sigstore (cosign's default signing config); the OIDC token comes from the runner.
  SIGN_OPTS=(--yes)
fi

# ---- provenance predicate (key mode only) -------------------------------------------------------
if [[ "$MODE" == key ]]; then
config=$(image_config "$REF") || fail "cannot read the image config of $REF from the registry"
commit=$(jq -r '.config.Labels["org.opencontainers.image.revision"] // empty' <<<"$config")
created=$(jq -r '.config.Labels["org.opencontainers.image.created"] // empty' <<<"$config")
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || fail "image revision label is '${commit:-missing}', not a commit SHA: build with ATLAS_GIT_COMMIT set (provenance would be meaningless)"
# Run from the repository root so recorded paths are repository-relative.
(cd "$ATLAS_ROOT" && python3 scripts/security/provenance.py \
  --image "$REF" --commit "${commit:-unknown}" \
  --dockerfile application/Dockerfile --lockfile application/requirements.txt \
  --started "${created:-unknown}" --finished "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  --source-uri "${ATLAS_SOURCE_URI:-git+file://atlas-node-01/home/atlasadmin/atlas}") > "$OUT/provenance.predicate.json"
fi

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
if [[ "$MODE" == key ]]; then
  attest "$OUT/provenance.predicate.json" slsaprovenance1                          "SLSA v1 provenance (local)"
fi
attest "$OUT/gate.json"                 "https://atlas.local/attestations/vuln-gate/v1" "vulnerability gate result"

common=(--arg ref "$REF" --arg date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg mode "$MODE"
        --arg cosign "$(cosign version 2>&1 | awk '/^GitVersion/{print $2}')")
if [[ "$MODE" == key ]]; then
  jq -n "${common[@]}" \
    --arg key_fpr "$(openssl pkey -pubin -in "$ATLAS_KEY_DIR/cosign.pub" -outform DER | sha256sum | cut -d' ' -f1)" \
    '{image: $ref, signed_at: $date, mode: $mode, key_sha256: $key_fpr, cosign: $cosign,
      tlog: "none (offline local demo key)",
      attestations: ["https://spdx.dev/Document", "https://slsa.dev/provenance/v1", "https://atlas.local/attestations/vuln-gate/v1"]}'
else
  jq -n "${common[@]}" \
    --arg identity "${GITHUB_SERVER_URL}/${GITHUB_WORKFLOW_REF}" \
    --arg run "${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}/attempts/${GITHUB_RUN_ATTEMPT}" \
    '{image: $ref, signed_at: $date, mode: $mode, cosign: $cosign,
      certificate_identity: $identity, certificate_oidc_issuer: "https://token.actions.githubusercontent.com",
      run: $run, tlog: "Rekor (public-good Sigstore)",
      attestations: ["https://spdx.dev/Document", "https://atlas.local/attestations/vuln-gate/v1"],
      provenance: "actions/attest-build-provenance (GitHub artifact attestation, SLSA v1 predicate)"}'
fi > "$OUT/signing.json"
log "done -> $OUT/signing.json"
