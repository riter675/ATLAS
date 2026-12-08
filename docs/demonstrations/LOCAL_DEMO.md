# Local demonstration — commands and reproduction

Everything below runs on `atlas-node-01` (Ubuntu 24.04, prepared as described in
[`ATLAS_VM_INSTALLATION.md`](../installation/ATLAS_VM_INSTALLATION.md) and
[`ATLAS_ENGINEERING_ENVIRONMENT.md`](../installation/ATLAS_ENGINEERING_ENVIRONMENT.md)), from a clone of the repository.

## 1. One command

```bash
git clone <repository> atlas && cd atlas
bin/atlas-demo
```

`atlas-demo` stops at the first step that does not meet its expectation and leaves:

- `build/test-report.md`: one line per test suite, with PASS/FAIL and a log path;
- `build/admission/`: the raw output of every `kubectl apply`;
- `build/supply-chain/<digest>/`: SBOMs, Grype reports, gate verdicts, signing records;
- `build/deploy/`: the exact policies and workload that were applied;
- `build/logs/atlas.log`: a timestamped log of every action.

It is safe to re-run. Every step is idempotent, and a rebuild only adds a new digest.

## 2. The commands

| Command | What it does | Exit code |
|---|---|---|
| `atlas-doctor` | Checks the OS, every tool against `toolchain.lock`, Docker, the signing key and its file modes, the registry CA and registry, the cluster and Kyverno, and the temporary sudo rule. Read-only. | 1 if any check is FAIL |
| `atlas-build [app\|vulnerable]` | Builds the image (the base-image signatures are verified first for `app`), pushes it, and records its digest in `build/state/` | non-zero on any failure |
| `atlas-sbom [ref]` | Syft SPDX and CycloneDX SBOMs of the pushed digest | non-zero on failure |
| `atlas-scan [ref]` | Grype scan plus the vulnerability gate | **1 = BLOCK** |
| `atlas-sign [ref]` | Signs the digest and attaches the SBOM, provenance and gate attestations. Refuses unless the gate is PASS for that exact digest and the image carries a real commit SHA. | non-zero if refused |
| `atlas-verify [ref]` | Verifies the signature and every attestation | 0 only if all of them verify |
| `atlas-deploy [ref]` | Brings up the registry (TLS), the kind cluster and Kyverno (from a verified chart), applies the rendered policies, deploys the reference workload, and waits for rollout | non-zero if anything, including admission, fails |
| `atlas-test [all\|unit\|scenario-d\|supply-chain\|admission]` | Runs the test suites and writes `build/test-report.md` | 0 only if every expectation is met |
| `atlas-cleanup --cluster\|--registry\|--images\|--build\|--all [--purge-registry-data] [--yes]` | Removes what the demo created, **after confirmation**. It never touches keys, the CA, the tools or `evidence/`. Deleting the registry data needs its own flag and is never part of `--all`. | 1 if not confirmed |
| `atlas-demo` | All of the above, in order | first failing step's code |

`[ref]` defaults to the application digest recorded by `atlas-build` (`build/state/app.ref`). Every command prints its help with `--help`.

## 3. Environment-specific inputs

The repository records **one reference run**: its public key in `supply-chain/signing/cosign.pub`, and its digests in `infrastructure/kubernetes/atlas-demo/atlas-demo.yaml` and `tests/acceptance/manifests/`. Another engineer signs with their own key and builds their own digests. Committed files with fixed values would make their signed image look "unsigned" to Kyverno.

So nothing that depends on the environment is applied directly. Instead:

- `scripts/deploy/render.sh` writes `build/deploy/`:
  - **policy 10** gets the public key that verifies the local signatures (`ATLAS_PUBLIC_KEY`, otherwise `~/.atlas-keys/cosign.pub`, otherwise the committed key);
  - **the reference workload** gets the signed digest of this run.
- `atlas-test admission` regenerates the test manifests in `build/acceptance/manifests/` from the rendered workload and this run's images:
  - the never-signed Scenario D fixture (case B);
  - the tampered image signed with an attacker's key, produced by the supply-chain suite (case E);
  - the signed image referenced by tag.

The committed manifests remain the evidence of the reference run. `tests/acceptance/admission-tests.sh` with no environment variables still replays them.

## 4. Source traceability on the VM

A clone has `.git`, and `build-image.sh` reads the commit from it. A working tree copied by `scripts/setup/sync-to-vm.sh` has no `.git`, so the sync writes `.atlas-source` (commit, date, dirty flag). A tree with uncommitted changes produces the label `<sha>-dirty`, and `sign.sh` refuses to sign such an image: an image is only signed if it can be traced to a commit.

## 5. Results

The full run and the fresh-clone reproduction with a different signing key are recorded in [`docs/testing/TEST_PLAN_AND_RESULTS.md`](../testing/TEST_PLAN_AND_RESULTS.md), with evidence in `evidence/validation/` and `evidence/reproduction/`.
