#!/usr/bin/env bash
# ATLAS — scan ONE image digest with Grype and apply the vulnerability policy.
#   scripts/security/scan.sh [registry/repo@sha256:...]     (default: .atlas-last-ref)
# Scans OS packages and application (Python) dependencies. Exit 1 = policy BLOCK.
set -euo pipefail
ATLAS_TOOL=atlas-scan
source "$(dirname "$0")/../lib/common.sh"
require grype python3

REF="${1:-$(cat "$ATLAS_ROOT/.atlas-last-ref" 2>/dev/null || true)}"
[[ "$REF" == *@sha256:* ]] || fail "an immutable digest reference is required, got '${REF:-nothing}'" 2
OUT=$(out_dir_for "$REF")
POLICY="${ATLAS_VULN_POLICY:-$ATLAS_ROOT/supply-chain/vulnerability-scanning/policy.toml}"

log "updating the vulnerability database"
grype db update -q >/dev/null 2>&1 || log "db update failed; using the cached database (its age is recorded in the report)"
grype db status 2>/dev/null | sed 's/^/  /' >&2 || true

log "scanning $REF"
# Default "squashed" scope = the filesystem the container actually runs (packages removed in a
# later layer, such as pip, are not counted). Results are never filtered here: the policy
# decision happens in vuln_gate.py and every finding stays in the report.
grype "registry:$REF" -q -o "json=$OUT/grype.json" -o "table=$OUT/grype.table.txt"

set +e
python3 "$ATLAS_ROOT/scripts/security/vuln_gate.py" "$OUT/grype.json" \
  --policy "$POLICY" --scope "${REF%@*}" --image "$REF" --out-dir "$OUT"
rc=$?
set -e
log "reports: $OUT/gate.md, $OUT/gate.json, $OUT/grype.json, $OUT/grype.table.txt"
exit $rc
