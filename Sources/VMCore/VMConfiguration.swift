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

    public init(id: UUID = UUID(), name: String = "Linux VM", guest: GuestOS = .linux,
                architecture: Architecture = .host, backend: Backend = .apple,
                cpuCount: Int = 2, memoryMiB: Int = 4096, diskGiB: Int = 32,
                mediaPath: String? = nil, createdAt: Date = Date(), sharedFolderPath: String? = nil) {
        self.id = id; self.name = name; self.guest = guest
        self.architecture = architecture; self.backend = backend
        self.cpuCount = cpuCount; self.memoryMiB = memoryMiB; self.diskGiB = diskGiB
        self.mediaPath = mediaPath; self.createdAt = createdAt
        self.sharedFolderPath = sharedFolderPath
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
