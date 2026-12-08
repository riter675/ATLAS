# ATLAS architecture

## 1. Purpose and the one rule

ATLAS answers one question: **can software reach a Kubernetes cluster without passing the supply-chain controls?** The design rule that follows: each control produces evidence bound to an **immutable image digest**, and the cluster admits a workload only if it can verify that evidence itself, at admission time, cryptographically. No control trusts the output of a previous step simply because the step ran.

## 2. End-to-end flow

```mermaid
flowchart LR
  dev([Developer]) -->|commit| src[(Git repository)]
  subgraph BUILD["Build and approval (VM: bin/atlas-*  ·  CI: supply-chain.yml)"]
    direction TB
    b1[Build<br/>base image signatures verified,<br/>hash-locked dependencies] --> b2[Push to registry<br/>→ digest sha256:…]
    b2 --> b3[Syft SBOM<br/>SPDX + CycloneDX]
    b3 --> b4[Grype scan]
    b4 --> b5{Vulnerability gate<br/>policy.toml}
    b5 -->|BLOCK| stop([No signature:<br/>pipeline fails])
    b5 -->|PASS| b6[Cosign signature<br/>+ attestations: SBOM, gate verdict, provenance]
  end
  src --> b1
  b6 --> reg[(OCI registry<br/>image + signatures + attestations<br/>as OCI 1.1 referrers)]
  subgraph CLUSTER["kind cluster"]
    api[API server] -->|admission webhook| kyv{Kyverno<br/>7 policies, fail closed}
    kyv -->|all pass| run([Pod runs])
    kyv -->|any fails| deny([Request rejected])
  end
  user([kubectl apply]) --> api
  kyv -.->|fetch and verify<br/>signature + attestations| reg
```

## 3. Components

| Layer | Component | Version / pin | Role | Detail |
|---|---|---|---|---|
| Host | Windows 11 + VMware Workstation 26 | — | runs one Ubuntu VM on a NAT network | `docs/installation/ATLAS_HOST_DIAGNOSTIC.md` |
| Node | Ubuntu Server 24.04.5, `atlas-node-01` | ISO checked against the GPG-signed SHA256SUMS | key-only SSH, ufw, unattended security updates | `docs/installation/ATLAS_VM_INSTALLATION.md` |
| Toolchain | Docker, Cosign, Syft, Grype, kubectl, kind, Helm, Kyverno CLI, OpenTofu | `infrastructure/vm/toolchain.lock`: SHA256 **and** signature for every artifact | build, SBOM, scan, sign, cluster | `docs/installation/ATLAS_ENGINEERING_ENVIRONMENT.md` |
| Application | FastAPI demo API | hash-locked dependencies; Chainguard Python base pinned by digest and signature-verified; runs as uid 65532 with a read-only root filesystem | the workload under control | `application/README.md`, ADR-0001 |
| Registry | `registry:3` | digest-pinned; TLS from a private CA; bound to 127.0.0.1 | stores images, signatures and attestations | `scripts/setup/start-registry.sh` |
| Supply chain | `sbom.sh`, `scan.sh` + `vuln_gate.py`, `sign.sh`, `verify.sh`, `provenance.py` | — | evidence produced per digest | `docs/security/SUPPLY_CHAIN.md` |
| Cluster | kind 0.33, Kubernetes 1.37 | API server on 127.0.0.1 | runs workloads | `infrastructure/kind/` |
| Admission | Kyverno 1.20 | chart SHA256 and Sigstore bundle verified | enforces 7 CEL policies | `docs/security/ADMISSION_POLICIES.md` |
| CI | GitHub Actions | actions pinned by commit SHA; tools from the same lock | same pipeline, keyless signing, GitHub provenance | `docs/ci/CI_PIPELINE.md` |
| Cloud (prepared) | OpenTofu + azurerm 5.16 | lock file | ACR + OIDC identity for CI | `docs/cloud/AZURE_EXTENSION.md` |

## 4. Trust boundaries

```mermaid
flowchart TB
  subgraph T0["Untrusted"]
    pub[Public registries, PyPI,<br/>GitHub releases of tools]
    att[Anyone able to push<br/>to the registry]
  end
  subgraph T1["Verified on entry"]
    base[Base images: Chainguard signature]
    deps[Python wheels: --require-hashes]
    tools[Tools: SHA256 + signature]
  end
  subgraph T2["Trusted signer"]
    key[Local demo key ~/.atlas-keys<br/>or CI workflow identity via OIDC]
  end
  subgraph T3["Enforcement point"]
    kyv[Kyverno + API server:<br/>trusts only the ATLAS public key]
  end
  pub --> T1 --> key --> kyv
  att -.->|cannot produce a valid signature| kyv
```

What the cluster trusts is narrow by construction:

- one public key, for local signing (or one workflow identity, once the CI attestor is added);
- one registry host;
- references by digest only.

Write access to the registry alone gives an attacker nothing: a pushed image without a signature from the trusted key is rejected (Scenario E, tested).

## 5. Key design decisions

| Decision | Alternatives rejected | Reason | Record |
|---|---|---|---|
| Chainguard Python base | Debian slim (82 High), distroless (4 Critical) | 0 Critical / 0 High at the time, signed by the vendor | ADR-0001 |
| Block Critical and High (fixed or not); Critical never waivable; High waivable only by a complete exception with an owner and an expiry ≤ 90 days | "block everything", "warn only", "block only if a fix exists" | "No fix exists" becomes an explicit, owned, temporary decision rather than a silent pass | `SUPPLY_CHAIN.md` §3, `policy.toml` |
| Sign only after the gate, and re-check the gate for the exact digest inside `sign.sh` | Sign at build time | A signature then means "approved", not just "built" | `sign.sh` |
| Signatures as OCI 1.1 referrers (Cosign v3) | Legacy `.sig` tags | Current standard. It required serving the registry over TLS, because Kyverno fetches referrers over HTTPS only | `ADMISSION_POLICIES.md` §4 |
| Kyverno CEL policies (`policies.kyverno.io/v1`), `Deny` + `failurePolicy: Fail` | Legacy ClusterPolicy (deprecated), PSA only | Verifies signatures and attestation contents at admission; fails closed | `ADMISSION_POLICIES.md` |
| `mutateDigest: false` | Kyverno default (silently pins tags to digests) | What was reviewed is exactly what runs | `ADMISSION_POLICIES.md` §4 |
| Local key offline (no Rekor); keyless + Rekor in CI | Public Rekor for the lab | Does not publish lab digests; CI gets transparency | `SUPPLY_CHAIN.md` §4, `CI_PIPELINE.md` §3 |
| Environment-specific rendering of the key and digests | Committed values only | Another signer can reproduce the project (tested with a new key) | `LOCAL_DEMO.md` §3 |

## 6. Where the evidence lives

`evidence/` keeps the raw outputs of real runs:

- `sbom/` and `vulnerability-scans/`;
- `signatures/`;
- `kubernetes/` (Phase 5 reference run);
- `ci/` (lint and local CI validation);
- `validation/` and `reproduction/` (Phase 7);
- `cloud/` (OpenTofu checks).

What each test proves is mapped in [`TEST_PLAN_AND_RESULTS.md`](../testing/TEST_PLAN_AND_RESULTS.md).
