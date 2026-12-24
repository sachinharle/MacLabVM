import AppKit
import Combine
import Darwin
import Foundation
import VMCore

@MainActor
final class VMManager: ObservableObject {
    @Published private(set) var machines: [VMConfiguration] = []
    @Published private(set) var archivedMachines: [VMConfiguration] = []
    @Published var selection: UUID?
    @Published private(set) var activeID: UUID?
    @Published private(set) var activity: VMActivity = .stopped
    @Published var message: String?
    @Published var error: String?
    private var store: VMStore?
    private var session: VMSession?
    private var lockFD: Int32 = -1

    init() {
        do {
            let root = try VMStore.defaultRoot()
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            let fd = open(root.appendingPathComponent(".manager.lock").path, O_CREAT | O_RDWR, 0o600)
            guard fd >= 0 else { throw VMError("Could not open VM manager lock.") }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                close(fd)
                throw VMError("Another MacLabVM manager is already using this VM library.")
            }
            // Do not inherit the lock in QEMU child processes.
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            lockFD = fd
            let store = VMStore(root: root)
            machines = try store.load()
            archivedMachines = try store.loadArchived()
            self.store = store
            selection = machines.first?.id
        } catch { self.error = error.localizedDescription }
    }

    deinit {
        if lockFD >= 0 { close(lockFD) }
    }

    var selected: VMConfiguration? { machines.first { $0.id == selection } }
    var isReady: Bool { store != nil }
    var hasActiveVM: Bool { activeID != nil }
    func state(of id: UUID) -> VMActivity { id == activeID ? activity : .stopped }
    func vmFolder(_ id: UUID) -> URL? { store?.paths(for: id).directory }
    func isInstalledMac(_ vm: VMConfiguration) -> Bool {
        guard let paths = store?.paths(for: vm.id) else { return false }
        return FileManager.default.fileExists(atPath: paths.installedMarker.path)
    }

    func create(_ config: VMConfiguration) -> Bool {
        guard let store else { return false }
        do {
            try checkMedia(config)
            try store.validateSharedFolder(config)
            try store.create(config)
            machines.append(config)
            selection = config.id
            message = "VM created. Start it when installation media is ready."
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func setMedia(_ url: URL?, for id: UUID) {
        guard activeID != id, let store, let index = machines.firstIndex(where: { $0.id == id }) else { return }
        var config = machines[index]
        config.mediaPath = url?.path
        do {
            try config.validate()
            try checkMedia(config)
            try store.save(config)
            machines[index] = config
            message = url == nil ? "Installation media ejected." : "Installation media attached."
        } catch { self.error = error.localizedDescription }
    }

    func updateSettings(_ draft: VMConfiguration) -> Bool {
        guard !hasActiveVM, let store, let index = machines.firstIndex(where: { $0.id == draft.id }) else {
            error = "Fully shut down the active VM before editing settings."; return false
        }
        do {
            try draft.validate()
            try validateResources(draft)
            // The store reads the existing configuration and preserves immutable fields.
            let updated = try store.editSettings(id: draft.id, name: draft.name,
                                                cpuCount: draft.cpuCount, memoryMiB: draft.memoryMiB,
                                                sharedFolderPath: draft.sharedFolderPath)
            machines[index] = updated
            message = "VM settings saved. Changes take effect on the next start."
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func cloneLinux(_ vm: VMConfiguration) {
        guard !hasActiveVM, let store, machines.contains(where: { $0.id == vm.id }) else {
            error = "Fully shut down the active VM before cloning."; return
        }
        do {
            let cloned = try store.cloneNativeLinux(id: vm.id, name: String(vm.name.prefix(94)) + " Copy")
            machines.append(cloned)
            selection = cloned.id
            message = "Independent Linux disk clone created. Guest hostname and machine identity may need changing."
        } catch { self.error = error.localizedDescription }
    }

    func archive(_ id: UUID) {
        guard !hasActiveVM, let store, machines.contains(where: { $0.id == id }) else {
            error = "Fully shut down the active VM before archiving."; return
        }
        do {
            let archived = try store.archive(id: id)
            machines.removeAll { $0.id == id }
            archivedMachines.append(archived)
            if selection == id { selection = machines.first?.id }
            message = "VM archived. Its disk is intact; restore it from Archive."
        } catch { self.error = error.localizedDescription }
    }

    func restoreArchived(_ id: UUID) {
        guard !hasActiveVM, let store, archivedMachines.contains(where: { $0.id == id }) else {
            error = "Fully shut down the active VM before restoring."; return
        }
        do {
            let restored = try store.restore(id: id)
            archivedMachines.removeAll { $0.id == id }
            machines.append(restored)
            machines.sort { $0.createdAt < $1.createdAt }
            selection = restored.id
            message = "VM restored without changing its disk or identity."
        } catch { self.error = error.localizedDescription }
    }

    private func checkMedia(_ config: VMConfiguration) throws {
        if let url = config.mediaURL {
            guard FileManager.default.isReadableFile(atPath: url.path) else {
                throw VMError("Installation media is missing or unreadable. Attach a valid local file.")
            }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else { throw VMError("Installation media must be a regular file.") }
        }
    }

    private func validateResources(_ config: VMConfiguration) throws {
        let host = ProcessInfo.processInfo
        guard config.cpuCount <= host.activeProcessorCount else {
            throw VMError("VM requests more vCPUs than the Mac currently provides.")
        }
        let requested = UInt64(config.memoryMiB) * 1_048_576
        let reserve = UInt64(2) * 1_073_741_824
        guard requested + reserve <= host.physicalMemory else {
            throw VMError("Reduce VM RAM to leave at least 2 GiB for macOS (more is recommended).")
        }
    }

    private func preflight(_ config: VMConfiguration, paths: VMPaths) throws {
        try config.validate()
        try validateResources(config)
        try store?.validateSharedFolder(config)
        if config.guest != .macOS || !isInstalledMac(config) { try checkMedia(config) }
        guard FileManager.default.isWritableFile(atPath: paths.disk.path) else {
            throw VMError("VM disk is missing or not writable.")
        }
    }

    func start(_ config: VMConfiguration) {
        guard activeID == nil, let store else { return }
        let paths = store.paths(for: config.id)
        do { try preflight(config, paths: paths) }
        catch { self.error = error.localizedDescription; return }
        let s: VMSession
        switch config.backend {
        case .apple: s = AppleSession(config: config, paths: paths)
        case .qemu: s = QEMUSession(config: config, paths: paths)
        }
        activeID = config.id
        activity = config.guest == .macOS && !isInstalledMac(config) ? .installing : .starting
        message = activity == .installing ? "Restoring macOS. Do not quit or interrupt installation." : "Starting virtual machine…"
        session = s
        s.onExit = { [weak self] problem in
            guard let self, self.activeID == config.id else { return }
            self.finish(problem)
        }
        Task {
            do {
                let state = try await s.start()
                guard activeID == config.id, session === s else { return }
                if state == .stopped {
                    finish(nil)
                    message = "macOS restore complete. Eject the IPSW and click Start to boot."
                } else {
                    activity = state
                    message = config.backend == .qemu ? "QEMU launched. Check its separate display window." : "VM running. Open its display window."
                }
            } catch {
                guard session === s else { return }
                finish(error.localizedDescription)
            }
        }
    }

    func pauseOrResume() {
        guard let s = session, activity == .running || activity == .paused else { return }
        let old = activity
        activity = .changing
        Task {
            do {
                if old == .running { try await s.pause() } else { try await s.resume() }
                guard session === s else { return }
                activity = old == .running ? .paused : .running
                message = machines.first(where: { $0.id == activeID })?.backend == .qemu ? "QEMU monitor command sent; guest state is not independently verified." : activity.rawValue
            } catch {
                guard session === s else { return }
                activity = old; self.error = error.localizedDescription
            }
        }
    }

    func shutdown() {
        guard activity == .running, let s = session else { return }
        do {
            try s.shutdown()
            message = "Shutdown requested. Wait for the guest to stop; some guests ignore this request."
        } catch { self.error = error.localizedDescription }
    }

    func forceStop() {
        guard let s = session, activity == .running || activity == .paused else { return }
        let old = activity
        activity = .stopping
        Task {
            do {
                try await s.forceStop()
                // Sessions deliver their own exit event. QEMU may exit asynchronously.
            } catch {
                guard session === s else { return }
                activity = old; self.error = error.localizedDescription
            }
        }
    }

    func showDisplay() { session?.showDisplay() }
    private func finish(_ problem: String?) {
        session = nil; activeID = nil; activity = .stopped
        message = "Virtual machine stopped."
        if let problem { error = problem }
    }
}
