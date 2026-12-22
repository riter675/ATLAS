# ADR-0001 — Runtime base image: Chainguard Python instead of Debian slim

- **Status:** accepted (2026-12-08)
- **Context:** Phase 4, first enforcement of the vulnerability policy

## Context

The first image used `python:3.13-slim-trixie`, pinned by digest. The Phase 4 Grype scan, with the database built on 2026-12-07, **blocked** it:

| | Critical | High | Medium | Low | Unfixed |
|---|---|---|---|---|---|
| `atlas-demo-api` on Debian slim (`sha256:898ed4c0…`) | 0 | 82 | 77 | 15 | 180 |

- Every High finding was in **Debian OS packages the application never uses**: OpenSSL (27), util-linux and login (36), the gcc runtime, ncurses, perl-base, libacl and sqlite.
- **The Python dependencies had no finding at any severity.**
- Of the 82 High findings, 27 were fixed in Debian but not yet in the base image, and **55 were marked `wont-fix`** by Debian.

## Options considered

All candidates were scanned the same day with the same Grype database:

| Option | Critical | High | Packages | Consequence |
|---|---|---|---|---|
| A. Keep Debian slim, `apt-get upgrade` in the build | 0 | ≥ 55 (`wont-fix`) | ~100 | would need **55+ exceptions**. That is risk acceptance at scale, which defeats the policy. |
| B. `gcr.io/distroless/python3-debian13:nonroot` | 4 | 46 | 38 | still blocked |
| C. **`cgr.dev/chainguard/python`** (Wolfi) | **0** | **0** | 30 | passes. The image is signed by its vendor with Sigstore keyless signing. |

## Decision

**Option C.** The builder stage uses `cgr.dev/chainguard/python:latest-dev`, which has a shell and pip. The runtime stage uses `cgr.dev/chainguard/python:latest`, which has no shell, no package manager and no pip. Both are pinned by digest.

`scripts/build/build-image.sh` verifies the vendor's cosign signature on both digests before building. The expected identity is `https://github.com/chainguard-images/images/.github/workflows/release.yaml@refs/heads/main` and the issuer is GitHub Actions OIDC. The build fails if either check fails.

## Consequences

- **Python moves from 3.13 to 3.15.2.** Locks were regenerated with the builder image (`scripts/build/lock-deps.sh`). The package versions were unchanged, and all tests pass on 3.15.
- **Tag drift.** Chainguard's free tier publishes only `latest`-style tags, so a tag moves under us. Pinning by digest makes builds reproducible. An upgrade is a deliberate change of the digest in the Dockerfile, followed by a rescan.
- **Less debuggability.** The runtime has no shell, so `docker exec … sh` no longer works. Debugging uses an ephemeral debug container or the `-dev` image. For a production workload this is a feature.
- **Runtime user** is the base image's `nonroot` account (`65532:65532`) instead of a custom UID.
- **Vendor dependency.** We now rely on Chainguard continuing to rebuild promptly. Dependabot cannot follow a `latest@sha256` pin (it reads the tag, which never changes), so `scripts/build/update-base-images.sh` does: `--check` compares the pinned digests with the current ones, `--apply` verifies Chainguard's signature on the new digests before pinning them. The weekly `rescan` workflow runs the check and opens an issue. This was learned the hard way: on 2026-12-22 the digests pinned on 2026-12-08 carried glibc High CVEs already fixed upstream, and the gate blocked every pull request until the pins were refreshed. A move back to Debian would be re-evaluated with scan data.
- **This is not "zero vulnerabilities forever".** The result is a snapshot for one database date. New CVEs will appear, and the policy decides then.
