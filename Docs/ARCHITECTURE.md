# Architecture and next milestones

## Data and control flow

```
  SwiftUI ControlCenter / CreateVMView
                 |
               VMManager
                 |---------------- VMStore (JSON / sparse RAW)
                 |
              VMSession
          +------+------+
          |             |
      AppleSession   QEMUSession
          |             |
      Apple VZ        Process (external QEMU)
      VM view         Cocoa frontend + private QMP
          |             |
      native guest    HVF or TCG guest
```

Each VM keeps a UUID directory and separate disk and identity/EFI files. VMManager
owns a UUID-keyed set of sessions since v0.2.0-dev.2. It checks host CPU and memory, media availability,
backend compatibility and disk access before launch. The manager lock prevents two
normal app processes using the same library. Dev.3 adds conservative QEMU PID-marker
checks but does not replace robust external per-disk locks. VZ calls execute on the main actor and use async APIs.
QEMU uses Foundation Process with a fixed executable and argument array; commands
and replies are exchanged as QMP JSON over private stdin/stdout pipes. stderr is logged. No host shell command is constructed from VM names
or media paths. On QEMU exit the termination handler closes handles and clears state.

## Lifecycle

Stopped → Starting → Running ↔ Paused → Stopping → Stopped.
Mac restore: Stopped → Installing → Stopped; next Start boots installed system.
Normal shutdown requests guest cooperation and waits for its exit callback.
Force stop discards guest execution state and may cause data loss. During installation,
the manager prevents manual stop or normal quit. QMP commands are identified by UUID,
have response timeouts and negotiate capabilities before query-status. Pause/resume
require a follow-up query-status; failed verification retains run ownership and
reports an unverified state. A shutdown request is not a successful guest shutdown.
Only actual process termination releases that session's reservation.

## Design decisions

- SwiftPM project, macOS 14+, build a real .app with local ad-hoc signing.
- Direct Apple Virtualization.framework for Linux and Arm macOS; QEMU for Windows
  and cross-architecture guests. QEMU is independently installed by the user.
- RAW sparse disks for common persistence; different hypervisors' guest disks are not
  interchangeable without deliberate conversion and driver validation.
- NAT only, no host port forwarding by default. Keep guests and host software updated.
- No privileged helper, App Sandbox disabled, no kernel extension, no root-required install.
- Concurrent Apple-native Linux sessions only; QEMU/macOS exclusive; no live hardware editing.
- Original native interface instead of copying proprietary app UI.

## Milestone roadmap

1. **Compile and baseline boot on both Mac architectures.** Fix any SDK differences.
   Native Linux install → shutdown → eject → reboot. Confirm QEMU Linux HVF and TCG.
2. **Robust QEMU control (dev.3 implemented; runtime validation pending):** QMP JSON
   over private inherited pipes; command IDs, errors, asynchronous events, state
   queries, startup timeouts and conservative PID-marker checks. Future: robust
   process identity/reconnect, periodic health checks, log rotation and cancellation.
3. **Windows guest compatibility (dev.4 source preview):** ARM64-only native
   profile with imported PV-variable firmware and JSON enrollment, supervised
   swtpm and secondary driver ISO. Firmware/OS/driver compatibility must be
   validated before calling it supported; x86 Windows stays experimental.
4. **Guest services:** guest agent with scoped authenticated communication,
   shared clipboard, explicit shared directories, dynamic resolution, sound, device
   passthrough where supported.
5. **Storage and scheduling:** safe VM deletion/import/export, clones, snapshots
   (QEMU QCOW2 or quiesced disk copies), configurable RAM/CPU settings,
   further multi-VM recovery and live resource monitoring, robust backup.
6. **Scientific desktop workflow:** optional cloud-init Linux profiles, micromamba
   environments, GROMACS tooling, SSH and SLURM integration. Install ORCA only
   from a user-authorized source and according to its license. No external packages
   or proprietary applications are bundled by this starter.

Performance goals should be measured rather than assumed. Compare native Linux VZ
and QEMU/HVF throughput, latency, RAM overhead, disk I/O and graphics. TCG is
intended for compatibility rather than production numerical simulations.


## Current runtime ownership (v0.2.0-dev.3)

VMManager stores one ActiveRun per VM UUID, including the exact configuration
snapshot, disk file identity, unique run generation and backend session. The
main actor evaluates VMResourceBudget and installs the reservation before an
async start can yield. Every lifecycle or exit callback must match the VM UUID
and generation. The dictionary is the single authoritative source of active
capacity; it is not mirrored into a separate counter. Session notices are
indexed by UUID. QEMU writes a process PID marker; no runtime session or QMP
connection is automatically restored.

The same generation is captured for the destructive force-stop confirmation.
The user may switch VM selection or windows while the confirmation is open; an
expired target is rejected rather than using the currently selected VM.

The disk device/inode identity check protects against aliases to an already
reserved disk in this manager. It does not protect against every external process,
manual path changes, or orphaned QEMU. The library lock and existing QEMU locking
remain important; the new PID marker guard can block potential orphans but does
not identify every external owner, reconnect or kill a process.


## Windows ARM64 profile ownership (dev.4)

The optional WindowsARMProfile is persisted at VM creation. VMStore imports
firmware into a read-only file, imports the JSON variable store for private
writes, and creates tpm-state. The runtime uses that private copy rather
than the original template. QEMUPlan selects either legacy pflash or the
new PV variable firmware path. TPMSession owns a separate foreground Process,
a unique relative Unix socket, state lock and PID/log files. A managed
reservation outlives either child until both have exited. If TPM stops while
QEMU is active, the manager reports an unverified state. If either child
persists after stop, the VM stays reserved. PID checks are conservative only
and do not replace disk/state locks or prove external process identity.

## Display, media and recovery (dev.5)

The optional qemuDisplay metadata is decoded as nil for earlier configurations.
Its effective defaults preserve the previous GPU for each guest and enable host
window scaling. VMStore.editSettings only updates metadata. For the Windows
ARM64 profile, the opt-in graphics mode is independent of the still-mandatory
TPM and UEFI state. Requested EDID dimensions do not attest the actual guest
resolution. No GPU hot-plug, 3D, or guest integration is claimed.

InstallerArchitecture reads at most 1 MiB per directory and a bounded volume
descriptor range through a read-only handle. ISO9660 EFI/BOOT loader names are
confirmed against PE machine fields. Unsupported layouts (including UDF-only
and El Torito-only), missing evidence, and truncated content fall back to
filename hints or unknown. A single-architecture mismatch is rejected; both
architectures and unknown are permitted. No files are mounted or executed,
and the probe does not validate signatures or OS payloads.

QEMURecovery remains a marker-based conservative guard. The UI periodically
snapshots inactive active-library and archived QEMU markers. The snapshot is
never trusted for launch admission or file mutation. Recovery cleans only
rechecked exited markers, never signals unmanaged PIDs, and keeps live/invalid
markers blocked. Missing markers are not proof that no external emulator owns
a disk; external manual QEMU launches remain unsupported. Explicit stop
controls are only used for sessions directly owned by this manager.
