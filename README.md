# ATLAS — a verifiable software supply chain, enforced at admission

ATLAS builds, scans, signs and deploys a containerised service so that **nothing unapproved can run in the cluster**. Kubernetes and Kyverno are the components that refuse it: an unsigned, tampered, vulnerable or non-compliant workload is rejected cryptographically at admission, not merely flagged in a report.

Every claim below links to the raw output of a real run in [`evidence/`](evidence/). Where something is prepared but has not run, it says so. Evidence recorded before the first push cites the original commit identifiers; [COMMIT_MAP.md](evidence/COMMIT_MAP.md) maps them to this history.

## Executive summary

- **What it proves.** In five security scenarios plus seven policy violations (12 admission cases), the Kubernetes API server and Kyverno accept only the image that went through the whole pipeline and reject everything else. The full suite passes from **one command**, and it was reproduced from a **fresh clone with a different signing key**.
- **How.**
  - Dependencies are pinned by hash and base images by signed digest.
  - Syft produces an SBOM, then a Grype scan feeds a vulnerability gate with owned, expiring exceptions.
  - Cosign signs only gate-approved digests and attaches the SBOM, gate-verdict and provenance attestations.
  - Seven fail-closed Kyverno policies verify all of it at admission.
- **What it is not, yet.**
  - The GitHub Actions pipeline runs and signs keyless, with SLSA Build L2 provenance ([first run](evidence/ci/first-github-run.md)), but the cluster does not admit CI-built images yet.
  - The Azure extension is written and tested offline, but has not been applied.
  - Local provenance is SLSA Build L1. See [status and limitations](docs/STATUS_LIMITATIONS_ROADMAP.md).

## The problem

A cluster runs whatever image reference it is given. Between a developer's commit and a running Pod, many things can go wrong:

- a tag can be repointed;
- a registry can be written to by the wrong party;
- a dependency can carry a Critical CVE;
- a manifest can ask for root, `privileged` or the host's network.

Scanning and signing are common, but they only protect anything if the **cluster itself** verifies the evidence for the **exact digest** it is about to run, and refuses when it cannot.

## Architecture

```mermaid
flowchart LR
  src[(Source<br/>hash-locked deps)] --> build[Build<br/>base image signature verified]
  build --> push[Push → digest]
  push --> sbom[Syft SBOM]
  sbom --> scan[Grype scan]
  scan --> gate{Vulnerability gate}
  gate -->|BLOCK| stop([not signed])
  gate -->|PASS| sign[Cosign sign + attest<br/>SBOM · gate verdict · provenance]
  sign --> reg[(Registry, TLS<br/>image + signatures + attestations)]
  apply([kubectl apply]) --> api[API server]
  api --> kyv{Kyverno · 7 policies · fail closed}
  kyv -. verifies signature and attestations .-> reg
  kyv -->|all pass| pod([Pod runs])
  kyv -->|any fails| deny([rejected])
```

More detail: [architecture](docs/architecture/ARCHITECTURE.md) (components, trust boundaries, design decisions) and [threat model](docs/threat-model/THREAT_MODEL.md) (STRIDE: 15 threats, controls, evidence, residual risk).

## Technology stack

| Area | Tools (pinned versions in [`toolchain.lock`](infrastructure/vm/toolchain.lock)) |
|---|---|
| Platform | Ubuntu Server 24.04.5 on VMware Workstation; Docker 29 |
| Application | Python 3.15 / FastAPI on Chainguard Python (signed, pinned by digest) |
| SBOM / scan | Syft 1.57, Grype 0.122 + a custom policy gate (`vuln_gate.py`) |
| Signing / provenance | Cosign 3.1 (OCI 1.1 referrers), SLSA v1 predicate; GitHub artifact attestations in CI |
| Kubernetes | kind 0.33, Kubernetes 1.37, Kyverno 1.20 (CEL `ValidatingPolicy` / `ImageValidatingPolicy`) |
| CI/CD | GitHub Actions (least-privilege, SHA-pinned, OIDC, no stored secrets) |
| IaC (prepared) | OpenTofu 1.13 + azurerm 5.16: ACR + GitHub OIDC federated identity |

## Security workflow

| Stage | Control | Fails when |
|---|---|---|
| Inputs | Tools: SHA256 + signature. Base images: vendor signature. Python: `--require-hashes`. | Any hash or signature mismatch |
| Build | Dockerfile policy (non-root, digest-pinned bases, no `ADD` URLs, …); traceable commit label | Policy violation; uncommitted source (`-dirty`) prevents signing |
| SBOM | Syft, SPDX 2.3 + CycloneDX, generated from the **pushed digest** | — |
| Gate | Critical blocks, never waivable. High blocks unless covered by an exception with an owner, a justification and an expiry ≤ 90 days. | Any unwaived Critical or High finding |
| Sign | Only if the gate verdict is PASS **for this digest**. Signature plus three attestations. | Gate not PASS, wrong digest, no commit SHA |
| Admit | Signature by the trusted key, gate verdict = PASS, provenance present; approved registry; digest only; non-root; no privilege; no host access; resources set | Any one of them |

## Installation

1. **Host and VM**: [host diagnostic](docs/installation/ATLAS_HOST_DIAGNOSTIC.md), [VM installation](docs/installation/ATLAS_VM_INSTALLATION.md), [ISO verification record](infrastructure/iso/ISO_MANIFEST.md). Ubuntu Server 24.04.5, key-only SSH, ufw.
2. **Toolchain**: [engineering environment](docs/installation/ATLAS_ENGINEERING_ENVIRONMENT.md). The installer verifies every download and stops on any mismatch.
3. **Check**: `bin/atlas-doctor`.

