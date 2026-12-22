# ATLAS — Software supply-chain controls (Phase 4)

> **Status (2026-12-08):** implemented and tested locally on `atlas-node-01`.
> Results come from real runs. Raw evidence is in `evidence/`.
> CI (keyless signing, hosted provenance) is Phase 6. Admission control (Kyverno) is Phase 5.

## 1. Pipeline (local)

```mermaid
flowchart LR
  A[build-image.sh<br/>policy check + base-image<br/>signature check] --> B[push-image.sh<br/>→ repo@sha256]
  B --> C[sbom.sh<br/>Syft: SPDX + CycloneDX]
  B --> D[scan.sh<br/>Grype + vuln_gate.py]
  D -- BLOCK --> X[stop: not signed]
  D -- PASS --> E[sign.sh<br/>cosign sign + 3 attestations]
  C --> E
  E --> F[verify.sh<br/>signature + attestations]
```

Every step after the push works on the **immutable digest** (`repo@sha256:…`), never on a tag. `verify.sh` refuses tag references (negative test 6).

## 2. SBOM methodology (Syft 1.57.2)

- **Input:** the image pulled from the registry **by digest**, so the SBOM describes exactly the artifact that is signed and deployed.
- **Outputs:** SPDX 2.3 JSON and CycloneDX 1.7 JSON, plus `sbom.metadata.json`. The metadata records the image digest, the generation date, the Syft version, a build ID, the package count, and the SHA256 of each SBOM file.
- **Binding:** the SPDX SBOM is attached to the digest as a **signed attestation** (`https://spdx.dev/Document`). Changing either the SBOM or the image breaks verification.
- **An SBOM is an inventory, not a verdict.** It says what is inside. Whether that is acceptable is decided by the scan and its policy.

| Image | Packages |
|---|---|
| Debian slim base (`898ed4c0d814`, rejected) | 103 |
| Chainguard base (`996139a52fa3`, current) | 45 |

## 3. Vulnerability management policy (Grype 0.122.1 + `scripts/security/vuln_gate.py`)

The policy is in `supply-chain/vulnerability-scanning/policy.toml`.

| Severity | Effect |
|---|---|
| Critical | **BLOCK.** Never waivable. |
| High | **BLOCK**, unless a valid exception exists |
| Medium, Low, Negligible, Unknown | report |
| Unfixed (no upstream fix) | listed separately; the same severity rules apply |

**Exceptions** must have all of the following:

- an `id` and a `package`
- a `scope` (the image repository)
- a `justification`
- an `owner`
- `created` and `expires` dates, at most 90 days apart
- a `risk_decision`: `accept`, `mitigate` or `transfer`

An exception that is incomplete, expired, out of scope or too long is **ignored and reported**: it never silently waives anything. These rules are covered by 15 unit tests in `tests/security/test_vuln_gate.py`.

**Integrity of results:** scan output is never filtered. `grype.json` keeps every match, and the gate only adds a decision to each. The report records the scanner version and the age of the vulnerability database.

### Observed results (Grype DB built 2026-12-07)

| Image | Crit | High | Med | Low | Unfixed | Verdict |
|---|---|---|---|---|---|---|
| App on `python:3.13-slim-trixie` (`898ed4c0d814`) | 0 | 82 | 77 | 15 | 180 | **BLOCK**, which led to ADR-0001 |
| App on Chainguard Python (`996139a52fa3`) | 0 | 0 | 1 | 1 | 3 | **PASS** |
| **Scenario D** fixture with Django 2.2 (`5173ec9e490f`) | 6 | 17 | 18 | 5 | 3 | **BLOCK**, as expected |

The remaining Medium finding on the current image is `CVE-2026-115559` in `python-3.15` (EPSS 0.2%), with no fix yet. It is reported and does not block.

**Scenario D** (`tests/security/images/vulnerable-dependency/`) installs Django 2.2 into an image that never imports or runs it. It is a controlled fixture whose only purpose is to carry known CVEs (for example CVE-2022-28346, SQL injection, CVSS 9.8). It is never deployed.

## 4. Image signing (cosign 3.1.6)

