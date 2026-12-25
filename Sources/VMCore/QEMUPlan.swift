import Foundation

public struct QEMUFirmware {
    public let code: URL
    public let variables: URL
    public init(code: URL, variables: URL) { self.code = code; self.variables = variables }
}

public struct QEMUTools {
    public let executable: URL
    public let firmware: QEMUFirmware
    public init(executable: URL, firmware: QEMUFirmware) {
        self.executable = executable; self.firmware = firmware
    }
    public static func discover(for architecture: Architecture,
                                environment: [String: String] = ProcessInfo.processInfo.environment) throws -> Self {
        let fm = FileManager.default
        let prefixes = Architecture.host == .arm64 ? ["/opt/homebrew", "/usr/local"] : ["/usr/local", "/opt/homebrew"]
        let bins = prefixes.map { $0 + "/bin" } +
            ["/opt/local/bin"] + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let explicit = environment["MACLAB_QEMU_BIN"]
        let executablePaths = (explicit.map { [$0 + "/" + architecture.qemuBinary] } ?? []) +
            bins.map { $0 + "/" + architecture.qemuBinary }
        guard let exe = executablePaths.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw VMError("QEMU executable not found. Run brew install qemu, or set MACLAB_QEMU_BIN to its bin directory.")
        }
        func readableFirmware(_ url: URL) -> Bool {
            guard fm.isReadableFile(atPath: url.path),
                  let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return false }
            return values.isRegularFile == true && (values.fileSize ?? 0) > 0
        }
        let executable = URL(fileURLWithPath: exe)
        // Explicit firmware paths are a pair, not independent overrides.
        if environment["MACLAB_QEMU_CODE"] != nil || environment["MACLAB_QEMU_VARS"] != nil {
            guard let codePath = environment["MACLAB_QEMU_CODE"], !codePath.isEmpty,
                  let varsPath = environment["MACLAB_QEMU_VARS"], !varsPath.isEmpty else {
                throw VMError("Set both MACLAB_QEMU_CODE and MACLAB_QEMU_VARS to matched raw firmware files.")
            }
            let code = URL(fileURLWithPath: codePath)
            let vars = URL(fileURLWithPath: varsPath)
            guard code.resolvingSymlinksInPath() != vars.resolvingSymlinksInPath(),
                  readableFirmware(code), readableFirmware(vars) else {
                throw VMError("Explicit QEMU firmware must be two distinct readable, nonempty raw files.")
            }
            return Self(executable: executable, firmware: QEMUFirmware(code: code, variables: vars))
        }
        let firmwareDirs = (environment["MACLAB_QEMU_SHARE"].map { [$0] } ?? []) +
            prefixes.flatMap { [$0 + "/share/qemu", $0 + "/opt/qemu/share/qemu"] } +
            ["/opt/local/share/qemu"]
        // Search matching filename pairs within a single distribution directory.
        let pairs: [(String, String)] = architecture == .arm64
            ? [("edk2-aarch64-code.fd", "edk2-aarch64-vars.fd"),
               ("edk2-aarch64-code.fd", "edk2-arm-vars.fd"),
               ("AAVMF_CODE.fd", "AAVMF_VARS.fd")]
            : [("edk2-x86_64-code.fd", "edk2-x86_64-vars.fd"),
               ("edk2-x86_64-code.fd", "edk2-i386-vars.fd"),
               ("OVMF_CODE_4M.fd", "OVMF_VARS_4M.fd"),
               ("OVMF_CODE.fd", "OVMF_VARS.fd")]
        for directory in firmwareDirs {
            let folder = URL(fileURLWithPath: directory, isDirectory: true)
            for (codeName, varsName) in pairs {
                let code = folder.appendingPathComponent(codeName)
                let vars = folder.appendingPathComponent(varsName)
                if readableFirmware(code), readableFirmware(vars) {
                    return Self(executable: executable, firmware: QEMUFirmware(code: code, variables: vars))
                }
            }
        }
        throw VMError("No matching raw UEFI firmware pair for \(architecture.title). Set MACLAB_QEMU_SHARE to a directory containing a compatible pair, or set MACLAB_QEMU_CODE and MACLAB_QEMU_VARS together. Do not substitute another CPU architecture's variable store.")
    }
}

public struct QEMUPlan {
    public let executable: URL
    public let arguments: [String]

    // QEMU keyval options escape a literal comma by doubling it.
    private static func escaped(_ path: URL) -> String {
        path.path.replacingOccurrences(of: ",", with: ",,")
    }

    public init(config c: VMConfiguration, paths p: VMPaths, tools: QEMUTools,
                host: Architecture = .host) throws {
        try c.validate(host: host)
        guard c.backend == .qemu else { throw VMError("VM does not use QEMU.") }
        let native = c.architecture == host
        let arm = c.architecture == .arm64
        let linux = c.guest == .linux
        var args: [String] = [
            "-name", "MacLabVM", "-machine", arm ? "virt" : "q35",
            "-accel", native ? "hvf" : "tcg",
            "-cpu", native ? "host" : (arm ? "cortex-a72" : "max"),
            "-smp", "\(c.cpuCount)", "-m", "\(c.memoryMiB)",
            "-drive", "if=pflash,format=raw,readonly=on,file=\(Self.escaped(tools.firmware.code))",
            "-drive", "if=pflash,format=raw,file=\(Self.escaped(p.qemuVars))",
            "-drive", "if=none,id=osdisk,format=raw,file=\(Self.escaped(p.disk))",
            "-device", linux ? "virtio-blk-pci,drive=osdisk,bootindex=2" : "nvme,drive=osdisk,serial=MACLABVM,bootindex=2",
            "-device", "qemu-xhci,id=xhci",
            "-device", "usb-kbd,bus=xhci.0",
            "-device", "usb-tablet,bus=xhci.0",
            "-netdev", "user,id=net0",
            "-device", (!arm && !linux ? "e1000e" : "virtio-net-pci") + ",netdev=net0",
            "-display", "cocoa", "-monitor", "none", "-qmp", "stdio",
            "-serial", "none", "-pidfile", p.qemuPID.path
        ]
        if arm {
            args += ["-device", linux ? "virtio-gpu-pci" : "ramfb"]
        } else {
            args += ["-vga", linux ? "virtio" : "std"]
        }
        if let media = c.mediaURL {
            args += ["-drive", "if=none,id=installer,media=cdrom,format=raw,readonly=on,file=\(Self.escaped(media))",
                     "-device", "usb-storage,bus=xhci.0,drive=installer,bootindex=1"]
        }
        self.executable = tools.executable
        self.arguments = args
    }
}
