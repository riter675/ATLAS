# Status, known limitations and roadmap

Four statuses, used consistently across the repository:

- **Tested**: implemented and exercised end to end, with evidence in `evidence/`.
- **Implemented**: code exists and was checked statically or partially, but has not run in its real environment.
- **Partial**: works, with a stated gap.
- **Planned**: designed or described, not built.

## 1. Feature status

| Capability | Status | Evidence or reason |
|---|---|---|
| VM provisioning (Ubuntu 24.04.5, verified ISO, hardening) | **Tested** | `docs/installation/`; installer steps are manual by nature |
| Pinned and signature-verified toolchain | **Tested** | `ATLAS_ENGINEERING_ENVIRONMENT.md`, including negative tests |
| Demo application, hardened image (non-root, read-only, no shell) | **Tested** | 16 unit tests; ADR-0001 |
| SBOM (SPDX + CycloneDX) per digest | **Tested** | `evidence/sbom/`, `evidence/validation/` |
| Vulnerability gate with expiring, owned exceptions | **Tested** | 27 tooling tests; Scenario D |
| Local signing + attestations (SBOM, gate, provenance) | **Tested** | `evidence/signatures/`, supply-chain suite 8/8 |
| Local provenance | **Partial**: SLSA Build L1 only | Self-asserted by the build machine |
| Registry over TLS (private CA) | **Tested** | Phase 5 rework, every suite since |
| Kyverno admission: 7 policies, fail closed | **Tested** | 12/12 cases on every run (Phase 5 reference run, Phase 7 demo, main and fresh-clone runs) |
| One-command demo, `atlas-*` commands | **Tested** | `bin/atlas-demo` runs, `evidence/validation/` |
| Reproduction from a fresh clone with another signing key | **Tested** | `evidence/reproduction/` (attempt 1 failed and was fixed; attempt 2 passed) |
| GitHub Actions pipeline (keyless signing, GitHub provenance) | **Tested** on `main` and on pull requests (the gate blocked two Dependabot PRs on 2026-12-22, as designed) | Run 47965853034 and independent re-verification: `evidence/ci/first-github-run.md` |
| SLSA Build L2 for CI-built images | **Tested** | GitHub artifact attestation (L2 per GitHub's documentation), verified with Cosign outside GitHub: `evidence/ci/first-github-run.md` |
| Azure extension (ACR + OIDC identity) | **Implemented**: never applied | `tofu validate` and 5/5 offline tests; no subscription used |
| Kyverno attestor for CI (keyless) images | **Planned** | `CI_PIPELINE.md` §7; CI images are signed and verifiable, but the cluster does not admit them yet |
| Branch protection and `release` environment reviewers | **Planned** (GitHub settings, owner) | Threat T12 |
| SLSA Build L3 (isolated reusable workflow) | **Planned** | — |
| Base-image freshness check | **Tested** locally | `update-base-images.sh`: stale pins found and refreshed on 2026-12-22 (signatures verified) |
| Weekly rescan of the released image | **Implemented**: script path tested on the VM, workflow not yet run on GitHub | Threat T13 (detection only); `evidence/validation/rescan-2026-12-22.md` |
| Secret scanning in CI (gitleaks, whole history) | **Tested** locally; wired into CI, not yet run on GitHub | Threat T14; `evidence/validation/ci-hardening-2026-12-22.md` |
| Offline admission-policy tests in CI (`kyverno apply`, policies 20-70) | **Tested** locally (11/11; a weakened policy is caught); not yet run on GitHub | `tests/policy/policy-offline.sh` |
| Runtime detection (Falco or Tetragon) | **Planned** | Threat model §4 |

## 2. Known limitations

**Signing and provenance**

- The local demo key lives on the build VM, with no HSM or KMS and no transparency log. A compromised VM can sign anything.
- Local provenance is SLSA Build L1 only.
- CI signing removes these two limits for CI-built images (keyless, transparency log, SLSA Build L2). The cluster does not admit those images yet (roadmap item 1).

**Scanning**

- The scan is a snapshot of one vulnerability-database date. Nothing re-evaluates images that are already running.

**Admission**

- The API server reports only the first denying webhook. The tests therefore break one control per manifest.
- System namespaces are excluded from the policies, and RBAC must protect them.
- Kyverno runs as single replicas. It fails closed, so an outage blocks deployments.
- The Kyverno controllers trust only the ATLAS registry CA, which is intended.

**Reproduction scope**

- The VM installation was not replayed: it has manual installer steps and an owner-only password.
- The registry and its CA were reused during the reproduction run.

**Platform**

- There is one VM and one kind cluster: no high availability, no multi-node network policy tests.
- Pod Security Admission is in `warn`/`audit` mode only, so that Kyverno stays the single, observable enforcement point.

**Lab hygiene**

- The demo key and the VM SSH key have no passphrase, for the sake of automation. Both are scoped to this lab VM.

## 3. Roadmap

In order of value to the project's question ("can anything unapproved reach the cluster?"):

1. **Admit CI-built images.** The pipeline has run on GitHub and its L2 provenance is verified (`evidence/ci/first-github-run.md`). Next: add a keyless attestor (workflow identity) and GHCR to the Kyverno policies, and protect `main` and the `release` environment on GitHub.
2. **Act on rescans.** The weekly `rescan` workflow detects a released image that no longer passes and stale base-image pins. Next: give the gate attestation a validity period, so that admission refuses a verdict older than N days.
3. **Dependency review** on pull requests (secret scanning is in place).
4. **Reusable, isolated build workflow** to reach SLSA Build L3.
5. **Offline test of policy 10** (signatures): policies 20-70 are tested without a cluster in CI; policy 10 still needs the registry and is tested in-cluster only.
6. **AKS deployment** through the prepared Azure identity: costed, and only on the owner's explicit decision.
7. **Runtime detection** (Falco or Tetragon) to cover what admission cannot see.
