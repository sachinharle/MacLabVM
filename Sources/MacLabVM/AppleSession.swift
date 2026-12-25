import AppKit
import Foundation
import Virtualization
import VMCore

@MainActor
final class AppleSession: NSObject, VMSession, VZVirtualMachineDelegate {
    private let config: VMConfiguration
    private let paths: VMPaths
    private var vm: VZVirtualMachine?
    private var displayWindow: NSWindow?
    private var installing = false
    var onExit: ((String?) -> Void)?

    init(config: VMConfiguration, paths: VMPaths) {
        self.config = config; self.paths = paths
        super.init()
    }

    private func commonConfiguration() throws -> VZVirtualMachineConfiguration {
        let c = VZVirtualMachineConfiguration()
        c.cpuCount = config.cpuCount
        c.memorySize = UInt64(config.memoryMiB) * 1_048_576
        let disk = try VZDiskImageStorageDeviceAttachment(url: paths.disk, readOnly: false)
        c.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: disk)]
        let network = VZVirtioNetworkDeviceConfiguration()
        network.attachment = VZNATNetworkDeviceAttachment()
        // Derive a locally administered unicast MAC from the VM's UUID.
        let bytes = withUnsafeBytes(of: config.id.uuid) { Array($0.prefix(5)) }
        let mac = ([UInt8(0x02)] + bytes).map { String(format: "%02x", $0) }.joined(separator: ":")
        if let address = VZMACAddress(string: mac) { network.macAddress = address }
        c.networkDevices = [network]
        c.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        c.memoryBalloonDevices = [VZVirtioTraditionalMemoryBalloonDeviceConfiguration()]
        c.keyboards = [VZUSBKeyboardConfiguration()]
        c.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]
        return c
    }

    private func linuxConfiguration() throws -> VZVirtualMachineConfiguration {
        let c = try commonConfiguration()
        let boot = VZEFIBootLoader()
        if FileManager.default.fileExists(atPath: paths.efi.path) {
            boot.variableStore = VZEFIVariableStore(url: paths.efi)
        } else {
            boot.variableStore = try VZEFIVariableStore(creatingVariableStoreAt: paths.efi)
        }
        c.bootLoader = boot
        let display = VZVirtioGraphicsDeviceConfiguration()
        display.scanouts = [VZVirtioGraphicsScanoutConfiguration(widthInPixels: 1440, heightInPixels: 900)]
        c.graphicsDevices = [display]
        if let folder = config.sharedFolderURL {
            let directory = VZSharedDirectory(url: folder, readOnly: true)
            let share = VZSingleDirectoryShare(directory: directory)
            let device = VZVirtioFileSystemDeviceConfiguration(tag: "maclabshare")
            device.share = share
            c.directorySharingDevices = [device]
        }
        if let media = config.mediaURL {
            let attachment = try VZDiskImageStorageDeviceAttachment(url: media, readOnly: true)
            c.storageDevices.append(VZUSBMassStorageDeviceConfiguration(attachment: attachment))
        }
        try c.validate()
        return c
    }

    #if arch(arm64)
    private func macConfiguration(model: VZMacHardwareModel, identifier: VZMacMachineIdentifier,
                                  auxiliary: VZMacAuxiliaryStorage) throws -> VZVirtualMachineConfiguration {
        let c = try commonConfiguration()
        let platform = VZMacPlatformConfiguration()
        platform.hardwareModel = model
        platform.machineIdentifier = identifier
        platform.auxiliaryStorage = auxiliary
        c.platform = platform
        c.bootLoader = VZMacOSBootLoader()
        let graphics = VZMacGraphicsDeviceConfiguration()
        graphics.displays = [VZMacGraphicsDisplayConfiguration(widthInPixels: 1440, heightInPixels: 900,
                                                                pixelsPerInch: 110)]
        c.graphicsDevices = [graphics]
        c.keyboards = [VZUSBKeyboardConfiguration()]
        c.pointingDevices = [VZMacTrackpadConfiguration(), VZUSBScreenCoordinatePointingDeviceConfiguration()]
        // A macOS guest does not require a memory balloon device.
        c.memoryBalloonDevices = []
        try c.validate()
        return c
    }

    private func installMac() async throws -> VMActivity {
        guard let media = config.mediaURL else { throw VMError("Attach a compatible macOS IPSW first.") }
        let fm = FileManager.default
        guard ![paths.hardwareModel, paths.machineID, paths.auxiliary].contains(where: { fm.fileExists(atPath: $0.path) })
        else {
            throw VMError("A previous installation was interrupted. Create a fresh VM to avoid overwriting existing data.")
        }
        let restore: VZMacOSRestoreImage = try await withCheckedThrowingContinuation { continuation in
            VZMacOSRestoreImage.load(from: media) { result in continuation.resume(with: result) }
        }
        guard let requirements = restore.mostFeaturefulSupportedConfiguration else {
            throw VMError("This restore image is incompatible with this Mac.")
        }
        guard config.cpuCount >= requirements.minimumSupportedCPUCount,
              UInt64(config.memoryMiB) * 1_048_576 >= requirements.minimumSupportedMemorySize else {
            throw VMError("The IPSW requires at least \(requirements.minimumSupportedCPUCount) vCPUs and \(requirements.minimumSupportedMemorySize / 1_048_576) MiB RAM. Create a VM with more resources.")
        }
        let model = requirements.hardwareModel
        let identifier = VZMacMachineIdentifier()
        try model.dataRepresentation.write(to: paths.hardwareModel, options: .atomic)
        try identifier.dataRepresentation.write(to: paths.machineID, options: .atomic)
        let auxiliary = try VZMacAuxiliaryStorage(creatingStorageAt: paths.auxiliary,
                                                  hardwareModel: model, options: [])
        let c = try macConfiguration(model: model, identifier: identifier, auxiliary: auxiliary)
        let machine = VZVirtualMachine(configuration: c)
        self.vm = machine
        machine.delegate = self
        let installer = VZMacOSInstaller(virtualMachine: machine, restoringFromImageAt: media)
        installing = true
        defer { installing = false }
        try await installer.install()
        try Data("installed\n".utf8).write(to: paths.installedMarker, options: .atomic)
        self.vm = nil
        return .stopped
    }

    private func installedMacConfiguration() throws -> VZVirtualMachineConfiguration {
        guard let model = VZMacHardwareModel(dataRepresentation: try Data(contentsOf: paths.hardwareModel)),
              model.isSupported,
              let identifier = VZMacMachineIdentifier(dataRepresentation: try Data(contentsOf: paths.machineID)) else {
            throw VMError("Saved macOS machine identity is invalid or incompatible with this host.")
        }
        let auxiliary = VZMacAuxiliaryStorage(url: paths.auxiliary)
        return try macConfiguration(model: model, identifier: identifier, auxiliary: auxiliary)
    }
    #endif

    func start() async throws -> VMActivity {
        guard VZVirtualMachine.isSupported else { throw VMError("Apple Virtualization is unavailable on this host.") }
        try config.validate()
        let c: VZVirtualMachineConfiguration
        if config.guest == .macOS {
            #if arch(arm64)
            if !FileManager.default.fileExists(atPath: paths.installedMarker.path) {
                return try await installMac()
            }
            c = try installedMacConfiguration()
            #else
            throw VMError("macOS guests require Apple Silicon.")
            #endif
        } else {
            c = try linuxConfiguration()
        }
        let machine = VZVirtualMachine(configuration: c)
        vm = machine
        machine.delegate = self
        try await machine.start()
        showDisplay()
        return .running
    }

    func showDisplay() {
        guard let vm, !installing else { return }
        if let displayWindow {
            displayWindow.makeKeyAndOrderFront(nil)
            return
        }
        let display = VZVirtualMachineView(frame: NSRect(x: 0, y: 0, width: 1152, height: 720))
        display.virtualMachine = vm
        let window = NSWindow(contentRect: display.frame,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = config.name + " — Virtual Display"
        window.isReleasedWhenClosed = false
        window.contentView = display
        window.center()
        window.makeKeyAndOrderFront(nil)
        displayWindow = window
    }
    func pause() async throws {
        guard let vm, vm.canPause else { throw VMError("VM cannot be paused in its current state.") }
        try await vm.pause()
    }
    func resume() async throws {
        guard let vm, vm.canResume else { throw VMError("VM cannot be resumed in its current state.") }
        try await vm.resume()
    }
    func shutdown() async throws {
        guard let vm, vm.canRequestStop else { throw VMError("Guest cannot receive a shutdown request in its current state.") }
        try vm.requestStop()
    }
    func forceStop() async throws {
        guard let vm, vm.canStop else { throw VMError("VM cannot be stopped in its current state.") }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            vm.stop { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: ()) }
            }
        }
        finish(nil)
    }

    private func finish(_ error: String?) {
        guard !installing, vm != nil else { return }
        displayWindow?.close()
        displayWindow = nil
        vm = nil
        onExit?(error)
    }
    nonisolated func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        Task { @MainActor [weak self] in self?.finish(nil) }
    }
    nonisolated func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor [weak self] in self?.finish(message) }
    }
}
