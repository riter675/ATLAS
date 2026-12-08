#!/usr/bin/env bash
# ATLAS — generate SBOMs (SPDX 2.3 JSON + CycloneDX JSON) for ONE image digest with Syft.
#   scripts/security/sbom.sh [registry/repo@sha256:...]    (default: .atlas-last-ref)
# An SBOM is an inventory, not a vulnerability verdict: scanning is scan.sh's job.
set -euo pipefail
ATLAS_TOOL=atlas-sbom
source "$(dirname "$0")/../lib/common.sh"
require syft docker jq

REF="${1:-$(cat "$ATLAS_ROOT/.atlas-last-ref" 2>/dev/null || true)}"
[[ "$REF" == *@sha256:* ]] || fail "an immutable digest reference is required, got '${REF:-nothing}'" 2
OUT=$(out_dir_for "$REF")

log "SBOM for $REF"
# Pull straight from the registry by digest, so the SBOM describes exactly the pushed artifact.
syft scan "registry:$REF" -q \
  -o "spdx-json=$OUT/sbom.spdx.json" \
  -o "cyclonedx-json=$OUT/sbom.cdx.json"

packages=$(jq '.packages | length' "$OUT/sbom.spdx.json")
jq -n --arg ref "$REF" --arg digest "${REF##*@}" \
      --arg syft "$(syft version | awk '/^Version/{print $2}')" \
      --arg date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      --arg build "${ATLAS_BUILD_ID:-local-$(hostname)-$(date -u +%Y%m%d%H%M%S)}" \
      --argjson packages "$packages" \
      --arg spdx_sha "$(sha256sum "$OUT/sbom.spdx.json" | cut -d' ' -f1)" \
      --arg cdx_sha "$(sha256sum "$OUT/sbom.cdx.json" | cut -d' ' -f1)" \
  '{image: $ref, image_digest: $digest, generated_at: $date, build_id: $build,
    tool: {name: "syft", version: $syft}, package_count: $packages,
    files: [{format: "SPDX-2.3 JSON", path: "sbom.spdx.json", sha256: $spdx_sha},
            {format: "CycloneDX JSON", path: "sbom.cdx.json", sha256: $cdx_sha}]}' > "$OUT/sbom.metadata.json"

log "$packages packages -> $OUT/sbom.{spdx,cdx}.json"
echo "$OUT"
