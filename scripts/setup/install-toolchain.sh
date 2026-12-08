#!/usr/bin/env bash
# ATLAS — install the engineering toolchain on atlas-node-01 (Ubuntu 24.04, amd64).
#
# Usage (from the repository root on the host):
#   cat infrastructure/vm/toolchain.lock scripts/setup/install-toolchain.sh | ssh atlasadmin@<vm-ip> 'bash -s'
#
# Trust model:
#   1. Every downloaded artifact must match the SHA256 pinned in toolchain.lock (fail closed).
#   2. When the project signs its releases, the signature is verified too:
#        - cosign keyless (Sigstore) against the expected signer identity and OIDC issuer;
#        - GPG for Helm;
#        - a signed apt repository for Docker, whose key fingerprint is pinned.
#   3. cosign itself is the trust root for step 2. It is pinned by SHA256 only; its own
#      Sigstore bundle is checked afterwards, but that self-check is not independent evidence.
# Idempotent: a tool is skipped when the installed artifact's recorded SHA256 matches the lock.
set -euo pipefail

: "${COSIGN_SHA256:?toolchain.lock must be sourced/prepended before this script}"

STATE_DIR=/usr/local/lib/atlas-toolchain
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

log()  { printf '[atlas-toolchain] %s\n' "$*"; }
fail() { printf '[atlas-toolchain] ERROR: %s\n' "$*" >&2; exit 1; }

sudo -n true 2>/dev/null || fail "non-interactive sudo is required."
[[ "$(uname -m)" == "x86_64" ]] || fail "only x86_64 is supported."
sudo install -d -m 0755 "$STATE_DIR"

fetch() { # url dest
  curl -sSfL --retry 3 --max-time 600 -o "$2" "$1" || fail "download failed: $1"
}
check_sha256() { # file expected
  local actual; actual=$(sha256sum "$1" | cut -d' ' -f1)
  [[ "$actual" == "$2" ]] || fail "SHA256 mismatch for $(basename "$1"): expected $2, got $actual"
  log "  sha256 OK  $(basename "$1")"
}
is_current() { # name sha
  [[ "$(cat "$STATE_DIR/$1.sha256" 2>/dev/null)" == "$2" ]] && command -v "$1" >/dev/null
}
mark() { echo "$2" | sudo tee "$STATE_DIR/$1.sha256" >/dev/null; }
cosign_blob() { # cosign verify-blob with identity + issuer; extra args passed through
  local identity=$1 issuer=$2; shift 2
  cosign verify-blob --certificate-identity "$identity" --certificate-oidc-issuer "$issuer" "$@" >/dev/null 2>"$WORK/cosign.err" \
    || { cat "$WORK/cosign.err" >&2; fail "signature verification failed (identity $identity)"; }
  log "  signature OK  signer=$identity"
}

# ---------------------------------------------------------------------------------------
log "Base packages"
export DEBIAN_FRONTEND=noninteractive
sudo -E apt-get update -q >/dev/null
sudo -E apt-get install -y -q ca-certificates curl gnupg git jq unzip python3 python3-venv python3-pip >/dev/null

# ---------------------------------------------------------------------------------------
log "Docker Engine (official apt repository)"
if [[ ! -f /etc/apt/keyrings/docker.asc ]]; then
  fetch "$DOCKER_APT_URL/gpg" "$WORK/docker.asc"
  fpr=$(gpg --show-keys --with-colons "$WORK/docker.asc" | awk -F: '/^fpr:/{print $10; exit}')
  [[ "$fpr" == "$DOCKER_GPG_FPR" ]] || fail "Docker apt key fingerprint $fpr does not match pinned $DOCKER_GPG_FPR"
  log "  apt key fingerprint OK  $fpr"
  sudo install -d -m 0755 /etc/apt/keyrings
  sudo install -m 0644 "$WORK/docker.asc" /etc/apt/keyrings/docker.asc
fi
codename=$(. /etc/os-release && echo "$VERSION_CODENAME")
echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] $DOCKER_APT_URL $codename stable" \
  | sudo tee /etc/apt/sources.list.d/docker.list >/dev/null
