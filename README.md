# MacLabVM
**Personal macOS virtualization workbench · v0.2.0-dev.5.1 · developer preview**

MacLabVM is an original SwiftUI application that orchestrates Apple's Virtualization
framework and an independently installed QEMU. It is not a clone of or affiliated with
Parallels Desktop. This source release is intended for local development on your own Mac.

> **Status:** Ubuntu Server, concurrent native Linux, Windows 11 ARM64 installation,
> networking and high-resolution Windows display have been confirmed by the
> user on earlier builds. Guest-side TPM/Secure Boot attestation and Build 10
> macOS compilation and runtime tests remain pending.

## v0.2.0-dev.5.1 — Windows Guest Tools (Build 10)

- Optional VM-local, read-only companion ISO with original PowerShell tools.
- Stage signed ARM64 NetKVM and VirtIO GPU drivers from a separately supplied
  official driver ISO; optionally register the resolution helper. Preserve
  existing service installations. No driver binaries are bundled.
- Read-only guest status and optional explicit resolution request. No script
  execution or driver installation happens merely by attaching the ISO.
- Bring the owned QEMU Cocoa display process forward; native window ownership
  and dynamic resolution are unchanged.
- Existing Windows security state, display preferences and disk are preserved.

See [Build 10 upgrade and validation](Docs/V020_DEV51.md).

## v0.2.0-dev.5 — Display, media and recovery

- QEMU Cocoa zoom-to-fit is enabled by default, with optional fullscreen at
  startup. Requires a Cocoa-capable QEMU with zoom-to-fit (QEMU 8.2+).
- Existing Windows ARM64 guests keep the compatibility framebuffer. After
  staging the signed ARM64 display driver, opt in to experimental VirtIO GPU
  and a requested resolution in the stopped VM's display settings.
- Bounded read-only ISO 9660 EFI loader/PE inspection, with clearly labeled
  filename fallback when content is unavailable. Refuse detected mismatches on
  installer selection, creation, attach and launch. Unknown/multi-architecture
  media is permitted; Installer/driver payloads are not verified.
- In-app link and instructions for obtaining and installing the ARM64 VirtIO
  network and display driver; convenience attachment of Downloads/virtio-win.iso.
- Recovery panel and status for possible unmanaged processes, with explicit
  cleanup of rechecked exited markers. Never auto-signal a process by PID.
- Existing disks, firmware, enrolled variables and TPM files are not migrated.
  Clipboard, Windows shared folders and audio remain future work.

See [dev.5 upgrade and validation](Docs/V020_DEV5.md).

## v0.2.0-dev.4.2 — Apple Silicon TPM/HVF compatibility

User logs confirm that the secure launch reaches the TPM device, then QEMU
aborts with HV_BAD_ARGUMENT. Build 8 disables the optional TPM physical-presence
interface (PPI) for this native Windows profile, preserving TPM 2.0, imported
Secure Boot firmware/variables, HVF and the paused QMP verification gate.
Existing security state and disks are reused, not reset. PPI-related features
may be unavailable in the guest. The workaround requires QEMU exposing the
TPM device's ppi property; runtime and guest compatibility remain unverified.
See [dev.4.2 upgrade and validation](Docs/V020_DEV42.md).

## v0.2.0-dev.4.1 — Windows ARM64 launch guard

The Windows installer reported missing TPM 2.0 and Secure Boot. Its captured
QEMU command line confirmed the legacy pflash path and no TPM process.
This hotfix requires the Windows ARM64 profile for new VM creation and
native ARM64 launch, makes its firmware fields deterministic, and blocks
existing native Windows ARM64 configurations without the profile rather than
silently changing them. A new VM is required for the new security hardware.
QEMU starts paused and must report the expected TPM TIS emulator through QMP
before the app sends continue. This verifies host device configuration, not
guest detection or Secure Boot trust. No existing disks are modified.

See [dev.4.1 troubleshooting](Docs/V020_DEV41.md).

