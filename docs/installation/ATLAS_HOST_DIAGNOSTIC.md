# ATLAS — Host Diagnostic (Phase 0)

- **Date:** 2026-12-07
- **Method:** non-elevated PowerShell queries (CIM/WMI, registry, `Get-NetAdapter`, `Test-NetConnection`, tool `--version`). No configuration was changed.
- **Status legend:** ✅ verified · ⚠️ verified with caveat · ❓ not verifiable without elevation / not yet tested

## 1. Hardware and OS

| Item | Observed value | Status |
|---|---|---|
| System | Lenovo ThinkCentre M720s (model 10SUS6FS00) | ✅ |
| BIOS | Lenovo M1UKT79A (2026-03-12) | ✅ |
| CPU | Intel Core i7-8700 @ 3.20 GHz, 6 cores / 12 threads | ✅ |
| RAM | 31.9 GB total, 22.4 GB free at inspection time | ✅ |
| OS | Windows 11 Pro 25H2, build 26200.9457, 64-bit | ✅ |
| Disk | 1 × FIKWOT FX815 1 TB SATA SSD, health *Healthy* | ✅ |
| `C:` | 221.1 GB used, **732.5 GB free** | ✅ |
| `G:` | 88.1 GB used, 111.9 GB free | ✅ (not used for ATLAS) |

## 2. Virtualization

| Item | Observed value | Status |
|---|---|---|
| Windows hypervisor | `HypervisorPresent = True` | ✅ |
| Virtualization-Based Security | Running (status 2); no Credential Guard / HVCI service running | ✅ |
| VT-x in firmware | WMI reports `VirtualizationFirmwareEnabled = False` | ⚠️ see note |
| Hyper-V / VirtualMachinePlatform / WHP feature states | `Get-WindowsOptionalFeature` requires elevation | ❓ |
| WSL 2 | Installed; only distro `docker-desktop` (stopped) | ✅ |

**Note on VT-x.** When the Windows hypervisor is already running, Windows itself is a guest, and WMI reports the firmware VT-x flags as `False`. The Windows hypervisor cannot start unless VT-x is enabled in the BIOS. So VT-x is **enabled**, and the `False` value is expected, not a fault. No BIOS change is needed.

**Consequence for VMware.** With the Windows hypervisor active, VMware Workstation 26 runs VMs through the Windows Hypervisor Platform ("Host VBS mode") instead of its own VMM. Impact:

- Somewhat lower VM performance than VMware's native mode. Acceptable for ATLAS.
- No nested hardware virtualization inside the guest. ATLAS does not need it: kind runs Kubernetes nodes as Docker containers, not as VMs.
- **Decision:** keep Hyper-V/VBS enabled. Disabling it would weaken host security and break Docker Desktop/WSL, and it requires explicit approval.

## 3. VMware Workstation Pro

| Item | Observed value | Status |
|---|---|---|
| Installed | VMware Workstation **26.0.1 build-25688693** at `C:\Program Files\VMware\VMware Workstation` | ✅ |
| CLI tools | `vmrun.exe`, `vmcli.exe` (0.1.25688693), `vmware-vdiskmanager.exe`, `vmrest.exe` present, but **not on `PATH`** (called by full path) | ✅ |
| Services | VMAuthdService, VMnetDHCP, VMware NAT Service, VMUSBArbService: Running | ✅ |
| Running VMs | 0 (`vmrun -T ws list`) | ✅ |
| Existing VMs in default folder | none | ✅ |
| Ability to boot a VM on this host | not tested yet; will be confirmed at the first VM boot | ❓ |

## 4. Virtual networks (existing, not modified)

| Adapter | Host IP | Likely role |
|---|---|---|
| VMnet8 | 192.168.173.1/24 | NAT (default) → **ATLAS initial network** |
| VMnet1 | 192.168.111.1/24 | Host-only (default) |
| VMnet2 / VMnet3 / VMnet4 | 10.1.0.2, 10.2.0.2, 10.3.0.2 /24 | Custom networks from another project. **Do not touch.** |
| Wi-Fi 3 (Realtek 8821CU USB) | 192.168.1.123/24 | Active uplink |
| Ethernet 7 (Intel I219-V) | — | Disconnected |

Connectivity: `releases.ubuntu.com:443` ✅, `github.com:443` ✅.

## 5. Host software

| Tool | Version | Status / role in ATLAS |
|---|---|---|
| Git | 2.56.1.windows.2 | ✅ host-side source control |
| Python | 3.15.0 | ✅ host only; the project uses the VM's Python |
| Docker Desktop | 4.101.0 (CLI 29.10.1), **engine stopped** | ⚠️ not needed: Docker Engine runs inside the VM |
| kubectl | bundled with Docker Desktop | not used; installed in the VM |
| OpenSSH client | Windows built-in | ✅ used for SSH into the VM |
| GnuPG | available in Git Bash | ✅ used for ISO signature verification |
| GitHub CLI (`gh`) | not installed | needed only in Phase 6/8. Its installation will be proposed then. |

## 6. Installation media

- No Ubuntu ISO was found in Downloads, Documents or `G:\`.
- Latest Ubuntu Server 24.04 LTS point release on `releases.ubuntu.com/24.04/`: **24.04.5** (`ubuntu-24.04.5-live-server-amd64.iso`, 4,080,486,400 bytes).
- Official SHA256: `97f3d7ffb032c3eb3b23d2c8be9cc76e60c2c1f2c0146ba5ba9fe01cafae0fd8`
- Download target, **outside the Git repository:** `C:\Users\Utilisateur\Projets\ATLAS-local\iso\`. The checksum and GPG verification are recorded in `infrastructure/iso/ISO_MANIFEST.md`.

## 7. Capacity verdict and recommended VM

The host can run the proposed VM safely.

| Resource | ATLAS-UBUNTU-01 | Left for Windows |
|---|---|---|
| vCPU | 6 (1 socket × 6 cores) | 6 threads |
| RAM | 12 GB | ~20 GB |
| Disk | 150 GB thin-provisioned, on `C:` | ~580 GB worst case |
| Firmware | UEFI (Secure Boot on; Ubuntu supports it) | — |
| Network | NAT (VMnet8) | — |

A kind cluster (1 control plane + 2 workers) with Kyverno needs about 6–8 GB. 12 GB leaves headroom for image builds and Grype's database.

## 8. Blockers and risks

| # | Item | Impact | Handling |
|---|---|---|---|
| 1 | VMware runs on the Windows Hypervisor Platform | moderate performance cost; no nested VT-x | accepted; not needed by ATLAS |
| 2 | Hyper-V feature states not readable without elevation | none for ATLAS | not required |
| 3 | Uplink is a USB Wi-Fi adapter | download speed and VM NAT depend on it | none |
| 4 | Ubuntu installer account password | must not be invented or stored | the user chooses it at install time, or an SSH-key-only autoinstall is used |
| 5 | `gh` missing; no GitHub repository yet | blocks Phase 6 on GitHub | proposed when Phase 6 starts. Pushing requires approval. |
