# Case study — ATLAS: making the cluster refuse what the pipeline did not approve

*A one-person security engineering project. Every number below comes from a recorded run in `evidence/`.*

## Context

Supply-chain attacks target the space between source code and production: compromised dependencies, tampered images, repointed tags, over-privileged deployments. Many pipelines scan and sign, but the cluster still runs whatever it is given. I set out to build a platform where **Kubernetes itself refuses** anything that did not pass the controls, and to prove it with tests that run against a real API server, not a simulation.

## What I built

- **A pipeline whose outputs are bound to one image digest.**
  - The inputs are verified: tools by SHA256 and signature, base images by vendor signature, Python wheels by hash.
  - Syft produces the SBOM, and a Grype scan feeds a vulnerability gate I wrote.
  - The gate blocks Critical and High findings. Exceptions need an owner and an expiry of 90 days or less, and Critical findings can never be waived.
  - Cosign signs **only** a gate-approved digest, and attaches the SBOM, gate verdict and SLSA provenance as signed attestations.
- **Admission control that verifies that evidence.** Seven fail-closed Kyverno CEL policies:
  - a signature by the trusted key, with an attested gate verdict of `PASS` and provenance present;
  - an allowed registry, and references by digest only;
  - non-root, no privilege, no host access, resource limits.
- **Operability.**
  - `bin/atlas-demo` runs the whole demonstration in one command.
  - `atlas-*` commands with meaningful exit codes, confirmation before anything destructive, and an action log.
  - A GitHub Actions workflow with least privilege, actions pinned by SHA, no stored secrets, keyless signing and GitHub provenance.
  - An OpenTofu Azure extension: a registry plus a GitHub OIDC identity with `AcrPush` only.

## Results

| Scenario | Result |
|---|---|
| Signed, compliant image | admitted; 2/2 Pods ready; health check OK from inside the cluster |
| Unsigned image | rejected by the signature policy |
| Privileged container | rejected |
| Known-vulnerable image (6 Critical, 17 High) | gate BLOCK; signing refused |
| Image rebuilt and signed with an attacker's key | rejected: a valid signature from the wrong key is not trust |
| Root, `SYS_ADMIN`, hostNetwork, hostPath, no limits, foreign registry, mutable tag | each rejected by the intended policy |

Summary of the runs:

- 12/12 admission expectations, 8/8 signature negative tests, 43 unit and tooling tests;
- 0 findings from actionlint, zizmor and ShellCheck; 5/5 offline infrastructure tests;
- the demonstration was **reproduced from a fresh clone with a newly generated signing key** in 4 min 18 s.

## Problems I found and how I solved them

1. **Kyverno reported every correctly signed image as unsigned.**
   - Its logs showed it fetched Cosign v3's OCI 1.1 referrers over HTTPS only, ignoring its "insecure registry" setting.
   - Fix: serve the registry over TLS from a private CA and turn the insecure mode off. This is the production configuration anyway.
   - Because of `failurePolicy: Fail`, the bug blocked deployments instead of letting them through.
2. **A tag reference was admitted.**
   - Kyverno's default rewrites tags to digests at admission, so the digest policy never saw the tag.
   - I disabled that mutation: what is reviewed must be exactly what runs.
3. **The reproduction test failed the first time, and that was the point of running it.**
   - Creating a new signing key overwrote a committed file. The clone became "dirty", and my own traceability check refused to sign an image not traceable to a commit.
   - I fixed the script, not the check.
4. **The offline infrastructure tests caught an OIDC trust validation that accepted wildcards.**
   - I tightened it, and kept the test that proves it.

## What I would do next, and what I don't claim

- **Proven on GitHub.** After publication, the CI pipeline built, gated and signed the image keyless, and GitHub's SLSA Build L2 provenance verified independently with Cosign. A verification with another workflow identity was refused.
- **Not yet proven.** The cluster does not admit CI-built images yet. The Azure extension has not been applied. Local provenance is self-asserted, which is SLSA Build L1, and I do not claim more.
- **Next steps.**
  - Add a keyless attestor to the admission policy, so CI-built images are admitted.
  - Rescan released images on a schedule.
  - Add secret scanning.
  - Reach SLSA L3 with an isolated build workflow.

## Skills demonstrated

Threat modelling (STRIDE) and threat-to-control mapping.

**Supply chain**
- SBOMs (SPDX, CycloneDX);
- vulnerability management with a governed exception process;
- Sigstore/Cosign signing and in-toto attestations;
- SLSA provenance and its honest limits.

**Kubernetes and pipelines**
- Kubernetes admission control with Kyverno CEL policies;
- container hardening;
- GitHub Actions hardening: permissions, pinning, OIDC, template-injection safety;
- infrastructure as code with tests (OpenTofu, mock providers).

**Engineering practice**
- Linux and VM provisioning;
- Bash and Python tooling;
- evidence-driven testing, and documentation that separates tested, implemented and planned.
