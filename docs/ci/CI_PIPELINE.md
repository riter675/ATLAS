# CI/CD pipeline — GitHub Actions

Phase 6 of ATLAS. Workflow: [`.github/workflows/supply-chain.yml`](../../.github/workflows/supply-chain.yml).

> **Status, stated precisely.** The workflow is statically checked (actionlint, zizmor, ShellCheck: no findings) and **ran successfully on GitHub** on 2026-12-08 (reference run [47965853034](https://github.com/riter675/ATLAS/actions/runs/47965853034), commit `6fb2db6`). Keyless signing, the GHCR push, the artifact attestation and `gh attestation verify` all passed. The signature, attestations and SLSA provenance were then verified again outside GitHub Actions, including a negative identity test: [`evidence/ci/first-github-run.md`](../../evidence/ci/first-github-run.md). The pull-request path ran for the first time on 2026-12-22, on two Dependabot pull requests, and **blocked** them at the gate, as designed (§4a). Not yet exercised: the admission of CI-built images (§7), and the `rescan` workflow (§4b), which was tested locally only.

## 1. What runs, and when

```mermaid
flowchart LR
  subgraph PR["pull_request  (token: contents read)"]
    T1[test] --> P[pr-check<br/>build · SBOM · scan + gate<br/>local image, nothing published]
  end
  subgraph MAIN["push to main  (environment: release)"]
    T2[test] --> R1[build<br/>base images verified] --> R2[push to GHCR<br/>resolve digest]
    R2 --> R3[SBOM by digest] --> R4[scan + gate<br/>BLOCK stops here]
    R4 --> R5[keyless cosign sign<br/>+ SBOM and gate attestations]
    R5 --> R6[attest-build-provenance<br/>pushed to registry]
    R6 --> R7[verify: identity + issuer + Rekor<br/>gh attestation verify]
  end
```

| Job | Trigger | Token permissions | Produces |
|---|---|---|---|
| `test` | every run | `contents: read` | unit tests (16), security-tooling tests (27), Dockerfile policy, ShellCheck |
| `pr-check` | pull request | `contents: read` | SBOM (SPDX + CycloneDX), Grype report, gate verdict: uploaded as artifact, gate in the job summary |
| `release` | push to `main`, manual | `contents: read`, `packages: write`, `id-token: write`, `attestations: write` | signed image in GHCR, attestations, provenance, verification log: uploaded as artifact (90 days) |

The suggested pipeline order of the project brief (checkout → Python → tests → build → SBOM → scan → policy → sign → provenance → publish) is followed, with one deliberate change: **Python is not installed with `setup-python`**. The tests run inside the Dockerfile's digest-pinned builder image (Python 3.15.2), so the interpreter under test is the one that ships.

## 2. Security choices

| Practice | How it is applied | Why |
|---|---|---|
| Minimal permissions | `permissions: {}` at workflow level; each job asks for what it uses. Write scopes exist only in `release`, which never runs for pull requests. | A compromised step in a PR build gets a read-only token. Fork PRs are safe to build. |
| Pinned third-party code | Actions by full commit SHA (`actions/checkout` v7.0.1, `actions/upload-artifact` v7.0.2, `actions/attest-build-provenance` v4.2.2; SHAs resolved from the upstream repositories with `git ls-remote` on 2026-12-08). CLI tools from `toolchain.lock`: SHA256 **and** Sigstore signature, by `scripts/setup/install-ci-tools.sh`. | A moved tag cannot change what runs. Same tool versions in CI and on the VM. |
| No long-lived secrets | GHCR login uses the job's `GITHUB_TOKEN`. Signing uses the job's OIDC token for a 10-minute Fulcio certificate. No secret is configured in the repository. | Nothing to steal, rotate or leak. |
| No credential persistence | `persist-credentials: false` on every checkout. | Later steps cannot reuse the checkout token. |
| No template injection | `${{ }}` values reach scripts through `env:`, never inside `run:` text. Checked by zizmor. | Branch names and PR titles are attacker-controlled. |
| Fail closed | `bash -eo pipefail` for every step; gate `BLOCK` exits 1 before signing; `sign.sh` re-checks the gate verdict for the exact digest. | A broken step cannot yield a signed image. |
| Protected environment | `release` job runs in environment `release`. Required reviewers / branch rules can be set on it in the repository settings. | Publishing can be gated by a human, and a future cloud role can trust only this environment's OIDC subject. |
| Updates | `.github/dependabot.yml`: actions, pip, Docker base images; 7-day cooldown. | SHA pins only stay safe if they are updated; the cooldown avoids adopting a compromised release on day one. |

## 3. Signing and provenance in CI

**Keyless signature.** `ATLAS_SIGNING_MODE=keyless scripts/security/sign.sh` signs the digest with a certificate whose identity is the workflow itself:

```
https://github.com/<owner>/<repo>/.github/workflows/supply-chain.yml@refs/heads/main
issuer: https://token.actions.githubusercontent.com
```

The signature and the SBOM and gate-verdict attestations are recorded in the public Rekor log. Verification (`verify.sh` with `ATLAS_VERIFY_IDENTITY`) requires that exact identity and issuer, **and** the log entry, unlike the local demo key, whose signatures are deliberately offline.

**Build provenance.** `actions/attest-build-provenance` creates a SLSA v1 provenance statement from claims GitHub puts in the job's OIDC token (repository, commit, workflow, run, runner). The job's own scripts cannot write those claims, which is the difference with the local `provenance.py` predicate.

What this provides, quoted from GitHub's documentation ([artifact attestations](https://docs.github.com/en/actions/concepts/security/artifact-attestations)): "Artifact attestations by itself provides SLSA v1.0 Build Level 2." The same page states that Build Level 3 needs a **reusable workflow** isolating the build from the calling workflow. ATLAS does not use one yet, so the honest claim once a run succeeds is **SLSA Build L2 for images built by this workflow**, and Build L1 for images built locally (see `docs/security/SUPPLY_CHAIN.md`). Not claimed before a successful run.

**Verification in the workflow** (`release`, last step):

```bash
ATLAS_VERIFY_IDENTITY="https://github.com/$GITHUB_WORKFLOW_REF" scripts/security/verify.sh "$IMAGE_REF"
gh attestation verify "oci://$IMAGE_REF" --repo "$GITHUB_REPOSITORY" \
  --signer-workflow "$GITHUB_REPOSITORY/.github/workflows/supply-chain.yml"
```

The same two commands verify the image from anywhere after the fact.

## 4. Pull requests: checks without publication

A pull request builds the image and runs SBOM and scan against the **local** image (`docker:<image>` source in `sbom.sh` / `scan.sh`). Nothing is pushed or signed. The gate result names the local image, not a registry digest, and `sign.sh` refuses any gate result that does not belong to the exact digest it signs. This was tested: signing the pushed copy of an image whose only gate result came from a `docker:` scan is refused (`evidence/ci/phase6-local-validation.log`).

## 4a. First real pull requests (2026-12-22): the gate blocked them

Dependabot opened two pull requests on 2026-12-22 (fastapi 0.165.2 → 0.168.1, uvicorn 0.56.0 → 0.57.0). Both failed at *Vulnerability scan and gate*. The Python packages were not the cause (OSV lists no advisory for any pinned package). The base image was: its digest, pinned on 2026-12-08, contained glibc 2.44-r32, and CVE-2026-136270 and CVE-2026-146837/146838 (High) had been published on 2026-12-17 with fixes in later Wolfi releases. Re-scanning the image built on that base reproduced the verdict on the VM: 7 High, BLOCK (`evidence/validation/rescan-2026-12-22.md`).

Two lessons, both acted on:
- **Dependabot cannot follow a `latest@sha256` pin**: it reads the tag, which never changes. `scripts/build/update-base-images.sh` now resolves the current digests, verifies Chainguard's signature and pins them.
- **A signed PASS ages.** The image released on 2026-12-08 kept its PASS attestation while carrying the same CVEs. See §4b.

## 4b. Weekly rescan (`.github/workflows/rescan.yml`)

Every Monday, and on demand, with no write access to code or packages (`contents: read`, `issues: write`):

| Job | What it checks | On failure |
|---|---|---|
| base image freshness | `update-base-images.sh --check`: pinned digests vs. current Chainguard digests | opens or comments on the issue *[rescan] base images are stale*; job succeeds with a warning |
| rescan the released image | resolves the GHCR image of the current `main` commit and runs the same gate with today's database | opens or comments on *[rescan] released image no longer passes the gate*; job fails |

It detects; it does not block or evict. Admission still trusts the verdict attested at build time (threat T13). The issue is the trigger for a rebuild.

## 4c. Secret scan and offline policy tests (job `test`, every push and pull request)

- **Secret scan**: `scripts/security/secret-scan.sh` runs gitleaks 8.30.1 (container image pinned by digest; the project publishes no signatures) over the **whole history** (`fetch-depth: 0`), with findings redacted. The 18 findings of the first run were all image tags (`atlas-demo-api:0.1.0-<commit>` trips the generic API-key rule) or the public key's fingerprint; they are allow-listed by content in `.gitleaks.toml`, not by path.
- **Admission policies, offline**: the Kyverno CLI (SHA256 + Sigstore signature checked by `install-ci-tools.sh`) applies policies 20-70 to the 11 admission manifests and checks each against its `atlas.test/expected-policy` annotation. Policy 10 (signatures) needs the registry and stays in the in-cluster suite.

Evidence: `evidence/validation/ci-hardening-2026-12-22.md`.

## 4d. Release push (job `release`)

`scripts/ci/push-release.sh` pushes the image and reads its digest back, each with at most 4 attempts (5, 10, 20 s apart), and keeps the registry's errors in the log. It was added after run 51173861281 (2026-12-22) stopped at this step with GHCR's `unknown blob` and published nothing. The digest read back must equal the one the push announced: a re-run of a commit moves the same tag, and a lagging registry could otherwise hand the previous image to the signing steps. `tests/ci/push-release-test.sh` covers 8 cases with a fake docker CLI.

## 5. Validation performed (2026-12-08)

| Check | Result | Evidence |
|---|---|---|
| actionlint 1.7.12 (with ShellCheck on `run:` blocks) | 0 findings | `evidence/ci/ci-lint.log` |
| zizmor 1.33.1, offline audits, workflow + Dependabot | 0 findings (3 Dependabot cooldown findings fixed first) | `evidence/ci/ci-lint.log` |
| ShellCheck 0.12.0, all scripts, severity warning | 0 findings (after fixes: source directives, two pipefail races, `cp -R`) | `evidence/ci/ci-lint.log` |
| `install-ci-tools.sh` without sudo | cosign, syft, grype: SHA256 OK, signatures OK | `evidence/ci/phase6-local-validation.log` |
| PR path: build, SBOM and scan of a local image | PASS (45 packages, 0 Critical / 0 High) | same |
| Keyless mode outside GitHub Actions | refused | same |
| Signing from a `docker:` gate result | refused | same |
| Key-mode regression after the `sign.sh` refactor | sign + 3 attestations + verify: PASS | same |
| Signing an image whose revision label is not a commit SHA | refused (new check) | same |
| Unit and security-tooling tests (builder image, Python 3.15.2) | 16 + 27 passed, Dockerfile policy PASS | `evidence/ci/unit-tests.log` |
| **Workflow run on GitHub** | passed on 2026-12-08 (see status note above) | `evidence/ci/first-github-run.md` |

The Docker images used for linting were pinned by the digests recorded in the log.

## 6. Before the first run

1. Create the GitHub repository (public recommended. Keyless signing publishes the repository and workflow identity to the public Rekor log anyway, and GitHub's documentation describes private-repository attestations as using a GitHub Sigstore instance without a transparency log. Plan availability for private repositories was not verified).
2. Push `main` (needs the owner's approval). The first push runs `test` and `release`.
3. In *Settings → Environments → release*, optionally add required reviewers and restrict deployments to `main`.
4. In *Settings → Actions → General*, set the default `GITHUB_TOKEN` to read-only (the workflow declares its own permissions either way).
5. Download the `supply-chain-reports-<sha>` artifact and copy the verification log and gate report into `evidence/ci/`.

## 7. Not done in this phase

- **Admission of CI-built images.** The Kyverno policy trusts only `atlas-registry:5000` and the local key. Admitting GHCR images needs a second, keyless attestor (identity and issuer above), plus GHCR in the registry allow-list. This is planned, not implemented.
- **SLSA Build L3** (reusable, isolated build workflow): planned.
- **Cloud deployment through OIDC:** prepared only. The `release` environment gives a stable OIDC subject (`repo:<owner>/<repo>:environment:release`) for an Azure federated credential. The OpenTofu part is a later phase, and no cloud resource is created.
