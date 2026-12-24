import Foundation

public struct VMPaths {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }
    public func file(_ name: String) -> URL { directory.appendingPathComponent(name) }
    public var configuration: URL { file("config.json") }
    public var disk: URL { file("disk.raw") }
    public var efi: URL { file("efi-vars.bin") }
    public var qemuVars: URL { file("qemu-vars.fd") }
    public var qemuLog: URL { file("qemu.log") }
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
    public func load() throws -> [VMConfiguration] {
        try ensureRoot()
        let directories = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                        options: [.skipsHiddenFiles])
        var configs: [VMConfiguration] = []
        for folder in directories {
            guard let id = UUID(uuidString: folder.lastPathComponent) else { continue }
            let path = paths(for: id).configuration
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
        try config.validate(host: host)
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
}
