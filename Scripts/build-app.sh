#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  printf 'This app must be built on macOS 14 or newer.\n' >&2
  exit 1
fi
if ! command -v swift >/dev/null || ! xcode-select -p >/dev/null 2>&1; then
  printf 'Install Xcode or its command-line tools: xcode-select --install\n' >&2
  exit 1
fi
if [[ "$(sysctl -in sysctl.proc_translated 2>/dev/null || true)" == 1 ]]; then
  printf 'Run this script in a native ARM64 Terminal, not under Rosetta.\n' >&2
  exit 1
fi
arch_args=()
if [[ "${1:-}" == --universal ]]; then
  arch_args=(--arch arm64 --arch x86_64)
elif [[ $# -ne 0 ]]; then
  printf 'Usage: %s [--universal]\n' "$0" >&2
  exit 2
fi
# Empty arrays under nounset require this compatible Bash 3 expansion.
swift build -c release ${arch_args[@]+"${arch_args[@]}"}
BIN_DIR="$(swift build -c release ${arch_args[@]+"${arch_args[@]}"} --show-bin-path)"
test -x "$BIN_DIR/MacLabVM"
mkdir -p dist
STAGE="$(mktemp -d "$PWD/dist/.stage.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/MacLabVM.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Bundle only our scripts; no third-party drivers or bootable firmware.
hdiutil makehybrid -iso -joliet -default-volume-name MACLABTOOLS \
  -o "$APP/Contents/Resources/MacLabVM-GuestTools-v1.iso" "$PWD/Resources/GuestTools"
test -s "$APP/Contents/Resources/MacLabVM-GuestTools-v1.iso"
cp "$BIN_DIR/MacLabVM" "$APP/Contents/MacOS/MacLabVM"
cp Resources/Info.plist "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" Resources/MacLabVM.entitlements
codesign --force --sign - --entitlements Resources/MacLabVM.entitlements "$APP"
codesign --verify --strict --verbose=2 "$APP"
file "$APP/Contents/MacOS/MacLabVM"
# Only replace this script's generated app, never any VM data.
rm -rf "$PWD/dist/MacLabVM.app"
mv "$APP" "$PWD/dist/MacLabVM.app"
printf '\nBuilt: %s/dist/MacLabVM.app\n' "$PWD"
printf 'Launch: open dist/MacLabVM.app\n'