sudo -E apt-get update -q >/dev/null
sudo -E apt-get install -y -q docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin >/dev/null
sudo systemctl enable --now docker >/dev/null
# docker group membership is root-equivalent; accepted here because the admin user
# already holds sudo (see docs/installation/ATLAS_VM_INSTALLATION.md, access model).
grep -qw docker <<<"$(id -nG "$(id -un)")" || sudo usermod -aG docker "$(id -un)"

# ---------------------------------------------------------------------------------------
log "cosign $COSIGN_VERSION"
if ! is_current cosign "$COSIGN_SHA256"; then
  fetch "$COSIGN_URL" "$WORK/cosign"
  check_sha256 "$WORK/cosign" "$COSIGN_SHA256"
  sudo install -m 0755 "$WORK/cosign" /usr/local/bin/cosign
  fetch "$COSIGN_URL.sigstore.json" "$WORK/cosign.bundle"
  cosign_blob "$COSIGN_SIG_IDENTITY" "$COSIGN_SIG_ISSUER" --bundle "$WORK/cosign.bundle" "$WORK/cosign"
  mark cosign "$COSIGN_SHA256"
else log "  already installed"; fi

# ---------------------------------------------------------------------------------------
log "kubectl $KUBECTL_VERSION"
if ! is_current kubectl "$KUBECTL_SHA256"; then
  fetch "$KUBECTL_URL" "$WORK/kubectl"
  check_sha256 "$WORK/kubectl" "$KUBECTL_SHA256"
  fetch "$KUBECTL_URL.sig" "$WORK/kubectl.sig"
  fetch "$KUBECTL_URL.cert" "$WORK/kubectl.cert"
  cosign_blob "$KUBECTL_SIG_IDENTITY" "$KUBECTL_SIG_ISSUER" \
    --signature "$WORK/kubectl.sig" --certificate "$WORK/kubectl.cert" "$WORK/kubectl"
  sudo install -m 0755 "$WORK/kubectl" /usr/local/bin/kubectl
  mark kubectl "$KUBECTL_SHA256"
else log "  already installed"; fi

# ---------------------------------------------------------------------------------------
log "kind $KIND_VERSION (SHA256 only: kind publishes no release signatures)"
if ! is_current kind "$KIND_SHA256"; then
  fetch "$KIND_URL" "$WORK/kind"
  check_sha256 "$WORK/kind" "$KIND_SHA256"
  sudo install -m 0755 "$WORK/kind" /usr/local/bin/kind
  mark kind "$KIND_SHA256"
else log "  already installed"; fi

# ---------------------------------------------------------------------------------------
log "Helm $HELM_VERSION"
if ! is_current helm "$HELM_SHA256"; then
  fetch "$HELM_URL" "$WORK/helm.tgz"
  check_sha256 "$WORK/helm.tgz" "$HELM_SHA256"
  fetch "$HELM_ASC_URL" "$WORK/helm.tgz.asc"
  fetch "$HELM_KEYS_URL" "$WORK/helm.KEYS"
  export GNUPGHOME="$WORK/gnupg"; install -d -m 0700 "$GNUPGHOME"
  gpg --batch --quiet --import "$WORK/helm.KEYS" 2>/dev/null
  gpg --batch --status-fd 1 --verify "$WORK/helm.tgz.asc" "$WORK/helm.tgz" 2>/dev/null > "$WORK/helm.gpg" \
    && grep -q '^\[GNUPG:\] VALIDSIG' "$WORK/helm.gpg" || fail "Helm GPG signature verification failed"
  log "  gpg signature OK  key=$(awk '/VALIDSIG/{print $3; exit}' "$WORK/helm.gpg")"
  unset GNUPGHOME
  tar -xzf "$WORK/helm.tgz" -C "$WORK" linux-amd64/helm
  sudo install -m 0755 "$WORK/linux-amd64/helm" /usr/local/bin/helm
  mark helm "$HELM_SHA256"
else log "  already installed"; fi

