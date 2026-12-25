import Darwin
import Foundation
import VMCore

/// Foreground swtpm child owned by one VM. The private, unique socket lives in
/// the VM directory; the state directory survives successive runs.
@MainActor
final class TPMSession {
    private let paths: VMPaths
    private let plan: TPMPlan
    private var process: Process?
    private var log: FileHandle?
    var onExit: ((Int32) -> Void)?
    var isRunning: Bool { process?.isRunning == true }

    init(paths: VMPaths, plan: TPMPlan) {
        self.paths = paths
        self.plan = plan
    }

    func start() async throws {
        let fm = FileManager.default
        let socket = paths.file(plan.socketName)
        guard !fm.fileExists(atPath: socket.path) else { throw VMError("Private TPM socket already exists.") }
        if !fm.fileExists(atPath: paths.tpmLog.path) {
            guard fm.createFile(atPath: paths.tpmLog.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw VMError("Could not create swtpm.log.")
            }
        }
        let handle = try FileHandle(forWritingTo: paths.tpmLog)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n--- swtpm launch \(Date()) ---\n".utf8))
        let child = Process()
        child.executableURL = plan.executable
        child.arguments = plan.arguments
        child.currentDirectoryURL = paths.directory
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = handle
        child.standardError = handle
        child.terminationHandler = { [weak self] completed in
            let status = completed.terminationStatus
            let pid = completed.processIdentifier
            Task { @MainActor in self?.finished(pid: pid, status: status) }
        }
        process = child
        log = handle
        do { try child.run() }
        catch {
            process = nil; log = nil
            try? handle.close()
            throw error
        }
        for _ in 0..<100 {
            guard child.isRunning else { throw VMError("swtpm exited before startup. See swtpm.log.") }
            var info = stat()
            let isSocket = socket.path.withCString { lstat($0, &info) == 0 } &&
                (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFSOCK)
            // Confirm that the socket and PID file belong to the launched child.
            if isSocket, let marker = try? QEMURecovery.livePID(at: paths.tpmPID),
               marker == child.processIdentifier { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw VMError("swtpm startup timed out. Inspect swtpm.log.")
    }

    /// Only signal our own child, never a PID found in a marker file.
    func stop() async -> Bool {
        guard let child = process else { return true }
        if child.isRunning { child.terminate() }
        for _ in 0..<50 {
            if !child.isRunning {
                finished(pid: child.processIdentifier, status: child.terminationStatus)
                return true
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    private func finished(pid: Int32, status: Int32) {
        guard let child = process, child.processIdentifier == pid, !child.isRunning else { return }
        process = nil
        try? log?.close()
        log = nil
        QEMURecovery.clearExitedPID(at: paths.tpmPID, pid: pid)
        // This unique name was allocated for this child only.
        try? FileManager.default.removeItem(at: paths.file(plan.socketName))
        onExit?(status)
        onExit = nil
    }
}
