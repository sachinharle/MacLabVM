import Foundation
import XCTest
@testable import VMCore

final class WindowsARMTests: XCTestCase {
    private func profile() -> WindowsARMProfile {
        WindowsARMProfile(firmwarePath: "/tmp/firmware.fd", variableTemplatePath: "/tmp/vars.json",
                          driverISOPath: "/tmp/driver, arm.iso")
    }

    private func config() -> VMConfiguration {
        VMConfiguration(name: "Windows test", guest: .windows, architecture: .arm64, backend: .qemu,
                        cpuCount: 4, memoryMiB: 8192, diskGiB: 80, mediaPath: "/tmp/windows.iso",
                        windowsARM: profile())
    }

    func testProfileIsNativeARMAndRequiresResources() throws {
        var vm = config()
        XCTAssertNoThrow(try vm.validate(host: .arm64))
        XCTAssertThrowsError(try vm.validate(host: .x86_64))
        vm.cpuCount = 1
        XCTAssertThrowsError(try vm.validate(host: .arm64))
        vm.cpuCount = 4; vm.memoryMiB = 3072
        XCTAssertThrowsError(try vm.validate(host: .arm64))
        vm.memoryMiB = 8192; vm.diskGiB = 32
        XCTAssertThrowsError(try vm.validate(host: .arm64))
        vm.diskGiB = 80; vm.windowsARM?.driverISOPath = vm.mediaPath
        XCTAssertThrowsError(try vm.validate(host: .arm64))
    }

