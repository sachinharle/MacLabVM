import Foundation
#if os(macOS)
import Darwin
#endif

public struct VMPaths {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }
    public func file(_ name: String) -> URL { directory.appendingPathComponent(name) }
    public var configuration: URL { file("config.json") }
    public var disk: URL { file("disk.raw") }
    public var efi: URL { file("efi-vars.bin") }
    public var qemuVars: URL { file("qemu-vars.fd") }
    public var qemuLog: URL { file("qemu.log") }
    public var qemuPID: URL { file("qemu.pid") }
    public var windowsFirmware: URL { file("windows-firmware.fd") }
    public var windowsVariables: URL { file("windows-uefi-vars.json") }
    public var guestToolsISO: URL { file("maclabvm-guest-tools-v1.iso") }
    public var tpmState: URL { file("tpm-state") }
    public var tpmPID: URL { file("swtpm.pid") }
    public var tpmLog: URL { file("swtpm.log") }
    public var hardwareModel: URL { file("mac-hardware.bin") }
    public var machineID: URL { file("mac-machine-id.bin") }
    public var auxiliary: URL { file("mac-auxiliary.bin") }
    public var installedMarker: URL { file("mac-installed") }
}

public struct VMStore {
    public let root: URL
    private let fm = FileManager.default
    public init(root: URL) { self.root = root }
    public static func defaultRoot() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory,
                                              in: .userDomainMask, appropriateFor: nil, create: true)
        return base.appendingPathComponent("MacLabVM/VirtualMachines", isDirectory: true)
    }
    public func paths(for id: UUID) -> VMPaths {
        VMPaths(directory: root.appendingPathComponent(id.uuidString, isDirectory: true))
    }
    private func ensureRoot() throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
    }
    public var archiveRoot: URL { root.appendingPathComponent(".archive", isDirectory: true) }
    public func archivedPaths(for id: UUID) -> VMPaths {
        VMPaths(directory: archiveRoot.appendingPathComponent(id.uuidString, isDirectory: true))
    }
    public func load() throws -> [VMConfiguration] {
        try ensureRoot()
        return try loadDirectory(root)
    }
    public func loadArchived() throws -> [VMConfiguration] {
        guard fm.fileExists(atPath: archiveRoot.path) else { return [] }
        return try loadDirectory(archiveRoot)
    }
    private func loadDirectory(_ directory: URL) throws -> [VMConfiguration] {
        let directories = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                        options: [.skipsHiddenFiles])
        var configs: [VMConfiguration] = []
        for folder in directories {
            guard let id = UUID(uuidString: folder.lastPathComponent) else { continue }
            let path = VMPaths(directory: folder).configuration
            guard fm.fileExists(atPath: path.path) else { continue }
            do {
                let config = try JSONDecoder().decode(VMConfiguration.self, from: Data(contentsOf: path))
                guard config.id == id else { throw VMError("VM ID does not match its directory.") }
                configs.append(config)
            } catch {
                throw VMError("Could not read \(path.path): \(error.localizedDescription)")
            }
        }
        return configs.sorted { $0.createdAt < $1.createdAt }
    }
    public func create(_ config: VMConfiguration, host: Architecture = .host) throws {
        try config.validateForCreationOrLaunch(host: host)
        try ensureRoot()
        let p = paths(for: config.id)
        guard !fm.fileExists(atPath: p.directory.path) else { throw VMError("VM ID already exists.") }
        try fm.createDirectory(at: p.directory, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        do {
            guard fm.createFile(atPath: p.disk.path, contents: nil, attributes: [.posixPermissions: 0o600])
            else { throw VMError("Failed to create disk image.") }
            let file = try FileHandle(forWritingTo: p.disk)
            defer { try? file.close() }
            try file.truncate(atOffset: UInt64(config.diskGiB) * 1_073_741_824)
            if let profile = config.windowsARM {
                try WindowsFirmwareStore.initialize(profile, paths: p)
            }
            try save(config)
        } catch {
            try? fm.removeItem(at: p.directory)
            throw error
        }
    }
    public func save(_ config: VMConfiguration) throws {
        let p = paths(for: config.id)
        guard fm.fileExists(atPath: p.disk.path) else { throw VMError("VM disk is missing.") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: p.configuration, options: .atomic)
    }

    private func readConfiguration(_ paths: VMPaths, id: UUID) throws -> VMConfiguration {
        let configuration = try JSONDecoder().decode(VMConfiguration.self, from: Data(contentsOf: paths.configuration))
        guard configuration.id == id, fm.fileExists(atPath: paths.disk.path) else {
            throw VMError("VM identity or disk is missing. Refusing to change this VM.")
        }
        return configuration
    }

    /// Only metadata changes; disk size, guest architecture, EFI files and UUID are preserved.
    public func editSettings(id: UUID, name: String, cpuCount: Int, memoryMiB: Int,
                             sharedFolderPath: String?, qemuDisplay: QEMUDisplaySettings? = nil,
                             host: Architecture = .host) throws -> VMConfiguration {
        var configuration = try readConfiguration(paths(for: id), id: id)
        configuration.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        configuration.cpuCount = cpuCount
        configuration.memoryMiB = memoryMiB
        configuration.sharedFolderPath = sharedFolderPath
        if let qemuDisplay { configuration.qemuDisplay = qemuDisplay }
        try configuration.validate(host: host)
        try validateSharedFolder(configuration)
        try save(configuration)
        return configuration
    }

    /// Never expose the VM library or its ancestors as a guest file share.
    public func validateSharedFolder(_ configuration: VMConfiguration) throws {
        guard let url = configuration.sharedFolderURL else { return }
        let candidate = url.standardizedFileURL.resolvingSymlinksInPath().path
        let protected = root.standardizedFileURL.resolvingSymlinksInPath().path
        func contains(_ parent: String, _ child: String) -> Bool {
            parent == child || child.hasPrefix(parent == "/" ? "/" : parent + "/")
        }
        guard !contains(candidate, protected), !contains(protected, candidate) else {
            throw VMError("Choose a dedicated data folder outside the VM library, not your home directory or another ancestor of the VM library.")
        }
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: candidate, isDirectory: &isDirectory), isDirectory.boolValue,
              fm.isReadableFile(atPath: candidate) else {
            throw VMError("The selected shared directory is missing or unreadable. Edit settings or remove the share.")
        }
    }

    /// Move, not delete; the complete disk and identity remain intact.
    public func archive(id: UUID) throws -> VMConfiguration {
        let source = paths(for: id)
        let configuration = try readConfiguration(source, id: id)
        try fm.createDirectory(at: archiveRoot, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let destination = archivedPaths(for: id)
        guard !fm.fileExists(atPath: destination.directory.path) else {
            throw VMError("An archive with this VM ID already exists.")
        }
        try fm.moveItem(at: source.directory, to: destination.directory)
        return configuration
    }

    public func restore(id: UUID) throws -> VMConfiguration {
        let source = archivedPaths(for: id)
        let configuration = try readConfiguration(source, id: id)
        let destination = paths(for: id)
        guard !fm.fileExists(atPath: destination.directory.path) else {
            throw VMError("A VM with this ID already exists in the active library.")
        }
        try fm.moveItem(at: source.directory, to: destination.directory)
        return configuration
    }

    /// Only Apple Linux is supported initially. The caller must guarantee a stopped VM.
    /// APFS copy-on-write cloning avoids expanding a large sparse virtual disk.
    public func cloneNativeLinux(id: UUID, name: String, host: Architecture = .host) throws -> VMConfiguration {
        let source = paths(for: id)
        let original = try readConfiguration(source, id: id)
        guard original.guest == .linux, original.backend == .apple else {
            throw VMError("This preview clones only stopped Apple Linux VMs.")
        }
        var cloned = original
        cloned.id = UUID()
        cloned.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        cloned.createdAt = Date()
        cloned.mediaPath = nil
        cloned.sharedFolderPath = nil
        try cloned.validate(host: host)
        let destination = paths(for: cloned.id)
        guard !fm.fileExists(atPath: destination.directory.path) else {
            throw VMError("Clone ID already exists.")
        }
        try fm.createDirectory(at: destination.directory, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        do {
            #if os(macOS)
            // No fallback copy: a non-APFS copy could allocate the entire sparse image.
            let cloneError = source.disk.path.withCString { from in
                destination.disk.path.withCString { to in clonefile(from, to, 0) == 0 ? 0 : errno }
            }
            if cloneError != 0 {
                let code = cloneError
                throw VMError("Copy-on-write disk clone failed (errno \(code)). Use an APFS volume. No full-disk copy was attempted.")
            }
            #else
            throw VMError("Copy-on-write disk cloning requires macOS.")
            #endif
            if fm.fileExists(atPath: source.efi.path) {
                try fm.copyItem(at: source.efi, to: destination.efi)
            }
            try save(cloned)
            return cloned
        } catch {
            try? fm.removeItem(at: destination.directory)
            throw error
        }
    }
}
