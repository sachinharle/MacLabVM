import AppKit
import Darwin
import Foundation
import VMCore

@MainActor
final class QEMUSession: VMSession {
    private let config: VMConfiguration
    private let paths: VMPaths
    private var process: Process?
    private var input: Pipe?
    private var output: Pipe?
    private var logHandle: FileHandle?
    private var client: QMPClient?
    private var tpm: TPMSession?
    private var tpmFailed = false
    private var awaitingTPMExit = false
    private var exitProblem: String?
    private var completed = false
    private var ready = false
    private var quitting = false
    private var commandInFlight = false
    private(set) var statusNote: String?
    var onExit: ((String?) -> Void)?
    var onStateChange: ((VMActivity, String) -> Void)?

    init(config: VMConfiguration, paths: VMPaths) {
        self.config = config; self.paths = paths
    }

    func start() async throws -> VMActivity {
        try config.validateForCreationOrLaunch()
        try QEMURecovery.prepareLaunch(paths)
        do {
            let plan: QEMUPlan
            let fm = FileManager.default
            if config.windowsARM != nil {
                try WindowsFirmwareStore.validateExisting(paths)
                let executable = try QEMUTools.discoverExecutable(for: config.architecture)
                let helperPlan = try TPMPlan(executable: TPMPlan.discover(),
                                             socketName: "tpm-\(UUID().uuidString).sock")
                plan = try QEMUPlan(config: config, paths: paths, executable: executable,
                                    tpmSocketName: helperPlan.socketName)
                let helper = TPMSession(paths: paths, plan: helperPlan)
                tpm = helper
                helper.onExit = { [weak self] status in self?.tpmExited(status: status) }
                try await helper.start()
                guard helper.isRunning else { throw VMError("swtpm stopped before QEMU launch.") }
            } else {
                let tools = try QEMUTools.discover(for: config.architecture)
                plan = try QEMUPlan(config: config, paths: paths, tools: tools)
                if !fm.fileExists(atPath: paths.qemuVars.path) {
                    try fm.copyItem(at: tools.firmware.variables, to: paths.qemuVars)
                    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.qemuVars.path)
                } else {
                    // Do not overwrite an existing guest's NVRAM or mix flash layouts.
                    let actual = try fm.attributesOfItem(atPath: paths.qemuVars.path)[.size] as? NSNumber
                    let template = try fm.attributesOfItem(atPath: tools.firmware.variables.path)[.size] as? NSNumber
                    guard let actual, let template, actual == template else {
                        throw VMError("The selected firmware template size differs from the existing VM's UEFI variables. Preserve the existing file and select its matching firmware.")
                    }
                }
            }
            return try await launch(plan)
        } catch {
            if let helper = tpm {
                if process != nil || awaitingTPMExit || completed {
                    // QEMU's termination callback owns cleanup if it launched.
                    statusNote = "QEMU startup failed: \(error.localizedDescription). Waiting for owned processes to exit."
                    return .stopping
                }
                if !(await helper.stop()) {
                    exitProblem = error.localizedDescription
                    awaitingTPMExit = true
                    completeIfExited()
                    statusNote = "Startup failed and swtpm still owns TPM state. Force stop or inspect swtpm.log."
                    return .unresponsive
                }
                tpm = nil
            }
            throw error
        }
    }

    private func launch(_ plan: QEMUPlan) async throws -> VMActivity {
        let fm = FileManager.default
        if !fm.fileExists(atPath: paths.qemuLog.path) {
            guard fm.createFile(atPath: paths.qemuLog.path, contents: nil,
                                attributes: [.posixPermissions: 0o600]) else {
                throw VMError("Could not create the QEMU log.")
            }
        }
        let log = try FileHandle(forWritingTo: paths.qemuLog)
        try log.seekToEnd()
        let profileLabel = config.windowsARM != nil ? "Windows ARM64 TPM/PV-UEFI (PPI off for HVF)" : "legacy/raw UEFI"
        try log.write(contentsOf: Data("\n--- QEMU QMP launch \(Date()) · \(profileLabel) ---\n".utf8))
        let input = Pipe()
        let output = Pipe()
        // A QEMU exit can race a monitor write; prevent SIGPIPE terminating the manager.
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            try? log.close()
            throw VMError("Could not configure safe QMP pipe writes.")
        }
        let qmp = QMPClient(input: input.fileHandleForWriting, output: output.fileHandleForReading)
        let child = Process()
        child.executableURL = plan.executable
        child.arguments = plan.arguments
        child.currentDirectoryURL = paths.directory
        child.standardInput = input
        child.standardOutput = output
        child.standardError = log
        child.terminationHandler = { [weak self] completed in
            let status = completed.terminationStatus
            let pid = completed.processIdentifier
            Task { @MainActor in self?.finished(status: status, pid: pid) }
        }
        process = child; self.input = input; self.output = output; logHandle = log; client = qmp
        qmp.onEvent = { [weak self] event in self?.handleEvent(event) }
        qmp.onDisconnect = { [weak self] reason in self?.monitorLost(reason) }
        do { try child.run() }
        catch {
            process = nil; client = nil; self.input = nil; self.output = nil; logHandle = nil
            qmp.close()
            try? log.close()
            throw error
        }
        qmp.beginReading()
        do {
            try await qmp.handshake()
            if config.windowsARM != nil {
                // The launch plan includes -S. Check the QEMU device before
                // allowing the firmware/installer to execute any instructions.
                let beforeBoot = try await qmp.queryStatus()
                guard !beforeBoot.running, ["prelaunch", "paused"].contains(beforeBoot.status),
                      tpm?.isRunning == true, !tpmFailed else {
                    throw VMError("Windows security preflight could not confirm a paused emulator with a live TPM helper.")
                }
                let devices = try await qmp.queryTPM()
                guard QMPTPMInfo.confirmsWindowsTPM(devices),
                      tpm?.isRunning == true, !tpmFailed else {
                    throw VMError("QMP did not confirm the configured tpm0 TIS emulator. The guest remains paused; inspect qemu.log and swtpm.log.")
                }
                try log.write(contentsOf: Data("QMP confirmed tpm0 (tpm-tis, emulator, chrtpm) before guest boot.\n".utf8))
                _ = try await qmp.execute("cont")
            }
            let status = try await qmp.queryStatus()
            let state = state(for: status)
            ready = true
            statusNote = "QMP connected; emulator run state: \(status.status). This is not a guest OS boot-ready signal."
            if tpmFailed || (config.windowsARM != nil && tpm?.isRunning != true) {
                statusNote = "TPM subprocess exited; emulator state is unverified. Shut down the VM."
                return .unresponsive
            }
            if config.windowsARM != nil {
                statusNote = "QMP confirmed TPM device; guest TPM and Secure Boot still require verification. " + (statusNote ?? "")
            }
            return state
        } catch {
            let reason = "QMP startup verification failed: \(error.localizedDescription). Check qemu.log."
            try? log.write(contentsOf: Data((reason + "\n").utf8))
            // Once a process is launched, never release its reservation just
            // because the handshake is broken. A live process still owns disk.
            if child.isRunning {
                statusNote = reason + " QEMU may still be running. Force stop only if necessary."
                return .unresponsive
            }
            throw VMError(reason)
        }
    }

    private func state(for status: QMPStatus) -> VMActivity {
        if status.running && status.status == "running" { return .running }
        if !status.running && ["paused", "prelaunch"].contains(status.status) { return .paused }
        if status.status == "shutdown" { return .stopping }
        return .unresponsive
    }

    private func publish(_ activity: VMActivity, _ reason: String) {
        statusNote = reason
        onStateChange?(activity, reason)
    }

    private func monitorLost(_ reason: String) {
        guard process?.isRunning == true, ready, !quitting else { return }
        publish(.unresponsive, "QMP disconnected: \(reason) The QEMU process may still own the VM.")
    }

    private func handleEvent(_ event: String) {
        guard ready, !quitting, !tpmFailed || event == "SHUTDOWN" else { return }
        // These run-state events report emulator state, not guest boot health.
        switch event {
        case "STOP" where !commandInFlight: publish(.paused, "QMP STOP event received.")
        case "RESUME" where !commandInFlight: publish(.running, "QMP RESUME event received.")
        case "SHUTDOWN":
            let note = "QMP SHUTDOWN received. Waiting for QEMU process exit."
            publish(.stopping, note)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self, self.process?.isRunning == true, !self.quitting,
                      self.statusNote == note else { return }
                self.publish(.unresponsive, "QEMU reported shutdown but has not exited. Reservation retained; inspect the guest or confirm force stop.")
            }
        case "GUEST_PANICKED", "BLOCK_IO_ERROR", "WATCHDOG":
            publish(.unresponsive, "QMP event: \(event). Inspect qemu.log and the guest console.")
        default: break
        }
    }

    private func commandAndVerify(_ command: String, expected: VMActivity) async throws {
        guard let client, process?.isRunning == true else { throw VMError("QEMU is not running.") }
        commandInFlight = true
        defer { commandInFlight = false }
        let status: QMPStatus
        do {
            _ = try await client.execute(command)
            status = try await client.queryStatus()
        } catch {
            publish(.unresponsive, "QMP could not confirm \(command): \(error.localizedDescription)")
            throw error
        }
        let actual = state(for: status)
        if actual != expected {
            publish(actual, "QMP reports \(status.status), not the requested state.")
            throw VMError("QEMU did not reach the requested state; query-status returned \(status.status).")
        }
        statusNote = "QMP confirmed \(status.status)."
    }

    func pause() async throws { try await commandAndVerify("stop", expected: .paused) }
    func resume() async throws { try await commandAndVerify("cont", expected: .running) }

    func shutdown() async throws {
        guard let client, process?.isRunning == true else { throw VMError("QEMU is not running.") }
        do { _ = try await client.execute("system_powerdown") }
        catch {
            publish(.unresponsive, "QMP powerdown request was not confirmed: \(error.localizedDescription)")
            throw error
        }
    }

    func forceStop() async throws {
        guard let child = process else {
            if let helper = tpm {
                awaitingTPMExit = true
                if await helper.stop() { completeIfExited(); return }
                publish(.unresponsive, "swtpm has not exited. TPM state reservation retained.")
                throw VMError("swtpm is still running. Inspect swtpm.log.")
            }
            completeIfExited()
            return
        }
        quitting = true
        // The user has already explicitly confirmed force stop. QMP quit may
        // close the pipe before replying; wait for actual process termination.
        if let client, child.isRunning {
            _ = try? await client.execute("quit", timeoutSeconds: 2)
        }
        for _ in 0..<30 {
            if !child.isRunning { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        if child.isRunning { child.terminate() }
        for _ in 0..<30 {
            if !child.isRunning { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        quitting = false
        publish(.unresponsive, "QEMU did not exit after quit/SIGTERM. Reservation retained; inspect the process and log.")
        throw VMError("QEMU is still running. No resource or disk reservation was released.")
    }

    func showDisplay() {
        // Activate only the process owned by this session; do not search by name
        // or send synthetic keyboard events. Cocoa still owns its guest window.
        guard let process, process.isRunning,
              let app = NSRunningApplication(processIdentifier: process.processIdentifier) else { return }
        app.unhide()
        app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
    }

    private func finished(status: Int32, pid: Int32) {
        guard process != nil else { return }
        process = nil
        ready = false
        client?.close()
        client = nil
        try? input?.fileHandleForWriting.close()
        try? output?.fileHandleForReading.close()
        input = nil; output = nil
        try? logHandle?.close()
        logHandle = nil
        QEMURecovery.clearExitedMarker(paths, pid: pid)
        exitProblem = status == 0 || quitting ? nil : "QEMU exited with status \(status). See qemu.log in the VM folder."
        if tpmFailed && !quitting && exitProblem == nil {
            exitProblem = "TPM helper stopped during guest execution. Inspect swtpm.log and preserve the TPM state."
        }
        if let helper = tpm {
            awaitingTPMExit = true
            publish(.stopping, "QEMU exited. Waiting for TPM state owner to exit.")
            Task { [weak self] in
                let exited = await helper.stop()
                guard let self, !self.completed else { return }
                if exited { self.completeIfExited() }
                else {
                    self.publish(.unresponsive, "QEMU exited but swtpm is still running; reservation retained. Inspect swtpm.log.")
                }
            }
        } else { completeIfExited() }
    }

    private func tpmExited(status: Int32) {
        if awaitingTPMExit {
            completeIfExited()
        } else if process?.isRunning == true {
            tpmFailed = true
            if !quitting {
                publish(.unresponsive, "swtpm exited (status \(status)) while QEMU was active. Shut down or confirm force stop. Do not reset TPM state.")
            }
        }
    }

    private func completeIfExited() {
        guard !completed, process == nil, tpm?.isRunning != true else { return }
        completed = true
        awaitingTPMExit = false
        tpm = nil
        onExit?(exitProblem)
    }
}
