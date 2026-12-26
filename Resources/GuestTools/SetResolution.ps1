# Optional one-shot resolution test. No registry edits or services are changed.
[CmdletBinding()]
param(
    [ValidateSet('1280x720','1920x1080','2560x1440','2560x1600')]
    [string]$Resolution = '1920x1080',
    [string]$DriverRoot
)
. (Join-Path $PSScriptRoot 'Common.ps1')
Assert-WindowsARM64
$display = @(Get-PnpDevice -PresentOnly -Class Display | Where-Object {
    $_.InstanceId -like 'PCI\VEN_1AF4&DEV_1050*' -and $_.Status -eq 'OK'
})
if ($display.Count -eq 0) { throw 'No healthy VirtIO GPU found. Keep compatibility framebuffer until the driver is ready.' }
$relative = 'viogpudo\w11\ARM64\viogpures.exe'
$root = Resolve-VirtioRoot $DriverRoot @($relative)
$exe = Join-Path $root $relative
Assert-TrustedVirtioFile $exe
$width,$height = $Resolution.Split('x')
Write-Host "Requesting $Resolution from the upstream resolution utility."
& $exe $width $height
if ($LASTEXITCODE -ne 0) { throw "Resolution utility returned $LASTEXITCODE." }
Start-Sleep -Seconds 2
Get-DesktopBounds | Format-Table -AutoSize
Write-Host 'Verify Windows Advanced display; successful execution does not prove the requested mode applied.'
