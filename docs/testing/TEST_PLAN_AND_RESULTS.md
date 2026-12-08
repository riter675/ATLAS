# Test plan and results

Phase 7 of ATLAS: the complete test suite, run end to end, then reproduced from a fresh clone with a different signing key. Every result below comes from a log committed under `evidence/`. Nothing is summarised from memory.

## 1. Test plan

| Suite | What it proves | How | Command |
|---|---|---|---|
| **unit** | The application behaves as specified. The security tooling (Dockerfile policy, vulnerability gate, exception rules) makes the right decisions. | pytest, run in the digest-pinned builder image (Python 3.15.2). `check_dockerfile.py` is run on the real Dockerfile. | `bin/atlas-test unit` |
| **scenario-d** | A known-vulnerable image is blocked by the pipeline and cannot be signed. | Grype scan plus gate on the Django 2.2 fixture, then `sign.sh` on it | `bin/atlas-test scenario-d` |
| **supply-chain** | Signature verification accepts only the approved digest signed by the ATLAS key. | 8 positive and negative cases with Cosign: unsigned, blocked, tampered, attacker key, tag | `bin/atlas-test supply-chain` |
| **admission** | The cluster itself enforces the controls: the API server plus Kyverno, with no dry-run. | `kubectl apply` of the reference workload, then 11 manifests, each breaking one control | `bin/atlas-test admission` |
| **static** (CI) | The workflow and the scripts are free of known defect patterns. | actionlint, zizmor, ShellCheck | see `docs/ci/CI_PIPELINE.md` §5 |

`bin/atlas-demo` runs the pipeline (build → SBOM → scan → sign → verify), deploys, then runs all four runtime suites. The exit code is 0 only if every expectation is met.

## 2. Security scenarios

Run of 2026-12-08, environment `atlas-node-01`. The commands are what `atlas-test` executes.

| Scenario | Command | Input | Expected | Actual | Explanation | Evidence |
|---|---|---|---|---|---|---|
| **A** valid deployment | `atlas-build app && atlas-sbom && atlas-scan && atlas-sign && atlas-verify && atlas-deploy` | `atlas-demo-api@sha256:c6883dda…` (commit `fe4a7cd`), 45 packages | ALLOWED | **ALLOWED**. Gate PASS (0 Critical, 0 High), signature and 3 attestations verified, 2/2 Pods Ready, in-cluster `GET /health` returns `{"status":"ok"}` | Every control is satisfied, so every policy admits the Pod. | `evidence/validation/admission/a-reference.apply.txt`, `…/test-results/supply-chain.log` |
| **B** unsigned image | `kubectl apply -f build/acceptance/manifests/b-unsigned-image.yaml` | the Scenario D fixture, never signed | REJECTED | **REJECTED** by `atlas-require-signed-images` ("no signatures found") | Kyverno finds no signature that verifies against the ATLAS key. | `evidence/validation/admission/b-unsigned-image.txt` |
| **C** privileged container | `kubectl apply -f …/c-privileged.yaml` | reference workload with `privileged: true` | REJECTED | **REJECTED** by `atlas-disallow-privileged` | | `…/admission/c-privileged.txt` |
| **D** vulnerable image | `scripts/security/scan.sh <fixture>`, then `sign.sh <fixture>` | `atlas-test-vulnerable@sha256:d8f52c18…` (Django 2.2) | BLOCKED, signing refused | **BLOCK** (exit 1): 6 Critical, 17 High, 23 blocking findings. `sign.sh`: "vulnerability gate verdict is BLOCK: refusing to sign" | The gate blocks every Critical and High finding (Critical can never be waived) and no exception is configured. | `evidence/validation/test-results/scenario-d.log` |
| **E** integrity | `kubectl apply -f …/e-tampered-image.yaml` | the application rebuilt with one extra line (new digest), signed with a freshly generated attacker key | REJECTED | **REJECTED** by `atlas-require-signed-images` (no signature verifies with the ATLAS key) | Changing a single byte changes the digest. A valid signature from another key is not trust. | `…/admission/e-tampered-image.txt`, `…/test-results/supply-chain.log` cases 4–5 |

