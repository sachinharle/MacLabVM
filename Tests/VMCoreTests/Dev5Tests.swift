import Foundation
import XCTest
@testable import VMCore

final class Dev5Tests: XCTestCase {
    func testExistingSecureVMDefaultsToFramebufferAndZoom() throws {
        let original = VMConfiguration(name: "Installed Windows", guest: .windows,
            architecture: .arm64, backend: .qemu, cpuCount: 4, memoryMiB: 8192, diskGiB: 80,
            windowsARM: WindowsARMProfile(firmwarePath: "/tmp/firmware.fd", variableTemplatePath: "/tmp/vars.json"))
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(VMConfiguration.self, from: data)
        XCTAssertNil(decoded.qemuDisplay)
        XCTAssertTrue(decoded.effectiveQEMUDisplay.zoomToFit)
        XCTAssertEqual(decoded.effectiveQEMUDisplay.windowsGraphics, .compatibility)
        let paths = VMPaths(directory: URL(fileURLWithPath: "/tmp/vm"))
        let executable = URL(fileURLWithPath: "/tmp/qemu-system-aarch64")
        let args = try QEMUPlan(config: decoded, paths: paths, executable: executable,
                                tpmSocketName: "tpm-test.sock", host: .arm64).arguments
        XCTAssertTrue(args.contains("cocoa,zoom-to-fit=on"))
        XCTAssertTrue(args.contains("ramfb"))
        XCTAssertTrue(args.contains("tpm-tis-device,tpmdev=tpm0,ppi=off"))
        XCTAssertTrue(args.contains("-S"))
        XCTAssertFalse(args.contains(where: { $0.hasPrefix("virtio-gpu-pci") }))
        var optedIn = decoded
        optedIn.qemuDisplay = QEMUDisplaySettings(zoomToFit: true, startFullscreen: true,
                                                   windowsGraphics: .virtio, resolution: .wide)
        let alternate = try QEMUPlan(config: optedIn, paths: paths, executable: executable,
                                     tpmSocketName: "tpm-test.sock", host: .arm64).arguments
        XCTAssertTrue(alternate.contains("cocoa,zoom-to-fit=on,full-screen=on"))
        XCTAssertTrue(alternate.contains("virtio-gpu-pci,edid=on,xres=2560,yres=1600"))
        XCTAssertFalse(alternate.contains("ramfb"))
        XCTAssertTrue(alternate.contains("tpm-tis-device,tpmdev=tpm0,ppi=off"))
        XCTAssertTrue(alternate.contains("emulator,id=tpm0,chardev=chrtpm"))
        XCTAssertTrue(alternate.contains(paths.windowsFirmware.path))
        XCTAssertEqual(try JSONDecoder().decode(VMConfiguration.self, from: JSONEncoder().encode(optedIn)), optedIn)
        var other = VMConfiguration(guest: .linux, architecture: .arm64, backend: .qemu)
        other.qemuDisplay = optedIn.qemuDisplay
        XCTAssertThrowsError(try other.validate(host: .arm64))
    }

