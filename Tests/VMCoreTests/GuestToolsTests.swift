import Foundation
import XCTest
@testable import VMCore

final class GuestToolsTests: XCTestCase {
    private func config() -> VMConfiguration {
        VMConfiguration(name: "Installed Windows", guest: .windows, architecture: .arm64,
                        backend: .qemu, cpuCount: 4, memoryMiB: 8192, diskGiB: 80,
                        windowsARM: WindowsARMProfile(firmwarePath: "/tmp/firmware.fd",
                                                      variableTemplatePath: "/tmp/vars.json",
                                                      driverISOPath: "/tmp/virtio-win.iso"),
                        qemuDisplay: QEMUDisplaySettings(zoomToFit: true, windowsGraphics: .virtio, resolution: .wide))
    }

    // Minimal synthetic ISO descriptor; tests exercise storage/arguments, not
    // actual optical media bootability or Windows driver installation.
    private func image(marker: UInt8 = 0) -> Data {
        var bytes = [UInt8](repeating: 0, count: 17 * 2048)
        bytes[0] = marker
        bytes[16 * 2048] = 1
        for (i, b) in "CD001".utf8.enumerated() { bytes[16 * 2048 + i + 1] = b }
        return Data(bytes)
    }

    func testOptionalFlagBackwardCompatibility() throws {
        let old = Data(#"{"firmwarePath":"/tmp/firmware.fd","variableTemplatePath":"/tmp/vars.json"}"#.utf8)
        let profile = try JSONDecoder().decode(WindowsARMProfile.self, from: old)
        XCTAssertNil(profile.guestToolsAttached)
        XCTAssertFalse(profile.hasGuestTools)
        var updated = profile
        updated.guestToolsAttached = true
        XCTAssertEqual(try JSONDecoder().decode(WindowsARMProfile.self,
            from: JSONEncoder().encode(updated)), updated)
    }

    func testCompanionPlanOnlyAddsReadOnlyNonBootMedia() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vm,\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let paths = VMPaths(directory: folder)
        let executable = URL(fileURLWithPath: "/tmp/qemu-system-aarch64")
        var vm = config()
        func arguments(_ c: VMConfiguration) throws -> [String] {
            try QEMUPlan(config: c, paths: paths, executable: executable, tpmSocketName: "tpm-test.sock", host: .arm64).arguments
        }
        let before = try arguments(vm)
        vm.windowsARM?.guestToolsAttached = true
        XCTAssertThrowsError(try arguments(vm))
        try image().write(to: paths.guestToolsISO)
        let after = try arguments(vm)
        XCTAssertEqual(Array(after.dropLast(4)), before)
        XCTAssertEqual(Array(after.suffix(4)), [
            "-drive", "if=none,id=guesttools,media=cdrom,format=raw,readonly=on,file=\(paths.guestToolsISO.path.replacingOccurrences(of: ",", with: ",,"))",
            "-device", "usb-storage,bus=xhci.0,drive=guesttools"
        ])
        vm.mediaPath = "/tmp/windows_arm64.iso"
        XCTAssertThrowsError(try arguments(vm))
        vm.mediaPath = nil
        vm.windowsARM?.driverISOPath = paths.guestToolsISO.path
        XCTAssertThrowsError(try arguments(vm))
        vm = config()
        XCTAssertEqual(try arguments(vm), before)
    }

    func testPreparationAndEjectionNeverOverwriteVMState() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VMStore(root: root)
        var vm = config()
        let paths = store.paths(for: vm.id)
        try fm.createDirectory(at: paths.directory, withIntermediateDirectories: true)
        let marker = Data([42, 19, 11])
        try marker.write(to: paths.disk)
        try marker.write(to: paths.windowsFirmware)
        try marker.write(to: paths.windowsVariables)
        try fm.createDirectory(at: paths.tpmState, withIntermediateDirectories: false)
        try marker.write(to: paths.tpmState.appendingPathComponent("state"))
        let source = root.appendingPathComponent("bundle.iso")
        try image().write(to: source)
        try GuestToolsImage.prepare(from: source, paths: paths)
        try GuestToolsImage.prepare(from: source, paths: paths)
        vm.windowsARM?.guestToolsAttached = true
        try store.save(vm)
        XCTAssertNoThrow(try GuestToolsImage.validateAttachment(config: vm, paths: paths))
        try image(marker: 1).write(to: source)
        XCTAssertThrowsError(try GuestToolsImage.prepare(from: source, paths: paths))
        XCTAssertEqual(try Data(contentsOf: paths.guestToolsISO), image())
        vm.windowsARM?.guestToolsAttached = nil
        try store.save(vm)
        XCTAssertEqual(try store.load(), [vm])
        _ = try store.archive(id: vm.id)
        XCTAssertEqual(try store.restore(id: vm.id), vm)
        for path in [paths.disk, paths.windowsFirmware, paths.windowsVariables,
                     paths.tpmState.appendingPathComponent("state")] {
            XCTAssertEqual(try Data(contentsOf: path), marker)
        }
        XCTAssertEqual(try Data(contentsOf: paths.guestToolsISO), image())
        try fm.removeItem(at: paths.guestToolsISO)
        try fm.createSymbolicLink(at: paths.guestToolsISO, withDestinationURL: source)
        XCTAssertThrowsError(try GuestToolsImage.prepare(from: source, paths: paths))
    }
}
