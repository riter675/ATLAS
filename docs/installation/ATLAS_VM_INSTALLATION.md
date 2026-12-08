# ATLAS — VM Installation (ATLAS-UBUNTU-01 / atlas-node-01)

> **Status (2026-12-08):** Phase 1 complete. The VM is installed, reachable over key-only SSH, hardened and up to date. Every result in section 5 was observed, not assumed.

## 1. Design decisions

| Decision | Why |
|---|---|
| VM defined as a versioned template (`infrastructure/vm/ATLAS-UBUNTU-01.vmx.template`) and created by `scripts/setup/New-AtlasVm.ps1` | reproducible. The repository holds the definition, never the disk or the ISO. |
| VM files in `ATLAS-local/vm/`, outside the repository | multi-GB binaries must not be versioned |
| The script refuses an ISO whose SHA256 differs from the GPG-verified value | the integrity gate is enforced, not only documented |
| Interactive installation with a password **typed by the operator** | no password is invented, stored or logged. After installation, SSH moves to key-only authentication. |
| NVMe disk, vmxnet3 NIC, UEFI + Secure Boot | modern paravirtual devices with in-kernel Ubuntu drivers |
| USB, sound, floppy, serial, 3D, shared folders, clipboard and drag-and-drop disabled | headless server: less host↔guest attack surface |

## 2. Create the VM

```powershell
.\scripts\setup\New-AtlasVm.ps1 -IsoPath C:\Users\Utilisateur\Projets\ATLAS-local\iso\ubuntu-24.04.5-live-server-amd64.iso
& 'C:\Program Files\VMware\VMware Workstation\vmrun.exe' -T ws start C:\Users\Utilisateur\Projets\ATLAS-local\vm\ATLAS-UBUNTU-01\ATLAS-UBUNTU-01.vmx gui
```

## 3. Manual installer steps (Ubuntu Server 24.04.5)

In the VMware console:

1. **GRUB:** *Try or Install Ubuntu Server*.
2. **Language:** English (recommended: logs and error messages are easier to search).
3. **Keyboard:** French, variant French (or your actual layout).
4. **Installation type:** *Ubuntu Server (minimized)*.
5. **Network:** leave `ens160` on DHCP. An address in `192.168.173.0/24` should appear.
6. **Proxy:** empty. **Mirror:** default. Wait for the mirror test to pass.
7. **Storage:** *Use an entire disk*, keep *Set up this disk as an LVM group*, no LUKS encryption.
   The installer allocates only part of the volume group to `/` by default. It is extended after installation (section 4).
8. **Profile:**
   - Your name: free choice
   - Server name: `atlas-node-01`
   - Username: `atlasadmin`
   - Password: **choose a strong one, and do not share it in chat or write it in the repository.**
9. **Ubuntu Pro:** *Skip for now*.
10. **SSH:** check *Install OpenSSH server*. Do not import keys. Password authentication stays allowed until our key is installed.
11. **Featured snaps:** select **none**. In particular, not the `docker` snap: Docker Engine is installed later from Docker's official apt repository.
12. Wait for *Installation complete*, then *Reboot Now*. Press Enter when asked to remove the media.
13. Log in on the console and run `ip -4 -brief addr show ens160`. Report the IP address.

## 4. Post-install hardening (done over SSH after step 13, by `scripts/setup/harden-node.sh`)

- Install the host's public SSH key for `atlasadmin`, then disable password and root SSH login.
- Extend the root logical volume to the full disk (`lvextend -r -l +100%FREE`).
- Set the timezone to `Europe/Paris` (assumption; change it if the host is elsewhere).
- Run `apt full-upgrade` and confirm that `unattended-upgrades` is active for security updates.
- Verify DNS, the gateway, disk space and the kernel prerequisites for Docker (cgroup v2, overlayfs).

## 5. Observed results

### 5.1 VM creation and first boot (2026-12-07)

- `New-AtlasVm.ps1`: ISO SHA256 OK, 150 GB disk created, VMX written (exit 0). A second run reported "VM already exists. Nothing to do." (exit 0, idempotent).
- **First power-on failed:** VMware showed *"Aucun emplacement PCIe disponible pour Ethernet0"* ("No PCIe slot available for Ethernet0").
  - **Root cause:** the hand-written VMX declared PCIe devices (vmxnet3 NIC, NVMe disk) but no PCIe root ports (`pciBridge4`–`pciBridge7` with `virtualDev = "pcieRootPort"`). VMware's New VM wizard adds these automatically.
  - **Fix:** root ports added to the template. In the existing VMX (backed up as `ATLAS-UBUNTU-01.vmx.bak-before-pcie`), the same lines were added and the invalid auto-assigned `pciSlotNumber` entries for `ethernet0` and `nvme0` were removed.
