import Foundation
import XCTest
@testable import VMCore

final class QMPCodecTests: XCTestCase {
    func testSplitAndCoalescedFrames() throws {
        var framer = QMPFramer()
        XCTAssertTrue(try framer.append(Data("{\"QM".utf8)).isEmpty)
        let frames = try framer.append(Data("P\":{}}\r\n{\"event\":\"STOP\"}\n{\"id\":\"a\"".utf8))
        XCTAssertEqual(try frames.map(QMPEnvelope.decode), [.greeting, .event(name: "STOP")])
        let rest = try framer.append(Data(",\"return\":{\"running\":false,\"status\":\"paused\"}}\r\n".utf8))
        XCTAssertEqual(try rest.map(QMPEnvelope.decode), [
            .reply(id: "a", status: QMPStatus(running: false, status: "paused"))
        ])
    }

    func testResponseIDsAndErrors() throws {
        let reply = try QMPEnvelope.decode(Data(#"{"return":{},"id":"request-1"}"#.utf8))
        XCTAssertEqual(reply, .reply(id: "request-1", status: nil))
        let failure = try QMPEnvelope.decode(Data(#"{"id":"request-2","error":{"class":"GenericError","desc":"Cannot pause"}}"#.utf8))
        XCTAssertEqual(failure, .failure(id: "request-2", description: "Cannot pause"))
        XCTAssertThrowsError(try QMPEnvelope.decode(Data(#"{"return":{}}"#.utf8)))
        XCTAssertThrowsError(try QMPEnvelope.decode(Data("invalid JSON".utf8)))
    }

    func testTPMDeviceReplyRequiresExpectedEmulator() throws {
        let response = Data(#"{"return":[{"id":"tpm0","model":"tpm-tis","options":{"type":"emulator","data":{"chardev":"chrtpm"}}}],"id":"check"}"#.utf8)
        guard case let .tpmReply(id, devices) = try QMPEnvelope.decode(response) else {
            return XCTFail("Expected a TPM reply")
        }
        XCTAssertEqual(id, "check")
        XCTAssertTrue(QMPTPMInfo.confirmsWindowsTPM(devices))
        let empty = try QMPEnvelope.decode(Data(#"{"id":"check","return":[]}"#.utf8))
        XCTAssertEqual(empty, .tpmReply(id: "check", devices: []))
        XCTAssertFalse(QMPTPMInfo.confirmsWindowsTPM([]))
        XCTAssertFalse(QMPTPMInfo.confirmsWindowsTPM([
            QMPTPMInfo(id: "tpm0", model: "tpm-tis", backend: "passthrough", chardev: "chrtpm")
        ]))
        XCTAssertFalse(QMPTPMInfo.confirmsWindowsTPM([
            QMPTPMInfo(id: "tpm0", model: "tpm-tis", backend: "emulator", chardev: "other")
        ]))
        XCTAssertThrowsError(try QMPEnvelope.decode(Data(#"{"id":"check","return":[{"id":"tpm0"}]}"#.utf8)))
    }

    func testFrameLimit() throws {
        var framer = QMPFramer(maximumFrameBytes: 8)
        XCTAssertThrowsError(try framer.append(Data("123456789".utf8)))
        var other = QMPFramer(maximumFrameBytes: 8)
        XCTAssertThrowsError(try other.append(Data("123456789\n".utf8)))
    }

    func testCommandEncoding() throws {
        let data = try QMPEnvelope.command("query-status", id: "test-id")
        XCTAssertEqual(data.last, 0x0A)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
        XCTAssertEqual(object, ["execute": "query-status", "id": "test-id"])
    }
}