## v0.2.0-dev.4 — Windows 11 ARM64 profile

New Windows ARM64 VMs on Apple Silicon use QEMU/HVF with an independently
installed swtpm TPM 2.0 helper and a compatible, user-supplied EDK2 PV-variable
firmware build plus enrolled QEMU JSON variable template. The app imports
these files once and preserves its private UEFI and TPM state. A separate
read-only driver ISO can be attached or ejected while stopped. The manager
retains capacity and disk ownership until both emulator and helper exit.

This is preparation for Windows testing, not confirmed Windows 11 support.
The stock QEMU ARM firmware is not assumed to support the required PV variables,
Secure Boot and TPM. The app checks the JSON enrollment structure but cannot
verify trust or firmware build flags. No security requirements are bypassed.
Existing Linux/macOS and legacy Windows VMs retain their previous backend.
See [dev.4 setup and validation](Docs/V020_DEV4.md).

## v0.2.0-dev.3 — Confirmed QEMU lifecycle control

- Private QEMU Machine Protocol (QMP) over stdin/stdout; no network listener.
- Start negotiates capabilities and queries actual emulator run state.
- Pause/resume use acknowledged commands followed by a state query; shutdown
  remains a guest request until the process actually exits.
- Failed verification is reported as **Unverified state**; a live process keeps
  its resource and disk reservation. Force stop requires explicit confirmation.
- A QEMU PID marker detects possible unmanaged processes after crashes and
  conservatively blocks launch and management operations; never auto-kills.
- Additional raw UEFI firmware pair names and explicit paired firmware paths.
  Existing per-VM UEFI variables are never overwritten; size mismatches are rejected.
- Native Linux concurrency, guest configuration and disk formats remain unchanged.

See [dev.3 upgrade and QEMU checklist](Docs/V020_DEV3.md).

## v0.2.0-dev.2 — Concurrent native Linux sessions

The development branch now supports multiple Apple-native Linux VMs in the same
manager, including an installer and a running Linux guest. Each VM keeps its own
session, display, state transitions and notices. Startup reservations are taken
on the main actor before an asynchronous launch, and remain charged until the
matching session's confirmed exit or failed start. Pause retains the reservation.

Host capacity displays **configured allocations**, not live resource utilization:
guest vCPU allocations are limited to the current active logical CPU count, and
guest memory allocations are limited to physical memory minus a host reserve of
the larger of 2048 MiB or one fifth of host RAM (rounded down to MiB).
These are admission estimates, not a guarantee of OS memory availability.

On a 14-logical-CPU, 24 GiB Mac, the budget is 14 vCPUs and 19,661 MiB
(approximately 19.2 GiB) RAM. Two 4-vCPU/8192-MiB Linux VMs fit; a third
8192-MiB VM is rejected until capacity is released.

QEMU and macOS guests are still exclusive, including macOS restore. Stopped VM
settings and media can be changed while a different VM runs. Archive, restore
and clone require all VMs stopped. A copy-on-write clone has a distinct disk
file identity, but its in-guest hostname, machine ID and SSH keys may still be
duplicated; configure unique identities before concurrent network use.

See [dev.2 testing and upgrade](Docs/V020_DEV2.md).

## v0.2.0-dev.1 features

This is the first development iteration after the user-reported successful Ubuntu
Server installation using the native Apple backend. The v0.1.x data layout is
unchanged. The new `sharedFolderPath` configuration key is optional, allowing
old JSON files to decode without a migration. No disk resize or conversion is
performed. Back up any valuable VM before testing this uncompiled preview.

- Select a stopped VM and use **Manage → Edit settings** to edit the name,
  allocated vCPUs and RAM. The UUID, disk and EFI state are retained.
- **Manage → Clone** makes an independent copy-on-write disk clone of a stopped
  Apple Linux VM on APFS, with a new VM UUID and virtual MAC address. It does
  not clone macOS or QEMU VMs. The guest hostname, user accounts, SSH host keys
  and OS machine ID remain duplicated, so regenerate guest identities before
  exposing both hosts to a network. Installer media and host shares are detached
  from the clone. No fallback full-disk copy is performed.
