#!/bin/bash
# Read-only preliminary checks; device listing is not Windows compatibility proof.
set -u
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
    echo "The dev.4 Windows 11 ARM64 profile requires a native Apple Silicon Mac."
    exit 1
fi
qemu=""
for candidate in "${MACLAB_QEMU_BIN:-/nonexistent}/qemu-system-aarch64" /opt/homebrew/bin/qemu-system-aarch64 /usr/local/bin/qemu-system-aarch64 "$(command -v qemu-system-aarch64 || true)"; do
    if [[ -x "$candidate" ]]; then qemu="$candidate"; break; fi
done
helper=""
for candidate in "${MACLAB_SWTPM_BIN:-/nonexistent}" /opt/homebrew/bin/swtpm /usr/local/bin/swtpm "$(command -v swtpm || true)"; do
    if [[ -x "$candidate" ]]; then helper="$candidate"; break; fi
done
if [[ -z "$qemu" || -z "$helper" ]]; then
    echo "Install QEMU and swtpm (brew install qemu swtpm), or set explicit executable paths."
    exit 1
fi
"$qemu" --version | head -n 1
"$helper" --version
devices="$("$qemu" -device help 2>&1)"
backends="$("$qemu" -tpmdev help 2>&1)"
accels="$("$qemu" -accel help 2>&1)"
status=0
for device in uefi-vars-sysbus tpm-tis-device ramfb nvme virtio-net-pci; do
    if grep -Fq "$device" <<< "$devices"; then echo "Device listed: $device"
    else echo "Missing device: $device"; status=1; fi
done
# Check the actual device property instead of assuming a QEMU release version.
tpm_options="$("$qemu" -device tpm-tis-device,help 2>&1)"
if grep -Eq '^[[:space:]]*ppi[[:space:]]*=' <<< "$tpm_options"; then
    echo "TPM PPI compatibility property listed"
else
    echo "Missing tpm-tis-device ppi property; this preview requires QEMU with ppi=off support."
    status=1
fi
if grep -wq emulator <<< "$backends"; then echo "TPM emulator backend listed"
else echo "Missing TPM emulator backend"; status=1; fi
if grep -wq hvf <<< "$accels"; then echo "HVF listed"
else echo "HVF unavailable"; status=1; fi
gpu_options="$("$qemu" -device virtio-gpu-pci,help 2>&1)"
if grep -Eq '^[[:space:]]*xres[[:space:]]*=' <<< "$gpu_options" &&
   grep -Eq '^[[:space:]]*yres[[:space:]]*=' <<< "$gpu_options" &&
   grep -Eq '^[[:space:]]*edid[[:space:]]*=' <<< "$gpu_options"; then
    echo "Optional VirtIO GPU resolution properties listed (guest driver still required)"
else
    echo "Optional VirtIO GPU resolution properties not confirmed; use compatibility framebuffer."
fi
echo "Firmware (PV vars, Secure Boot, TPM2) and guest compatibility still need separate validation."
exit "$status"
