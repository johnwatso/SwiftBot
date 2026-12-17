import os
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
                XCTAssertEqual(body["name"] as? String, "swiftbot_tf_gold")
                XCTAssertEqual(body["image"] as? String, "data:image/png;base64,AQID")
                XCTAssertEqual(body["roles"] as? [String], [])
                json = ["id": "987654321012345678", "name": "swiftbot_tf_gold"]
            } else { json = inventory }
        default: XCTFail("Unexpected request: \(path)")
        }
        return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, try JSONSerialization.data(withJSONObject: json))
    }

    func testRankEmojiInstallerCreatesMissingBadge() async throws {
        MockURLProtocol.setHandler { try self.rankEmojiHandler($0) }
        let result = try await DiscordMessageRESTClient(session: makeMockSession()).installFinalsRankEmojis(
            guildID: "guild", images: ["swiftbot_tf_gold": Data([1, 2, 3])], token: "test", canSend: { true })
        XCTAssertEqual(result["swiftbot_tf_gold"], "<:swiftbot_tf_gold:987654321012345678>")
    }

    func testRankEmojiInstallerReusesOwnedBadgeWithoutPosting() async throws {
        MockURLProtocol.setHandler { request in
            XCTAssertNotEqual(request.httpMethod, "POST")
            return try self.rankEmojiHandler(request, inventory: [["id": "987654321012345678", "name": "swiftbot_tf_gold", "user": ["id": "123456789012345678"]]])
        }
        let result = try await DiscordMessageRESTClient(session: makeMockSession()).installFinalsRankEmojis(
            guildID: "guild", images: ["swiftbot_tf_gold": Data([1])], token: "test", canSend: { true })
        XCTAssertEqual(result.count, 1)
    }

    func testRankEmojiInstallerRefusesMissingCreatePermission() async {
        MockURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.path, "/api/v10/users/@me/guilds")
            return try self.rankEmojiHandler(request, permission: "1073741824")
        }
        do {
            _ = try await DiscordMessageRESTClient(session: makeMockSession()).installFinalsRankEmojis(
                guildID: "guild", images: ["swiftbot_tf_gold": Data([1])], token: "test", canSend: { true })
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
                guildID: "guild", images: ["swiftbot_tf_gold": Data([1])], token: "test", canSend: { true })
            XCTFail("Expected capacity refusal")
        } catch { XCTAssertTrue(error.localizedDescription.contains("slots")) }
    }

    func testRankEmojiInstallerDoesNotOverwriteAnotherCreatorsBadge() async {
        MockURLProtocol.setHandler { request in
            XCTAssertNotEqual(request.httpMethod, "POST")
            return try self.rankEmojiHandler(request, inventory: [["id": "987654321012345678", "name": "swiftbot_tf_gold", "user": ["id": "other-bot"]]])
        }
        do {
            _ = try await DiscordMessageRESTClient(session: makeMockSession()).installFinalsRankEmojis(
                guildID: "guild", images: ["swiftbot_tf_gold": Data([1])], token: "test", canSend: { true })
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
                guildID: "guild", images: ["swiftbot_tf_gold": Data([1])], token: "test", canSend: { false })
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

extension DiscordMessageRESTClientDMTests {
    func testSoundboardUploadRejectionShowsFieldReasonOnly() async throws {
        MockURLProtocol.setHandler { request in
            XCTAssertEqual(request.httpMethod, "POST")
            let url = try XCTUnwrap(request.url)
            XCTAssertTrue(url.path.hasSuffix("/guilds/guild/soundboard-sounds"))
            let body = #"{"message":"Invalid Form Body","errors":{"sound":{"_errors":[{"message":"Sound is too long."}]}},"extra":"private"}"#
            return (HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        do {
            _ = try await DiscordMessageRESTClient(session: makeMockSession()).createGuildSoundboardSound(
                guildID: "guild", name: "Clip", soundData: Data([1]), mimeType: "audio/ogg",
                volume: 1, emojiID: nil, emojiName: nil, token: "fixture", canSend: { true })
            XCTFail("Expected upload refusal")
        } catch {
            XCTAssertEqual(error.localizedDescription, "This sound exceeds Discord’s 5.2-second limit. Trim it to 5.2 seconds or less and try again.")
        }
    }

    func testSoundboardFailureIsDistinctFromAnEmptyInventory() async throws {
        for (status, body, ready) in [(403, "{}", false), (200, "{}", false), (200, #"{"items":[]}"#, true)] {
            MockURLProtocol.setHandler { request in
                XCTAssertEqual(request.httpMethod, "GET")
                let url = try XCTUnwrap(request.url)
                if url.path.hasSuffix("/soundboard-sounds") {
                    return (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
                }
                return try self.rankEmojiHandler(request)
            }
            let inventory = try await DiscordMessageRESTClient(session: makeMockSession())
                .fetchGuildExpressionsInventory(guildID: "guild", token: "fixture")
            XCTAssertEqual(inventory.soundboardAvailable, ready)
            XCTAssertEqual(inventory.staticEmojiLimit, 50)
            XCTAssertTrue(inventory.sounds.isEmpty)
        }
    }
}

extension DiscordMessageRESTClientDMTests {
    @MainActor
    func testSwapBacksUpBeforeDeletionAndRestoresOriginalOnRejection() async throws {
        let session = makeMockSession()
        let app = AppModel(discordRESTSession: session)
        app.service = DiscordService(session: session, expressionAssetSession: session)
        await app.service.setOutputAllowed(true)
        app.settings.token = "test"
        app.connectedServers = ["guild": "Fixture"]
        let original = try ExpressionVaultStore.encodeSound(Data(repeating: 1, count: 96_000))
        let incoming = try ExpressionVaultStore.encodeSound(Data(repeating: 2, count: 96_000))
        let item = try await app.expressionVaultStore.save(
            kind: .sound, guildID: "guild", originalID: "import-\(UUID())", name: "incoming",
            mimeType: incoming.mime, mediaData: incoming.bytes, prepared: incoming
        )
        let action = AdminWebExpressionsAction(
            action: "swapExpressions", guildID: "guild", id: "swap", kind: "sound",
            targetVaultID: item.id.uuidString, outgoingID: "12345"
        )
        for corrupt in [true, false] {
            let calls = OSAllocatedUnfairLock(initialState: [String]())
            MockURLProtocol.setHandler { request in
                let url = try XCTUnwrap(request.url)
                var body = Data()
                var status = 200
                if url.host == "cdn.discordapp.com" {
                    XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Encoding"), "identity")
                    calls.withLock { $0.append("backup") }
                    body = corrupt ? Data("error page".utf8) : original.bytes
                } else if url.path.contains("soundboard-sounds") {
                    switch request.httpMethod {
                    case "GET":
                        body = Data(#"{"items":[{"sound_id":"12345","name":"original","volume":0.5}]}"#.utf8)
                    case "DELETE":
                        XCTAssertTrue(url.path.hasSuffix("/12345"))
                        calls.withLock { $0.append("delete") }
                        status = 204
                    case "POST":
                        var bytes = request.httpBody ?? Data()
                        if let stream = request.httpBodyStream {
                            stream.open()
                            defer { stream.close() }
                            var buffer = [UInt8](repeating: 0, count: 4096)
                            while stream.hasBytesAvailable {
                                let read = stream.read(&buffer, maxLength: buffer.count)
                                if read <= 0 { break }
                                bytes.append(contentsOf: buffer.prefix(read))
                            }
                        }
                        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
                        let name = try XCTUnwrap(json["name"] as? String)
                        calls.withLock { $0.append(name) }
                        if name == "incoming" {
                            status = 400
                        } else {
                            XCTAssertEqual(json["sound"] as? String, "data:audio/ogg;base64," + original.bytes.base64EncodedString())
                            XCTAssertEqual(json["volume"] as? Double, 0.5)
                            body = Data(#"{"sound_id":"23456"}"#.utf8)
                        }
                    default: XCTFail("Unexpected mutation")
                    }
                } else { return try self.rankEmojiHandler(request) }
                return (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, body)
            }
            let result = await app.runAdminWebExpressionsAction(action)
            XCTAssertEqual(calls.withLock { $0 }, corrupt ? ["backup"] : ["backup", "delete", "incoming", "original"])
            if corrupt {
                XCTAssertNotNil(result)
            } else {
                XCTAssertTrue(result?.contains("Restored original automatically") == true, result ?? "Missing rollback result")
                let restored = await app.expressionVaultStore.item(kind: .sound, discordID: "23456")
                XCTAssertEqual(restored?.contentHash, ExpressionVaultStore.sha256Hex(original.bytes))
            }
        }
    }
}

extension DiscordMessageRESTClientDMTests {
    func testBackupTransportRejectsRedirectsEncodingAndOversize() async throws {
        let session = makeMockSession()
        let clip = try ExpressionVaultStore.encodeSound(Data(repeating: 1, count: 96_000)).bytes
        let raw = "https://cdn.discordapp.com/soundboard-sounds/12345"
        let responses: [(Int, [String: String], Int)] = [
            (302, ["Location": "https://unexpected.invalid/"], clip.count),
            (200, ["Content-Encoding": "gzip"], clip.count),
            (200, ["Content-Length": String(clip.count + 1)], clip.count),
            (200, [:], clip.count - 1)
        ]
        for (code, headers, limit) in responses {
            MockURLProtocol.setHandler { request in
                let url = try XCTUnwrap(request.url)
                XCTAssertEqual(url.absoluteString, raw)
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                return (HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: headers)!, clip)
            }
            do {
                _ = try await ExpressionTransport.discordAsset(raw, maxBytes: limit, session: session)
                XCTFail("Unsafe backup response accepted")
            } catch is DiscoveryFailure {}
        }
    }
}
