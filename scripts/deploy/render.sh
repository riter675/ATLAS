#!/usr/bin/env bash
# ATLAS — render the cluster manifests for THIS environment into build/deploy/.
#   scripts/deploy/render.sh [app-ref]        (default: build/state/app.ref)
#
# The committed policy and workload name the key and digest of the reference run. Anyone
# reproducing the project signs with their OWN key and builds their OWN digest, so:
#   - 10-require-signed-images.yaml gets the public key that verifies local signatures
#     (signing_public_key: ATLAS_PUBLIC_KEY, ~/.atlas-keys/cosign.pub, or the committed key);
#   - atlas-demo.yaml gets the signed application digest, under its in-cluster registry name.
# Nothing else changes; the rendered files are what gets applied, and they are kept as evidence.
set -euo pipefail
ATLAS_TOOL=atlas-render
# shellcheck source=../lib/common.sh
source "$(dirname "$0")/../lib/common.sh"
require python3

APP_REF="${1:-$(state_get app.ref)}"
[[ "$APP_REF" == *@sha256:* ]] || fail "an immutable digest reference is required, got '$APP_REF'" 2
PUB=$(signing_public_key)
OUT="$ATLAS_ROOT/build/deploy"
rm -rf "$OUT"; mkdir -p "$OUT/policies"

python3 - "$ATLAS_ROOT" "$OUT" "$PUB" "$(in_cluster_ref "$APP_REF")" <<'PY'
import re, sys
from pathlib import Path
root, out, pub, image = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4]
key = pub.read_text().strip()
pem = re.compile(r"^( *)-----BEGIN PUBLIC KEY-----\n.*?-----END PUBLIC KEY-----$", re.S | re.M)
for src in sorted((root / "infrastructure/kyverno/policies").glob("*.yaml")):
    text = src.read_text()
    if src.name.startswith("10-"):
        text, n = pem.subn(lambda m: "\n".join(m.group(1) + l for l in key.splitlines()), text)
        if n != 1:
            sys.exit(f"expected exactly one public key block in {src.name}, found {n}")
    (out / "policies" / src.name).write_text(text)
ref = (root / "infrastructure/kubernetes/atlas-demo/atlas-demo.yaml").read_text()
ref, n = re.subn(r"(image: )atlas-registry:5000/atlas-demo-api@sha256:[0-9a-f]{64}", r"\g<1>" + image, ref)
if n != 1:
    sys.exit(f"expected exactly one application image in atlas-demo.yaml, found {n}")
(out / "atlas-demo.yaml").write_text(ref)
PY

log "policies -> $OUT/policies (key $(key_fingerprint "$PUB" | cut -c1-16)…, from $PUB)"
log "workload -> $OUT/atlas-demo.yaml (image $(in_cluster_ref "$APP_REF"))"
