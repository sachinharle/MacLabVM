# v0.2.0-dev.5.1 — Windows Guest Tools preview (Build 10)

- Create a read-only companion ISO at app build time, attach/eject only while
  stopped, and preserve it when archiving a VM.
- Backward-compatible optional attachment metadata; no disk, TPM, UEFI or
  display changes to existing configurations.
- ARM64 driver and optional resolution service installer, read-only guest
  diagnostics and one-shot resolution request, using separately obtained
  signed VirtIO files.
- Bring existing QEMU display process forward. No embedded display or automatic
  display synchronization yet.
- Added regression test sources and validation instructions. Mac and Windows
  execution not tested in the Linux workspace.

# v0.2.0-dev.5 — Display, media and recovery (Build 9)

- Preserve Build 8 Windows installation baseline and security profile.
- Persist optional QEMU display settings; default to zoom-to-fit and windowed,
  retain the RAM framebuffer for Windows ARM64.
- Offer opt-in VirtIO GPU and requested resolution, with explicit driver staging
  acknowledgement when switching away from compatibility graphics.
- Inspect installer EFI executable machine headers on bounded ISO9660 reads,
  fall back to filename hints, reject mismatched architectures and allow unknowns.
- Provide upstream VirtIO driver link, folder/command guidance and local ISO shortcut.
- Expose process marker recovery panel and refresh; remove only confirmed exited
  markers after rechecking. Live and ambiguous markers block operations.
- Updated tests, host feature probes, inspector and upgrade checklist.
- Deferred: clipboard, shared Windows folders, audio, 3D acceleration, dynamic
  guest resize and Retina guarantees. New code requires Mac validation.

# v0.2.0-dev.4.2 — Apple Silicon TPM/HVF compatibility

- Native Windows ARM64 profile explicitly disables the optional TPM PPI region,
  retaining the persistent swtpm 2.0 backend and TIS device.
- Keep HVF, PV UEFI, enrolled variables, and pre-boot QMP TPM verification.
- Host preflight and running-process inspector report the PPI compatibility option.
- UI discloses the PPI limitation; build number 8, no on-disk migration or reset.
- Added launch-plan regression assertion; on-device compilation and validation pending.

# v0.2.0-dev.4.1 — Windows ARM64 launch guard

- Block native Windows ARM64 creation and launch when TPM/PV-UEFI profile is
  absent. Legacy metadata and archive/restore remain available.
- Deterministically derive the required form from guest and architecture;
  suggest the verified filenames in the user's firmware folder if both exist.
- Boot secure Windows guests paused; confirm tpm0 via query-tpm before continue.
- Read-only diagnostic script and visible build number (7).
- Windows guest compatibility and new Swift code still need Mac validation.

# v0.2.0-dev.4 — Experimental Windows 11 ARM64 security profile

- New backward-compatible Windows ARM profile restricted to native Apple Silicon.
- Immutable per-VM imported EDK2 firmware and private persistent QEMU v2 UEFI
  JSON store; structural checks for enrolled PK, KEK, db, dbx. Firmware flags,
  certificate chain and actual Secure Boot enforcement remain guest tests.
- Foreground swtpm 2.0 process, locked state directory and unique private Unix
  socket; QEMU tpm-tis-device and uefi-vars-sysbus launch arguments.
- Reservations retained until both processes exit. PID guards check both child
  markers; no automatic reset or kill based on a PID file.
- Separate read-only driver ISO attachment; minimum resource validation and
  native profile defaults. No migration of old Windows or Linux VMs.
- Added XCTest sources, host capability script, firmware preparation instructions,
  and manual verification checklist. Dev.3 was reported working by the user;
  dev.4 compilation and Windows installation remain pending.

# v0.2.0-dev.3 — Confirmed QEMU lifecycle control

- Replace the human monitor with private QMP pipes, bounded JSON framing,
  unique request IDs, protocol negotiation and request timeouts.
- Confirm QEMU run/pause state with query-status; handle lifecycle events.
- Report Unverified state and retain reservation if monitor verification fails.
- Request graceful powerdown and wait for actual exit; explicit force stop uses
  QMP quit, then SIGTERM if needed, without claiming a still-live child stopped.
- Add conservative PID-marker guards, additional raw UEFI filename pairs and
  explicit paired overrides; reject existing variable-store size mismatches.
- Add QMP codec and firmware/argument regression tests. No migrations.
- The user's dev.2 concurrent VM checklist passed on their Mac. Dev.3 Mac
  compilation and QEMU runtime tests remain pending.

# v0.2.0-dev.2 — Native Linux multi-VM scheduler

- Replaced single session ownership with a per-VM runtime map keyed by UUID.
- Introduced a pure CPU/RAM budget policy and synchronous pre-launch reservations.
- Concurrent Apple-native Linux guests are admitted if their total configured
  resources fit. QEMU and macOS guests remain exclusive.
- Per-run generation IDs prevent delayed callbacks and stale force-stop
  confirmations from affecting a replacement session or a different VM.
- All capacity remains reserved through startup, pause and stop transitions.
- Added active disk file identity comparison to reject duplicate writable
  disks (including hard links and symlinks) within the running manager.
- Per-VM controls, status and notices; host allocation display; quit protection
  across every active VM. Settings/media edits allowed only for the stopped VM.
- Added resource-budget unit tests. New Swift code and multi-VM runtime behavior
  are pending compilation and testing on actual Mac hardware.
- No changes to persisted VM configuration or disk format.

# v0.2.0-dev.1 — First management and integration iteration

- Added backward-compatible optional `sharedFolderPath` in VM configuration.
- Added stopped-VM name, vCPU, and RAM editing with host resource checks.
- Added reversible archive and restore; no permanent deletion.
- Added APFS copy-on-write disk cloning of stopped native Apple Linux guests.
  Clone gets a new VM UUID; shared directory and installer are detached.
- Added explicit read-only VirtioFS host directory sharing for Apple Linux.
- Added tests for legacy config decoding, settings persistence, share restrictions,
  archive/disk preservation, and APFS clone independence.
- Single-session restriction retained. No disk resize, Windows TPM, or multi-VM
  scheduler in this iteration; these remain future milestones.
- macOS SDK compilation and runtime test of the new code pending.

# v0.1.1 — Build and firmware discovery hotfix

Based on the Apple Silicon target-Mac build log: macOS 27.3.1,
Swift 6.4.4, QEMU 11.2.0.

- Replaced the invalid auxiliary storage initializer with Apple's documented
  `VZMacAuxiliaryStorage(url:)`.
- Recognizes the ARM variable-store filename present on the target host, while
  retaining legacy filename discovery.
- Accepts two known x86-64 raw variable-store filename conventions and returns
  a clear diagnostic if a compatible code/template pair cannot be located.
- Added an ARM firmware filename regression test source.
- Bumped the app bundle version.

The build failure in v0.1.0 was confirmed on the user's Mac. The fix is based on
that compiler output and the documented replacement initializer. This updated
source has not yet been compiled on macOS. No VM data has been modified.
x86-64 firmware discovery still depends on obtaining a matching raw template;
the host listing did not establish that one is installed.
