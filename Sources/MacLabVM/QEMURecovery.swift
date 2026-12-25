import Darwin
import Foundation
import VMCore

/// A live PID is not proof of ownership (PIDs can be reused). Do not auto-kill
/// or reconnect to processes based on marker files.
enum QEMURecovery {
    static func livePID(at marker: URL) throws -> Int32? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: marker.path) else { return nil }
        let text = try String(contentsOf: marker, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pid = Int32(text), pid > 1 else {
            throw VMError("Invalid process marker at \(marker.path). Inspect manually; do not remove it while QEMU or swtpm may still be running.")
        }
        if kill(pid, 0) == 0 { return pid }
        if errno == ESRCH { return nil }
        return pid
    }

    static func liveMarker(_ paths: VMPaths) throws -> Int32? {
        for marker in [paths.qemuPID, paths.tpmPID] {
            if let pid = try livePID(at: marker) { return pid }
        }
        return nil
    }

    static func prepareLaunch(_ paths: VMPaths) throws {
        if let pid = try liveMarker(paths) {
            throw VMError("A QEMU or swtpm process with PID \(pid) may still own this VM. Inspect it before restarting.")
        }
        for marker in [paths.qemuPID, paths.tpmPID] where FileManager.default.fileExists(atPath: marker.path) {
            try FileManager.default.removeItem(at: marker)
        }
    }

    static func clearExitedPID(at marker: URL, pid: Int32) {
        guard let text = try? String(contentsOf: marker, encoding: .utf8),
              Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)) == pid else { return }
        try? FileManager.default.removeItem(at: marker)
    }

    static func clearExitedMarker(_ paths: VMPaths, pid: Int32) {
        clearExitedPID(at: paths.qemuPID, pid: pid)
    }
}