# ---------------------------------------------------------------------------------------
# Syft and Grype sign their checksums file; the pinned tarball hash must also appear in it.
install_anchore() { # name version url sha identity
  local name=$1 version=$2 url=$3 sha=$4 identity=$5 base
  log "$name $version"
  if is_current "$name" "$sha"; then log "  already installed"; return; fi
  base=$(dirname "$url")
  fetch "$url" "$WORK/$name.tgz"
  check_sha256 "$WORK/$name.tgz" "$sha"
  fetch "$base/${name}_${version}_checksums.txt" "$WORK/$name.sums"
  fetch "$base/${name}_${version}_checksums.txt.sigstore.json" "$WORK/$name.sums.bundle"
  cosign_blob "$identity" "$GITHUB_ACTIONS_ISSUER" --bundle "$WORK/$name.sums.bundle" "$WORK/$name.sums"
  grep -q "^$sha  $(basename "$url")$" "$WORK/$name.sums" || fail "$name: pinned hash not present in signed checksums"
  log "  pinned hash present in signed checksums"
  tar -xzf "$WORK/$name.tgz" -C "$WORK" "$name"
  sudo install -m 0755 "$WORK/$name" "/usr/local/bin/$name"
  mark "$name" "$sha"
}
install_anchore syft  "$SYFT_VERSION"  "$SYFT_URL"  "$SYFT_SHA256"  "$SYFT_SIG_IDENTITY"
install_anchore grype "$GRYPE_VERSION" "$GRYPE_URL" "$GRYPE_SHA256" "$GRYPE_SIG_IDENTITY"

# ---------------------------------------------------------------------------------------
log "Kyverno CLI $KYVERNO_VERSION"
if ! is_current kyverno "$KYVERNO_SHA256"; then
  fetch "$KYVERNO_URL" "$WORK/kyverno.tgz"
  check_sha256 "$WORK/kyverno.tgz" "$KYVERNO_SHA256"
  fetch "$KYVERNO_URL.sigstore.json" "$WORK/kyverno.bundle"
  cosign_blob "$KYVERNO_SIG_IDENTITY" "$GITHUB_ACTIONS_ISSUER" --bundle "$WORK/kyverno.bundle" "$WORK/kyverno.tgz"
  tar -xzf "$WORK/kyverno.tgz" -C "$WORK" kyverno
  sudo install -m 0755 "$WORK/kyverno" /usr/local/bin/kyverno
  mark kyverno "$KYVERNO_SHA256"
else log "  already installed"; fi

# ---------------------------------------------------------------------------------------
log "OpenTofu $TOFU_VERSION"
if ! is_current tofu "$TOFU_SHA256"; then
  base=$(dirname "$TOFU_URL")
  fetch "$TOFU_URL" "$WORK/tofu.tgz"
  check_sha256 "$WORK/tofu.tgz" "$TOFU_SHA256"
  for ext in "" .sig .pem; do fetch "$base/tofu_${TOFU_VERSION}_SHA256SUMS$ext" "$WORK/tofu.sums$ext"; done
  cosign_blob "$TOFU_SIG_IDENTITY" "$GITHUB_ACTIONS_ISSUER" \
    --signature "$WORK/tofu.sums.sig" --certificate "$WORK/tofu.sums.pem" "$WORK/tofu.sums"
  grep -q "^$TOFU_SHA256  $(basename "$TOFU_URL")$" "$WORK/tofu.sums" || fail "tofu: pinned hash not present in signed SHA256SUMS"
  log "  pinned hash present in signed SHA256SUMS"
  tar -xzf "$WORK/tofu.tgz" -C "$WORK" tofu
  sudo install -m 0755 "$WORK/tofu" /usr/local/bin/tofu
  mark tofu "$TOFU_SHA256"
else log "  already installed"; fi

# ---------------------------------------------------------------------------------------
log "Installed versions"
{
  echo "docker:   $(sudo docker version --format '{{.Server.Version}}')"
  echo "compose:  $(docker compose version --short)"
  echo "buildx:   $(docker buildx version | awk '{print $2}')"
  echo "cosign:   $(cosign version 2>&1 | awk '/^GitVersion/{print $2}')"
  echo "kubectl:  $(kubectl version --client -o json | jq -r .clientVersion.gitVersion)"
  echo "kind:     $(kind version)"
  echo "helm:     $(helm version --short)"
  echo "syft:     $(syft version | awk '/^Version/{print $2}')"
  echo "grype:    $(grype version | awk '/^Version/{print $2}')"
  echo "kyverno:  $(kyverno version 2>/dev/null | awk '/^Version/{print $2}')"
  echo "tofu:     $(tofu version | head -1)"
  echo "python:   $(python3 --version)"
  echo "git:      $(git --version)"
} | sed 's/^/  /'
log "Done."
