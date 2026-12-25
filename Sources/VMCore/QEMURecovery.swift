import Foundation
#if os(macOS)
import Darwin
#elseif os(Linux)
import Glibc
#endif

/// A live PID is not proof of ownership (PIDs can be reused). Do not auto-kill
/// or reconnect to processes based on marker files.
public enum QEMURecovery {
    public enum MarkerState: String, Equatable {
        case live = "Process may be active"
        case exited = "Process exited"
        case invalid = "Unreadable or invalid marker"
    }

    public struct Marker: Equatable {
        public let url: URL
        public let pid: Int32?
        public let state: MarkerState

        public var blocksLaunch: Bool { state != .exited }
    }

    public static func inspect(_ marker: URL) -> Marker? {
        guard FileManager.default.fileExists(atPath: marker.path) else { return nil }
        let invalid = Marker(url: marker, pid: nil, state: .invalid)
        guard (try? marker.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let handle = try? FileHandle(forReadingFrom: marker) else { return invalid }
        defer { try? handle.close() }
        // PID files should contain only a small decimal integer and newline.
        do {
            guard let data = try handle.read(upToCount: 129), data.count <= 128,
                  let text = String(data: data, encoding: .utf8),
                  let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  pid > 1 else { return invalid }
            if kill(pid, 0) == 0 { return Marker(url: marker, pid: pid, state: .live) }
            let state: MarkerState = errno == ESRCH ? .exited : .live
            return Marker(url: marker, pid: pid, state: state)
        } catch { return invalid }
    }

    public static func markers(_ paths: VMPaths) -> [Marker] {
        [paths.qemuPID, paths.tpmPID].compactMap { inspect($0) }
    }

    public static func livePID(at marker: URL) throws -> Int32? {
        guard let result = inspect(marker) else { return nil }
        switch result.state {
        case .exited: return nil
        case .live: return result.pid
        case .invalid:
            throw VMError("Invalid process marker at \(marker.path). Inspect manually; do not remove it while QEMU or swtpm may still be running.")
        }
    }

    public static func liveMarker(_ paths: VMPaths) throws -> Int32? {
        for marker in [paths.qemuPID, paths.tpmPID] {
            if let pid = try livePID(at: marker) { return pid }
        }
        return nil
    }

    /// Only removes a rechecked exited PID marker; no process is signaled.
    /// Caller owns the manager lock and has excluded owned runs.
    @discardableResult
    public static func clearExited(_ candidate: Marker) throws -> Bool {
        guard candidate.state == .exited, inspect(candidate.url) == candidate else { return false }
        try FileManager.default.removeItem(at: candidate.url)
        return true
    }

    public static func prepareLaunch(_ paths: VMPaths) throws {
        if let pid = try liveMarker(paths) {
            throw VMError("A QEMU or swtpm process with PID \(pid) may still own this VM. Inspect it before restarting.")
        }
        for marker in markers(paths) {
            guard try clearExited(marker) else {
                throw VMError("Process marker changed during recovery. Refresh the recovery panel before retrying.")
            }
        }
    }

    public static func clearExitedPID(at marker: URL, pid: Int32) {
        guard let result = inspect(marker), result.pid == pid, result.state == .exited else { return }
        try? clearExited(result)
    }

    public static func clearExitedMarker(_ paths: VMPaths, pid: Int32) {
        clearExitedPID(at: paths.qemuPID, pid: pid)
    }
}
