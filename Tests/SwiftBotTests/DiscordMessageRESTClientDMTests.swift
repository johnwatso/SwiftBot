import XCTest
@testable import SwiftBot

final class DiscordMessageRESTClientDMTests: XCTestCase {

    override func tearDown() {
        MockURLProtocol.clear()
        super.tearDown()
    }

    // MARK: - createDirectMessageChannel

    func testCreateDMChannelSuccessParsesChannelID() async throws {
        MockURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.path, "/api/v10/users/@me/channels")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bot token-abc")

            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            let data = #"{"id":"dm-channel-123","type":1}"#.data(using: .utf8)!
            return (response, data)
        }

        let client = DiscordMessageRESTClient(session: makeMockSession())
        let channelId = try await client.createDirectMessageChannel(userId: "user-7", token: "token-abc")

        XCTAssertEqual(channelId, "dm-channel-123")
    }

    func testCreateDMChannelForbiddenThrows() async {
        MockURLProtocol.setHandler { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 403,
                httpVersion: nil,
                headerFields: nil
            )!
            let data = #"{"message":"Cannot send messages to this user"}"#.data(using: .utf8)!
            return (response, data)
        }

        let client = DiscordMessageRESTClient(session: makeMockSession())

        do {
            _ = try await client.createDirectMessageChannel(userId: "user-7", token: "token-abc")
            XCTFail("Expected createDirectMessageChannel to throw on 403")
        } catch {
            let nsError = error as NSError
            XCTAssertEqual(nsError.domain, "DiscordService")
            XCTAssertEqual(nsError.code, -1)
        }
    }

    func testCreateDMChannelMissingIdThrows() async {
        MockURLProtocol.setHandler { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            let data = #"{"type":1}"#.data(using: .utf8)!
            return (response, data)
        }

        let client = DiscordMessageRESTClient(session: makeMockSession())

        do {
            _ = try await client.createDirectMessageChannel(userId: "user-7", token: "token-abc")
            XCTFail("Expected createDirectMessageChannel to throw when id is missing")
        } catch {
            let nsError = error as NSError
            XCTAssertEqual(nsError.domain, "DiscordService")
            XCTAssertEqual(nsError.code, -1)
        }
    }

    func testCreateDMChannelMalformedJSONThrows() async {
        MockURLProtocol.setHandler { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            let data = #"not json"#.data(using: .utf8)!
            return (response, data)
        }

        let client = DiscordMessageRESTClient(session: makeMockSession())

        do {
            _ = try await client.createDirectMessageChannel(userId: "user-7", token: "token-abc")
            XCTFail("Expected createDirectMessageChannel to throw on malformed JSON")
        } catch {
            let nsError = error as NSError
            XCTAssertEqual(nsError.domain, "DiscordService")
            XCTAssertEqual(nsError.code, -1)
        }
    }

    // MARK: - Helpers

    func testRankedRetryKeepsNonceAndEnforcementOnTheWire() async throws {
        let post = GameRankPendingPost(channelID: "ranked-channel", style: GameAnnouncementStyle(), players: [],
            payload: Data(#"{"content":"Ranked update"}"#.utf8), baselines: [:])
        let requests = expectation(description: "original and retry")
        requests.expectedFulfillmentCount = 2
        MockURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.path, "/api/v10/channels/ranked-channel/messages")
            var bytes = request.httpBody ?? Data()
            if bytes.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 1024)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    guard count > 0 else { break }
                    bytes.append(contentsOf: buffer.prefix(count))
                }
            }
            let body = try JSONSerialization.jsonObject(with: bytes) as? [String: Any]
            XCTAssertEqual(body?["nonce"] as? String, post.nonce)
            XCTAssertEqual(body?["enforce_nonce"] as? Bool, true)
            XCTAssertEqual(body?["content"] as? String, "Ranked update")
            requests.fulfill()
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(#"{"id":"same-message"}"#.utf8))
        }
        let client = DiscordMessageRESTClient(session: makeMockSession())
        _ = try await client.sendMessage(channelId: post.channelID, payload: post.discordPayload(), token: "test-token")
        _ = try await client.sendMessage(channelId: post.channelID, payload: post.discordPayload(), token: "test-token")
        await fulfillment(of: [requests], timeout: 2)
    }

    private func rankEmojiHandler(_ request: URLRequest, permission: String = "8796093022208", inventory: [[String: Any]] = []) throws -> (HTTPURLResponse, Data) {
        let path = request.url!.path
        var json: Any = [:]
        switch path {
        case "/api/v10/users/@me/guilds": json = [["id": "guild", "permissions": permission]]
        case "/api/v10/users/@me": json = ["id": "123456789012345678"]
        case "/api/v10/guilds/guild": json = ["premium_tier": 0, "features": []]
        case "/api/v10/guilds/guild/emojis":
            if request.httpMethod == "POST" {
                var bytes = request.httpBody ?? Data()
                if let stream = request.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var buffer = [UInt8](repeating: 0, count: 1024)
                    while stream.hasBytesAvailable {
                        let count = stream.read(&buffer, maxLength: buffer.count)
                        guard count > 0 else { break }
                        bytes.append(contentsOf: buffer.prefix(count))
                    }
                }
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
                XCTAssertEqual(body["name"] as? String, "swiftbot_tf_gold_1")
                XCTAssertEqual(body["image"] as? String, "data:image/png;base64,AQID")
                XCTAssertEqual(body["roles"] as? [String], [])
                json = ["id": "987654321012345678", "name": "swiftbot_tf_gold_1"]
            } else { json = inventory }
        default: XCTFail("Unexpected request: \(path)")
        }
        return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, try JSONSerialization.data(withJSONObject: json))
    }

    func testRankEmojiInstallerCreatesMissingBadge() async throws {
        MockURLProtocol.setHandler { try self.rankEmojiHandler($0) }
        let result = try await DiscordMessageRESTClient(session: makeMockSession()).installFinalsRankEmojis(
            guildID: "guild", images: ["swiftbot_tf_gold_1": Data([1, 2, 3])], token: "test", canSend: { true })
        XCTAssertEqual(result["swiftbot_tf_gold_1"], "<:swiftbot_tf_gold_1:987654321012345678>")
    }

    func testRankEmojiInstallerReusesOwnedBadgeWithoutPosting() async throws {
        MockURLProtocol.setHandler { request in
            XCTAssertNotEqual(request.httpMethod, "POST")
            return try self.rankEmojiHandler(request, inventory: [["id": "987654321012345678", "name": "swiftbot_tf_gold_1", "user": ["id": "123456789012345678"]]])
        }
        let result = try await DiscordMessageRESTClient(session: makeMockSession()).installFinalsRankEmojis(
            guildID: "guild", images: ["swiftbot_tf_gold_1": Data([1])], token: "test", canSend: { true })
        XCTAssertEqual(result.count, 1)
    }

    func testRankEmojiInstallerRefusesMissingCreatePermission() async {
        MockURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.path, "/api/v10/users/@me/guilds")
            return try self.rankEmojiHandler(request, permission: "1073741824")
        }
        do {
            _ = try await DiscordMessageRESTClient(session: makeMockSession()).installFinalsRankEmojis(
                guildID: "guild", images: ["swiftbot_tf_gold_1": Data([1])], token: "test", canSend: { true })
            XCTFail("Manage Expressions alone must not authorize creation")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Create Expressions")) }
    }

    func testRankEmojiInstallerRefusesFullServerAndLeavesEmojisUntouched() async {
        MockURLProtocol.setHandler { request in
            XCTAssertNotEqual(request.httpMethod, "POST")
            return try self.rankEmojiHandler(request, inventory: (0..<50).map { ["id": String($0), "name": "existing_\($0)"] })
        }
        do {
            _ = try await DiscordMessageRESTClient(session: makeMockSession()).installFinalsRankEmojis(
                guildID: "guild", images: ["swiftbot_tf_gold_1": Data([1])], token: "test", canSend: { true })
            XCTFail("Expected capacity refusal")
        } catch { XCTAssertTrue(error.localizedDescription.contains("slots")) }
    }

    func testRankEmojiInstallerDoesNotOverwriteAnotherCreatorsBadge() async {
        MockURLProtocol.setHandler { request in
            XCTAssertNotEqual(request.httpMethod, "POST")
            return try self.rankEmojiHandler(request, inventory: [["id": "987654321012345678", "name": "swiftbot_tf_gold_1", "user": ["id": "other-bot"]]])
        }
        do {
            _ = try await DiscordMessageRESTClient(session: makeMockSession()).installFinalsRankEmojis(
                guildID: "guild", images: ["swiftbot_tf_gold_1": Data([1])], token: "test", canSend: { true })
            XCTFail("Expected collision refusal")
        } catch { XCTAssertTrue(error.localizedDescription.contains("left unchanged")) }
    }

    func testRankEmojiInstallerOutputGateStopsCreate() async {
        MockURLProtocol.setHandler { request in
            XCTAssertNotEqual(request.httpMethod, "POST")
            return try self.rankEmojiHandler(request)
        }
        do {
            _ = try await DiscordMessageRESTClient(session: makeMockSession()).installFinalsRankEmojis(
                guildID: "guild", images: ["swiftbot_tf_gold_1": Data([1])], token: "test", canSend: { false })
            XCTFail("Expected output guard to stop create")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    private func makeMockSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

private final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) private static var lock = NSLock()
    nonisolated(unsafe) private static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func setHandler(_ handler: @escaping (URLRequest) throws -> (HTTPURLResponse, Data)) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    static func clear() {
        lock.lock()
        handler = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.lock.lock()
        let handler = Self.handler
        Self.lock.unlock()

        guard let handler else {
            XCTFail("Missing request handler for MockURLProtocol.")
            return
        }

        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
