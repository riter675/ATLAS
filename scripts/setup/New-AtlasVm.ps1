<#
.SYNOPSIS
    Creates the ATLAS-UBUNTU-01 VMware Workstation VM from the versioned template.

.DESCRIPTION
    - Refuses to run unless the installer ISO matches the expected SHA256.
    - Refuses to overwrite an existing VM folder: it is idempotent and never destructive.
    - Creates a thin-provisioned (growable, single-file) virtual disk with vmware-vdiskmanager.
    - Renders the .vmx from infrastructure/vm/ATLAS-UBUNTU-01.vmx.template.
    The VM is created outside the Git repository: disks and ISOs are never versioned.

.EXAMPLE
    .\scripts\setup\New-AtlasVm.ps1 -IsoPath C:\Users\me\Projets\ATLAS-local\iso\ubuntu-24.04.5-live-server-amd64.iso
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $IsoPath,
    [string] $VmRoot = (Join-Path (Split-Path (Split-Path (Split-Path $PSScriptRoot))) 'ATLAS-local\vm'),
    [string] $ExpectedSha256 = '97f3d7ffb032c3eb3b23d2c8be9cc76e60c2c1f2c0146ba5ba9fe01cafae0fd8',
    [int]    $DiskSizeGB = 150,
    [string] $VmwareDir = 'C:\Program Files\VMware\VMware Workstation'
)
$ErrorActionPreference = 'Stop'
$VmName   = 'ATLAS-UBUNTU-01'
$Template = Join-Path $PSScriptRoot '..\..\infrastructure\vm\ATLAS-UBUNTU-01.vmx.template'
$VmDir    = Join-Path $VmRoot $VmName
$VmxPath  = Join-Path $VmDir "$VmName.vmx"
$VmdkPath = Join-Path $VmDir "$VmName.vmdk"

function Write-Step([string] $Message) { Write-Host "[atlas-vm] $Message" }

# Prerequisites
$vdisk = Join-Path $VmwareDir 'vmware-vdiskmanager.exe'
if (-not (Test-Path $vdisk))    { Write-Error "vmware-vdiskmanager.exe not found in '$VmwareDir'."; exit 2 }
if (-not (Test-Path $Template)) { Write-Error "Template not found: $Template"; exit 2 }
if (-not (Test-Path $IsoPath))  { Write-Error "ISO not found: $IsoPath"; exit 2 }

# Idempotence: never touch an existing VM
if (Test-Path $VmxPath) {
    Write-Step "VM already exists at $VmxPath. Nothing to do."
    exit 0
}
if ((Test-Path $VmDir) -and (Get-ChildItem $VmDir -Force | Select-Object -First 1)) {
    Write-Error "Folder $VmDir exists and is not empty but contains no $VmName.vmx. Refusing to overwrite; inspect it manually."
    exit 3
}

# Integrity gate: the ISO must match the GPG-verified official checksum
Write-Step "Hashing ISO (this takes a minute)..."
$actual = (Get-FileHash -Algorithm SHA256 -Path $IsoPath).Hash.ToLowerInvariant()
if ($actual -ne $ExpectedSha256.ToLowerInvariant()) {
    Write-Error "ISO SHA256 mismatch.`n expected: $ExpectedSha256`n actual:   $actual"
    exit 4
}
Write-Step "ISO SHA256 OK ($actual)."

# Disk: -t 0 = single growable file (thin provisioned)
New-Item -ItemType Directory -Path $VmDir -Force | Out-Null
Write-Step "Creating ${DiskSizeGB} GB thin-provisioned disk..."
& $vdisk -c -s "${DiskSizeGB}GB" -a lsilogic -t 0 $VmdkPath
if ($LASTEXITCODE -ne 0) { Write-Error "vmware-vdiskmanager failed with exit code $LASTEXITCODE."; exit 5 }

# VMX from template
$isoFull = (Resolve-Path $IsoPath).Path
# UTF-8 without BOM (VMware rejects a BOM before .encoding); works on PowerShell 5.1 and 7
$vmx = [IO.File]::ReadAllText((Resolve-Path $Template).Path).Replace('{{ISO_PATH}}', $isoFull)
[IO.File]::WriteAllText($VmxPath, $vmx, (New-Object Text.UTF8Encoding($false)))
Write-Step "Created $VmxPath"
Write-Step "Start it with: & '$VmwareDir\vmrun.exe' -T ws start '$VmxPath' gui"
exit 0
