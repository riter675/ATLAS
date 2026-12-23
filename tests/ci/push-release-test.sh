#!/usr/bin/env bash
# ATLAS — tests of scripts/ci/push-release.sh against a fake docker CLI (no registry, no network).
#   tests/ci/push-release-test.sh
# The fake fails the first PUSH_FAILS pushes and INSPECT_FAILS reads with GHCR's "unknown blob",
# and answers the first STALE_READS reads with the digest of a previous image.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/bin"
NEW="sha256:$(printf 'a%.0s' {1..64})"; OLD="sha256:$(printf 'b%.0s' {1..64})"
export NEW OLD TMP

cat > "$TMP/bin/docker" <<'FAKE'
#!/usr/bin/env bash
count() { local n; n=$(($(cat "$TMP/$1" 2>/dev/null || echo 0) + 1)); echo "$n" > "$TMP/$1"; echo "$n"; }
case "$1" in
  push)
    n=$(count push)
    if ((n <= PUSH_FAILS)); then echo "unknown blob" >&2; exit 1; fi
    if [[ -n "${NO_DIGEST:-}" ]]; then echo "done"; else echo "tag: digest: $NEW size: 1234"; fi ;;
  buildx)
    n=$(count inspect)
    if ((n <= INSPECT_FAILS)); then echo "ERROR: unknown blob" >&2; exit 1; fi
    if ((n <= INSPECT_FAILS + STALE_READS)); then echo "\"$OLD\""; else echo "\"$NEW\""; fi ;;
  *) exit 64 ;;
esac
FAKE
chmod +x "$TMP/bin/docker"

bad=0; total=0
# check <name> <expected rc> <expected push calls> <expected inspect calls> [VAR=value...]
check() {
  local name=$1 want="$2/$3/$4" rc=0 out got; shift 4
  rm -f "$TMP/push" "$TMP/inspect"; total=$((total + 1))
  out=$(env PATH="$TMP/bin:$PATH" PUSH_FAILS=0 INSPECT_FAILS=0 STALE_READS=0 ATLAS_PUSH_DELAY=0 "$@" \
          bash "$ROOT/scripts/ci/push-release.sh" registry.test/app:1 2>"$TMP/err") || rc=$?
  got="$rc/$(cat "$TMP/push" 2>/dev/null || echo 0)/$(cat "$TMP/inspect" 2>/dev/null || echo 0)"
  # stdout is the digest alone on success, and empty on failure
  if [[ "$got" == "$want" ]] && { [[ $rc == 0 && "$out" == "$NEW" ]] || [[ $rc != 0 && -z "$out" ]]; }; then
    echo "PASS  $name"
  else
    echo "FAIL  $name: rc/pushes/reads $got, expected $want; stdout '$out'"; sed 's/^/      /' "$TMP/err"; bad=$((bad + 1))
  fi
}

check "clean push"                                   0 1 1
check "push recovers after two failures"             0 3 1 PUSH_FAILS=2
check "read-back recovers after two failures"        0 1 3 INSPECT_FAILS=2
check "stale digest is not accepted, then recovers"  0 1 2 STALE_READS=1
check "push keeps failing"                           1 4 0 PUSH_FAILS=99
check "read-back keeps failing"                      1 1 4 INSPECT_FAILS=99
check "registry keeps answering another digest"      1 1 4 STALE_READS=99
check "push announces no digest"                     1 4 0 NO_DIGEST=1

echo "push-release: $((total - bad))/$total"
((bad == 0))
