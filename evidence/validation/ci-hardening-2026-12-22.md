# Secret scanning and offline policy tests — 2026-12-22

These checks ran on `atlas-node-01`. Neither step has run on GitHub yet.

## Secret scan (gitleaks 8.30.1)

The image `ghcr.io/gitleaks/gitleaks:v8.30.1@sha256:c00b6bd0aeb3…` is pinned by digest. The release publishes checksums but no signatures. The tarball SHA256 `551f6fc8…` matches `gitleaks_8.30.1_checksums.txt`.

| Run | Result |
|---|---|
| Whole history, 22 commits, default rules, no allow-list | 18 findings, all `generic-api-key` (see below) |
| Whole history, with `.gitleaks.toml` | no leaks found, exit 0 |
| VM working tree (`--dir`) | no leaks found, exit 0 |
| Positive control: an AWS-style secret, randomly generated, committed to a throw-away clone | `leaks found: 1`, exit 1 |

The 18 findings were reviewed, using output redacted to 60 %. They fall into two groups:

- 17 are ATLAS image tags of the form `atlas-demo-api:0.1.0-<12-hex commit>`, found in logs, manifests, `generate_manifests.py` and `application/README.md`.
- 1 is `key_sha256` in `evidence/signatures/…/signing.json`: the fingerprint of the **public** key.

Both groups are allow-listed by content regex, never by path.

## Offline admission-policy tests (Kyverno CLI 1.20.0)

The Kyverno CLI comes from tarball SHA256 `06b8f3ca…`. Its Sigstore bundle verified against the identity `…/kyverno/.github/workflows/release-publish.yaml@refs/tags/v1.20.0`. It was installed without sudo by `ATLAS_CI_TOOLS=kyverno scripts/setup/install-ci-tools.sh`.

`tests/policy/policy-offline.sh` gives **11/11 cases as expected**:

- `a-compliant` fails no policy;
- `b-unsigned` and `e-tampered` pass policies 20-70, because policy 10 is in-cluster only;
- each of the 8 other rejected cases fails exactly the policy named in its manifest.

Mutation check: in a copy of the tree, the `hostNetwork` condition of policy 60 was weakened. The test then reported `FAIL x-host-network … got: none`, 10/11, exit 1.

## Static checks after the change

The same pinned images as in `evidence/ci/ci-lint.log` were used:

- actionlint on both workflows: 0 findings;
- zizmor (offline) on `.github`: 0 findings;
- ShellCheck at severity warning on every script, including `tests/policy/`: 0 findings.