- **Manage → Archive** moves the complete VM directory into the hidden archive
  folder inside the existing library. **Archive → Restore** brings it back.
  Archiving does not reclaim disk space or permanently delete VM data.
- **Shared directory** for Apple Linux is opt-in, read-only, and applied at
  next boot. Choose a dedicated data folder, not your home directory or VM
  library. Do not share confidential files or links pointing to them. In an
  Ubuntu guest with VirtioFS-enabled kernel:

  ```bash
  sudo mkdir -p /mnt/maclabshare
  sudo mount -t virtiofs -o ro maclabshare /mnt/maclabshare
  ls -la /mnt/maclabshare
  ```

  Unmount with `sudo umount /mnt/maclabshare`.

- Archive, restore and cloning still require all guests stopped. v0.2.0-dev.2 permits concurrent Apple Linux sessions; each must be stopped before editing its hardware.

See [v0.2.0 checklist](Docs/V020.md) for test and migration instructions.

## What this version targets

| Guest | Apple Silicon host | Intel host |
|---|---|---|
| ARM64 Linux | Apple VZ or QEMU/HVF | QEMU/TCG (slower) |
| x86-64 Linux | QEMU/TCG (slower) | Apple VZ or QEMU/HVF |
| ARM64 Windows | QEMU/HVF, experimental | QEMU/TCG, experimental |
| x86-64 Windows | QEMU/TCG, experimental | QEMU/HVF, experimental |
| ARM64 macOS | Apple VZ, compatible local IPSW | Not supported |
| Intel macOS | Not supported | Not implemented |

These are intended backend configurations, not certified operating-system compatibility
claims. Apple VZ runs only same-architecture guests. QEMU uses hardware acceleration
(HVF) for same-architecture guests and software CPU emulation (TCG) for cross-architecture
guests; the application does not silently fall back if HVF fails. Windows 11 generally
requires additional platform support, including TPM 2.0 and Secure Boot capability. This
starter does not implement virtual TPM, Secure Boot configuration, or Windows driver
installation. Do not expect a stock Windows 11 installer to complete successfully yet.

## Included

- Original native macOS control center and creation wizard.
- Guest, architecture, backend, virtual CPUs, RAM, disk capacity and local installer selection.
- Persistent JSON VM metadata; sparse writable RAW disk per VM.
- Apple: UEFI and graphical Linux; macOS restore and persistent virtual Mac identity on Apple Silicon.
- QEMU: discover local executables and EDK2 firmware, persist writable UEFI variables, use
  per-VM logs, pass arguments directly to an executable (no interpolated shell).
- Separate graphical display windows, basic keyboard/pointer, user-mode/NAT networking.
- Start, pause, resume, guest shutdown request, and explicit confirmed force stop.
- Eject/replace installer while stopped, reveal VM folder in Finder.
- Concurrent native Apple Linux guests within a resource budget; exclusive QEMU/macOS guests; manager library lock; quit protection.
- Native app-bundle packaging and ad-hoc code signing with virtualization entitlement.

Not included: snapshots, live migration, permanent VM deletion, VM import, cloning for macOS/QEMU, resource monitor,
concurrent QEMU/macOS execution, disk resizing, QMP state synchronization,
USB device passthrough, sound, guest clipboard, writable or QEMU/macOS shared folders, full 3D graphics acceleration,
seamless application integration, advanced networking, Windows virtual TPM or Secure Boot,
download manager, and distributable/Notarized DMG.

## 1. Requirements

- A real Intel or Apple Silicon Mac with macOS **14 Sonoma or newer**.
- Native Terminal (do not run a Rosetta x86 shell on Apple Silicon).
- Xcode 15+ or Command Line Tools with a macOS 14+ SDK; full Xcode recommended.
- 8 GiB host RAM minimum recommended for a small Linux VM; 16 GiB or more recommended
  for macOS and Windows. Keep several GiB available for macOS itself.
