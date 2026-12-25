import Foundation

/// The secure profile has its own immutable firmware copy, persistent JSON
/// variable store and TPM directory. Never regenerate these on an existing VM.
public enum WindowsFirmwareStore {
    private static func readableFile(_ url: URL) -> Bool {
        let fm = FileManager.default
        guard fm.isReadableFile(atPath: url.path),
              let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return false }
        return values.isRegularFile == true && (values.fileSize ?? 0) > 0
    }

    public static func initialize(_ profile: WindowsARMProfile, paths: VMPaths) throws {
        let fm = FileManager.default
        let source = URL(fileURLWithPath: profile.firmwarePath).resolvingSymlinksInPath()
        let template = URL(fileURLWithPath: profile.variableTemplatePath).resolvingSymlinksInPath()
        guard source != template, readableFile(source), readableFile(template) else {
            throw VMError("Choose two distinct, readable firmware and JSON template files.")
        }
        guard !fm.fileExists(atPath: paths.windowsFirmware.path),
              !fm.fileExists(atPath: paths.windowsVariables.path),
              !fm.fileExists(atPath: paths.tpmState.path) else {
            throw VMError("Existing Windows firmware or TPM state must not be reinitialized.")
        }
        // Bound imported template data; QEMU interprets the schema and actual keys.
        let size = try template.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= 16 * 1024 * 1024 else { throw VMError("Invalid UEFI JSON template size.") }
        let data = try Data(contentsOf: template)
        try validateEnrolledVariables(data)
        try fm.copyItem(at: source, to: paths.windowsFirmware)
        try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: paths.windowsFirmware.path)
        try data.write(to: paths.windowsVariables)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.windowsVariables.path)
        try fm.createDirectory(at: paths.tpmState, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
    }

    /// Checks QEMU's documented v2 JSON shape and presence of enrollment
    /// variables. This is not cryptographic validation of their contents.
    public static func validateEnrolledVariables(_ data: Data) throws {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["version"] as? Int == 2,
              let variables = json["variables"] as? [[String: Any]] else {
            throw VMError("Select a QEMU v2 JSON UEFI variable store.")
        }
        let global = "8be4df61-93ca-11d2-aa0d-00e098032b8c"
        let image = "d719b2cb-3d3a-4596-a3bc-dad00e67656f"
        for (name, guid) in [("PK", global), ("KEK", global), ("db", image), ("dbx", image)] {
            let matches = variables.filter { ($0["name"] as? String) == name &&
                ($0["guid"] as? String)?.lowercased() == guid }
            guard matches.count == 1, let variable = matches.first,
                  let attributes = variable["attr"] as? Int, attributes & 0x20 != 0,
                  let hex = variable["data"] as? String, !hex.isEmpty, hex.utf8.count % 2 == 0,
                  hex.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
                throw VMError("Secure Boot template is missing authenticated \(name) data. Enroll trusted keys and the correct architecture's revocation database first.")
            }
        }
    }

    public static func validateExisting(_ paths: VMPaths) throws {
        let fm = FileManager.default
        let state = try? paths.tpmState.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard readableFile(paths.windowsFirmware), readableFile(paths.windowsVariables),
              fm.isWritableFile(atPath: paths.windowsVariables.path),
              state?.isDirectory == true, state?.isSymbolicLink != true,
              fm.isWritableFile(atPath: paths.tpmState.path) else {
            throw VMError("Windows firmware, persistent UEFI variables or TPM state are missing or inaccessible. Restore the complete powered-off VM backup; do not recreate individual security files.")
        }
        guard (try? paths.windowsFirmware.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              (try? paths.windowsVariables.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else {
            throw VMError("Windows security files must be local files inside the VM directory, not symlinks.")
        }
        let size = try paths.windowsVariables.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= 16 * 1024 * 1024 else { throw VMError("UEFI variable store size is invalid.") }
        try validateEnrolledVariables(Data(contentsOf: paths.windowsVariables))
    }
}
