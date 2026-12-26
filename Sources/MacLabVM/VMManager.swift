import AppKit
import Combine
import Darwin
import Foundation
import VMCore

/// Tokens distinguish successive runs of the same VM and protect destructive
/// confirmations and delayed callbacks from acting on a later session.
struct VMRunTarget {
    let id: UUID
    let generation: UUID
    let name: String
}

struct VMRecoveryIssue: Identifiable, Equatable {
    let vmID: UUID
    let vmName: String
    let archived: Bool
    let marker: QEMURecovery.Marker
    var id: String { marker.url.path }
}

@MainActor
final class VMManager: ObservableObject {
    private struct ActiveRun {
        let configuration: VMConfiguration
        let generation: UUID
        let diskIdentity: String
        let session: VMSession
        var activity: VMActivity
    }

    @Published private(set) var machines: [VMConfiguration] = []
    @Published private(set) var archivedMachines: [VMConfiguration] = []
    @Published var selection: UUID?
    @Published private var runs: [UUID: ActiveRun] = [:]
    @Published private var notices: [UUID: String] = [:]
    @Published var error: String?
    @Published private(set) var recoveryIssues: [VMRecoveryIssue] = []
    private var store: VMStore?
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
            refreshRecovery()
        } catch { self.error = error.localizedDescription }
    }

    deinit {
        if lockFD >= 0 { close(lockFD) }
    }

    var selected: VMConfiguration? { machines.first { $0.id == selection } }
    var isReady: Bool { store != nil }
    var activeCount: Int { runs.count }
    var hasActiveVM: Bool { !runs.isEmpty }
    var hostBudget: VMResourceBudget { .currentHost }
    var committedResources: VMResourceAllocation {
        .total(runs.values.map { $0.configuration })
    }
    func isActive(_ id: UUID) -> Bool { runs[id] != nil }
    func state(of id: UUID) -> VMActivity {
        if let run = runs[id] { return run.activity }
        return recoveryIssues.contains(where: { $0.vmID == id && $0.marker.blocksLaunch }) ? .recoveryRequired : .stopped
    }
    func message(for id: UUID) -> String? { notices[id] }
    func vmFolder(_ id: UUID) -> URL? { store?.paths(for: id).directory }
    func isInstalledMac(_ vm: VMConfiguration) -> Bool {
        guard let paths = store?.paths(for: vm.id) else { return false }
        return FileManager.default.fileExists(atPath: paths.installedMarker.path)
    }

    /// Snapshot for the UI only. All launch/mutation guards recheck current
    /// PID liveness instead of trusting this cached, periodically refreshed list.
    func refreshRecovery() {
        guard let store else { return }
        let activeIDs = Set(runs.keys)
        let archivedIDs = Set(archivedMachines.map(\.id))
        let issues = (machines + archivedMachines).filter { $0.backend == .qemu && !activeIDs.contains($0.id) }.flatMap { vm in
            let archived = archivedIDs.contains(vm.id)
            let paths = archived ? store.archivedPaths(for: vm.id) : store.paths(for: vm.id)
            return QEMURecovery.markers(paths).map { VMRecoveryIssue(vmID: vm.id, vmName: vm.name, archived: archived, marker: $0) }
        }
        if issues != recoveryIssues { recoveryIssues = issues }
    }

    var canClearExitedMarkers: Bool {
        !hasActiveVM && recoveryIssues.contains { issue in
            issue.marker.state == .exited && !recoveryIssues.contains {
                $0.vmID == issue.vmID && $0.marker.blocksLaunch
            }
        }
    }

    func clearExitedMarkers() {
        guard !hasActiveVM else { return }
        refreshRecovery()
        let candidates = recoveryIssues.filter { issue in
            issue.marker.state == .exited && !recoveryIssues.contains {
                $0.vmID == issue.vmID && $0.marker.blocksLaunch
            }
        }
        do {
            for issue in candidates {
                // Repeat the sibling-marker check immediately before deletion.
                let paths = VMPaths(directory: issue.marker.url.deletingLastPathComponent())
                guard !QEMURecovery.markers(paths).contains(where: { $0.blocksLaunch }) else { continue }
                _ = try QEMURecovery.clearExited(issue.marker)
            }
        } catch { self.error = error.localizedDescription }
        refreshRecovery()
    }

    private func checkUnmanagedQEMU() throws {
        guard let store else { throw VMError("VM library unavailable.") }
        for vm in machines + archivedMachines where vm.backend == .qemu && !isActive(vm.id) {
            let paths = archivedMachines.contains(where: { $0.id == vm.id }) ? store.archivedPaths(for: vm.id) : store.paths(for: vm.id)
            if let pid = try QEMURecovery.liveMarker(paths) {
                throw VMError("\(vm.name): a process with PID \(pid) may still own this VM. Inspect it before starting or modifying VMs.")
            }
        }
    }

    func startBlockReason(for vm: VMConfiguration) -> String? {
        do {
            try vm.validateForCreationOrLaunch()
            try checkUnmanagedQEMU()
            try hostBudget.validateAdmission(vm, active: runs.values.map { $0.configuration })
            return nil
        } catch { return error.localizedDescription }
    }

    func create(_ config: VMConfiguration) -> Bool {
        guard let store else { return false }
        do {
            try config.validateForCreationOrLaunch()
            let mediaNote = try checkMedia(config)
            try store.validateSharedFolder(config)
            try store.create(config)
            machines.append(config)
            selection = config.id
            notices[config.id] = "VM created. Start it when installation media is ready." + (mediaNote.map { " " + $0 } ?? "")
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func setMedia(_ url: URL?, for id: UUID) {
        guard !isActive(id), let store, let index = machines.firstIndex(where: { $0.id == id }) else { return }
        var config = machines[index]
        config.mediaPath = url?.path
        do {
            try checkUnmanagedQEMU()
            try config.validate()
            let mediaNote = try checkMedia(config)
            if config.windowsARM?.hasGuestTools == true {
                try GuestToolsImage.checkDistinctMedia(config: config, paths: store.paths(for: id))
            }
            try store.save(config)
            machines[index] = config
            notices[id] = url == nil ? "Installation media ejected." : "Installation media attached." + (mediaNote.map { " " + $0 } ?? "")
        } catch { self.error = error.localizedDescription }
    }

    func setDriverMedia(_ url: URL?, for id: UUID) {
        guard !isActive(id), let store, let index = machines.firstIndex(where: { $0.id == id }),
              machines[index].windowsARM != nil else { return }
        var config = machines[index]
        config.windowsARM?.driverISOPath = url?.path
        do {
            try checkUnmanagedQEMU()
            try config.validate()
            try checkMedia(config)
            if config.windowsARM?.hasGuestTools == true {
                try GuestToolsImage.checkDistinctMedia(config: config, paths: store.paths(for: id))
            }
            try store.save(config)
            machines[index] = config
            notices[id] = url == nil ? "Driver ISO ejected." : "Read-only driver ISO attached."
        } catch { self.error = error.localizedDescription }
    }

    func setGuestToolsAttached(_ attach: Bool, for id: UUID) {
        guard !isActive(id), let store, let index = machines.firstIndex(where: { $0.id == id }),
              machines[index].windowsARM != nil else { return }
        var config = machines[index]
        do {
            try checkUnmanagedQEMU()
            let paths = store.paths(for: id)
            config.windowsARM?.guestToolsAttached = attach ? true : nil
            try config.validate()
            if attach {
                guard let source = Bundle.main.url(forResource: "MacLabVM-GuestTools-v1", withExtension: "iso") else {
                    throw VMError("Guest Tools image is missing from this app. Rebuild using Scripts/build-app.sh.")
                }
                try GuestToolsImage.checkDistinctMedia(config: config, paths: paths)
                try GuestToolsImage.prepare(from: source, paths: paths)
                try GuestToolsImage.validateAttachment(config: config, paths: paths)
            }
            try store.save(config)
            machines[index] = config
            notices[id] = attach
                ? "Guest Tools attached for the next boot. Run scripts explicitly inside Windows; no automatic installation."
                : "Guest Tools ejected. The local companion image and all guest data are preserved."
        } catch { self.error = error.localizedDescription }
    }

    func updateSettings(_ draft: VMConfiguration) -> Bool {
        guard !isActive(draft.id), let store, let index = machines.firstIndex(where: { $0.id == draft.id }) else {
            error = "Fully shut down this VM before editing its settings."; return false
        }
        do {
            try checkUnmanagedQEMU()
            try draft.validate()
            // Check individual fit; aggregate fit is checked again when starting.
            try hostBudget.validateAdmission(draft, active: [])
            let updated = try store.editSettings(id: draft.id, name: draft.name,
                                                cpuCount: draft.cpuCount, memoryMiB: draft.memoryMiB,
                                                sharedFolderPath: draft.sharedFolderPath,
                                                qemuDisplay: draft.qemuDisplay)
            machines[index] = updated
            notices[draft.id] = "VM settings saved. Changes take effect on the next start."
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func cloneLinux(_ vm: VMConfiguration) {
        // These filesystem operations remain globally exclusive in this preview.
        guard !hasActiveVM, let store, machines.contains(where: { $0.id == vm.id }) else {
            error = "Fully shut down all VMs before cloning."; return
        }
        do {
            try checkUnmanagedQEMU()
            let cloned = try store.cloneNativeLinux(id: vm.id, name: String(vm.name.prefix(94)) + " Copy")
            machines.append(cloned)
            selection = cloned.id
            notices[cloned.id] = "Independent Linux disk clone created. Change duplicate guest hostname, machine ID and SSH host keys before using it alongside the original."
        } catch { self.error = error.localizedDescription }
    }

    func archive(_ id: UUID) {
        guard !hasActiveVM, let store, machines.contains(where: { $0.id == id }) else {
            error = "Fully shut down all VMs before archiving."; return
        }
        do {
            try checkUnmanagedQEMU()
            let archived = try store.archive(id: id)
            machines.removeAll { $0.id == id }
            notices.removeValue(forKey: id)
            archivedMachines.append(archived)
            if selection == id { selection = machines.first?.id }
        } catch { self.error = error.localizedDescription }
    }

    func restoreArchived(_ id: UUID) {
        guard !hasActiveVM, let store, archivedMachines.contains(where: { $0.id == id }) else {
            error = "Fully shut down all VMs before restoring."; return
        }
        do {
            try checkUnmanagedQEMU()
            let restored = try store.restore(id: id)
            archivedMachines.removeAll { $0.id == id }
            machines.append(restored)
            machines.sort { $0.createdAt < $1.createdAt }
            selection = restored.id
            notices[id] = "VM restored without changing its disk or identity."
        } catch { self.error = error.localizedDescription }
    }

    @discardableResult
    private func checkMedia(_ config: VMConfiguration) throws -> String? {
        for url in [config.mediaURL, config.windowsARM?.driverISOURL].compactMap({ $0 }) {
            guard FileManager.default.isReadableFile(atPath: url.path) else {
                throw VMError("Installer or driver media is missing or unreadable. Attach a valid local file.")
            }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else { throw VMError("Installation media must be a regular file.") }
        }
        // Driver ISOs deliberately do not participate: they contain multiple
        // architectures and do not need a bootable EFI executable.
        if config.guest != .macOS, let media = config.mediaURL {
            let inspected = InstallerArchitecture.inspect(media)
            try inspected.validate(for: config.architecture)
            return inspected.summary
        }
        return nil
    }

    private func diskIdentity(_ url: URL) throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let device = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber else {
            throw VMError("Could not establish a regular VM disk file identity.")
        }
        return "\(device.stringValue):\(inode.stringValue)"
    }

    private func preflight(_ config: VMConfiguration, paths: VMPaths, store: VMStore) throws -> String {
        try config.validateForCreationOrLaunch()
        try checkUnmanagedQEMU()
        try hostBudget.validateAdmission(config, active: runs.values.map { $0.configuration })
        if config.windowsARM != nil {
            try WindowsFirmwareStore.validateExisting(paths)
            if config.windowsARM?.hasGuestTools == true {
                try GuestToolsImage.validateAttachment(config: config, paths: paths)
            }
            _ = try TPMPlan.discover()
        }
        try store.validateSharedFolder(config)
        if config.guest != .macOS || !isInstalledMac(config) { try checkMedia(config) }
        guard FileManager.default.isWritableFile(atPath: paths.disk.path) else {
            throw VMError("VM disk is missing or not writable.")
        }
        // Prevent accidental sharing of one writable disk via aliases, symlinks
        // or hard links. A legitimate APFS clone has its own inode.
        let proposed = try diskIdentity(paths.disk)
        for active in runs.values {
            guard proposed != active.diskIdentity else { throw VMError("Another VM already uses the same writable disk file.") }
        }
        return proposed
    }

    func start(_ requested: VMConfiguration) {
        // Resolve the current configuration, not a stale SwiftUI snapshot.
        guard let store, let config = machines.first(where: { $0.id == requested.id }) else { return }
        let id = config.id
        let paths = store.paths(for: id)
        let identity: String
        do { identity = try preflight(config, paths: paths, store: store) }
        catch { self.error = "\(config.name): \(error.localizedDescription)"; return }
        let s: VMSession
        switch config.backend {
        case .apple: s = AppleSession(config: config, paths: paths)
        case .qemu: s = QEMUSession(config: config, paths: paths)
        }
        let generation = UUID()
        let initialState: VMActivity = config.guest == .macOS && !isInstalledMac(config) ? .installing : .starting
        // Admission and reservation both run synchronously on the main actor;
        // no competing start can slip in before the reservation is visible.
        runs[id] = ActiveRun(configuration: config, generation: generation, diskIdentity: identity,
                             session: s, activity: initialState)
        notices[id] = initialState == .installing ? "Restoring macOS. Do not quit or interrupt installation." : "Starting virtual machine…"
        s.onExit = { [weak self] problem in
            self?.finish(id: id, generation: generation, problem: problem)
        }
        if let qemu = s as? QEMUSession {
            qemu.onStateChange = { [weak self] state, reason in
                guard let self, let run = self.runs[id], run.generation == generation else { return }
                // A STOP/RESUME event must not undo an in-progress force stop.
                if run.activity == .stopping && [.running, .paused].contains(state) { return }
                self.updateActivity(id: id, generation: generation, state: state)
                self.notices[id] = reason
            }
        }
        Task {
            do {
                let state = try await s.start()
                guard runs[id]?.generation == generation else { return }
                if state == .stopped {
                    finish(id: id, generation: generation, problem: nil,
                           notice: "macOS restore complete. Eject the IPSW and click Start to boot.")
                } else if runs[id]?.activity == initialState {
                    updateActivity(id: id, generation: generation, state: state)
                    notices[id] = (s as? QEMUSession)?.statusNote ?? "VM running. Open its display window."
                }
            } catch {
                finish(id: id, generation: generation, problem: error.localizedDescription)
            }
        }
    }

    func pauseOrResume(_ id: UUID) {
        guard let run = runs[id], run.activity == .running || run.activity == .paused else { return }
        let old = run.activity
        updateActivity(id: id, generation: run.generation, state: .changing)
        Task {
            do {
                if old == .running { try await run.session.pause() } else { try await run.session.resume() }
                guard runs[id]?.generation == run.generation else { return }
                let next: VMActivity = old == .running ? .paused : .running
                if runs[id]?.activity == .changing {
                    updateActivity(id: id, generation: run.generation, state: next)
                    notices[id] = (run.session as? QEMUSession)?.statusNote ?? next.rawValue
                }
            } catch {
                guard runs[id]?.generation == run.generation else { return }
                if runs[id]?.activity == .changing {
                    updateActivity(id: id, generation: run.generation, state: old)
                }
                self.error = "\(run.configuration.name): \(error.localizedDescription)"
            }
        }
    }

    func shutdown(_ id: UUID) {
        guard let run = runs[id], run.activity == .running else { return }
        updateActivity(id: id, generation: run.generation, state: .changing)
        Task {
            do {
                try await run.session.shutdown()
                guard runs[id]?.generation == run.generation, runs[id]?.activity == .changing else { return }
                updateActivity(id: id, generation: run.generation, state: .running)
                notices[id] = run.configuration.backend == .qemu
                    ? "QMP accepted the shutdown request; waiting for the guest to stop."
                    : "Shutdown requested. Wait for the guest to stop; some guests ignore this request."
            } catch {
                guard runs[id]?.generation == run.generation else { return }
                if runs[id]?.activity == .changing {
                    updateActivity(id: id, generation: run.generation, state: .running)
                }
                self.error = "\(run.configuration.name): \(error.localizedDescription)"
            }
        }
    }

    func forceStopTarget(for id: UUID) -> VMRunTarget? {
        guard let run = runs[id], [.running, .paused, .unresponsive].contains(run.activity) else { return nil }
        return VMRunTarget(id: id, generation: run.generation, name: run.configuration.name)
    }

    func forceStop(_ target: VMRunTarget) {
        guard let run = runs[target.id], run.generation == target.generation,
              [.running, .paused, .unresponsive].contains(run.activity) else {
            error = "The confirmed VM session is no longer eligible for force stop. No other session was affected."
            return
        }
        let old = run.activity
        updateActivity(id: target.id, generation: target.generation, state: .stopping)
        Task {
            do {
                try await run.session.forceStop()
                // Session ownership and resources are released only on the
                // matching exit callback, never merely on sending the command.
            } catch {
                guard runs[target.id]?.generation == target.generation else { return }
                if runs[target.id]?.activity == .stopping {
                    updateActivity(id: target.id, generation: target.generation, state: old)
                }
                self.error = "\(target.name): \(error.localizedDescription)"
            }
        }
    }

    func showDisplay(_ id: UUID) { runs[id]?.session.showDisplay() }

    private func updateActivity(id: UUID, generation: UUID, state: VMActivity) {
        guard var run = runs[id], run.generation == generation else { return }
        run.activity = state
        runs[id] = run
    }

    private func finish(id: UUID, generation: UUID, problem: String?, notice: String? = nil) {
        guard let run = runs[id], run.generation == generation else { return }
        (run.session as? QEMUSession)?.onStateChange = nil
        run.session.onExit = nil
        runs.removeValue(forKey: id)
        notices[id] = notice ?? "Virtual machine stopped."
        if let problem { error = "\(run.configuration.name): \(problem)" }
        refreshRecovery()
    }
}