- Sufficient disk space for installation files and growing disk images. A 32 GiB sparse
  image starts small, but may consume its full logical capacity as the guest writes.
- Hypervisor support on the host, especially an Intel Mac.
- QEMU only for the QEMU backend; Homebrew recommended.

No paid Apple developer account is needed for the locally built, ad-hoc signed application.
Do not disable SIP, Gatekeeper, or other system security controls.

## 2. Install dependencies

On the Mac, open Terminal and install Apple developer tools if missing:

```bash
xcode-select --install
```

Alternatively install and open Xcode from the Mac App Store. Complete any first-run prompts.
Check your tools:

```bash
xcode-select -p
swift --version
uname -m
```

Install Homebrew if needed using the official instructions at https://brew.sh/.
Then install QEMU:

```bash
brew install qemu
qemu-system-aarch64 --version
qemu-system-x86_64 --version
```

Apple Silicon Homebrew normally uses /opt/homebrew, Intel /usr/local. The app checks both
paths and /opt/local, so Finder launches do not depend on your shell PATH.

## 3. Build and launch

Unzip the source. From the extracted MacLabVM directory:

```bash
cd MacLabVM-v0.2.0-dev.4
./Scripts/check-host.sh
swift test
./Scripts/build-app.sh
open dist/MacLabVM.app
```

If executable permissions did not survive extraction, run
`chmod +x Scripts/*.sh` first.

The script builds the app for the native architecture of the current Mac, copies the
executable into a normal macOS .app bundle, adds Info.plist, and signs with
`com.apple.security.virtualization`. The app is a local development build; it is not
notarized or distributed as an installer. The app does not use the App Sandbox, so it can
access explicitly selected installation media and run external QEMU. Only run on your own
trusted Mac and use installers you trust.

Optional universal build (full Xcode recommended; not verified in this environment):

```bash
./Scripts/build-app.sh --universal
lipo -archs dist/MacLabVM.app/Contents/MacOS/MacLabVM
```

A native build on each architecture is the simplest initial route. Open Package.swift in
Xcode for source editing, but use the build script to run an entitled app; simply
`swift run` does not apply the required virtualization signature.

## 4. First smoke test: native Linux

Use an official Ubuntu Server/Desktop, Fedora, or Debian **UEFI-bootable ISO** matching the
host architecture. On Apple Silicon choose arm64/aarch64; on Intel choose amd64/x86_64.
Not every distro ISO or display driver works on every virtual hardware configuration.

1. Click **Create a virtual machine**.
2. Choose Linux, host architecture and Apple Virtualization.
3. Use 2 vCPUs, 4096 MiB RAM, a 32 GiB disk (or adjust for your Mac).
4. Browse to the installer ISO. MacLabVM references it in place, read-only. Keep it accessible.
5. Click Create, then Start. The VM display opens in a separate native window.
6. Install Linux to the virtual disk, not any attached installer. Shut down from the guest.
7. Once stopped, Eject the ISO and Start again. Verify the installed OS boots and retains files.
8. Test Pause, Resume, and normal Shut down. Check that status returns to Stopped.
9. Quit, reopen, and verify the VM persists.

If the firmware does not automatically use the installer, inspect its EFI boot manager,
select the USB installation device, or try a known-compatible ISO. Do not erase a real host
disk; the app provides only the VM's internal RAW disk and selected read-only media.

## 5. QEMU and Windows experiments

Create a new Linux VM with QEMU first. Pick same-architecture for HVF, or another CPU
architecture for TCG. Attach a matching ISO and Start. QEMU owns a separate Cocoa display
window. The manager controls it via QMP over private stdin/stdout pipes, not a
network listener. Running and paused reflect confirmed emulator state and events,
not guest OS boot readiness. If a guest ignores shutdown, resume it if paused and
use its own shutdown menu. Only use Force stop as a last resort.

