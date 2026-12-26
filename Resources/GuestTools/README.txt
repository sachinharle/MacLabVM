MacLabVM Guest Tools 0.1.0 (dev.5.1)
====================================
Personal developer preview for Windows 11 ARM64 on QEMU/HVF.

This companion disc contains only MacLabVM-authored PowerShell scripts, not
third-party drivers or a bootable Windows installer. Use the official VirtIO
driver ISO, attached separately. No files are downloaded and no security
settings are weakened.

1. Boot your installed Windows guest, preferably with Compatibility
   framebuffer until the signed ARM64 GPU driver has been staged.
2. Open native ARM64 Windows PowerShell as Administrator.
3. Find the MACLABTOOLS disc letter (Get-Volume). Review the scripts first.
   For example, if the tools disc is E: and the trusted VirtIO disc is D:

   powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File E:\Install.ps1 -DriverRoot D:\ -InstallResolutionService

   Omit -InstallResolutionService to stage/install only the network and GPU
   drivers. Omit -DriverRoot to auto-detect one optical VirtIO disc.
   RemoteSigned is scoped to the new process; no persistent policy is changed.
   If your policy blocks local scripts, do not weaken it; use the existing
   manual trusted-driver workflow. The scripts are not independently signed.

4. Restart normally. Do not switch to VirtIO GPU until driver staging succeeds.
   Existing vgpusrv registrations are preserved, even if stopped.
5. Run read-only status from the logged-in Windows desktop:

   powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File E:\Status.ps1

6. Optional one-shot resolution request after switching to VirtIO GPU:

   powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File E:\SetResolution.ps1 -Resolution 1920x1080 -DriverRoot D:\

   Resolution and agent behavior depend on Windows, drivers and QEMU. Verify
   desktop/active signal resolution. Use Compatibility framebuffer if blank.

The tools never delete existing drivers, reset TPM/UEFI, bypass Windows
requirements, download dependencies, upload logs, create an auto-logon task or reboot
without the user. Drivers are sourced from your official VirtIO ISO:
https://virtio-win.github.io/install/windows-arm64
https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/latest-virtio/virtio-win.iso
PnPUtil: https://learn.microsoft.com/windows-hardware/drivers/devtest/pnputil-command-syntax
Resolution service: https://github.com/virtio-win/virtio-win-guest-tools-installer/issues/86

Logs stay inside the guest under ProgramData\MacLabVM\Logs. Inspect locally
and share only relevant output with no identifiers, secrets or license keys.
