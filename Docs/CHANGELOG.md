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
