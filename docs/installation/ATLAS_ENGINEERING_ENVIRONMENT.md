# ATLAS — Engineering Environment (Phase 2)

> **Status (2026-12-08):** complete on `atlas-node-01`. All results below were observed on the VM.

## 1. How to reproduce

From the repository root on the Windows host (Git Bash):

```bash
VM=atlasadmin@192.168.173.130
SSH="ssh -i ~/.ssh/atlas_ed25519 -o IdentitiesOnly=yes"
cat infrastructure/vm/toolchain.lock scripts/setup/install-toolchain.sh | $SSH $VM 'bash -s'
$SSH $VM 'bash -s' < scripts/setup/configure-firewall.sh
```

Both scripts are idempotent. A second run of the installer reported `already installed` for all 8 binaries, and the firewall script reported "Docker daemon defaults already applied".

## 2. Supply-chain controls on the toolchain itself

ATLAS is about not trusting unverified artifacts, so the toolchain is installed under the same rule.

- `infrastructure/vm/toolchain.lock` pins every tool by **version and SHA256**. The hashes were copied from each project's official checksum file on 2026-12-08.
- `scripts/setup/install-toolchain.sh` **fails closed** on any hash or signature mismatch.

| Tool | Version | Source | Integrity | Authenticity (signer verified) |
|---|---|---|---|---|
| Docker Engine | 29.10.1 (Compose 5.8.1, Buildx v0.39.1) | `download.docker.com` apt repo | apt (signed repo metadata) | Docker apt key, fingerprint pinned: `9DC8 5822 9FC7 DD38 854A E2D8 8D81 803C 0EBF CD88` ✅ |
| cosign | v3.1.6 | GitHub release | pinned SHA256 ✅ | Sigstore bundle, `keyless@projectsigstore.iam.gserviceaccount.com` / `accounts.google.com` ✅ (see limitation 1) |
| kubectl | v1.37.3 | `dl.k8s.io` | pinned SHA256 ✅ | Sigstore `.sig`/`.cert`, `krel-staging@k8s-releng-prod.iam.gserviceaccount.com` ✅ |
| kind | v0.33.0 | GitHub release | pinned SHA256 ✅ | none published by the project (limitation 2) |
| Helm | v4.3.3 | `get.helm.sh` | pinned SHA256 ✅ | GPG `.asc` against the Helm `KEYS` file at tag v4.3.3; signing key `BF888333D96A1C18E2682AAED79D67C9EC016739` ✅ |
| Syft | 1.57.2 | GitHub release | pinned SHA256 ✅, and present in the signed `checksums.txt` | Sigstore bundle, `anchore/syft/.github/workflows/release.yaml@refs/heads/main` ✅ |
| Grype | 0.122.1 | GitHub release | pinned SHA256 ✅, and present in the signed `checksums.txt` | Sigstore bundle, `anchore/grype/.github/workflows/release.yaml@refs/heads/main` ✅ |
| Kyverno CLI | v1.20.0 | GitHub release | pinned SHA256 ✅ | Sigstore bundle, `kyverno/kyverno/.github/workflows/release-publish.yaml@refs/tags/v1.20.0` ✅ |
| OpenTofu | v1.13.11 | GitHub release | pinned SHA256 ✅, and present in the signed `SHA256SUMS` | Sigstore `.sig`/`.pem`, `opentofu/opentofu/.github/workflows/release.yml@refs/heads/v1.13` ✅ |
| Python | 3.12.3 (+ venv, pip) | Ubuntu archive | apt | Ubuntu archive key |
| Git, jq, curl, gnupg, unzip | Ubuntu 24.04 packages (Git 2.43.0) | Ubuntu archive | apt | Ubuntu archive key |

For every keyless signature, the OIDC issuer is checked as well as the identity: `https://token.actions.githubusercontent.com` for the GitHub Actions identities, `https://accounts.google.com` for the Google service accounts.

### Negative tests (the verification really rejects bad input)

Run on the VM against the real `kubectl` v1.37.3 artifacts:

| Test | Expected | Actual |
|---|---|---|
| A. Correct identity and issuer | accepted | `Verified OK`, exit 0 ✅ |
| B. Expected identity set to `attacker@example.com` | rejected | `none of the expected identities matched ... got subjects [krel-staging@...]`, exit 1 ✅ |
| C. Binary tampered (1 byte appended): SHA256 | mismatch | mismatch, so the installer would stop before signature checks ✅ |
| C. Binary tampered: signature | rejected | Rekor: `invalid signature when validating ASN.1 encoded signature`, exit 1 ✅ |

### Known limitations

1. **cosign is the trust root.** It is pinned by SHA256 only. Its own Sigstore bundle is verified *by the cosign binary just installed*, which is a consistency check, not independent proof. An independent check would use a second, previously trusted verifier (for example a distro-packaged cosign, or `sigstore-python`). This is planned, not done.
2. **kind publishes no release signatures.** Integrity is only as strong as the pinned SHA256 taken from the same GitHub release page.
3. **Pinned hashes were copied once from the official checksum files over HTTPS.** They protect against later tampering or a substituted mirror, not against a compromise of the release that existed on 2026-12-08.
4. **The Helm `KEYS` file comes from the same GitHub repository.** It is authenticated by HTTPS and GitHub, not by an independent web of trust.

## 3. Docker daemon and host firewall (`scripts/setup/configure-firewall.sh`)

**Docker** (`/etc/docker/daemon.json`):

```json
{ "ip": "127.0.0.1", "log-driver": "json-file", "log-opts": { "max-size": "10m", "max-file": "3" }, "live-restore": true }
```

- `"ip": "127.0.0.1"`: a published port binds to the loopback interface unless an address is explicitly requested. This matters because Docker inserts its own `FORWARD` rules (`DOCKER-USER`, `DOCKER-FORWARD`) **ahead of ufw**, so a port published on `0.0.0.0` would bypass the firewall.
- Log rotation prevents a noisy container from filling the disk. `live-restore` keeps containers running across daemon restarts.

**ufw**: default deny incoming, allow outgoing, deny routed. Single inbound rule:

```
22/tcp   LIMIT IN   192.168.173.0/24   # ATLAS: SSH from host (NAT subnet)
```

The script refuses to apply the rule if the current SSH client is outside the allowed range (lockout guard).

**Access model note:** `atlasadmin` is in the `docker` group. Docker group membership is root-equivalent. This adds no privilege here, because the account already holds sudo (see `ATLAS_VM_INSTALLATION.md` §5.3).

## 4. Smoke tests (observed)

| # | Test | Result |
|---|---|---|
| 1 | `docker run hello-world` | `Hello from Docker!` ✅ |
| 2 | Container egress with ufw active (`deny routed`) | `wget` to `dl-cdn.alpinelinux.org` → `egress-OK` ✅ |
| 3 | `docker run -p 18080:80 nginx:alpine` | port mapping `80/tcp -> 127.0.0.1:18080`; local `curl` → HTTP 200 ✅ |
| 4 | `kind create cluster --name atlas-smoke` | node `Ready`, server `v1.37.0`, containerd 2.3.4, API server on `127.0.0.1:35169` ✅; cluster deleted afterwards |
| 5 | New SSH session after ufw was enabled | `SSH-OK` ✅ |

Test 4 took 6 min 18 s, most of it pulling the `kindest/node` image over the host's ~1.5 MB/s link. The image stays cached for Phase 5.

**Version skew:** kubectl v1.37.3 against the kind node at v1.37.0 is the same minor version, so it is supported.

These smoke-test images were removed afterwards: `hello-world`, `alpine:3`, `nginx:alpine`.
