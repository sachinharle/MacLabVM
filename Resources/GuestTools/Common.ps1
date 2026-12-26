# MacLabVM Guest Tools 0.1.0. Only executes local, user-supplied VirtIO files.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-Admin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Open a native ARM64 Windows PowerShell window as Administrator.'
    }
}

function Assert-WindowsARM64 {
    $cpus = @(Get-CimInstance Win32_Processor)
    if ($cpus.Count -eq 0 -or @($cpus | Where-Object { $_.Architecture -ne 12 }).Count -ne 0) {
        throw 'This preview supports Windows ARM64 only. No changes were made.'
    }
    $os = Get-CimInstance Win32_OperatingSystem
    if ([int]$os.BuildNumber -lt 22000) { throw 'Windows 11 or newer is required.' }
    if ($env:PROCESSOR_ARCHITECTURE -ne 'ARM64') {
        throw 'Use the native ARM64 PowerShell, not an emulated x86/x64 process.'
    }
}

function Resolve-VirtioRoot([string]$Root, [string[]]$Required) {
    if ($Root) {
        $resolved = (Resolve-Path -LiteralPath $Root).ProviderPath
        if (-not (Test-Path -LiteralPath $resolved -PathType Container)) { throw 'DriverRoot must be a local directory.' }
        if ($resolved.StartsWith('\\')) { throw 'Use locally attached trusted media, not a network share.' }
        foreach ($relative in $Required) {
            if (-not (Test-Path -LiteralPath (Join-Path $resolved $relative) -PathType Leaf)) {
                throw "Required ARM64 payload missing: $relative"
            }
        }
        return $resolved
    }
    # Only inspect optical drives; never search the system drive or network shares.
    $matches = @()
    foreach ($disk in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType = 5')) {
        $candidate = $disk.DeviceID + '\'
        $valid = $true
        foreach ($relative in $Required) {
            try {
                if (-not (Test-Path -LiteralPath (Join-Path $candidate $relative) -PathType Leaf)) { $valid = $false; break }
            } catch { $valid = $false; break }
        }
        if ($valid) { $matches += $candidate }
    }
    if ($matches.Count -ne 1) {
        throw 'Attach the official VirtIO driver ISO. If needed, pass -DriverRoot D:\ (use its actual drive letter).'
    }
    return $matches[0]
}

function Assert-TrustedVirtioFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Missing required file: $Path" }
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    if ($sig.Status -ne 'Valid' -or -not $sig.SignerCertificate -or
        $sig.SignerCertificate.Subject -notmatch '(?i)Microsoft Windows Hardware Compatibility Publisher|Microsoft Corporation|Red Hat') {
        throw "Unexpected or unverified signature on $Path ($($sig.Status)). Stop and verify the official driver ISO; do not weaken signature enforcement."
    }
    Write-Host "Trusted signature: $(Split-Path -Leaf $Path) - $($sig.SignerCertificate.Subject)"
}

function Get-DesktopBounds {
    # At 100% scaling this normally reports the active interactive desktop size.
    # Other DPI settings can make the bounds logical rather than physical pixels.
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.Screen]::AllScreens | Select-Object DeviceName, Primary,
        @{Name='Width'; Expression={$_.Bounds.Width}}, @{Name='Height'; Expression={$_.Bounds.Height}}
}
