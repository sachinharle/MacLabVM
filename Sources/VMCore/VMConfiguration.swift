import Foundation

public enum GuestOS: String, Codable, CaseIterable, Identifiable {
    case linux, windows, macOS
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .linux: return "Linux"
        case .windows: return "Windows"
        case .macOS: return "macOS"
        }
    }
}

public enum Architecture: String, Codable, CaseIterable, Identifiable {
    case arm64, x86_64
    public var id: String { rawValue }
    public var title: String { self == .arm64 ? "ARM64" : "x86-64" }
    public static var host: Self {
        #if arch(arm64)
        return .arm64
        #else
        return .x86_64
        #endif
    }
    public var qemuBinary: String {
        self == .arm64 ? "qemu-system-aarch64" : "qemu-system-x86_64"
    }
}

public enum Backend: String, Codable, CaseIterable, Identifiable {
    case apple, qemu
    public var id: String { rawValue }
    public var title: String { self == .apple ? "Apple Virtualization" : "QEMU" }
}

public struct VMError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Opt-in, new-VM-only Windows 11 ARM64 profile. Imported firmware and
/// enrolled variables are copied into the VM directory; source paths are provenance.
public struct WindowsARMProfile: Codable, Equatable {
    public var firmwarePath: String
    public var variableTemplatePath: String
    public var driverISOPath: String?
    // Missing on older VMs: no companion media attached.
    public var guestToolsAttached: Bool?
    public var hasGuestTools: Bool { guestToolsAttached == true }

    public init(firmwarePath: String = "", variableTemplatePath: String = "", driverISOPath: String? = nil,
                guestToolsAttached: Bool? = nil) {
        self.firmwarePath = firmwarePath
        self.variableTemplatePath = variableTemplatePath
        self.driverISOPath = driverISOPath
        self.guestToolsAttached = guestToolsAttached
    }

    public var driverISOURL: URL? { driverISOPath.map { URL(fileURLWithPath: $0) } }
}