| Mode | Where | Key | Transparency log |
|---|---|---|---|
| **Local demo** (implemented) | `atlas-node-01` | ECDSA P-256 key in `~/.atlas-keys/` (mode 0700, password in a 0600 file, generated from `/dev/urandom`, never printed). **Only `cosign.pub` is in the repository.** | **None, deliberately.** The signing config removes Fulcio, Rekor and the TSA, so that lab digests and registry names are not published to the public Sigstore log. Verification therefore uses `--insecure-ignore-tlog`. |
| **CI** (Phase 6, planned) | GitHub Actions | keyless: short-lived Fulcio certificate bound to the workflow's OIDC identity | public Rekor, verified |

- **Approval gate:** `sign.sh` refuses to sign unless `gate.json` for **that exact digest** says `PASS`, and an SBOM exists. Negative test 3 checks this.
- **Base images:** `build-image.sh` verifies the vendor's keyless signature on both Chainguard base digests before building. The expected identity is `chainguard-images/images/.github/workflows/release.yaml@refs/heads/main`.
- Artifacts are stored as **OCI referrers** next to the image (`cosign tree`):

```
atlas-demo-api@sha256:996139a5…
├── https://sigstore.dev/cosign/sign/v1          (signature)
├── https://spdx.dev/Document                    (SBOM attestation)
├── https://slsa.dev/provenance/v1               (provenance attestation)
└── https://atlas.local/attestations/vuln-gate/v1 (gate verdict = PASS)
```

### Signing is not the same as trusting the build

A signature proves that **the holder of the key approved this digest**. It does not prove *how* the image was built. If the build machine or the key were compromised, a malicious image would be signed just as validly. Provenance answers the "how", and its value depends on **who generated it**.

## 5. Build provenance

`scripts/security/provenance.py` produces a **SLSA v1.0** predicate, attached as a signed attestation. It records:

- **Source:** the URI and the Git commit (`6f8564b1f7ac…`).
- **Build:** the build type, the Dockerfile, the builder host, and start and finish times.
- **Resolved dependencies:** both base images by digest, and the SHA256 of the Python lock file.

**SLSA level, stated honestly:** this provenance is generated by the same machine that ran the build. Nothing independent prevents it from being falsified, so it satisfies **at most SLSA Build L1** (provenance exists and describes the build). **ATLAS does not claim L2 or L3.** Those require provenance generated and signed by a hosted build platform that the build steps cannot influence. In CI, provenance comes from GitHub artifact attestations instead (SLSA Build L2 per GitHub; verified on a real run, see `evidence/ci/first-github-run.md`): see `docs/ci/CI_PIPELINE.md` §3.

The source URI is currently `git+file://atlas-node-01/…` because there is no remote repository yet.

## 6. Tests (observed)

`tests/security/supply-chain-negative.sh` (log: `evidence/signatures/negative-tests.log`):

| # | Case | Expected | Actual |
|---|---|---|---|
| 1 | Approved, signed image: signature + 3 attestations | PASS | PASS |
| 2 | Unsigned image | FAIL | FAIL: `no signatures found` |
| 3 | `sign.sh` on an image whose gate verdict is BLOCK | FAIL | FAIL: `refusing to sign` |
| 4a | **Tampered image** (one line added, pushed under a tag): new digest `7e1882bf…` | FAIL | FAIL: `no signatures found` |
| 4b | Original digest after the tampering | PASS | PASS |
| 5a | Tampered image signed with an **attacker's key**, verified with that key | PASS | PASS |
| 5b | The same image verified with the **ATLAS key** | FAIL | FAIL: `accepted signatures do not match threshold, Found: 0` |
| 6 | Verification by mutable tag | FAIL | FAIL: digest required |

Case 5 is the important one. A valid-looking signature is worthless unless it is checked against the **expected** key or identity. This is exactly what the Kyverno policy must enforce in Phase 5.

Unit tests: 16 application tests and 27 security-tooling tests pass (`scripts/build/unit-tests.sh`).

## 7. Known limitations

- **No transparency log for the local signatures** (see §4): a compromised key could sign without public trace. CI keyless signing addresses this.
- **The private demo key sits on the same VM that builds.** There is no HSM or KMS, and therefore no separation of duties between building and signing in local mode.
- **SLSA Build L1 at most** for local provenance (see §5).
- **Scan results are a snapshot of one database date.** The weekly `rescan` workflow re-scans the image released from `main` with the current database and opens an issue when it no longer passes. Admission still trusts the verdict attested at build time (threat T13).
- **`pip-tools` in `lock-deps.sh` is pinned by version, not by hash.** It only generates the locks and is never shipped.