    func testNativeLegacyProfileCannotCreateOrLaunch() throws {
        var legacy = config()
        legacy.windowsARM = nil
        // Legacy metadata remains readable; admission and creation are strict.
        XCTAssertNoThrow(try legacy.validate(host: .arm64))
        XCTAssertTrue(legacy.requiresWindowsARMProfile(host: .arm64))
        XCTAssertThrowsError(try legacy.validateForCreationOrLaunch(host: .arm64))
        XCTAssertNoThrow(try legacy.validateForCreationOrLaunch(host: .x86_64))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = VMStore(root: folder)
        XCTAssertThrowsError(try store.create(legacy, host: .arm64))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.paths(for: legacy.id).directory.path))
        let executable = URL(fileURLWithPath: "/tmp/qemu-system-aarch64")
        let firmware = QEMUFirmware(code: URL(fileURLWithPath: "/tmp/code.fd"),
                                   variables: URL(fileURLWithPath: "/tmp/vars.fd"))
        XCTAssertThrowsError(try QEMUPlan(config: legacy, paths: store.paths(for: legacy.id),
                                          executable: executable, firmware: firmware, host: .arm64))
        XCTAssertNoThrow(try config().validateForCreationOrLaunch(host: .arm64))
    }

    func testProfilePlanUsesPrivatePersistentTPMAndPVVariables() throws {
        let vm = config()
        let paths = VMPaths(directory: URL(fileURLWithPath: "/tmp/VM, test"))
        let executable = URL(fileURLWithPath: "/tmp/qemu-system-aarch64")
        XCTAssertThrowsError(try QEMUPlan(config: vm, paths: paths, executable: executable, host: .arm64))
        let helper = try TPMPlan(executable: URL(fileURLWithPath: "/tmp/swtpm"), socketName: "tpm-test.sock")
        let args = try QEMUPlan(config: vm, paths: paths, executable: executable,
                                tpmSocketName: helper.socketName, host: .arm64).arguments
        XCTAssertTrue(args.contains("hvf"))
        XCTAssertTrue(args.contains("-S"))
        XCTAssertTrue(args.contains("virt,acpi=on"))
        XCTAssertTrue(args.contains(paths.windowsFirmware.path))
        XCTAssertTrue(args.contains("uefi-vars-sysbus,jsonfile=/tmp/VM,, test/windows-uefi-vars.json"))
        XCTAssertTrue(args.contains("socket,id=chrtpm,path=tpm-test.sock"))
        XCTAssertEqual(args.filter { $0.hasPrefix("tpm-tis-device,") },
                       ["tpm-tis-device,tpmdev=tpm0,ppi=off"])
        XCTAssertFalse(args.contains("tpm-tis-device,tpmdev=tpm0"))
        XCTAssertTrue(args.contains("emulator,id=tpm0,chardev=chrtpm"))
        XCTAssertTrue(args.contains(where: { $0.contains("id=drivers") && $0.contains("readonly=on") }))
        XCTAssertFalse(args.contains(where: { $0.contains("if=pflash") }))
        XCTAssertTrue(helper.arguments.contains("--tpm2"))
        XCTAssertTrue(helper.arguments.contains("dir=tpm-state,mode=0600,lock"))
        XCTAssertTrue(helper.arguments.contains("type=unixio,path=tpm-test.sock,mode=0600"))
        XCTAssertThrowsError(try TPMPlan(executable: helper.executable, socketName: "../escape.sock"))
    }

    func testLegacyWithoutProfileDecodes() throws {
        let config = VMConfiguration(guest: .windows, architecture: .arm64, backend: .qemu)
        let data = try JSONEncoder().encode(config)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "windowsARM")
        XCTAssertNil(try JSONDecoder().decode(VMConfiguration.self,
                      from: JSONSerialization.data(withJSONObject: json)).windowsARM)
    }

    // Minimal fake data tests structural checks, NOT certificate validity.
    private func fakeVariables() throws -> Data {
        let global = "8be4df61-93ca-11d2-aa0d-00e098032b8c"
        let image = "d719b2cb-3d3a-4596-a3bc-dad00e67656f"
        let entries: [[String: Any]] = [("PK", global), ("KEK", global), ("db", image), ("dbx", image)].map {
            ["name": $0.0, "guid": $0.1, "attr": 39, "data": "0011"]
        }
        return try JSONSerialization.data(withJSONObject: ["version": 2, "variables": entries])
    }

    func testRejectsUnenrolledOrInvalidJSON() throws {
        XCTAssertThrowsError(try WindowsFirmwareStore.validateEnrolledVariables(Data("{}".utf8)))
        XCTAssertThrowsError(try WindowsFirmwareStore.validateEnrolledVariables(Data(#"{"version":2,"variables":[]}"#.utf8)))
        XCTAssertNoThrow(try WindowsFirmwareStore.validateEnrolledVariables(fakeVariables()))
    }

    func testSecurityStateIsPrivateAndNeverReinitialized() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source.fd")
        let template = root.appendingPathComponent("source.json")
        try Data([1, 2, 3]).write(to: source)
        try fakeVariables().write(to: template)
        let store = VMStore(root: root.appendingPathComponent("library"))
        var vm = config()
        vm.windowsARM = WindowsARMProfile(firmwarePath: source.path, variableTemplatePath: template.path)
        try store.create(vm, host: .arm64)
        let paths = store.paths(for: vm.id)
        try fm.removeItem(at: source)
        try fm.removeItem(at: template)
        XCTAssertNoThrow(try WindowsFirmwareStore.validateExisting(paths))
        XCTAssertEqual(try Data(contentsOf: paths.windowsFirmware), Data([1, 2, 3]))
        XCTAssertThrowsError(try WindowsFirmwareStore.initialize(try XCTUnwrap(vm.windowsARM), paths: paths))
        let signature = paths.tpmState.appendingPathComponent("test-state")
        try Data([42]).write(to: signature)
        _ = try store.archive(id: vm.id)
        _ = try store.restore(id: vm.id)
        XCTAssertEqual(try Data(contentsOf: signature), Data([42]))
        try fm.removeItem(at: paths.windowsVariables)
        XCTAssertThrowsError(try WindowsFirmwareStore.validateExisting(paths))
        XCTAssertFalse(fm.fileExists(atPath: paths.windowsVariables.path))
    }
}
