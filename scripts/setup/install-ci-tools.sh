#!/usr/bin/env bash
# ATLAS — install the supply-chain tools a CI runner needs (cosign, syft, grype), at the SAME
# pinned versions and with the SAME checks as the VM (infrastructure/vm/toolchain.lock):
# (ATLAS_CI_TOOLS selects the tools; default "syft grype"; cosign is always installed first)
#   SHA256 of every artifact, then its Sigstore signature against the expected signer.
# No sudo: installs into $1 (default $RUNNER_TEMP/atlas-bin, else ~/.local/bin) and, on
# GitHub Actions, adds it to $GITHUB_PATH.
#   scripts/setup/install-ci-tools.sh [bin-dir]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=../../infrastructure/vm/toolchain.lock
source "$ROOT/infrastructure/vm/toolchain.lock"

BIN="${1:-${RUNNER_TEMP:+$RUNNER_TEMP/atlas-bin}}"; BIN="${BIN:-$HOME/.local/bin}"
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
mkdir -p "$BIN"; export PATH="$BIN:$PATH"

log()  { printf '[atlas-ci-tools] %s\n' "$*"; }
fail() { printf '[atlas-ci-tools] ERROR: %s\n' "$*" >&2; exit 1; }
fetch() { curl -sSfL --proto '=https' --retry 3 --max-time 600 -o "$2" "$1" || fail "download failed: $1"; }
check_sha256() {
  local actual; actual=$(sha256sum "$1" | cut -d' ' -f1)
  [[ "$actual" == "$2" ]] || fail "SHA256 mismatch for $(basename "$1"): expected $2, got $actual"
}
verify_blob() { # identity issuer args...
  local identity=$1 issuer=$2; shift 2
  cosign verify-blob --certificate-identity "$identity" --certificate-oidc-issuer "$issuer" "$@" \
    >/dev/null 2>"$WORK/err" || { cat "$WORK/err" >&2; fail "signature verification failed ($identity)"; }
}

# cosign is the trust root: pinned by SHA256; its own bundle is checked after install (a
# self-check, not independent evidence — same limitation as on the VM).
fetch "$COSIGN_URL" "$WORK/cosign"; check_sha256 "$WORK/cosign" "$COSIGN_SHA256"
install -m 0755 "$WORK/cosign" "$BIN/cosign"
fetch "$COSIGN_URL.sigstore.json" "$WORK/cosign.bundle"
verify_blob "$COSIGN_SIG_IDENTITY" "$COSIGN_SIG_ISSUER" --bundle "$WORK/cosign.bundle" "$WORK/cosign"
log "cosign $COSIGN_VERSION: sha256 OK, signature OK"

# Syft and Grype sign their checksums file; the pinned tarball hash must appear in it.
anchore() { # name version url sha identity
  local name=$1 version=$2 url=$3 sha=$4 identity=$5 base
  base=$(dirname "$url")
  fetch "$url" "$WORK/$name.tgz"; check_sha256 "$WORK/$name.tgz" "$sha"
  fetch "$base/${name}_${version}_checksums.txt" "$WORK/$name.sums"
  fetch "$base/${name}_${version}_checksums.txt.sigstore.json" "$WORK/$name.sums.bundle"
  verify_blob "$identity" "$GITHUB_ACTIONS_ISSUER" --bundle "$WORK/$name.sums.bundle" "$WORK/$name.sums"
  grep -q "^$sha  $(basename "$url")$" "$WORK/$name.sums" || fail "$name: pinned hash not in signed checksums"
  tar -xzf "$WORK/$name.tgz" -C "$WORK" "$name"
  install -m 0755 "$WORK/$name" "$BIN/$name"
  log "$name $version: sha256 OK, signed checksums OK"
}
# The Kyverno CLI tarball carries its own Sigstore bundle.
kyverno_cli() {
  fetch "$KYVERNO_URL" "$WORK/kyverno.tgz"; check_sha256 "$WORK/kyverno.tgz" "$KYVERNO_SHA256"
  fetch "$KYVERNO_URL.sigstore.json" "$WORK/kyverno.bundle"
  verify_blob "$KYVERNO_SIG_IDENTITY" "$GITHUB_ACTIONS_ISSUER" --bundle "$WORK/kyverno.bundle" "$WORK/kyverno.tgz"
  tar -xzf "$WORK/kyverno.tgz" -C "$WORK" kyverno
  install -m 0755 "$WORK/kyverno" "$BIN/kyverno"
  log "kyverno CLI $KYVERNO_VERSION: sha256 OK, signature OK"
}

for tool in ${ATLAS_CI_TOOLS:-syft grype}; do
  case "$tool" in
    syft)    anchore syft  "$SYFT_VERSION"  "$SYFT_URL"  "$SYFT_SHA256"  "$SYFT_SIG_IDENTITY" ;;
    grype)   anchore grype "$GRYPE_VERSION" "$GRYPE_URL" "$GRYPE_SHA256" "$GRYPE_SIG_IDENTITY" ;;
    kyverno) kyverno_cli ;;
    *)       fail "unknown tool: $tool" ;;
  esac
done

[[ -n "${GITHUB_PATH:-}" ]] && echo "$BIN" >> "$GITHUB_PATH"
log "installed into $BIN"
