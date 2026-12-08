# Security policy

## Scope

ATLAS is a demonstration and learning project, not a product, and it is not intended to run in production as is. Security reports are welcome for:

- the supply-chain controls: build, gate, signing, verification, CI workflow;
- the admission policies (`infrastructure/kyverno/policies/`), in particular any way to get an unsigned, tampered, unapproved or non-compliant workload admitted;
- the scripts, where they could leak a secret, weaken a verification or execute untrusted input;
- the OpenTofu configuration (`infrastructure/opentofu/`).

These are **not** vulnerabilities, but documented limitations (see [STATUS_LIMITATIONS_ROADMAP.md](docs/STATUS_LIMITATIONS_ROADMAP.md) and the [threat model](docs/threat-model/THREAT_MODEL.md)):

- the local key on the build VM;
- the absence of a transparency log for local signatures;
- SLSA Build L1 for local provenance;
- the single Kyverno replica;
- the excluded system namespaces.

A report showing how one of them can be exploited beyond what is documented is still welcome.

The Scenario D image (`tests/security/images/vulnerable-dependency/`) is **deliberately vulnerable**. It is never deployed, and its CVEs are expected.

## Reporting a vulnerability

Please use **GitHub private vulnerability reporting**: on the repository page, open *Security* → *Report a vulnerability*. Do not open a public issue for an undisclosed vulnerability.

Include what you did, what you expected, what happened, and the commit you tested. You can expect an acknowledgement within 7 days. This is a personal project, so the timing is best effort.

## Supported versions

Only the latest commit of `main` is maintained.

## Keys in this repository

- `supply-chain/signing/cosign.pub` is a **public** key, published on purpose: it verifies the reference run's signatures.
- No private key, password, token or credential is stored in this repository or used by its CI: CI signs keyless through OIDC.

If you find anything that looks like a secret, please report it as above.