## Demonstration

On the VM, from a clone:

```bash
bin/atlas-demo
```

It runs doctor → build → SBOM → scan → sign → verify → Scenario D fixture → registry, cluster, Kyverno and policies → deploy → all test suites. It writes `build/test-report.md` and exits non-zero at the first unmet expectation. A run takes about 4–5 minutes once images are cached.

Each step is also a command (`atlas-build`, `atlas-sbom`, `atlas-scan`, `atlas-sign`, `atlas-verify`, `atlas-deploy`, `atlas-test`, `atlas-cleanup`). See the [demonstration guide](docs/demonstrations/LOCAL_DEMO.md).

## Test scenarios and results

| Scenario | Expected | Actual | Evidence |
|---|---|---|---|
| **A** signed, compliant image | ALLOWED | ALLOWED: 2/2 Ready, `/health` OK in-cluster | [a-reference](evidence/validation/admission/a-reference.apply.txt) |
| **B** unsigned image | REJECTED | REJECTED by `atlas-require-signed-images` | [b-unsigned](evidence/validation/admission/b-unsigned-image.txt) |
| **C** privileged container | REJECTED | REJECTED by `atlas-disallow-privileged` | [c-privileged](evidence/validation/admission/c-privileged.txt) |
| **D** known-vulnerable image (Django 2.2) | BLOCKED | BLOCK: 6 Critical, 17 High; signing refused | [scenario-d](evidence/validation/test-results/scenario-d.log) |
| **E** tampered image signed with another key | REJECTED | REJECTED by `atlas-require-signed-images` | [e-tampered](evidence/validation/admission/e-tampered-image.txt) |
| root, `SYS_ADMIN`, hostNetwork, hostPath, no limits, foreign registry, tag | REJECTED | each by its own policy | [summary](evidence/validation/admission/summary.md) |

Suites:

- unit: 16 application tests and 27 tooling tests;
- supply-chain negative tests: 8/8;
- admission: 12/12;
- static checks (actionlint, zizmor, ShellCheck): 0 findings;
- OpenTofu offline tests: 5/5.

The full plan, per-scenario commands and the reproduction record are in [test plan and results](docs/testing/TEST_PLAN_AND_RESULTS.md).

The runs found real defects, and they were fixed rather than worked around:
- Kyverno could not see Cosign v3 signatures over HTTP, so the registry now serves TLS.
- Kyverno silently pinned tags to digests by default; that mutation is now disabled.
- A signing-key script dirtied fresh clones.
- A test parser was too lenient.
- An OIDC subject validation accepted wildcards.

All are documented where they occurred.

## Documentation

| Topic | Document |
|---|---|
| Architecture, trust boundaries, decisions | [ARCHITECTURE.md](docs/architecture/ARCHITECTURE.md), [ADR-0001](docs/decisions/ADR-0001-base-image.md) |
| Threat model | [THREAT_MODEL.md](docs/threat-model/THREAT_MODEL.md) |
| SBOM, vulnerability policy, signing, provenance | [SUPPLY_CHAIN.md](docs/security/SUPPLY_CHAIN.md) |
| Admission policies | [ADMISSION_POLICIES.md](docs/security/ADMISSION_POLICIES.md) |
| CI/CD | [CI_PIPELINE.md](docs/ci/CI_PIPELINE.md) |
| Azure extension (cost, permissions, cleanup) | [AZURE_EXTENSION.md](docs/cloud/AZURE_EXTENSION.md) |
| Status, limitations, roadmap | [STATUS_LIMITATIONS_ROADMAP.md](docs/STATUS_LIMITATIONS_ROADMAP.md) |
| Case study | [CASE_STUDY.md](docs/CASE_STUDY.md) |
| Security policy | [SECURITY.md](SECURITY.md) |

## Limitations

- **Local signing** uses a key that lives on the build VM, with no transparency log, and its provenance is SLSA Build L1.
- **CI** keyless signing and L2 provenance work and verify, but the admission policy trusts only the local key, so CI-built images are **not admitted** yet.
- **Admission** is a point-in-time check. A weekly workflow re-scans the released image and opens an issue when it no longer passes, but it does not block or evict anything, and there is no runtime detection.
- **Lab scale**: single node, single Kyverno replica (fail closed, so an outage blocks deployments).

Full list: [STATUS_LIMITATIONS_ROADMAP.md](docs/STATUS_LIMITATIONS_ROADMAP.md).

## Roadmap

1. Add the keyless attestor to the admission policy, and protect `main` and the `release` environment.
2. Act on a failed rescan (refuse admission of images whose verdict is stale), not only report it.
3. Dependency review on pull requests (secret scanning and offline policy tests now run in CI).
4. SLSA Build L3 through an isolated reusable workflow.
5. AKS deployment through the prepared OIDC identity, only on explicit decision.
6. Runtime detection.

## Repository layout

```
application/        demo API, Dockerfile, hash-locked dependencies
bin/                atlas-* commands (atlas-demo runs everything)
scripts/            setup, build, security, deploy; lib/ shared helpers
infrastructure/     vm (toolchain lock), iso, kind, kyverno (values + policies), kubernetes, opentofu
supply-chain/       public signing key, vulnerability policy
tests/              security tooling tests, supply-chain negative tests, admission acceptance tests
.github/            workflow, Dependabot
docs/               see the table above
evidence/           raw outputs of real runs
```

## License

[MIT](LICENSE). Third-party components (base images, tools, Python packages) keep their own licenses; the SBOMs in `evidence/sbom/` list them for the application image.
