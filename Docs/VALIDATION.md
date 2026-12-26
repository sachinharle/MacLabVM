# v0.2.0-dev.5.1 validation

The user confirmed Build 9 higher-resolution Windows operation after VirtIO
graphics driver and resolution-helper setup. Build 10 includes GuestToolsTests
for optional profile decoding, argument preservation, media validation and
storage/archive behavior. Local checks are static only; Swift/Xcode, hdiutil
and Windows PowerShell are not available in this workspace. Follow the
[Build 10 checklist](V020_DEV51.md) on the target Mac.

# v0.2.0-dev.5 validation

Build 8 completed a Windows 11 ARM64 installation on the user's Mac, as reported
by the user; previous screenshots confirmed QMP TPM initialization, and the
network driver was required during OOBE. Guest security attestation is pending.
Build 9 adds display/ISO/recovery regression tests in Dev5Tests.swift and a
manual checklist in [V020_DEV5.md](V020_DEV5.md). Local checks are source/static
checks only; no Swift compiler, Xcode or macOS HVF runtime is available here.

# v0.2.0-dev.4.2 validation

User provided repeated QEMU status 6 failures with HV_BAD_ARGUMENT at
tpm-tis-device initialization after the secure profile was created. Build 8
uses the documented ppi=off device property. Source regression tests verify
that the TPM device, emulator backend, PV variables and HVF remain configured.
The target Mac must verify the new configuration and actual guest TPM/Secure
Boot recognition. See [V020_DEV42.md](V020_DEV42.md).

# v0.2.0-dev.4.1 validation

The user's prior command line confirmed a legacy Windows launch without
TPM or PV firmware. New regression cases and launch guards have been added;
macOS compilation and runtime checks remain pending. See [V020_DEV41.md](V020_DEV41.md).

# v0.2.0-dev.4 validation

User reports dev.3 worked on their Apple Silicon host. New Windows security
profile, TPM child ownership, firmware import and resource validation test
sources are included; no Swift compiler or real VM runtime exists here.
Follow [V020_DEV4.md](V020_DEV4.md); Windows readiness and Secure Boot are
unverified.

# v0.2.0-dev.3 validation

The dev.2 concurrent VM checklist passed on the user's Apple Silicon Mac.
The dev.3 QMP parser/firmware/argument tests have been added but not executed
in this Linux development workspace. The new runtime must be compiled and
tested on a Mac with QEMU. Follow [V020_DEV3.md](V020_DEV3.md).

# v0.2.0-dev.2 validation

The source iteration and new resource-budget XCTest cases require execution on
a real Mac. No Swift compiler is installed in the Linux development workspace.
Git history, archive integrity and build script/plist syntax checks are not
substitutes for compiling or testing VMs. Follow [V020_DEV2.md](V020_DEV2.md).

# v0.2.0-dev.1 validation

The user confirmed the v0.1.x native ARM64 app compiled, was correctly signed,
and installed an Ubuntu Server guest successfully. This confirms that tested
baseline on that Mac, not the new feature implementation. The new source was
not compiled here (Linux workspace without Swift/Xcode). Run the full new
checklist in [V020.md](V020.md).

# Validation status

At delivery, the execution environment was Linux without Swift, the macOS SDK, or QEMU.
The following checks were performed locally: Bash syntax, plist structure and required
entitlement, package file presence and archive integrity. These do not verify Swift
compilation or VM behavior. The XCTest sources are included but not executed.

## On the first target Mac

Run from the extracted project directory:

```bash
./Scripts/check-host.sh
swift test
./Scripts/build-app.sh
codesign -d --entitlements :- dist/MacLabVM.app
open dist/MacLabVM.app
```

If something fails, record macOS version, native architecture, Xcode/Swift version,
the first compiler or launch error, and the applicable QEMU log. Do not send VM
disk images, passwords, or license keys.

## Manual smoke matrix (all pending)

| Test | Apple Silicon | Intel Mac |
|---|---|---|
| Native build + signed app launch | Pending | Pending |
| Creation, JSON reopen, duplicate-start rejection | Pending | Pending |
| Native Linux ISO boot and install | Pending | Pending |
| Linux installed disk reboot, NAT, keyboard, pointer | Pending | Pending |
| Native pause / resume / shutdown | Pending | Pending |
| QEMU native Linux ISO boot (HVF) | Pending | Pending |
| QEMU cross-architecture Linux ISO boot (TCG) | Pending | Pending |
| QEMU monitor controls and process exit handling | Pending | Pending |
| macOS IPSW restore and installed VM boot | Pending | Not supported |
| Windows installer experiment + device/driver checks | Pending | Pending |
| Universal application build and architecture slices | Pending | Pending |

Add results and exact OS/QEMU versions after testing; never treat these pending
compatibility configurations as validated. Start with disposable guests and preserve
backups before running meaningful workloads.
