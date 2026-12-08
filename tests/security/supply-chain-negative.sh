#!/usr/bin/env bash
# ATLAS — supply-chain negative tests (signature and approval gates), run on the VM.
#   tests/security/supply-chain-negative.sh SIGNED_APP_REF UNSIGNED_VULNERABLE_REF
# Each case states its expectation; the script exits 1 if any actual result differs.
set -uo pipefail
ATLAS_TOOL=atlas-negative
# shellcheck source=../../scripts/lib/common.sh
source "$(dirname "$0")/../../scripts/lib/common.sh"

SIGNED="$1"; VULN="$2"
SCRIPTS="$ATLAS_ROOT/scripts/security"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
failures=0

expect() { # name expected(PASS|FAIL) command...
  local name=$1 expected=$2; shift 2
  local out rc actual
  out=$("$@" 2>&1); rc=$?
  actual=$([[ $rc -eq 0 ]] && echo PASS || echo FAIL)
  if [[ "$actual" == "$expected" ]]; then verdict="OK  "; else verdict="BAD "; failures=$((failures+1)); fi
  printf '%s %-62s expected=%s actual=%s (exit %d)\n' "$verdict" "$name" "$expected" "$actual" "$rc"
  echo "$out" | grep -E 'PASS|FAIL|ERROR|refusing|error' | head -3 | sed 's/^/        | /'
}

echo "== 1. approved and signed image verifies"
expect "verify signed app image (ATLAS key)" PASS bash "$SCRIPTS/verify.sh" "$SIGNED"

echo "== 2. unsigned image is rejected"
expect "verify unsigned image" FAIL bash "$SCRIPTS/verify.sh" "$VULN"

echo "== 3. blocked image cannot be signed"
expect "sign.sh on image whose gate verdict is BLOCK" FAIL bash "$SCRIPTS/sign.sh" "$VULN"

echo "== 4. tampered image: same tag, different content"
repo=${SIGNED%@*}
tag="$repo:tamper-test"
# Rebuild the app with one extra file. Content changes, so the digest changes; nothing else differs.
mkdir -p "$TMP/ctx" && cp -R "$ATLAS_ROOT/application/." "$TMP/ctx/"
echo 'TAMPERED = True' >> "$TMP/ctx/app/__init__.py"
docker build -q -t "$tag" "$TMP/ctx" >/dev/null
docker push -q "$tag" >/dev/null
TAMPERED=$(resolve_digest "$tag")
state_set tampered.ref "$TAMPERED"   # reused by the Scenario E admission test
echo "        | signed   digest ${SIGNED##*@}"
echo "        | tampered digest ${TAMPERED##*@}"
expect "verify tampered image (new digest, no ATLAS signature)" FAIL bash "$SCRIPTS/verify.sh" "$TAMPERED"
expect "original signed digest still verifies" PASS bash "$SCRIPTS/verify.sh" "$SIGNED"

echo "== 5. image signed by an untrusted key"
( cd "$TMP" && COSIGN_PASSWORD=attacker cosign generate-key-pair >/dev/null 2>&1 )
COSIGN_PASSWORD=attacker cosign sign --yes --key "$TMP/cosign.key" \
  --signing-config "$ATLAS_KEY_DIR/signing-config.json" "$TAMPERED" >/dev/null 2>&1
expect "tampered image signed by attacker key: verify with attacker key" PASS \
  cosign verify --key "$TMP/cosign.pub" --insecure-ignore-tlog=true "$TAMPERED"
expect "tampered image signed by attacker key: verify with ATLAS key" FAIL bash "$SCRIPTS/verify.sh" "$TAMPERED"

echo "== 6. digest reference is mandatory"
expect "verify by mutable tag is refused" FAIL bash "$SCRIPTS/verify.sh" "$tag"

echo
[[ $failures -eq 0 ]] && echo "ALL NEGATIVE/POSITIVE EXPECTATIONS MET" || echo "$failures EXPECTATION(S) NOT MET"
exit $(( failures > 0 ))
