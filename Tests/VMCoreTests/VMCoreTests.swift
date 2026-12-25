import Foundation
import XCTest
@testable import VMCore

final class VMCoreTests: XCTestCase {
    func testAppleRejectsCrossArchitecture() {
        let vm = VMConfiguration(architecture: .x86_64, backend: .apple)
        XCTAssertThrowsError(try vm.validate(host: .arm64))
        XCTAssertNoThrow(try vm.validate(host: .x86_64))
    }
    func testMacGuestAppleSiliconOnly() {
        let vm = VMConfiguration(guest: .macOS, architecture: .arm64, backend: .apple)
        XCTAssertNoThrow(try vm.validate(host: .arm64))
        XCTAssertThrowsError(try vm.validate(host: .x86_64))
    }
    func testWindowsRequiresQEMU() {
        let vm = VMConfiguration(guest: .windows, architecture: .arm64, backend: .apple)
        XCTAssertThrowsError(try vm.validate(host: .arm64))
    }
    func testMediaValidation() {
        var vm = VMConfiguration(guest: .linux, architecture: .arm64, backend: .apple, mediaPath: "/tmp/guest.ipsw")
        XCTAssertThrowsError(try vm.validate(host: .arm64))
        vm.mediaPath = "/tmp/guest.ISO"
        XCTAssertNoThrow(try vm.validate(host: .arm64))
        vm.cpuCount = 0
        XCTAssertThrowsError(try vm.validate(host: .arm64))
    }
    func testSparseDiskAndConfigPersistence() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = VMStore(root: folder)
        let vm = VMConfiguration(name: "Test VM", architecture: .arm64, backend: .apple, diskGiB: 16)
        try store.create(vm, host: .arm64)
        let attributes = try FileManager.default.attributesOfItem(atPath: store.paths(for: vm.id).disk.path)
        XCTAssertEqual((attributes[.size] as? NSNumber)?.uint64Value, 16 * 1_073_741_824)
        XCTAssertEqual(try store.load(), [vm])
        XCTAssertThrowsError(try store.create(vm, host: .arm64))
        var edited = vm
        edited.mediaPath = "/tmp/guest.iso"
        try store.save(edited)
        XCTAssertEqual(try store.load(), [edited])
    }

    private func plan(_ guest: GuestOS, _ arch: Architecture, _ host: Architecture) throws -> QEMUPlan {
        let c = VMConfiguration(guest: guest, architecture: arch, backend: .qemu,
                                mediaPath: "/tmp/path, with spaces.iso")
        let p = VMPaths(directory: URL(fileURLWithPath: "/tmp/test VM"))
        let tools = QEMUTools(executable: URL(fileURLWithPath: "/usr/local/bin/" + arch.qemuBinary),
                              firmware: QEMUFirmware(code: URL(fileURLWithPath: "/tmp/code.fd"),
                                                     variables: URL(fileURLWithPath: "/tmp/vars.fd")))
        return try QEMUPlan(config: c, paths: p, tools: tools, host: host)
    }
    func testQEMUHardwareAndEmulationSelection() throws {
        let armNative = try plan(.linux, .arm64, .arm64)
        XCTAssertTrue(armNative.arguments.contains("hvf"))
        XCTAssertTrue(armNative.arguments.contains("virt"))
        let x86Emulated = try plan(.windows, .x86_64, .arm64)
        XCTAssertTrue(x86Emulated.arguments.contains("tcg"))
        XCTAssertTrue(x86Emulated.arguments.contains("q35"))
        XCTAssertTrue(x86Emulated.arguments.contains(where: { $0.contains("nvme,drive=osdisk") }))
        let armEmulated = try plan(.linux, .arm64, .x86_64)
        XCTAssertTrue(armEmulated.arguments.contains("tcg"))
        let x86Native = try plan(.linux, .x86_64, .x86_64)
        XCTAssertTrue(x86Native.arguments.contains("hvf"))
    }
    func testQEMUEscapesCommasWithoutShell() throws {
        let args = try plan(.linux, .arm64, .arm64).arguments
        XCTAssertTrue(args.contains(where: { $0.contains("path,, with spaces.iso") }))
        XCTAssertTrue(args.contains(where: { $0.contains("file=/tmp/test VM/disk.raw") }))
        XCTAssertTrue(args.contains("stdio"))
        XCTAssertTrue(args.contains("-qmp"))
        XCTAssertTrue(args.contains("-pidfile"))
        XCTAssertTrue(args.contains("/tmp/test VM/qemu.pid"))
        let monitorIndex = try XCTUnwrap(args.firstIndex(of: "-monitor"))
        XCTAssertEqual(args[monitorIndex + 1], "none")
    }

    func testFirmwareDiscoveryModernAndHistoricalARMNames() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let executable = folder.appendingPathComponent("qemu-system-aarch64")
        XCTAssertTrue(fm.createFile(atPath: executable.path, contents: Data(),
                                    attributes: [.posixPermissions: 0o700]))
        let code = folder.appendingPathComponent("edk2-aarch64-code.fd")
        let modern = folder.appendingPathComponent("edk2-aarch64-vars.fd")
        let historical = folder.appendingPathComponent("edk2-arm-vars.fd")
        try Data([0]).write(to: code)
        try Data([0]).write(to: modern)
        try Data([0]).write(to: historical)
        let environment = ["MACLAB_QEMU_BIN": folder.path, "MACLAB_QEMU_SHARE": folder.path, "PATH": ""]
        let newTools = try QEMUTools.discover(for: .arm64, environment: environment)
        XCTAssertEqual(newTools.firmware.variables.lastPathComponent, modern.lastPathComponent)
        try fm.removeItem(at: modern)
        let oldTools = try QEMUTools.discover(for: .arm64, environment: environment)
        XCTAssertEqual(oldTools.firmware.variables.lastPathComponent, historical.lastPathComponent)
        var custom = environment
        custom["MACLAB_QEMU_CODE"] = code.path
        XCTAssertThrowsError(try QEMUTools.discover(for: .arm64, environment: custom))
        custom["MACLAB_QEMU_VARS"] = historical.path
        let explicit = try QEMUTools.discover(for: .arm64, environment: custom)
        XCTAssertEqual(explicit.firmware.variables, historical)
        custom["MACLAB_QEMU_VARS"] = code.path
        XCTAssertThrowsError(try QEMUTools.discover(for: .arm64, environment: custom))
    }

    func testLegacyConfigWithoutSharedFolderDecodes() throws {
        let original = VMConfiguration(name: "Existing Ubuntu", architecture: .arm64)
        let encoded = try JSONEncoder().encode(original)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "sharedFolderPath")
        let legacy = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(VMConfiguration.self, from: legacy)
        XCTAssertEqual(decoded, original)
        XCTAssertNil(decoded.sharedFolderURL)
    }

    func testEditAndArchivePreserveExistingDiskAndIdentity() throws {
        let fm = FileManager.default
        let parent = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: parent) }
        let root = parent.appendingPathComponent("VMs")
        let store = VMStore(root: root)
        let original = VMConfiguration(name: "Ubuntu", architecture: .arm64, diskGiB: 16)
        try store.create(original, host: .arm64)
        let p = store.paths(for: original.id)
        let signature = Data("guest-data".utf8)
        let handle = try FileHandle(forWritingTo: p.disk)
        try handle.write(contentsOf: signature)
        try handle.close()
        try Data("efi-state".utf8).write(to: p.efi)
        let share = parent.appendingPathComponent("Share")
        try fm.createDirectory(at: share, withIntermediateDirectories: true)
        let edited = try store.editSettings(id: original.id, name: "New Name", cpuCount: 4,
                                            memoryMiB: 8192, sharedFolderPath: share.path, host: .arm64)
        XCTAssertEqual(edited.id, original.id)
        XCTAssertEqual(edited.diskGiB, original.diskGiB)
        XCTAssertEqual(edited.backend, original.backend)
        XCTAssertEqual(edited.createdAt, original.createdAt)
        XCTAssertEqual(edited.sharedFolderPath, share.path)
        XCTAssertEqual(try store.load(), [edited])
        XCTAssertThrowsError(try store.editSettings(id: original.id, name: "Oops", cpuCount: 0,
                                                    memoryMiB: 8192, sharedFolderPath: nil, host: .arm64))
        XCTAssertEqual(try store.load(), [edited])
        XCTAssertThrowsError(try store.editSettings(id: original.id, name: "Bad share", cpuCount: 4,
                                                    memoryMiB: 8192, sharedFolderPath: root.path, host: .arm64))
        XCTAssertEqual(try store.archive(id: original.id), edited)
        XCTAssertTrue(try store.load().isEmpty)
        XCTAssertEqual(try store.loadArchived(), [edited])
        XCTAssertFalse(fm.fileExists(atPath: p.directory.path))
        XCTAssertEqual(try store.restore(id: original.id), edited)
        XCTAssertTrue(try store.loadArchived().isEmpty)
        XCTAssertEqual(try store.load(), [edited])
        let restoredDisk = try FileHandle(forReadingFrom: p.disk)
        defer { try? restoredDisk.close() }
        XCTAssertEqual(try restoredDisk.read(upToCount: signature.count), signature)
        XCTAssertEqual(try Data(contentsOf: p.efi), Data("efi-state".utf8))
    }

    func testSharingRejectsWindowsAndQEMU() {
        let vm = VMConfiguration(guest: .windows, architecture: .arm64, backend: .qemu,
                                 sharedFolderPath: "/tmp/share")
        XCTAssertThrowsError(try vm.validate(host: .arm64))
        let linux = VMConfiguration(guest: .linux, architecture: .arm64, backend: .qemu,
                                    sharedFolderPath: "/tmp/share")
        XCTAssertThrowsError(try linux.validate(host: .arm64))
    }

    #if os(macOS)
    func testNativeLinuxCopyOnWriteClone() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VMStore(root: root)
        let original = VMConfiguration(name: "Ubuntu", architecture: .host, diskGiB: 16)
        try store.create(original)
        let source = store.paths(for: original.id)
        let data = Data("original".utf8)
        let handle = try FileHandle(forWritingTo: source.disk)
        try handle.write(contentsOf: data)
        try handle.close()
        let copy: VMConfiguration
        do { copy = try store.cloneNativeLinux(id: original.id, name: "Ubuntu Copy") }
        catch let error as VMError where error.message.contains("Copy-on-write disk clone failed") {
            XCTAssertEqual(try store.load(), [original])
            throw XCTSkip("Temporary directory does not support this copy-on-write clone")
        }
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.diskGiB, original.diskGiB)
        XCTAssertNil(copy.mediaPath)
        XCTAssertNil(copy.sharedFolderPath)
        let copyPath = store.paths(for: copy.id).disk
        let copyHandle = try FileHandle(forWritingTo: copyPath)
        try copyHandle.write(contentsOf: Data("modified".utf8))
        try copyHandle.close()
        let sourceRead = try FileHandle(forReadingFrom: source.disk)
        defer { try? sourceRead.close() }
        XCTAssertEqual(try sourceRead.read(upToCount: data.count), data)
        XCTAssertEqual(try store.load().count, 2)
    }
    #endif
}