QEMU searches for these UEFI firmware files in its share directory:
- ARM64: edk2-aarch64-code.fd and either edk2-aarch64-vars.fd (preferred) or edk2-arm-vars.fd.
- x86-64: edk2-x86_64-code.fd and either edk2-x86_64-vars.fd or edk2-i386-vars.fd.
- Other matching raw pairs: AAVMF_CODE.fd/AAVMF_VARS.fd (ARM64),
  OVMF_CODE_4M.fd/OVMF_VARS_4M.fd or OVMF_CODE.fd/OVMF_VARS.fd (x86-64).

If only x86-64 code is present, a compatible raw x86-64 variable-store template is still required by this backend. Inspect the installed firmware files/descriptors; do not use the ARM template for x86-64. The current version does not implement combined firmware or JSON-backed UEFI variable storage.

If a custom install uses different paths, quit MacLabVM and launch explicitly from Terminal:

```bash
MACLAB_QEMU_BIN="/path/to/bin" \
MACLAB_QEMU_SHARE="/path/to/share/qemu" \
  ./dist/MacLabVM.app/Contents/MacOS/MacLabVM
```

Set directories for those two variables. Alternatively, set both
`MACLAB_QEMU_CODE` and `MACLAB_QEMU_VARS` to explicit raw firmware filenames
from a matched distribution and architecture. MacLabVM cannot validate their
binary compatibility. Firmware code is read-only and a private template copy
becomes qemu-vars.fd. Preserve this file when backing up your VM. A differing
template size will block startup; equal size alone does not prove compatibility.
Modern QEMU builds with Cocoa and HVF support are expected. If the emulator fails, use
Open VM folder in Finder and read qemu.log. If the app was abnormally terminated, check
whether its QEMU process is still running before reopening an affected disk.
Dev.3 writes qemu.pid and blocks starts if an inactive VM has a live or ambiguous
PID marker. PID reuse is possible; older QEMU launches may not have a marker.
Never delete a marker to bypass a genuinely running process.

Windows: obtain official architecture-appropriate media and a valid license.
New Windows ARM64 VMs on Apple Silicon use the dev.4 security profile, which
requires swtpm, compatible EDK2 PV-variable firmware and an enrolled JSON template.
The legacy Windows experiments do not have TPM/Secure Boot integration.
The NVMe disk, RAM framebuffer, USB input and VirtIO networking are experimental;
signed ARM64 drivers may be needed. Do not bypass Windows requirements.
Follow [the dev.4 setup and test guide](Docs/V020_DEV4.md).

## 6. macOS virtual machines (Apple Silicon only)

Use a **compatible Apple-hosted macOS restore IPSW**, not a macOS installation ISO or
iPhone/iPad firmware. The restore image must be supported by the host Mac and host OS.
Obtain it from Apple's official distribution mechanisms; see Apple's restore-image
documentation below. No restore or guest OS images are bundled.
Respect Apple's macOS license and use eligible Apple hardware.

1. Create a macOS VM with Apple Virtualization and ARM64. Start with 4 vCPUs,
   8192 MiB RAM, 64+ GiB disk, subject to actual image requirements and available host RAM.
2. Attach the local IPSW and click Install macOS. The installer validates compatible
   hardware model/minimum CPU/RAM, creates a persistent machine ID and auxiliary storage,
   then invokes Apple's restore API.
3. Wait for the restore to finish. Do not quit or stop during restore. No percentage
   progress UI is included; restore can take a long time.
4. When the app reports success, Eject the IPSW and click Start to boot the virtual Mac.
5. Complete macOS setup inside the display window.

If an IPSW restore leaves partial virtual hardware metadata, the app refuses to overwrite
the VM. Preserve the folder if needed and create a fresh VM for another installation.
Intel macOS guests are outside this initial implementation; macOS-on-non-Apple-hardware
and cross-architecture macOS emulation are not supported here.

## 7. Data location and backups