The other admission cases (each breaks exactly one control):

| Case | Denied by | Result |
|---|---|---|
| run as root (`runAsUser: 0`) | `atlas-require-run-as-non-root` | OK |
| `capabilities.add: SYS_ADMIN` | `atlas-disallow-privileged` | OK |
| `hostNetwork: true` | `atlas-disallow-host-access` | OK |
| `hostPath: /` | `atlas-disallow-host-access` | OK |
| no requests/limits | `atlas-require-resources` | OK |
| image from `docker.io` | `atlas-restrict-image-registries` | OK |
| signed image referenced **by tag** | `atlas-require-image-digest` | OK |

## 3. Results

### 3.1 Full run, reference environment

`bin/atlas-deploy && bin/atlas-test all` in `~/atlas`, reference key `4e332ad8…`, test scripts at commit `e0c2b82`:

| Suite | Result |
|---|---|
| unit | PASS: 16 application tests, 27 tooling tests, Dockerfile policy PASS |
| scenario-d | PASS: BLOCK, signing refused |
| supply-chain | PASS: 8/8 expectations |
| admission | PASS: 12/12 expectations |

Evidence is in `evidence/validation/`:

- `test-report.md`;
- `admission/`;
- `test-results/`;
- `deploy/`, the exact policies and workload applied;
- `action-log.txt`;
- `atlas-demo-first-run.log`, the first `bin/atlas-demo` run, which also passed.

### 3.2 Reproduction from a clean clone, with a different signer

The question: can another engineer reproduce the demonstration from the repository and its documentation, with **their own** key, digests and cluster?

Procedure on `atlas-node-01`:

1. `git clone` of a bundle of `main` into an empty directory (`~/atlas-repro`).
2. `bin/atlas-cleanup --cluster --yes`.
3. `ATLAS_KEY_DIR=~/.atlas-keys-repro2 bin/atlas-demo`, with a signing key directory that did not exist.

What was reused, and why: the VM with its pinned toolchain (Phase 1–2, documented but manual), and the registry with its CA. The registry and CA count as platform infrastructure, not as the signer.

| Attempt | Result | Cause | Correction |
|---|---|---|---|
| 1 (commit `b43f36e`) | **FAILED** at signing: `image revision label is '…-dirty'` | `init-signing-key.sh` copied the new public key over the committed `supply-chain/signing/cosign.pub`. The clone became dirty, the build labelled itself `<sha>-dirty`, and `sign.sh` correctly refused. | The script no longer writes into the repository. Deployments already render the policy with the key from `ATLAS_KEY_DIR`. Fixed in commit `2906a6d`. |
| 2 (commit `2906a6d`) | **PASSED** in 4 min 18 s. New key `ede7f1a5…`, new digest `e0296a5f…`, new cluster. Unit, scenario-d, supply-chain and admission (12/12) all PASS. Working tree still clean afterwards. | — | The run showed that the denying-policy column could pick up a path (`atlas-repro`) from the error message. The verdicts were right, but the parsing was too loose. Fixed in `e0c2b82`. Run 3.1 above uses the fixed parser. |

Evidence is in `evidence/reproduction/`:

- `repro-run-1-failed.log`;
- `repro-run.log`;
- `test-report.md`;
- `admission/`, produced with the old parser, which explains the extra `atlas-repro` entries.

### 3.3 Not covered

- **VM provisioning** (Phase 1) was not re-executed: it includes manual installer steps and a password that only the owner types. It is documented step by step in `docs/installation/`.
- **The GitHub Actions workflow** is not part of this local reproduction. It ran separately on GitHub after publication: `evidence/ci/first-github-run.md`.
- **The CA and registry** were reused in the reproduction, not recreated.
- **Performance and load:** out of scope.
