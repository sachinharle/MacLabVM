import Foundation
import VMCore

/// Private, inherited stdin/stdout pipes. No network listener or public socket.
@MainActor
final class QMPClient {
    private enum Reply {
        case status(QMPStatus?)
        case tpm([QMPTPMInfo])
    }

    private struct Pending {
        let continuation: CheckedContinuation<Reply, Error>
        let timeout: Task<Void, Never>
    }

    private let input: FileHandle
    private let output: FileHandle
    private var reader: Task<Void, Never>?
    private var framer = QMPFramer()
    private var pending: [String: Pending] = [:]
    private var greeted = false
    private var failure: VMError?
    var onEvent: ((String) -> Void)?
    var onDisconnect: ((String) -> Void)?

    init(input: FileHandle, output: FileHandle) {
        self.input = input; self.output = output
    }

    func beginReading() {
        guard reader == nil else { return }
        let readHandle = output
        let stream = AsyncStream<Data> { continuation in
            readHandle.readabilityHandler = { handle in
                let bytes = handle.availableData
                if bytes.isEmpty {
                    handle.readabilityHandler = nil
                    continuation.finish()
                } else { continuation.yield(bytes) }
            }
        }
        reader = Task { [weak self] in
            for await chunk in stream {
                guard let self, !Task.isCancelled else { return }
                do { try self.receive(chunk) }
                catch {
                    self.close("Invalid QMP message: \(error.localizedDescription)")
                    return
                }
            }
            guard !Task.isCancelled else { return }
            self?.close("QMP connection closed.")
        }
    }

    func handshake() async throws {
        // Wait up to 15 seconds for the initial greeting, then negotiate QMP.
        for _ in 0..<150 {
            if let failure { throw failure }
            if greeted {
                _ = try await execute("qmp_capabilities")
                return
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw VMError("QMP greeting timed out.")
    }

    func execute(_ command: String, timeoutSeconds: UInt64 = 5) async throws -> QMPStatus? {
        let reply = try await executeReply(command, timeoutSeconds: timeoutSeconds)
        guard case let .status(status) = reply else {
            throw VMError("Unexpected QMP reply type for \(command).")
        }
        return status
    }

    func queryTPM() async throws -> [QMPTPMInfo] {
        let reply = try await executeReply("query-tpm")
        guard case let .tpm(devices) = reply else { throw VMError("QMP query-tpm returned no valid device list.") }
        return devices
    }

    private func executeReply(_ command: String, timeoutSeconds: UInt64 = 5) async throws -> Reply {
        if let failure { throw failure }
        guard greeted else { throw VMError("QMP greeting not received.") }
        let id = UUID().uuidString
        let bytes = try QMPEnvelope.command(command, id: id)
        return try await withCheckedThrowingContinuation { continuation in
            let timeout = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: timeoutSeconds * 1_000_000_000) }
                catch { return }
                self?.complete(id, with: .failure(VMError("QMP command \(command) timed out.")))
            }
            pending[id] = Pending(continuation: continuation, timeout: timeout)
            do { try input.write(contentsOf: bytes) }
            catch { complete(id, with: .failure(error)) }
        }
    }

    func queryStatus() async throws -> QMPStatus {
        guard let status = try await execute("query-status") else {
            throw VMError("QMP query-status returned no valid run state.")
        }
        return status
    }

    private func receive(_ chunk: Data) throws {
        for bytes in try framer.append(chunk) {
            switch try QMPEnvelope.decode(bytes) {
            case .greeting: greeted = true
            case let .reply(id, status): complete(id, with: .success(.status(status)))
            case let .tpmReply(id, devices): complete(id, with: .success(.tpm(devices)))
            case let .failure(id, description): complete(id, with: .failure(VMError(description)))
            case let .event(name): onEvent?(name)
            }
        }
    }

    private func complete(_ id: String, with result: Result<Reply, Error>) {
        guard let request = pending.removeValue(forKey: id) else { return } // late reply
        request.timeout.cancel()
        request.continuation.resume(with: result)
    }

    func close(_ reason: String = "QMP closed.") {
        guard failure == nil else { return }
        let error = VMError(reason)
        failure = error
        output.readabilityHandler = nil
        reader?.cancel()
        reader = nil
        for id in Array(pending.keys) { complete(id, with: .failure(error)) }
        onDisconnect?(reason)
        onEvent = nil
        onDisconnect = nil
    }
}
