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
        try Data().write(to: code)
        try Data().write(to: modern)
        try Data().write(to: historical)
        let environment = ["MACLAB_QEMU_BIN": folder.path, "MACLAB_QEMU_SHARE": folder.path, "PATH": ""]
        let newTools = try QEMUTools.discover(for: .arm64, environment: environment)
        XCTAssertEqual(newTools.firmware.variables.lastPathComponent, modern.lastPathComponent)
        try fm.removeItem(at: modern)
        let oldTools = try QEMUTools.discover(for: .arm64, environment: environment)
        XCTAssertEqual(oldTools.firmware.variables.lastPathComponent, historical.lastPathComponent)
    }
}
