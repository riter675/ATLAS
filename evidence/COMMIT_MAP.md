# Commit identifiers in the evidence

On 2026-12-08, around the first push, the history was rewritten twice by its owner: the author
and committer email of every commit was replaced by a GitHub `noreply` address, so that no
personal address is published, and an automated `Co-Authored-By` trailer was removed from the
messages. Dates, subjects, message bodies and file trees are otherwise identical (checked: the
final tree hash is the same before and after each rewrite). Rewriting changed the identifiers.

The evidence files were recorded before the rewrite and are kept **unaltered**, so they cite
the original identifiers (in image `revision` labels, provenance predicates, test reports and
logs). This table maps them to the commits in this repository.

| Original (cited in `evidence/`) | Commit in this repository | Subject |
|---|---|---|
| `0a10a424132827480d9d28b53c94f6ab06114d01` | `5335877845e74799f6f7798f303431d2382d0b57` | Bootstrap ATLAS: lab VM, pinned toolchain and demo workload |
| `cbbacf13f30321743ca1259c121f3d180599e099` | `a9ba8db17bdaf57da9ed0edc566e4a40e2f82d53` | Document the demo workload and its observed test results |
| `6f8564b1f7ac2ca1cc5010b04298191f96bc763f` | `30e76305b34530b798fa6bb6a52e063cd8185bfb` | Add SBOM, vulnerability gate and signing setup; move to Chainguard base |
| `1a76118745040be6cff8e2e5f1df2c3eb261f1fa` | `074d4640d39aa80d04b33f53149946390fd1333c` | Sign approved images with SBOM, provenance and gate attestations |
| `3f1367ed9cd2933b9e7b454001ab428ed5fffaba` | `e2eeacd9533636f9ceb3e8523372c34b20cc6bfc` | feat(admission): enforce supply-chain controls with Kyverno on kind |
| `e5f063c948fc2b33ef1f5d54892c2a93efc20be2` | `c716d7e87cd34306ff38a0ef0f59d3841d1486ad` | ci: add hardened GitHub Actions supply-chain pipeline |
| `fe4a7cd94a28a145bae39c0da48ca9304b955149` | `d8c983cbea6a50363b0f3539b67309c6652d821f` | feat: atlas-* commands, one-command demo, environment-specific rendering |
| `b43f36e153c57c5d6d9295ed6eeec72e6291026c` | `683b3d431b4de9980c5eda7edcc29572d7b8adc4` | docs: local demonstration and reproduction guide |
| `2906a6d47c5de4b5161ca64d20a27f6823751728` | `a188d832aa0b0bcf12ac206bec109b9afe1fb2d3` | fix(signing): init-signing-key.sh no longer rewrites the committed public key |
| `e0c2b8258e4a80befafa22f4492b9cc9191fc3b9` | `fa6298cf1d527f87114ba994f22a069041c3cb5b` | fix(tests): read denying policies only from Kyverno's 'Policy <name> failed' |
| `61fb7ef3b49a81f4d9cac572bad9f54a6b4d4216` | `7b6b2e64c2eefdba17bac89a1dca101e9c791d7f` | test: full validation run and fresh-clone reproduction evidence |
| `786db404218b85fc0da418da0bcf1bd3a2ce10a0` | `825e2915f66cd9fce939cfe63f8a788405b7bc15` | feat(cloud): OpenTofu Azure extension, validated and tested offline (not applied) |
| `9efa82f811433153b750a8e537cca1927542d5d0` | `4acc6c6f0ba2bd221e55d4735bbe1854222d2f76` | docs: README, architecture, threat model, status and roadmap, case study, SECURITY.md |
| `6702d91b0ebf09c10105870e10d442d3c71d912c` | `b65aa27264bcecbdad3efb7b1ca2752ec2301c9a` | Make the demo sudo-free; record removal of the temporary sudo rule |
| `86d82a769abce859f88b2c4fa13b7bcca2976055` | `d970c4f971c4653f21e0854dd1b01132e205345e` | Add evidence: full demo run without sudo |
| `1a3c98b1e3e321e9958d3601cac1bdeec0206ebd` | `84b3126f6ee262223dca39cbe47c14b63585c305` | Add MIT license |

The original history is kept by the owner as a git bundle outside the repository.
Images signed in the recorded runs carry the original identifier in their `org.opencontainers.image.revision` label; to trace one, look it up in the left column.
