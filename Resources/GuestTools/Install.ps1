# MacLabVM Guest Tools: install/stage ARM64 NetKVM and viogpudo from a trusted
# VirtIO disc. Optional vgpusrv registration is explicit; no automatic reboot.
# Run from the companion ISO; this script does not download binaries.
[CmdletBinding()]
param(
    [string]$DriverRoot,
    [switch]$InstallResolutionService
)
. (Join-Path $PSScriptRoot 'Common.ps1')
Assert-Admin
Assert-WindowsARM64

$net = 'NetKVM\w11\ARM64'
$gpu = 'viogpudo\w11\ARM64'
$required = @("$net\netkvm.inf", "$net\netkvm.cat", "$gpu\viogpudo.inf", "$gpu\viogpudo.cat")
$root = Resolve-VirtioRoot $DriverRoot $required
Write-Host "VirtIO source: $root"
Write-Host 'Use only an official VirtIO ISO that you obtained yourself. Existing drivers may be updated by Windows ranking.'

# All driver catalog preflight checks precede any driver installation.
Assert-TrustedVirtioFile (Join-Path $root "$net\netkvm.cat")
Assert-TrustedVirtioFile (Join-Path $root "$gpu\viogpudo.cat")
$existingService = Get-Service -Name vgpusrv -ErrorAction SilentlyContinue
if ($InstallResolutionService -and -not $existingService) {
    foreach ($file in @('vgpusrv.exe','viogpuap.exe')) {
        if (-not (Test-Path -LiteralPath (Join-Path $root "$gpu\$file") -PathType Leaf)) {
            throw "Required resolution helper missing: $file"
        }
    }
}

$logDir = Join-Path $env:ProgramData 'MacLabVM\Logs'
New-Item -ItemType Directory -Path $logDir -Force | Out-Null
$log = Join-Path $logDir ("guest-tools-{0}.log" -f [DateTime]::Now.ToString('yyyyMMdd-HHmmss-fff'))
Start-Transcript -Path $log | Out-Null
$needsReboot = $false
try {
    $pnp = Join-Path $env:SystemRoot 'System32\pnputil.exe'
    foreach ($relative in @("$net\netkvm.inf","$gpu\viogpudo.inf")) {
        $inf = Join-Path $root $relative
        Write-Host "Installing/staging $relative"
        & $pnp /add-driver $inf /install
        $code = $LASTEXITCODE
        switch ($code) {
            0 { Write-Host 'PnPUtil completed the requested operation.' }
            259 { Write-Warning 'No matching device or a better driver is already present. Check device status after switching graphics.' }
            3010 { $needsReboot = $true; Write-Host 'Windows requests a restart.' }
            default { throw "PnPUtil failed ($code) for $relative. See the transcript; no further changes will be attempted." }
        }
    }

    if ($InstallResolutionService) {
        if (Get-Service -Name vgpusrv -ErrorAction SilentlyContinue) {
            Write-Host 'vgpusrv already exists; its binaries, configuration and state are preserved.'
        } else {
            $gpuRoot = Join-Path $root $gpu
            # Check helpers after PnPUtil has registered the signed catalog. If
            # Windows cannot verify an executable, fail closed.
            foreach ($file in @('vgpusrv.exe','viogpuap.exe')) {
                Assert-TrustedVirtioFile (Join-Path $gpuRoot $file)
            }
            $destination = Join-Path $env:ProgramFiles 'MacLabVM Guest Tools\Graphics'
            $parent = Split-Path -Parent $destination
            foreach ($directory in @($parent,$destination)) {
                if (Test-Path -LiteralPath $directory) {
                    $item = Get-Item -LiteralPath $directory -Force
                    if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                        throw "Refusing unexpected or redirected install directory: $directory"
                    }
                } else { New-Item -ItemType Directory -Path $directory | Out-Null }
            }
            foreach ($file in @('vgpusrv.exe','viogpuap.exe')) {
                $source = Join-Path $gpuRoot $file
                $target = Join-Path $destination $file
                if (Test-Path -LiteralPath $target) {
                    $item = Get-Item -LiteralPath $target -Force
                    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                        (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash) {
                        throw "Existing file differs; refusing to overwrite $target."
                    }
                } else { Copy-Item -LiteralPath $source -Destination $target }
                Assert-TrustedVirtioFile $target
            }
            $serviceExe = Join-Path $destination 'vgpusrv.exe'
            # The upstream helper registers its own service. Use its permanent
            # Program Files path rather than running it directly from the DVD.
            Push-Location $destination
            try {
                & $serviceExe -i
                if ($LASTEXITCODE -ne 0) { throw "vgpusrv registration returned $LASTEXITCODE." }
            } finally { Pop-Location }
            $record = Get-CimInstance Win32_Service -Filter "Name = 'vgpusrv'"
            if (-not $record) { throw 'vgpusrv registration did not create a service.' }
            $quoted = '"' + $serviceExe + '"'
            if ($record.PathName -eq $serviceExe) {
                # The path contains spaces; ensure the service image is quoted.
                $change = Invoke-CimMethod -InputObject $record -MethodName Change -Arguments @{PathName=$quoted}
                if ($change.ReturnValue -ne 0) { throw 'Could not quote the service path. Do not start it; inspect service configuration.' }
                $record = Get-CimInstance Win32_Service -Filter "Name = 'vgpusrv'"
            }
            if ($record.PathName -ne $quoted) { throw 'Unexpected registered service path. Refusing to start it.' }
            Set-Service -Name vgpusrv -StartupType Automatic
            Start-Service -Name vgpusrv
            Write-Host 'Resolution service registered and started. Check the interactive agent after logon.'
        }
    } else { Write-Host 'Resolution service not requested. Re-run with -InstallResolutionService if desired.' }

    Get-PnpDevice -PresentOnly -Class Display | Format-Table Status,FriendlyName,InstanceId -AutoSize
    Get-Service -Name vgpusrv -ErrorAction SilentlyContinue | Format-Table Status,Name,DisplayName
    if ($needsReboot) { Write-Host 'A restart is required to finish driver setup.' }
    Write-Host 'Restart Windows normally, then run Status.ps1. No guest resolution, security status or agent readiness has been assumed.'
    Write-Host "Local transcript: $log"
} finally { Stop-Transcript | Out-Null }
