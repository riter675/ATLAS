# First GitHub Actions runs (2026-12-08)

The workflow `.github/workflows/supply-chain.yml` ran on GitHub for the first time when the
repository was published. Everything below was observed, not assumed: run results come from
the public GitHub API, and the verifications were re-run independently on `atlas-node-01`
(outside GitHub Actions) with the pinned Cosign from `toolchain.lock`.

## Runs

| Run | Commit | Trigger | Result |
|---|---|---|---|
| [47965463699](https://github.com/riter675/ATLAS/actions/runs/47965463699) | `345c368` (before the trailer rewrite, see [COMMIT_MAP](../COMMIT_MAP.md)) | push to `main` | success |
| [47965853034](https://github.com/riter675/ATLAS/actions/runs/47965853034) | `6fb2db6` | push to `main` | **success** (reference run) |

Jobs of the reference run:

| Job | Result |
|---|---|
| unit and policy tests (unit tests, security-tooling tests, Dockerfile policy, ShellCheck) | success |
| build, scan, sign, attest, verify (main) | success, all 14 steps |
| build, SBOM, scan (pre-merge, nothing published) | skipped (pull requests only) |

Steps of the release job, in order, all `success`: install pinned cosign, syft and grype
(SHA256 + signature verified); log in to GHCR with the job token; build (base image signatures
verified); push and resolve the digest; SBOM from the registry by digest; scan and gate; keyless
signature and attestations; build provenance (GitHub artifact attestation); verify against the
workflow identity, including `gh attestation verify`; job summary; artifact upload.

## Published image

```
ghcr.io/riter675/atlas-demo-api@sha256:b0d22aa7df302a1e5e91c8f40efa881653139b8a1f14a62dcb75a678418979f5
tag 0.1.0-6fb2db6e8885 (public package)
```

## Independent verification on atlas-node-01

```
IMG=ghcr.io/riter675/atlas-demo-api@sha256:b0d22aa7df302a1e5e91c8f40efa881653139b8a1f14a62dcb75a678418979f5
ID=https://github.com/riter675/ATLAS/.github/workflows/supply-chain.yml@refs/heads/main

=== 1. verify.sh, keyless, expected workflow identity ===
$ ATLAS_VERIFY_IDENTITY=$ID scripts/security/verify.sh "$IMG"
[atlas-verify] keyless: identity https://github.com/riter675/ATLAS/.github/workflows/supply-chain.yml@refs/heads/main, transparency log required
[atlas-verify] PASS signature  "docker-manifest-digest":"sha256:b0d22aa7df302a1e5e91c8f40efa881653139b8a1f14a62dcb75a678418979f5"
[atlas-verify] PASS attestation spdxjson
[atlas-verify] PASS attestation https://atlas.local/attestations/vuln-gate/v1 verdict=PASS
[atlas-verify] VERIFIED ghcr.io/riter675/atlas-demo-api@sha256:b0d22aa7df302a1e5e91c8f40efa881653139b8a1f14a62dcb75a678418979f5
rc=0

=== 2. negative: same image, identity of another branch ===
$ ATLAS_VERIFY_IDENTITY=${ID%main}attacker scripts/security/verify.sh "$IMG"
rc=1
[atlas-verify] FAIL attestation https://atlas.local/attestations/vuln-gate/v1  Error: no matching attestations: failed to verify certificate identity: no matching CertificateIdentity found, last error: expected SAN value "https://github.com/riter675/ATLAS/.github/workflows/supply-chain.yml@refs/heads/attacker", got "https://github.com/riter675/ATLAS/.github/workflows/supply-chain.yml@refs/heads/main"
[atlas-verify] NOT VERIFIED ghcr.io/riter675/atlas-demo-api@sha256:b0d22aa7df302a1e5e91c8f40efa881653139b8a1f14a62dcb75a678418979f5

=== 3. GitHub SLSA provenance bundle, verified with cosign (not with GitHub tooling) ===
$ cosign verify-blob-attestation --bundle github-provenance-6fb2db6.sigstore.json --new-bundle-format \
    --type slsaprovenance1 --certificate-identity "$ID" \
    --certificate-oidc-issuer https://token.actions.githubusercontent.com \
    --digest b0d22aa7df302a1e5e91c8f40efa881653139b8a1f14a62dcb75a678418979f5 --digestAlg sha256
Verified OK
rc=0
```

The provenance bundle was downloaded from the public attestations API
(`GET /repos/riter675/ATLAS/attestations/sha256:b0d22aa7…`) and is stored next to this file:
[`github-provenance-6fb2db6.sigstore.json`](github-provenance-6fb2db6.sigstore.json). Its
statement: predicate type `https://slsa.dev/provenance/v1`, build type
`https://actions.github.io/buildtypes/workflow/v1`, workflow `.github/workflows/supply-chain.yml`
at `refs/heads/main` of `https://github.com/riter675/ATLAS`.

## What this proves, and what it does not

- **Proven:** the CI pipeline builds, scans, gates and signs keyless on GitHub. The signature,
  SBOM and gate-verdict attestations verify against the exact workflow identity, with the
  transparency log; another identity is refused. GitHub's signed SLSA provenance verifies
  independently. GitHub documents artifact attestations as meeting **SLSA v1.0 Build Level 2**,
  which these images therefore reach. Build L3 is not claimed.
- **Not proven:** admission of CI-built images by Kyverno. The admission policy trusts the local
  key only; a keyless attestor for the workflow identity is the next roadmap item.
- **Not yet configured on GitHub:** branch protection on `main` and required reviewers on the
  `release` environment (threat T12). They are repository settings for the owner.