    func testDisplaySettingsPreserveDiskAndArchive() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = VMStore(root: folder)
        let original = VMConfiguration(guest: .linux, architecture: .arm64, backend: .qemu)
        try store.create(original, host: .arm64)
        let disk = store.paths(for: original.id).disk
        let marker = Data([1,2,3,4])
        let file = try FileHandle(forWritingTo: disk)
        try file.write(contentsOf: marker)
        try file.close()
        let settings = QEMUDisplaySettings(zoomToFit: false, startFullscreen: true)
        let edited = try store.editSettings(id: original.id, name: original.name,
            cpuCount: original.cpuCount, memoryMiB: original.memoryMiB, sharedFolderPath: nil,
            qemuDisplay: settings, host: .arm64)
        XCTAssertEqual(edited.qemuDisplay, settings)
        XCTAssertEqual(edited.id, original.id)
        XCTAssertEqual(try store.load(), [edited])
        _ = try store.archive(id: edited.id)
        XCTAssertEqual(try store.restore(id: edited.id), edited)
        let read = try FileHandle(forReadingFrom: disk)
        defer { try? read.close() }
        XCTAssertEqual(try read.read(upToCount: marker.count), marker)
    }

    func testFilenameFallbackAndAmbiguity() throws {
        let intel = InstallerArchitecture.inspect(URL(fileURLWithPath: "/tmp/CLIENT_LTSC_EVAL_x64FRE_en-us.iso"))
        XCTAssertEqual(intel.evidence, .filename)
        XCTAssertEqual(intel.architectures, [.x86_64])
        XCTAssertThrowsError(try intel.validate(for: .arm64))
        let arm = InstallerArchitecture.inspect(URL(fileURLWithPath: "/tmp/Win11_arm64_en-us.iso"))
        XCTAssertEqual(arm.architectures, [.arm64])
        XCTAssertNoThrow(try arm.validate(for: .arm64))
        XCTAssertThrowsError(try arm.validate(for: .x86_64))
        let both = InstallerArchitecture.inspect(URL(fileURLWithPath: "/tmp/multi_arm64_amd64.iso"))
        XCTAssertEqual(both.architectures, [.arm64, .x86_64])
        let unknown = InstallerArchitecture.inspect(URL(fileURLWithPath: "/tmp/unknown.iso"))
        XCTAssertEqual(unknown.evidence, .unknown)
        XCTAssertNoThrow(try unknown.validate(for: .arm64))
    }

    /// Small artificial ISO9660 tree with an EFI header. No real ISO needed.
    private func fakeISO(arm: Bool, x86: Bool, truncate: Bool = false) -> Data {
        let block = 2048
        var data = [UInt8](repeating: 0, count: 27 * block)
        func put16(_ i: Int, _ value: UInt16) {
            data[i] = UInt8(truncatingIfNeeded: value)
            data[i+1] = UInt8(truncatingIfNeeded: value >> 8)
        }
        func put32(_ i: Int, _ value: UInt32) {
            put16(i, UInt16(truncatingIfNeeded: value))
            put16(i+2, UInt16(truncatingIfNeeded: value >> 16))
        }
        func record(_ at: Int, name: String, extent: UInt32, length: UInt32, directory: Bool) -> Int {
            let nameBytes = Array(name.utf8)
            let size = 33 + nameBytes.count + (nameBytes.count % 2 == 0 ? 1 : 0)
            data[at] = UInt8(size)
            put32(at+2,extent)
            put32(at+10,length)
            data[at+25] = directory ? 2 : 0
            data[at+32] = UInt8(nameBytes.count)
            for (i, byte) in nameBytes.enumerated() { data[at+33+i] = byte }
            return size
        }
        func pe(_ at: Int, machine: UInt16) {
            data[at] = 0x4d; data[at+1] = 0x5a
            put32(at+0x3c, 64)
            data[at+64] = 0x50; data[at+65] = 0x45
            put16(at+68, machine)
        }
        let pvd = 16 * block
        data[pvd] = 1
        for (i, byte) in "CD001".utf8.enumerated() { data[pvd+1+i] = byte }
        data[pvd+6] = 1
        put16(pvd+128, 2048)
        _ = record(pvd+156, name: "\u{0}", extent: 20, length: 2048, directory: true)
        _ = record(20*block, name: "EFI", extent: 21, length: 2048, directory: true)
        _ = record(21*block, name: "BOOT", extent: 22, length: 2048, directory: true)
        var at = 22*block
        if arm {
            at += record(at, name: "BOOTAA64.EFI;1", extent: 23, length: 512, directory: false)
            pe(23*block, machine: 0xaa64)
        }
        if x86 {
            _ = record(at, name: "BOOTX64.EFI;1", extent: 24, length: 512, directory: false)
            pe(24*block, machine: 0x8664)
        }
        return Data(truncate ? Array(data.prefix(22*block)) : data)
    }

    func testEFIContentTakesPrecedenceOverNameAndSupportsBoth() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let misleading = folder.appendingPathComponent("renamed_arm64.iso")
        try fakeISO(arm: false, x86: true).write(to: misleading)
        let result = InstallerArchitecture.inspect(misleading)
        XCTAssertEqual(result.evidence, .efiExecutable)
        XCTAssertEqual(result.architectures, [.x86_64])
        XCTAssertThrowsError(try result.validate(for: .arm64))
        let both = folder.appendingPathComponent("multi.iso")
        try fakeISO(arm: true, x86: true).write(to: both)
        XCTAssertEqual(InstallerArchitecture.inspect(both).architectures, [.arm64, .x86_64])
        let broken = folder.appendingPathComponent("broken.iso")
        try fakeISO(arm: true, x86: false, truncate: true).write(to: broken)
        XCTAssertEqual(InstallerArchitecture.inspect(broken).evidence, .unknown)
    }

    func testRecoveryDoesNotRemoveLiveInvalidOrChangedMarkers() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let marker = folder.appendingPathComponent("qemu.pid")
        try Data("\(ProcessInfo.processInfo.processIdentifier)\n".utf8).write(to: marker)
        let live = try XCTUnwrap(QEMURecovery.inspect(marker))
        XCTAssertEqual(live.state, .live)
        XCTAssertFalse(try QEMURecovery.clearExited(live))
        try Data("not-a-pid".utf8).write(to: marker)
        let invalid = try XCTUnwrap(QEMURecovery.inspect(marker))
        XCTAssertEqual(invalid.state, .invalid)
        XCTAssertFalse(try QEMURecovery.clearExited(invalid))
        XCTAssertThrowsError(try QEMURecovery.livePID(at: marker))
        // Beyond Darwin/Linux PID range; never send a signal other than kill(0).
        try Data("2147483647\n".utf8).write(to: marker)
        let exited = try XCTUnwrap(QEMURecovery.inspect(marker))
        XCTAssertEqual(exited.state, .exited)
        try Data("\(ProcessInfo.processInfo.processIdentifier)\n".utf8).write(to: marker)
        XCTAssertFalse(try QEMURecovery.clearExited(exited))
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        try Data("2147483647\n".utf8).write(to: marker)
        XCTAssertTrue(try QEMURecovery.clearExited(exited))
        XCTAssertNil(QEMURecovery.inspect(marker))
    }
}
