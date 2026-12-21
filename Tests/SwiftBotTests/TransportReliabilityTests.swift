import XCTest
@testable import SwiftBot

final class TransportReliabilityTests: XCTestCase {
    func testFramingRejectsAmbiguousOrUnsupportedLengths() {
        for header in [
            "Content-Length: -1", "Content-Length: 1:2", "Content-Length: 2, 2",
            "Content-Length: 2\r\ncontent-length: 2", "Content-Length: 2\r\nTransfer-Encoding: chunked",
            "Transfer-Encoding: identity", "Content-Length : 0", " Content-Length: 2",
            "Content-Length: 9999999999999999999999999999999", "Content-Length: 256",
            "X-Value: abc\nContent-Length: 2"
        ] {
            let bytes = Data("POST / HTTP/1.1\r\n\(header)\r\n\r\n".utf8)
            guard case .invalid = HTTPRequestFraming.extract(bytes, limit: 256) else {
                return XCTFail("Accepted malformed framing: \(header)")
            }
        }
    }

    func testPartialExactAndPipelinedFrames() {
        let head = Data("POST / HTTP/1.1\r\nContent-Length: 2\r\n\r\n".utf8)
        let full = head + Data([0, 255])
        guard case .incomplete = HTTPRequestFraming.extract(head, limit: full.count) else {
            return XCTFail("A partial body must never reach the router")
        }
        guard case .invalid = HTTPRequestFraming.extract(head, limit: full.count - 1) else {
            return XCTFail("Header and body together must fit before waiting for the body")
        }
        guard case .frame(let frame) = HTTPRequestFraming.extract(full, limit: full.count) else {
            return XCTFail("The exact byte limit is allowed")
        }
        XCTAssertEqual(frame.request, full)
        XCTAssertTrue(frame.remainder.isEmpty)
        XCTAssertFalse(frame.connectionClose)
        let next = Data("GET / HTTP/1.0\r\n\r\n".utf8)
        guard case .frame(let first) = HTTPRequestFraming.extract(full + next, limit: 512),
              case .frame(let second) = HTTPRequestFraming.extract(first.remainder, limit: 512) else {
            return XCTFail("Pipelined requests must retain frame boundaries")
        }
        XCTAssertEqual(first.request, full)
        XCTAssertEqual(second.request, next)
        XCTAssertTrue(second.connectionClose)
    }

    func testMinerCookieAttributesRemainOnTheirOriginalHeader() {
        let session = "session=xyz; Expires=Wed, 13 Jan 2038 22:23:01 GMT; HttpOnly; Secure"
        let state = "state=abc; SameSite=Lax; Path=/oauth"
        let quoted = #"other="a,b=two"; Secure"#
        let cookies = HTTPResponseCookies.fields(from: "\(session), \(state),\(quoted)")
        XCTAssertEqual(cookies, [session, state, quoted])
        XCTAssertTrue(HTTPResponseCookies.fields(from: "x=y\r\nOther: field").isEmpty)
        XCTAssertTrue(HTTPResponseCookies.fields(from: nil).isEmpty)
    }

    func testShortcutCommandDrainsBothPipesBeyondCapacity() async throws {
        let result = try await ShortcutIntelligenceBridge.runCommand(
            arguments: ["-c", "/usr/bin/head -c 262144 /dev/zero; /usr/bin/head -c 262144 /dev/zero >&2"],
            timeout: 5, executable: URL(fileURLWithPath: "/bin/sh")
        )
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.terminationStatus, 0)
        XCTAssertEqual(result.standardOutput.utf8.count, 262_144)
        XCTAssertEqual(result.standardError.utf8.count, 262_144)
    }

    func testShortcutTimeoutTerminatesChildAndReturns() async throws {
        let result = try await ShortcutIntelligenceBridge.runCommand(
            arguments: ["10"], timeout: 0.05, executable: URL(fileURLWithPath: "/bin/sleep")
        )
        XCTAssertTrue(result.timedOut)
        XCTAssertNotEqual(result.terminationStatus, 0)
    }

    func testCancelledShortcutCommandDoesNotLaunch() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ShortcutIntelligenceBridge.runCommand(
                arguments: [], timeout: 5, executable: URL(fileURLWithPath: "/nonexistent")
            )
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            XCTAssertTrue(task.isCancelled)
        }
    }
}
