#!/usr/bin/env bash
# ATLAS — admission acceptance tests against the REAL API server + Kyverno.
#   tests/acceptance/admission-tests.sh [output-dir]
#   env ATLAS_REFERENCE_MANIFEST  compliant workload  (default: the committed reference run)
#   env ATLAS_TEST_MANIFESTS      directory of cases  (default: tests/acceptance/manifests)
# For every manifest in tests/acceptance/manifests/: kubectl apply (no dry-run), compare
# the actual outcome and the denying policy with the annotations in the manifest.
# The reference workload is deployed first and must become Ready and answer /health.
set -uo pipefail
ATLAS_TOOL=atlas-admission
# shellcheck source=../../scripts/lib/common.sh
source "$(dirname "$0")/../../scripts/lib/common.sh"
require kubectl jq

OUT="${1:-$ATLAS_ROOT/build/admission}"; mkdir -p "$OUT"
# Defaults: the committed reference run. bin/atlas-test passes this environment's own files.
MANIFESTS="${ATLAS_TEST_MANIFESTS:-$ATLAS_ROOT/tests/acceptance/manifests}"
REFERENCE="${ATLAS_REFERENCE_MANIFEST:-$ATLAS_ROOT/infrastructure/kubernetes/atlas-demo/atlas-demo.yaml}"
APP_IMAGE=$(grep -oE 'atlas-registry:5000/atlas-demo-api@sha256:[0-9a-f]{64}' "$REFERENCE" | head -1)
[[ -n "$APP_IMAGE" ]] || fail "no atlas-demo-api digest image in $REFERENCE" 2
compgen -G "$MANIFESTS/*.yaml" >/dev/null || fail "no test manifests in $MANIFESTS" 2
NS=atlas-demo
failures=0
summary="$OUT/summary.md"

{
  echo "# Admission test results"
  echo
  echo "- Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "- Cluster: $(kubectl config current-context), server $(kubectl version -o json | jq -r .serverVersion.gitVersion)"
  echo "- Reference workload: ${REFERENCE#"$ATLAS_ROOT"/} (image $APP_IMAGE)"
  echo "- Test manifests: ${MANIFESTS#"$ATLAS_ROOT"/}"
  echo "- Kyverno: $(kubectl -n kyverno get deploy kyverno-admission-controller -o jsonpath='{.spec.template.spec.containers[0].image}')"
  echo
  echo "| Case | Scenario | Expected | Actual | Expected policy | Denying policy (from API server) | Result |"
  echo "|---|---|---|---|---|---|---|"
} > "$summary"

log "Scenario A — reference workload"
kubectl apply -f "$REFERENCE" > "$OUT/a-reference.apply.txt" 2>&1
ref_rc=$?
kubectl -n "$NS" rollout status deploy/atlas-demo-api --timeout=180s >> "$OUT/a-reference.apply.txt" 2>&1 || ref_rc=1
# The probe Pod is itself admitted by every policy: same signed image, compliant spec.
overrides=$(jq -cn --arg img "$APP_IMAGE" '{spec: {
  automountServiceAccountToken: false,
  securityContext: {runAsNonRoot: true, runAsUser: 65532, seccompProfile: {type: "RuntimeDefault"}},
  containers: [{name: "curl-check", image: $img,
    command: ["/opt/venv/bin/python", "-c",
      "import urllib.request;print(urllib.request.urlopen(\"http://atlas-demo-api.atlas-demo.svc/health\").read().decode())"],
    securityContext: {allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: {drop: ["ALL"]}},
    resources: {requests: {cpu: "10m", memory: "32Mi"}, limits: {cpu: "100m", memory: "64Mi"}}}]}}')
health=$(kubectl -n "$NS" run curl-check --rm -i --restart=Never --quiet \
  --image="$APP_IMAGE" --overrides="$overrides" 2>&1)
echo "in-cluster GET /health -> $health" >> "$OUT/a-reference.apply.txt"
kubectl -n "$NS" get deploy,pods -o wide >> "$OUT/a-reference.apply.txt" 2>&1
if [[ $ref_rc -eq 0 && "$health" == *'"status":"ok"'* ]]; then a_res="OK"; else a_res="**MISMATCH**"; failures=$((failures+1)); fi
echo "| atlas-demo-api (reference) | A | ALLOWED + Ready + /health | $([[ $ref_rc -eq 0 ]] && echo ALLOWED || echo FAILED), health=$health | — | — | $a_res |" >> "$summary"
log "  reference: rc=$ref_rc health=$health -> $a_res"

for f in "$MANIFESTS"/*.yaml; do
  name=$(basename "$f" .yaml)
  expected=$(grep -m1 'atlas.test/expected:' "$f" | awk '{print $2}')
  exp_policy=$(grep -m1 'atlas.test/expected-policy:' "$f" | awk '{print $2}' | tr -d "'\"")
  scenario=$(grep -m1 'atlas.test/scenario:' "$f" | awk '{print $2}' | tr -d "'\"")
  out=$(kubectl apply -f "$f" 2>&1); rc=$?
  echo "\$ kubectl apply -f ${f#"$ATLAS_ROOT"/}" > "$OUT/$name.txt"
  echo "$out" >> "$OUT/$name.txt"; echo "exit code: $rc" >> "$OUT/$name.txt"
  if [[ $rc -eq 0 ]]; then
    actual=ALLOWED; denied_by="—"
    kubectl -n "$NS" rollout status "deploy/atlas-test-$name" --timeout=120s >> "$OUT/$name.txt" 2>&1 || actual="ALLOWED (not Ready)"
  else
    actual=REJECTED
    # Only names Kyverno reports as "Policy <name> failed" count as a denial. "error" (the policy
    # could not be evaluated: fail-closed, but not the control under test) is marked as such, and
    # paths or resource names elsewhere in the message are ignored.
    denied_by=$(echo "$out" | grep -oE 'Policy atlas-[a-z-]+ (failed|error)' \
      | sed -E 's/^Policy ([a-z-]+) failed$/\1/; s/^Policy ([a-z-]+) error$/\1(evaluation-error)/' \
      | sort -u | paste -sd, -)
    [[ -z "$denied_by" ]] && denied_by="(not a policy denial)"
  fi
  if [[ "$actual" == "$expected" && ( -z "$exp_policy" || ",$denied_by," == *",$exp_policy,"* ) ]]; then res=OK; else res="**MISMATCH**"; failures=$((failures+1)); fi
  echo "| $name | $scenario | $expected | $actual | ${exp_policy:-—} | $denied_by | $res |" >> "$summary"
  log "  $name: expected=$expected actual=$actual denied_by=$denied_by -> $res"
  [[ $rc -eq 0 && "$name" != a-* ]] && kubectl delete -f "$f" --wait=false >/dev/null 2>&1
done

kubectl delete -f "$MANIFESTS/a-compliant.yaml" --wait=false >/dev/null 2>&1 || true
echo >> "$summary"
if [[ $failures -eq 0 ]]; then echo "**All expectations met.**" >> "$summary"; else echo "**$failures expectation(s) NOT met.**" >> "$summary"; fi
log "summary: $summary"
cat "$summary"
exit $(( failures > 0 ))
