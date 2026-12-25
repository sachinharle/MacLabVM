import Foundation

/// No shell and no TCP socket. Both children use the VM folder as their cwd,
/// allowing a short relative socket address on macOS despite long library paths.
public struct TPMPlan {
    public let executable: URL
    public let socketName: String
    public let arguments: [String]

    public static func discover(environment: [String: String] = ProcessInfo.processInfo.environment) throws -> URL {
        let custom = environment["MACLAB_SWTPM_BIN"].map { [$0] } ?? []
        let paths = custom + ["/opt/homebrew/bin/swtpm", "/usr/local/bin/swtpm", "/opt/local/bin/swtpm"] +
            (environment["PATH"] ?? "").split(separator: ":").map { String($0) + "/swtpm" }
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw VMError("swtpm is not installed. Run brew install swtpm, or set MACLAB_SWTPM_BIN to the executable.")
        }
        return URL(fileURLWithPath: path)
    }

    public init(executable: URL, socketName: String) throws {
        guard Self.validSocketName(socketName) else { throw VMError("Invalid private TPM socket name.") }
        self.executable = executable
        self.socketName = socketName
        self.arguments = [
            "socket", "--tpm2", "--tpmstate", "dir=tpm-state,mode=0600,lock",
            "--ctrl", "type=unixio,path=\(socketName),mode=0600",
            "--pid", "file=swtpm.pid", "--log", "level=1"
        ]
    }

    public static func validSocketName(_ name: String) -> Bool {
        name.hasPrefix("tpm-") && name.hasSuffix(".sock") && name.count <= 64 &&
            name.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
                (97...122).contains($0) || $0 == 45 || $0 == 46 }
    }
}
