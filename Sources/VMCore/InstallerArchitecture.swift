import Foundation

/// Best-effort preflight of an unmounted ISO. This deliberately does not
/// claim to validate a kernel, Windows payload, signature or bootability.
public struct InstallerArchitecture: Equatable {
    public enum Evidence: String, Equatable {
        case efiExecutable, filename, unknown
    }
    public let architectures: [Architecture]
    public let evidence: Evidence

    public var summary: String {
        let names = architectures.map(\.title).joined(separator: " / ")
        switch evidence {
        case .efiExecutable: return "EFI boot executable detected: \(names)."
        case .filename: return "Filename suggests \(names); boot contents not verified."
        case .unknown: return "Installer architecture unknown. Confirm the image matches the guest CPU."
        }
    }

    public func validate(for guest: Architecture) throws {
        guard architectures.isEmpty || architectures.contains(guest) else {
            let source = evidence == .efiExecutable ? "ISO EFI executable" : "ISO filename (contents unverified)"
            throw VMError("\(source) indicates \(architectures.map(\.title).joined(separator: " / ")), but this VM is \(guest.title). Choose a matching installer.")
        }
    }

    public static func inspect(_ url: URL) -> Self {
        if let reader = try? ISOReader(url) {
            let found = reader.bootArchitectures()
            if !found.isEmpty { return Self(architectures: found, evidence: .efiExecutable) }
        }
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        let hints: [(Architecture, String)] = [
            (.arm64, "(?<![a-z0-9])(?:aarch64|arm64)(?:fre)?(?![a-z0-9])"),
            (.x86_64, "(?<![a-z0-9])(?:x86[-_]64|amd64|x64)(?:fre)?(?![a-z0-9])")
        ]
        let found = hints.compactMap { architecture, pattern in
            name.range(of: pattern, options: .regularExpression) != nil ? architecture : nil
        }
        return Self(architectures: found, evidence: found.isEmpty ? .unknown : .filename)
    }
}

/// A bounded ISO 9660 primary-volume directory reader. It only inspects
/// EFI/BOOT/BOOT*.EFI and their PE machine headers; no image is mounted or
/// executed. UDF-only, El Torito-only and other layouts fall back to hints.
private final class ISOReader {
    private struct Entry {
        let name: String
        let extent: UInt32
        let length: UInt32
        let isDirectory: Bool
    }
    private let handle: FileHandle
    private let size: UInt64
    private let block: UInt64 = 2048

    init(_ url: URL) throws {
        let opened = try FileHandle(forReadingFrom: url)
        do {
            size = try opened.seekToEnd()
            handle = opened
        } catch {
            try? opened.close()
            throw error
        }
    }

    deinit { try? handle.close() }

    private func bytes(at offset: UInt64, count: Int) -> [UInt8]? {
        guard count > 0, count <= 1_048_576, offset <= size,
              UInt64(count) <= size - offset else { return nil }
        do {
            try handle.seek(toOffset: offset)
            guard let data = try handle.read(upToCount: count), data.count == count else { return nil }
            return Array(data)
        } catch { return nil }
    }

    private func u16(_ data: [UInt8], _ i: Int) -> UInt16 {
        UInt16(data[i]) | UInt16(data[i+1]) << 8
    }

    private func u32(_ data: [UInt8], _ i: Int) -> UInt32 {
        UInt32(u16(data, i)) | UInt32(u16(data, i+2)) << 16
    }

    private func entry(_ data: [UInt8], at i: Int) -> Entry? {
        guard i >= 0, i < data.count else { return nil }
        let length = Int(data[i])
        guard length >= 34, length <= data.count - i else { return nil }
        let nameLength = Int(data[i+32])
        guard nameLength > 0, nameLength <= length - 33 else { return nil }
        let raw = String(decoding: data[(i+33)..<(i+33+nameLength)], as: UTF8.self)
        let name = raw.split(separator: ";").first.map(String.init)?.uppercased() ?? ""
        return Entry(name: name, extent: u32(data,i+2), length: u32(data,i+10),
                     isDirectory: data[i+25] & 2 != 0)
    }

    private func root() -> Entry? {
        // Volume descriptors begin at sector 16; bound all scans.
        for sector in 16..<64 {
            guard let data = bytes(at: UInt64(sector) * block, count: Int(block)),
                  Array(data[1..<6]) == Array("CD001".utf8), data[6] == 1 else { return nil }
            if data[0] == 255 { return nil }
            if data[0] == 1 {
                guard u16(data,128) == 2048 else { return nil }
                return entry(data, at: 156)
            }
        }
        return nil
    }

    private func children(_ directory: Entry) -> [Entry] {
        guard directory.isDirectory, directory.length <= 1_048_576,
              let data = bytes(at: UInt64(directory.extent) * block,
                               count: Int(directory.length)) else { return [] }
        var result: [Entry] = []
        var index = 0
        while index < data.count {
            let length = Int(data[index])
            if length == 0 {
                index = (index / Int(block) + 1) * Int(block)
                continue
            }
            // A directory record cannot span a logical block.
            guard length <= Int(block) - (index % Int(block)),
                  let child = entry(data, at: index) else { return [] }
            result.append(child)
            index += length
        }
        return result
    }

    private func executableArchitecture(_ file: Entry) -> Architecture? {
        guard !file.isDirectory, file.length >= 64,
              let dos = bytes(at: UInt64(file.extent) * block, count: 64),
              dos[0] == 0x4d, dos[1] == 0x5a else { return nil }
        let offset = UInt64(u32(dos, 0x3c))
        guard offset >= 64, offset + 6 <= UInt64(file.length),
              let pe = bytes(at: UInt64(file.extent) * block + offset, count: 6),
              Array(pe[0..<4]) == [0x50, 0x45, 0, 0] else { return nil }
        switch u16(pe,4) {
        case 0xaa64: return .arm64
        case 0x8664: return .x86_64
        default: return nil
        }
    }

    func bootArchitectures() -> [Architecture] {
        guard let root = root(),
              let efi = children(root).first(where: { $0.name == "EFI" && $0.isDirectory }),
              let boot = children(efi).first(where: { $0.name == "BOOT" && $0.isDirectory }) else { return [] }
        let files = children(boot)
        var found: [Architecture] = []
        for (name, expected) in [("BOOTAA64.EFI", Architecture.arm64), ("BOOTX64.EFI", Architecture.x86_64)] {
            if let candidate = files.first(where: { $0.name == name }),
               executableArchitecture(candidate) == expected {
                found.append(expected)
            }
        }
        return found
    }
}
