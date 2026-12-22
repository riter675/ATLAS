#!/usr/bin/env bash
# ATLAS — admission policies tested WITHOUT a cluster (kyverno CLI, `kyverno apply`).
#   tests/policy/policy-offline.sh
#
# Runs in CI on every pull request, so a policy change that would let a non-compliant
# workload through is caught before merge, not only by the in-cluster suite on the VM.
# Uses the same manifests and the same expectations as the in-cluster admission suite
# (annotations atlas.test/expected and atlas.test/expected-policy in each manifest).
#
# Scope, stated precisely: policy 10 (signatures and attestations) needs the registry and
# is NOT evaluated here; its cases (b-unsigned, e-tampered) only have to pass policies 20-70.
# The in-cluster suite (tests/acceptance/admission-tests.sh) remains the reference.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
command -v kyverno >/dev/null || { echo "[atlas-policy] ERROR: kyverno CLI not found" >&2; exit 2; }

mapfile -t POLICIES < <(find "$ROOT/infrastructure/kyverno/policies" -name '*.yaml' ! -name '10-*' | sort)
SIG_POLICY=atlas-require-signed-images
failures=0; count=0

for f in "$ROOT"/tests/acceptance/manifests/*.yaml; do
  name=$(basename "$f" .yaml); count=$((count + 1))
  expected=$(grep -m1 'atlas.test/expected:' "$f" | awk '{print $2}')
  exp_policy=$(grep -m1 'atlas.test/expected-policy:' "$f" | awk '{print $2}' | tr -d "'\"")
  out=$(kyverno apply "${POLICIES[@]}" --resource "$f" 2>&1) || true
  # "policy <name> -> resource ... failed:" is one failed policy.
  failed=$(sed -n 's/^policy \([a-z0-9-]*\) -> resource .* failed:.*/\1/p' <<<"$out" | sort -u | paste -sd, -)
  errors=$(sed -n 's/.*error: \([0-9]*\).*/\1/p' <<<"$out" | tail -1)
  [[ "${errors:-0}" == 0 ]] || { echo "FAIL $name: kyverno reported errors"; echo "$out"; failures=$((failures + 1)); continue; }

  if [[ "$exp_policy" == "$SIG_POLICY" || "$expected" == ALLOWED ]]; then
    want=""                       # must pass every offline policy
  else
    want=$exp_policy              # must fail exactly the expected policy
  fi
  if [[ "$failed" == "$want" ]]; then
    printf 'ok   %-20s failed: %s\n' "$name" "${failed:-none}"
  else
    printf 'FAIL %-20s expected failure of: %s, got: %s\n' "$name" "${want:-none}" "${failed:-none}"
    failures=$((failures + 1))
  fi
done

echo "[atlas-policy] $((count - failures))/$count cases as expected (policies 20-70, offline; policy 10 is in-cluster only)"
[[ $failures -eq 0 ]]
