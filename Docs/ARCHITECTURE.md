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
      VM view         Cocoa frontend + stdin monitor
          |             |
      native guest    HVF or TCG guest
```

Each VM keeps a UUID directory and separate disk and identity/EFI files. VMManager
owns exactly one session in v0.1. It checks host CPU and memory, media availability,
backend compatibility and disk access before launch. The manager lock prevents two
normal app processes using the same library. It does not replace robust per-disk locks
or orphan-process detection. VZ calls execute on the main actor and use async APIs.
QEMU uses Foundation Process with a fixed executable and argument array; commands
are sent over a private stdin pipe. No host shell command is constructed from VM names
or media paths. On QEMU exit the termination handler closes handles and clears state.

## Lifecycle

Stopped → Starting → Running ↔ Paused → Stopping → Stopped.
Mac restore: Stopped → Installing → Stopped; next Start boots installed system.
Normal shutdown requests guest cooperation and waits for its exit callback.
Force stop discards guest execution state and may cause data loss. During installation,
the manager prevents manual stop or normal quit. QEMU monitor commands currently lack
acknowledgments, so lifecycle state is an optimistic representation of host requests.

## Design decisions

- SwiftPM project, macOS 14+, build a real .app with local ad-hoc signing.
- Direct Apple Virtualization.framework for Linux and Arm macOS; QEMU for Windows
  and cross-architecture guests. QEMU is independently installed by the user.
- RAW sparse disks for common persistence; different hypervisors' guest disks are not
  interchangeable without deliberate conversion and driver validation.
- NAT only, no host port forwarding by default. Keep guests and host software updated.
- No privileged helper, App Sandbox disabled, no kernel extension, no root-required install.
- One active VM to simplify ownership and resource usage; no live hardware editing.
- Original native interface instead of copying proprietary app UI.

## Milestone roadmap

1. **Compile and baseline boot on both Mac architectures.** Fix any SDK differences.
   Native Linux install → shutdown → eject → reboot. Confirm QEMU Linux HVF and TCG.
2. **Robust QEMU control:** QMP JSON protocol over private Unix socket; command IDs,
   errors, asynchronous STOP/RESUME/SHUTDOWN events, state reconciliation, startup
   timeout, watchdog and orphan-process detection. Add log rotation and cancellation.
3. **Windows guest compatibility:** validated reference firmware + guest devices,
   virtual TPM 2.0 via a separate swtpm integration, properly configured Secure Boot,
   architecture-matched drivers, documented supported installer and licensing.
4. **Guest services:** guest agent with scoped authenticated communication,
   shared clipboard, explicit shared directories, dynamic resolution, sound, device
   passthrough where supported.
5. **Storage and scheduling:** safe VM deletion/import/export, clones, snapshots
   (QEMU QCOW2 or quiesced disk copies), configurable RAM/CPU settings,
   multiple VMs and resource accounting, robust backup.
6. **Scientific desktop workflow:** optional cloud-init Linux profiles, micromamba
   environments, GROMACS tooling, SSH and SLURM integration. Install ORCA only
   from a user-authorized source and according to its license. No external packages
   or proprietary applications are bundled by this starter.

Performance goals should be measured rather than assumed. Compare native Linux VZ
and QEMU/HVF throughput, latency, RAM overhead, disk I/O and graphics. TCG is
intended for compatibility rather than production numerical simulations.
