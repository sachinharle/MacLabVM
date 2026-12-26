#!/bin/bash
# Read-only checks. Do not expose external QMP sockets or alter guest state.
set -eu
cd "$(dirname "$0")/.."
python3 - <<'PY'
import json
import pathlib
import plistlib
import subprocess

root = pathlib.Path.home() / "Library/Application Support/MacLabVM/VirtualMachines"
app = pathlib.Path("dist/MacLabVM.app/Contents/Info.plist")
if app.is_file():
    with app.open("rb") as handle:
        print("Built app:", plistlib.load(handle).get("CFBundleVersion", "?"))
else:
    print("Built app: missing in this worktree")

def process_for(path):
    try:
        pid = int(path.read_text().strip())
        if pid <= 1:
            return ""
        return subprocess.run(["ps", "-p", str(pid), "-o", "command="],
                              capture_output=True, text=True).stdout.strip()
    except (OSError, ValueError):
        return ""

found = 0
for file in sorted(root.glob("*/config.json")):
    try:
        vm = json.loads(file.read_text())
    except (OSError, ValueError):
        print("Unreadable config:", file.parent.name)
        continue
    if vm.get("guest") != "windows":
        continue
    found += 1
    folder = file.parent
    print("\nWindows VM:", vm.get("name"), "ID:", folder.name, "architecture:", vm.get("architecture"))
    profile = isinstance(vm.get("windowsARM"), dict)
    print("  Recorded Windows security profile:", "YES" if profile else "NO (legacy)")
    for name in ("windows-firmware.fd", "windows-uefi-vars.json", "tpm-state"):
        print(" ", name + ":", "present" if (folder / name).exists() else "missing")
    if profile:
        attached = vm["windowsARM"].get("guestToolsAttached") is True
        print("  Guest Tools attachment:", "YES" if attached else "NO")
        print("  Guest Tools local ISO:", "present" if (folder / "maclabvm-guest-tools-v1.iso").is_file() else "missing")
    qemu = process_for(folder / "qemu.pid")
    helper = process_for(folder / "swtpm.pid")
    print("  QEMU marker process:", "QEMU visible" if "qemu-system-" in qemu else "not detected")
    print("  TPM marker process:", "swtpm visible" if "swtpm" in helper else "not detected")
    if "qemu-system-" in qemu:
        for flag in ("-display cocoa,zoom-to-fit=on", "-device ramfb", "-device virtio-gpu-pci",
                     "-machine virt,acpi=on", "-bios", "-device uefi-vars-sysbus",
                     "-tpmdev emulator", "-device tpm-tis-device",
                     "-device tpm-tis-device,tpmdev=tpm0,ppi=off",
                     "id=guesttools,media=cdrom,format=raw,readonly=on",
                     "drive=guesttools"):
            print(" ", flag + ":", "YES" if flag in qemu else "NO")
    log = folder / "qemu.log"
    if log.is_file():
        try:
            with log.open("rb") as handle:
                handle.seek(0, 2)
                handle.seek(max(0, handle.tell() - 65536))
                tail = handle.read().decode("utf-8", "replace")
            run = tail.split("--- QEMU QMP launch ")[-1]
            print("  QMP verified TPM in latest retained launch log:",
                  "YES" if "QMP confirmed tpm0 (tpm-tis, emulator, chrtpm)" in run else "not recorded")
            if "HV_BAD_ARGUMENT" in run:
                print("  Latest launch: HVF rejected a hypervisor argument; inspect qemu.log")
        except OSError:
            print("  QEMU log unreadable")
if not found:
    print("No active-library Windows VM configurations located.")
print("\nThese are host-side configuration checks, not guest Secure Boot or TPM attestation.")
PY