- **Second power-on succeeded.** `vmware.log` shows:
  - `Monitor Mode: ULM`: running on the Windows Hypervisor Platform, as predicted in the host diagnostic.
  - `Transitioned vmx/execState/val to poweredOn`
  - `Guest: About to do EFI boot: EFI VMware Virtual SATA CDROM Drive (1.0)`

### 5.2 OS installation (2026-12-07/08)

Interactive installation by the operator, following section 3. Observed afterwards over SSH:

| Item | Observed |
|---|---|
| OS / kernel | Ubuntu 24.04.5 LTS, `6.8.0-155-generic` |
| Hostname | `atlas-node-01` |
| Admin account | `atlasadmin` (groups include `sudo`) |
| Network | `ens160` 192.168.173.130/24 (DHCP on VMnet8), gateway and DNS 192.168.173.2, external name resolution OK |
| SSH host key | `SHA256:3gSEXBlqUdpHZrPjd+pLjU2C2FRRm2xpQ9YbIptyMCY` (ED25519). It matches the fingerprint the operator accepted on first connection. |
| Docker prerequisites | cgroup v2 (`cgroup2fs`), 6 vCPU, 11 GiB RAM visible |

### 5.3 Access model

- **Host → VM authentication:** a dedicated key, `%USERPROFILE%\.ssh\atlas_ed25519` (ED25519, fingerprint `SHA256:2WRQFy/yYUlV5ZZD0LONnA0yDldxTiQR/yANjvTY2iU`). It has no passphrase so that automation can use it, it is scoped to this lab VM, and it is never committed. The operator installed it with one password-authenticated SSH call.
- **Privilege escalation:** `/etc/sudoers.d/90-atlas-automation` (`atlasadmin ALL=(ALL) NOPASSWD:ALL`), created by the operator and checked with `visudo -c` (`parsed OK`).
  - **Accepted risk, temporary:** whoever holds the key is root on the VM. This is mitigated by the VM being reachable only from the host on a NAT network, and by key-only SSH.
  - **Removed on 2026-12-08 (Phase 8)**, after the demo was made sudo-free: `init-registry-tls.sh` now calls sudo only when a certificate or trust entry must change. Verified: `sudo -n true` is refused, `bin/atlas-doctor` reports "no temporary sudo rule", and a full `bin/atlas-demo` run passed without sudo (`evidence/validation/demo-without-sudo.log`).
  - Setup scripts that change the system (`harden-node.sh`, `configure-firewall.sh`, `install-toolchain.sh`, and `init-registry-tls.sh` on first run or certificate renewal) still need root: run `sudo -v` first, in an interactive session, so their `sudo -n` check finds cached credentials.
- The installation password was changed by the operator after installation (`passwd: password updated successfully`). The new one is known only to the operator.

### 5.4 Baseline hardening (`scripts/setup/harden-node.sh`)

First run: exit 0. Effective sshd configuration (`sshd -T`):

```
passwordauthentication no
kbdinteractiveauthentication no
permitrootlogin no
pubkeyauthentication yes
authenticationmethods publickey
allowusers atlasadmin
maxauthtries 3
```

- **Disk:** `ubuntu-lv` grew from 73.47 GiB to 146.95 GiB online. `/` is now 145G with 132G available.
- **Time:** time zone `Europe/Paris (CET, +0100)`, clock synchronized.
- **Updates:** 26 packages upgraded. `unattended-upgrades` is enabled. No reboot required.
- **Second run** (idempotence): "SSH already hardened", "Root LV already uses the whole VG", 0 packages upgraded, exit 0.

SSH lockdown tests, run from the host:

| Test | Expected | Actual |
|---|---|---|
| Password-only login as `atlasadmin` | refused | `Permission denied (publickey).` ✅ |
| Key login as `root` | refused | `Permission denied (publickey).` ✅ |
| Key login as `atlasadmin` + `sudo -n true` | allowed | `key login OK, sudo OK` ✅ |

### 5.5 Not done yet (planned)

- ~~Host firewall (`ufw`)~~: done in Phase 2, see `ATLAS_ENGINEERING_ENVIRONMENT.md` §3.
- A host-only network adapter for an isolated test network. Not needed so far.
