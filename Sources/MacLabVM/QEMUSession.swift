import Foundation
import VMCore

@MainActor
final class QEMUSession: VMSession {
    private let config: VMConfiguration
    private let paths: VMPaths
    private var process: Process?
    private var input: Pipe?
    private var logHandle: FileHandle?
    var onExit: ((String?) -> Void)?

    init(config: VMConfiguration, paths: VMPaths) {
        self.config = config; self.paths = paths
    }

    func start() async throws -> VMActivity {
        let tools = try QEMUTools.discover(for: config.architecture)
        let plan = try QEMUPlan(config: config, paths: paths, tools: tools)
        let fm = FileManager.default
        if !fm.fileExists(atPath: paths.qemuVars.path) {
            try fm.copyItem(at: tools.firmware.variables, to: paths.qemuVars)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.qemuVars.path)
        }
        if !fm.fileExists(atPath: paths.qemuLog.path) {
            guard fm.createFile(atPath: paths.qemuLog.path, contents: nil,
                                attributes: [.posixPermissions: 0o600]) else {
                throw VMError("Could not create the QEMU log.")
            }
        }
        let log = try FileHandle(forWritingTo: paths.qemuLog)
        try log.seekToEnd()
        try log.write(contentsOf: Data("\n--- QEMU launch \(Date()) ---\n".utf8))
        let pipe = Pipe()
        let child = Process()
        child.executableURL = plan.executable
        child.arguments = plan.arguments
        child.currentDirectoryURL = paths.directory
        child.standardInput = pipe
        child.standardOutput = log
        child.standardError = log
        child.terminationHandler = { [weak self] completed in
            let status = completed.terminationStatus
            Task { @MainActor in self?.finished(status: status) }
        }
        process = child; input = pipe; logHandle = log
        do { try child.run() }
        catch {
            process = nil; input = nil; logHandle = nil
            try? log.close()
            throw error
        }
        return .running // QEMU has launched; this is not a guest boot-ready signal.
    }

    private func send(_ command: String) throws {
        guard let process, process.isRunning, let input else { throw VMError("QEMU is no longer running.") }
        // Commands are constants controlled by this class, never user input.
        try input.fileHandleForWriting.write(contentsOf: Data((command + "\n").utf8))
    }
    func pause() async throws { try send("stop") }
    func resume() async throws { try send("cont") }
    func shutdown() throws { try send("system_powerdown") }
    func forceStop() async throws { try send("quit") }
    func showDisplay() {} // QEMU owns its own Cocoa window in this release.

    private func finished(status: Int32) {
        guard process != nil else { return }
        process = nil
        try? input?.fileHandleForWriting.close()
        input = nil
        try? logHandle?.close()
        logHandle = nil
        onExit?(status == 0 ? nil : "QEMU exited with status \(status). See qemu.log in the VM folder.")
    }
}
