# ISO Manifest — Ubuntu Server 24.04 LTS

| Field | Value |
|---|---|
| Distribution | Ubuntu Server 24.04.5 LTS (Noble Numbat), amd64 |
| Filename | `ubuntu-24.04.5-live-server-amd64.iso` |
| Size | 4,080,486,400 bytes |
| Source | https://releases.ubuntu.com/24.04/ubuntu-24.04.5-live-server-amd64.iso (official Canonical release server; `Last-Modified: 2026-09-09`) |
| Downloaded | 2026-12-07 |
| SHA256 | `97f3d7ffb032c3eb3b23d2c8be9cc76e60c2c1f2c0146ba5ba9fe01cafae0fd8` |
| Local path (not versioned) | `C:\Users\Utilisateur\Projets\ATLAS-local\iso\` |

**Why 24.04.5:** it is the latest point release of the 24.04 series on the release server at download time. A Ubuntu 26.04.1 ISO already on the host was deliberately not used: the project baseline is 24.04 LTS.

## Verification chain

1. **Authenticity of the checksum list.** Downloaded `SHA256SUMS` and `SHA256SUMS.gpg` from the same official directory. Imported the Ubuntu CD image signing key from `keyserver.ubuntu.com` into a throwaway `GNUPGHOME` (the user's keyring was not touched) and verified the signature:
   ```
   gpg: Good signature from "Ubuntu CD Image Automatic Signing Key (2012) <cdimage@ubuntu.com>"
   [GNUPG:] VALIDSIG 843938DF228D22F7B3742BC0D94AA3F0EFE21092 2026-09-15 ...
   ```
   Key fingerprint: `8439 38DF 228D 22F7 B374  2BC0 D94A A3F0 EFE2 1092`.
   gpg reports the key as `[unknown]` trust, which is expected for a fresh keyring: authenticity comes from matching this fingerprint against the one Ubuntu publishes in its official "How to verify your Ubuntu download" tutorial.
2. **Integrity of the ISO.** Checked against the signed list:
   ```
   $ grep 'ubuntu-24.04.5-live-server-amd64.iso' SHA256SUMS | sha256sum -c -
   ubuntu-24.04.5-live-server-amd64.iso: OK
   ```
3. **Enforced at use time.** `scripts/setup/New-AtlasVm.ps1` recomputes the SHA256 and refuses to create the VM on a mismatch.

Hashes of the verification files themselves:

```
728064ecf411f4ab702d9c3ca0a938ce672771424c028a1b52b2449f7eb5a068  SHA256SUMS
f9be4b4a527b63f14dde0387edcb7a02ba3ac43d537b1674a5aeae19c6f23827  SHA256SUMS.gpg
```

## Reproduce

```bash
cd ATLAS-local/iso
curl -fO https://releases.ubuntu.com/24.04/SHA256SUMS
curl -fO https://releases.ubuntu.com/24.04/SHA256SUMS.gpg
export GNUPGHOME="$(mktemp -d)"
gpg --keyserver hkps://keyserver.ubuntu.com --recv-keys 843938DF228D22F7B3742BC0D94AA3F0EFE21092
gpg --verify SHA256SUMS.gpg SHA256SUMS
grep 'ubuntu-24.04.5-live-server-amd64.iso' SHA256SUMS | sha256sum -c -
```