```text
~/Library/Application Support/MacLabVM/VirtualMachines/
  <UUID>/
    config.json        # VM configuration, installer path
    disk.raw           # sparse guest data disk
    efi-vars.bin       # Apple Linux UEFI variables
    qemu-vars.fd        # QEMU UEFI variables (QEMU VMs only)
    qemu.log            # QEMU launch and monitor output
    mac-hardware.bin    # macOS VM hardware model
    mac-machine-id.bin  # persistent macOS VM identifier
    mac-auxiliary.bin   # macOS VM auxiliary storage
    mac-installed       # completed restore marker
```

Only the relevant files are generated for each backend. Never edit VM files while running.
To back up, fully shut down the guest, quit MacLabVM, and copy the entire VM folder with
a tool that understands sparse files. Do not share macOS machine IDs across VMs. The reversible Archive tool moves a stopped VM into the hidden .archive subdirectory
under VirtualMachines. Restore it in the Archive view. It is not a backup
or snapshot, so keep independent backups.
Rebuilding the app does not modify this location.

## 8. Project architecture

```text
MacLabVM/
├── Package.swift
├── Sources/
│   ├── VMCore/
│   │   ├── VMConfiguration.swift   # guest/backend/architecture and validation
│   │   ├── VMStore.swift           # JSON, paths, sparse disk image
│   │   └── QEMUPlan.swift          # QEMU executable/firmware and argument planning
│   └── MacLabVM/
│       ├── MacLabVMApp.swift       # SwiftUI application and quit protection
│       ├── ControlCenter.swift     # VM list, hardware, controls
│       ├── CreateVMView.swift      # VM creation form
│       ├── VMManager.swift         # state, persistence and lifecycle orchestration
│       ├── Session.swift           # backend protocol
│       ├── AppleSession.swift      # Virtualization.framework
│       └── QEMUSession.swift       # external QEMU + QMP control
├── Resources/                      # Info.plist, virtualization entitlement
├── Scripts/                        # check-host, build-app
├── Tests/VMCoreTests/               # validation, persistence, planner tests
└── Docs/                           # architecture and target-Mac smoke checklist
```

See [Architecture](Docs/ARCHITECTURE.md) and [Validation checklist](Docs/VALIDATION.md).

## 9. Troubleshooting

| Symptom | What to check |
|---|---|
| Swift/Xcode not found | Xcode or Command Line Tools, xcode-select -p, swift --version |
| Build/availability error | Full Xcode 15+ or newer; macOS SDK 14+; copy the first compiler diagnostic |
| Apple backend unavailable | Real Mac, host support, native architecture, signed .app rather than swift run |
| Virtualization entitlement error | codesign -d --entitlements :- dist/MacLabVM.app |
| QEMU executable not found | brew install qemu; check-host script or custom directory variables |
| QEMU stops immediately | qemu.log in VM folder; accelerator, firmware, hardware arguments |
| Black Linux display | Architecture-correct ISO, UEFI compatibility, guest graphics support |
| VM boots installer again | Fully shut down; eject installer; boot disk |
| Disk write error | Host free space, folder access, no other process using disk |
| Windows 11 compatibility error | Verify the dev.4 firmware, TPM and signed ARM64 drivers; Windows compatibility remains unverified |
| macOS restore incompatible | Correct Apple host/OS, compatible restore file, CPU and RAM requirements |

## Upstream documentation

- Apple Virtualization: https://developer.apple.com/documentation/virtualization
- Apple graphical Linux setup: https://developer.apple.com/documentation/virtualization/running-gui-linux-in-a-virtual-machine-on-a-mac
- macOS restore and installation: https://developer.apple.com/documentation/virtualization/installing-macos-on-a-virtual-machine
- QEMU invocation: https://www.qemu.org/docs/master/system/invocation.html
- QEMU QMP: https://www.qemu.org/docs/master/interop/qemu-qmp-ref.html
- Homebrew: https://brew.sh/

The repository contains original application source and does not bundle QEMU, guest drivers,
firmware or commercial OS images. QEMU and external software retain their own licenses.
This is a personal-use project; no public distribution license is assumed for this source.