public struct VMConfiguration: Codable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var guest: GuestOS
    public var architecture: Architecture
    public var backend: Backend
    public var cpuCount: Int
    public var memoryMiB: Int
    public var diskGiB: Int
    public var mediaPath: String?
    public var createdAt: Date
    // Optional for backward-compatible decoding of v0.1.x configuration files.
    public var sharedFolderPath: String?
    public var windowsARM: WindowsARMProfile?
    // Missing on older configurations: default to zoom-to-fit, compatibility GPU.
    public var qemuDisplay: QEMUDisplaySettings?
    public var effectiveQEMUDisplay: QEMUDisplaySettings { qemuDisplay ?? QEMUDisplaySettings() }

    public init(id: UUID = UUID(), name: String = "Linux VM", guest: GuestOS = .linux,
                architecture: Architecture = .host, backend: Backend = .apple,
                cpuCount: Int = 2, memoryMiB: Int = 4096, diskGiB: Int = 32,
                mediaPath: String? = nil, createdAt: Date = Date(), sharedFolderPath: String? = nil,
                windowsARM: WindowsARMProfile? = nil, qemuDisplay: QEMUDisplaySettings? = nil) {
        self.id = id; self.name = name; self.guest = guest
        self.architecture = architecture; self.backend = backend
        self.cpuCount = cpuCount; self.memoryMiB = memoryMiB; self.diskGiB = diskGiB
        self.mediaPath = mediaPath; self.createdAt = createdAt
        self.sharedFolderPath = sharedFolderPath
        self.windowsARM = windowsARM; self.qemuDisplay = qemuDisplay
    }
    public var mediaURL: URL? {
        guard let mediaPath, !mediaPath.isEmpty else { return nil }
        return URL(fileURLWithPath: mediaPath)
    }
    public var sharedFolderURL: URL? {
        guard let sharedFolderPath, !sharedFolderPath.isEmpty else { return nil }
        return URL(fileURLWithPath: sharedFolderPath, isDirectory: true)
    }
    public var supportsSharedFolder: Bool { backend == .apple && guest == .linux }
    public var usesHardwareAcceleration: Bool { architecture == .host }
    public var accelerationTitle: String { usesHardwareAcceleration ? "Hardware acceleration" : "CPU emulation" }

    /// Native Windows ARM64 is a Secure Boot/vTPM profile in this preview.
    /// Keep decoding and ordinary metadata validation of legacy VMs possible,
    /// but do not start or create them with silently downgraded hardware.
    public func requiresWindowsARMProfile(host: Architecture = .host) -> Bool {
        guest == .windows && architecture == .arm64 && host == .arm64
    }

    public func validateForCreationOrLaunch(host: Architecture = .host) throws {
        try validate(host: host)
        if requiresWindowsARMProfile(host: host) && windowsARM == nil {
            throw VMError("This Windows ARM64 VM is missing the TPM/Secure Boot profile. Create a new Windows ARM64 VM and select both firmware files. Your existing disk is preserved.")
        }
    }

    public func validate(host: Architecture = .host) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.count <= 100 else { throw VMError("Enter a VM name between 1 and 100 characters.") }
        guard (1...64).contains(cpuCount), (1024...131072).contains(memoryMiB),
              (16...2048).contains(diskGiB) else {
            throw VMError("Use 1–64 vCPUs, 1–128 GiB memory, and a 16–2048 GiB disk.")
        }
        if backend == .apple && architecture != host {
            throw VMError("Apple Virtualization requires the same CPU architecture as the host. Choose QEMU.")
        }
        if guest == .windows && backend != .qemu {
            throw VMError("Windows requires QEMU in this version.")
        }
        if guest == .macOS && (host != .arm64 || architecture != .arm64 || backend != .apple) {
            throw VMError("macOS guests are supported only on Apple Silicon via Apple Virtualization.")
        }
        if let profile = windowsARM {
            guard guest == .windows, backend == .qemu, architecture == .arm64, host == .arm64 else {
                throw VMError("The Windows 11 ARM64 profile currently requires Apple Silicon and QEMU/HVF.")
            }
            guard cpuCount >= 2, memoryMiB >= 4096, diskGiB >= 64 else {
                throw VMError("Windows 11 requires at least 2 vCPUs, 4 GiB RAM and a 64 GiB disk.")
            }
            guard profile.firmwarePath.hasPrefix("/"), profile.variableTemplatePath.hasPrefix("/"),
                  URL(fileURLWithPath: profile.variableTemplatePath).pathExtension.lowercased() == "json" else {
                throw VMError("Choose compatible AArch64 PV-variable firmware and an enrolled QEMU JSON variable template.")
            }
            if profile.hasGuestTools && mediaURL != nil {
                throw VMError("Eject the Windows installer before attaching Guest Tools. This preview reserves the existing USB ports for keyboard, tablet, driver and companion media.")
            }
            if let driver = profile.driverISOURL {
                guard profile.driverISOPath?.hasPrefix("/") == true,
                      driver.pathExtension.lowercased() == "iso",
                      driver.standardizedFileURL.resolvingSymlinksInPath() != mediaURL?.standardizedFileURL.resolvingSymlinksInPath() else {
                    throw VMError("Choose a separate, local driver ISO.")
                }
            }
        }
        if let display = qemuDisplay {
            guard backend == .qemu else {
                throw VMError("QEMU display settings require the QEMU backend.")
            }
            if display.windowsGraphics == .virtio && windowsARM == nil {
                throw VMError("Experimental Windows VirtIO GPU requires a Windows ARM64 security profile.")
            }
        }
        if let sharedFolderPath {
            guard supportsSharedFolder, sharedFolderPath.hasPrefix("/") else {
                throw VMError("Folder sharing requires native Apple Linux and an absolute folder path.")
            }
        }
        if let media = mediaURL {
            let expected = guest == .macOS ? "ipsw" : "iso"
            guard media.pathExtension.lowercased() == expected else {
                throw VMError("Choose an .\(expected) installation file.")
            }
        }
    }
}
