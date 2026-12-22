# Threat model

Scope: the path from source code to a running Pod, as built in ATLAS (local VM and GitHub Actions CI). The method is STRIDE per element. Each threat names its control, the evidence that the control works, and what remains. Residual risk is stated, not hidden.

## 1. Assets

| Asset | Why it matters |
|---|---|
| Signing key (`~/.atlas-keys/cosign.key`) or CI signing identity | Whoever controls it decides what the cluster runs |
| Image digests in the registry | The thing that runs |
| Signatures and attestations (SBOM, gate verdict, provenance) | The cluster's only reasons to admit an image |
| Admission policies and Kyverno | The enforcement point |
| Source and dependency locks | What gets built |
| Toolchain (Cosign, Syft, Grype, kind, …) | Compromised tools produce wrong evidence |

## 2. Actors

| Actor | Assumed capabilities |
|---|---|
| External attacker | Can publish malicious packages or images publicly, and can attempt typosquatting |
| Attacker with registry write access | Can push and overwrite tags in the registry, but does not hold the signing key |
| Malicious or careless contributor | Can open a pull request and change code, Dockerfiles or workflows |
| Cluster user | Can `kubectl apply` in non-system namespaces |
| Compromised build machine | Can alter what is built and the local provenance (residual risk, §4) |

## 3. Threats and controls

| # | STRIDE | Threat | Control | Evidence it works | Residual risk |
|---|---|---|---|---|---|
| T1 | Spoofing | Image pushed to the registry under the right name by someone who is not the pipeline | Kyverno verifies a signature by the ATLAS key on the exact digest | Scenario B, Scenario E (12/12 admission) | Loss of the private key (T10) |
| T2 | Tampering | Image modified after approval (same tag, new content) | Signature bound to the digest; admission by digest only; `mutateDigest: false` | Scenario E; tag case rejected by `atlas-require-image-digest` | None identified in the lab |
| T3 | Spoofing | Image signed by **another** valid key | Policy trusts one public key; verification is done against the expected key or identity, never "any signature" | `supply-chain.log` cases 5a/5b; Scenario E | — |
| T4 | Tampering | Vulnerable dependency or base image enters the build | Grype gate: Critical and High block; exceptions owned and expiring; signing refused unless PASS for the exact digest | Scenario D: 6 Critical, 17 High → BLOCK, signing refused | Scan is a snapshot: CVEs published after deployment (T13) |
| T5 | Tampering | Malicious base image or dependency substituted upstream | Base images pinned by digest **and** vendor signature checked before build; Python wheels `--require-hashes` | `build-image.sh` output (signature OK); hash-locked `requirements.txt` | A compromise of the vendor's signing workflow itself |
| T6 | Tampering | Compromised toolchain binary (Cosign, Syft, Grype, kind, …) | SHA256 pinned **and** Sigstore/GPG signature checked at install, on the VM and in CI | `ATLAS_ENGINEERING_ENVIRONMENT.md` negative tests; `install-ci-tools.sh` log | Cosign verifies itself (circular). kind ships no signatures (SHA256 only). |
| T7 | Elevation of privilege | Workload escapes to the node (privileged, host namespaces, root, capabilities) | Policies 40, 50, 60; reference workload uses a read-only root filesystem, seccomp RuntimeDefault, drop ALL | Scenarios C and X (privileged, root, SYS_ADMIN, hostNetwork, hostPath): all rejected | Kernel escapes from an unprivileged container. Excluded system namespaces (RBAC must protect them). |
| T8 | Denial of service | A workload starves the node | Requests and limits required (policy 70) | `x-no-resources` rejected | Limits are not quotas: no ResourceQuota per namespace |
| T9 | Denial of service | Kyverno unavailable | `failurePolicy: Fail`: no admission without evaluation (fail closed) | Observed when signatures could not be fetched (Phase 5): rejection, not admission | Availability: single replica in the lab (production: 3 replicas + PDB) |
| T10 | Spoofing / Info. disclosure | Theft of the local signing key | Key outside the repo, directory mode 700, password generated and never printed; CI uses keyless OIDC (no key exists) | `atlas-doctor` checks modes; `.gitignore` excludes keys; a manual secret grep ran before each commit (not automated) | The local key and the build share one VM; no HSM/KMS; no transparency log for local signatures |
| T11 | Repudiation | "Who approved this image, and from which commit?" | Signature tied to the gate verdict attestation; provenance with commit and inputs; `sign.sh` refuses non-SHA and `-dirty` revisions; action log | Reproduction attempt 1: dirty build refused | Local provenance is SLSA Build L1 (self-asserted). CI provenance is SLSA Build L2, verified (`evidence/ci/first-github-run.md`). |
| T12 | Tampering | Malicious pull request alters the pipeline to sign its own code | PR jobs have a read-only token, no signing, no publication; signing only on `main`, in environment `release` | Workflow `permissions:` blocks; zizmor 0 findings | Requires branch protection and environment reviewers on GitHub, not yet configured by the owner |
| T13 | Tampering | New CVE in an image already running | Weekly `rescan` workflow: re-scans the released image with the current database and checks base-image freshness; opens an issue on failure | Old-base image re-scanned on the VM on 2026-12-22 (`evidence/validation/rescan-2026-12-22.md`) | **Detection only.** Admission still trusts the build-time verdict; nothing evicts or blocks the image automatically. |
| T14 | Info. disclosure | Secrets leaking into images, logs or the repository | `.dockerignore` allow-list; `.gitignore` for keys, tfvars and state; no secret in CI (OIDC); app logs never contain headers or bodies | gitleaks on the whole history in CI (every push and pull request, findings redacted); 18 historical findings reviewed, all false positives, allow-listed by content in `.gitleaks.toml`; positive control with a planted key detected (`evidence/validation/ci-hardening-2026-12-22.md`); zizmor | A pull request can edit `.gitleaks.toml` (visible in review; branch protection not yet enabled). Images are not secret-scanned. |
| T15 | Spoofing | Registry or API server impersonated on the network | Registry TLS from a private CA, verified by Docker, containerd, Kyverno and tools; API server and registry bound to 127.0.0.1 | `start-registry.sh` health check over verified TLS | The private CA key sits on the VM |

## 4. What ATLAS does not protect against

- **A compromised build machine.** It can build something different from the source and sign it, because the local key lives on it. This is why CI signing (keyless, provenance generated by the platform) is the target for real use, and why the local provenance claims SLSA Build L1 only.
- **Malicious code that passes every scan.** SBOMs and CVE scans find *known* vulnerabilities. A backdoor without a CVE is out of reach of this pipeline. It is in reach of code review, provenance and dependency pinning, which only reduce it.
- **Cluster administrators.** They can delete the policies. Protecting policy changes needs RBAC, GitOps, and an audit of who changes `policies.kyverno.io` objects.
- **Runtime behaviour.** Nothing monitors what an admitted container does (no Falco or Tetragon).

## 5. Review

Revisit this model when signing moves to CI, when a cluster other than kind is used, and whenever a control changes. Each new control should add a row with its evidence.
