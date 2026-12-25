import Darwin
import Foundation
import VMCore

/// A PID marker is deliberately treated conservatively: a matching live PID
/// is not proof it is still QEMU (PIDs can be reused). Never auto-kill/reconnect.
enum QEMURecovery {
    static func liveMarker(_ paths: VMPaths) throws -> Int32? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.qemuPID.path) else { return nil }
        let text = try String(contentsOf: paths.qemuPID, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pid = Int32(text), pid > 1 else {
            throw VMError("Unreadable or invalid QEMU PID marker at \(paths.qemuPID.path). Inspect it manually; do not remove it while QEMU may be running.")
        }
        if kill(pid, 0) == 0 { return pid }
        let code = errno
        if code == ESRCH { return nil }
        // EPERM and other unknown results are conservatively considered live.
        return pid
    }

    static func prepareLaunch(_ paths: VMPaths) throws {
        if let pid = try liveMarker(paths) {
            throw VMError("A process with PID \(pid) may still own this VM. Inspect it before restarting.")
        }
        if FileManager.default.fileExists(atPath: paths.qemuPID.path) {
            try FileManager.default.removeItem(at: paths.qemuPID)
        }
    }

    static func clearExitedMarker(_ paths: VMPaths, pid: Int32) {
        guard let text = try? String(contentsOf: paths.qemuPID, encoding: .utf8),
              Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) == pid else { return }
        try? FileManager.default.removeItem(at: paths.qemuPID)
    }
}
