# Read-only guest diagnostics. Run in the logged-in desktop session.
. (Join-Path $PSScriptRoot 'Common.ps1')
Write-Host '=== MacLabVM Guest Tools 0.1.0 ==='
Write-Host '=== Display adapters ==='
try { Get-PnpDevice -PresentOnly -Class Display | Format-Table Status,FriendlyName,InstanceId -AutoSize } catch { Write-Warning $_.Exception.Message }
try { Get-CimInstance Win32_VideoController | Format-List Name,DriverVersion,CurrentHorizontalResolution,CurrentVerticalResolution } catch { Write-Warning $_.Exception.Message }
Write-Host '=== Desktop bounds (may be logical pixels when DPI scaling is not 100%) ==='
try { Get-DesktopBounds | Format-Table -AutoSize } catch { Write-Warning $_.Exception.Message }
Write-Host '=== Network adapters ==='
try { Get-NetAdapter | Format-Table Name,InterfaceDescription,Status,LinkSpeed -AutoSize } catch { Write-Warning $_.Exception.Message }
Write-Host '=== Resolution service and agent ==='
$service = Get-Service -Name vgpusrv -ErrorAction SilentlyContinue
if ($service) { $service | Format-Table Status,Name,DisplayName } else { Write-Host 'vgpusrv not registered.' }
$agent = Get-Process -Name viogpuap -ErrorAction SilentlyContinue
if ($agent) { $agent | Format-Table Id,ProcessName,SessionId } else { Write-Host 'viogpuap process not detected.' }
Write-Host '=== TPM and Secure Boot (run as administrator for complete checks) ==='
try { Get-Tpm | Select-Object TpmPresent,TpmReady,TpmEnabled,TpmActivated | Format-List } catch { Write-Warning $_.Exception.Message }
try {
    $tpm = Get-CimInstance -Namespace root/CIMV2/Security/MicrosoftTpm -ClassName Win32_Tpm
    $tpm | Select-Object SpecVersion | Format-List
} catch { Write-Warning $_.Exception.Message }
try { Write-Host "Secure Boot: $(Confirm-SecureBootUEFI)" } catch { Write-Warning $_.Exception.Message }
Write-Host 'Compare desktop and active signal mode in Windows Advanced display. No status is uploaded.'
