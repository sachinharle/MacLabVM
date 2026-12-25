import Foundation

/// QMP is newline-delimited JSON; pipe reads may split or coalesce messages.
public struct QMPFramer {
    private var buffer = Data()
    public let maximumFrameBytes: Int
    public init(maximumFrameBytes: Int = 4 * 1024 * 1024) {
        self.maximumFrameBytes = maximumFrameBytes
    }

    public mutating func append(_ chunk: Data) throws -> [Data] {
        buffer.append(chunk)
        var frames: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            guard buffer.distance(from: buffer.startIndex, to: newline) <= maximumFrameBytes else {
                throw VMError("QMP frame exceeds the configured size limit.")
            }
            var line = Data(buffer[..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            if line.last == 0x0D { line.removeLast() }
            if !line.isEmpty { frames.append(line) }
        }
        guard buffer.count <= maximumFrameBytes else { throw VMError("Unterminated QMP frame exceeds the size limit.") }
        return frames
    }
}

public struct QMPStatus: Equatable {
    public let running: Bool
    public let status: String
}

public enum QMPEnvelope: Equatable {
    case greeting
    case reply(id: String, status: QMPStatus?)
    case failure(id: String, description: String)
    case event(name: String)

    public static func decode(_ data: Data) throws -> Self {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw VMError("Expected a QMP JSON object.")
        }
        if object["QMP"] is [String: Any] { return .greeting }
        if let event = object["event"] as? String { return .event(name: event) }
        guard let id = object["id"] as? String else { throw VMError("QMP reply has no string request ID.") }
        if let error = object["error"] as? [String: Any] {
            return .failure(id: id, description: error["desc"] as? String ?? "QMP command failed.")
        }
        guard let result = object["return"] else { throw VMError("QMP reply has neither return nor error.") }
        let values = result as? [String: Any]
        let status: QMPStatus?
        if let running = values?["running"] as? Bool, let state = values?["status"] as? String {
            status = QMPStatus(running: running, status: state)
        } else { status = nil }
        return .reply(id: id, status: status)
    }

    public static func command(_ name: String, id: String) throws -> Data {
        var encoded = try JSONSerialization.data(withJSONObject: ["execute": name, "id": id])
        encoded.append(0x0A)
        return encoded
    }
}
