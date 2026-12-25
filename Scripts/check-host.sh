#!/bin/bash
set -u
if [[ "$(uname -s)" != Darwin ]]; then
  echo "Requires macOS 14+; run this on the target Mac."
  exit 1
fi
echo "macOS: $(sw_vers -productVersion)"
echo "CPU: $(uname -m)"
echo "Logical CPUs: $(sysctl -n hw.logicalcpu)"
echo "RAM bytes: $(sysctl -n hw.memsize)"
echo "Translation mode: $(sysctl -in sysctl.proc_translated 2>/dev/null || echo 0)"
echo "Hypervisor available: $(sysctl -n kern.hv_support 2>/dev/null || echo unknown)"
echo
swift --version 2>/dev/null || echo "Swift missing"
xcode-select -p 2>/dev/null || echo "Xcode tools missing"
echo
for exe in qemu-system-aarch64 qemu-system-x86_64; do
    found="$(command -v "$exe" || true)"
    if [[ -n "$found" ]]; then
        "$found" --version | head -n 1
        "$found" -accel help 2>&1
    else
        echo "$exe not found in PATH"
    fi
done
echo
echo "QEMU firmware candidates:"
for directory in "${MACLAB_QEMU_SHARE:-/nonexistent}" /opt/homebrew/share/qemu /opt/homebrew/opt/qemu/share/qemu /usr/local/share/qemu /usr/local/opt/qemu/share/qemu /opt/local/share/qemu; do
    if [[ -d "$directory" ]]; then
        printf '%s\n' "$directory"
        find "$directory/" -maxdepth 1 \( -name 'edk2*.fd' -o -name 'OVMF*.fd' -o -name 'AAVMF*.fd' \) -print 2>/dev/null
    fi
done
