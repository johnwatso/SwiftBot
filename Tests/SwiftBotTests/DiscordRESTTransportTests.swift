import os
import XCTest
@testable import SwiftBot

final class DiscordRESTTransportTests: XCTestCase {
    func testWebhookCapturesBeforeResolutionAndDoesNotReplay() async throws {
        let attempts = Counter()
        TransportMockURLProtocol.setHandler { req in
            _ = attempts.increment()
            return (HTTPURLResponse(url: req.url!, statusCode: 429, httpVersion: nil,
                                    headerFields: ["Retry-After": "0.01"])!, Data())
        }
        let url = try XCTUnwrap(URL(string: "https://fixture.invalid/webhook"))
        let gate = DiscordWritePermit()
        let session = makeMockSession()
        let client = DiscordInteractionRESTClient(session: session, restBase: url, writePermit: gate)
        gate.update(enabled: true, deadline: nil)
        do {
            try await client.deliverWebhook(content: "test", session: session) {
                gate.update(enabled: false, deadline: nil)
                gate.update(enabled: true, deadline: nil)
                return url
            }
            XCTFail("A new grant cannot authorize an old webhook")
        } catch is CancellationError {}
        XCTAssertEqual(attempts.value, 0)
        do {
            try await client.deliverWebhook(content: "test", session: session) { url }
            XCTFail("Expected 429")
        } catch { XCTAssertEqual((error as NSError).domain, "DiscordService") }
        XCTAssertEqual(attempts.value, 1)
    }

    override func tearDown() {
        TransportMockURLProtocol.clear()
        super.tearDown()
    }

    func testQueuedWriteCannotOutliveItsDeadlineOrCrossGenerations() async throws {
        let attempts = Counter()
        TransportMockURLProtocol.setHandler { req in
            _ = attempts.increment()
            return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data())
        }
        for renew in [true, false] {
            let gate = DiscordWritePermit()
            gate.update(enabled: true, deadline: .now + .seconds(30))
            let transport = DiscordRESTTransport(session: makeMockSession(), limiter: DiscordRateLimiter(), writePermit: gate)
            do {
                _ = try await transport.perform(request("POST", "https://discord.com/api/v10/channels/1/messages")) {
                    gate.update(enabled: true, deadline: .now - .seconds(1))
                    if renew { gate.update(enabled: true, deadline: .now + .seconds(30)) }
                    return true
                }
                XCTFail("A queued write escaped its grant")
            } catch is CancellationError {}
        }
        XCTAssertEqual(attempts.value, 0)
    }

    func testPendingWriteIsCancelledBeforeExpiryWithoutCoordinatorUpdate() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldDiscordRequest.self]
        configuration.timeoutIntervalForRequest = 4
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let gate = DiscordWritePermit()
        let deadline = ContinuousClock.now + .milliseconds(1500)
        gate.update(enabled: true, deadline: deadline)
        let generation = try gate.capture()
        let start = ContinuousClock.now
        do {
            _ = try await gate.send(request("POST", "https://fixture.invalid/messages"), session: session, generation: generation)
            XCTFail("Expired write succeeded")
        } catch let error as URLError {
            XCTAssertTrue([URLError.Code.cancelled, .timedOut].contains(error.code))
        } catch is CancellationError {}
        XCTAssertLessThan(ContinuousClock.now, deadline)
        XCTAssertGreaterThan(start.duration(to: .now), .milliseconds(200))
        XCTAssertEqual(try gate.capture(), generation)
        try await Task.sleep(until: deadline + .milliseconds(50), clock: .continuous)
        XCTAssertThrowsError(try gate.capture())
        gate.update(enabled: true, deadline: .now + .seconds(10))
        XCTAssertNotEqual(try gate.capture(), generation)
    }

    func testTighterDeadlineRevokesEarlierWritePermission() throws {
        for old in [nil, ContinuousClock.now + .seconds(30)] {
            let gate = DiscordWritePermit()
            gate.update(enabled: true, deadline: old)
            let previous = try gate.capture()
            gate.update(enabled: true, deadline: .now + .seconds(10))
            XCTAssertNotEqual(try gate.capture(), previous)
        }
    }

    func testRenewalDoesNotExtendPendingAttempt() async throws {
        let gate = DiscordWritePermit()
        let deadline = ContinuousClock.now + .seconds(2)
        gate.update(enabled: true, deadline: deadline)
        let generation = try gate.capture()
        let attempts = Counter()
        TransportMockURLProtocol.setHandler { req in
            _ = attempts.increment()
            gate.update(enabled: true, deadline: .now + .seconds(20))
            // Respond inside the lease but after the original write cutoff.
            Thread.sleep(forTimeInterval: 1.2)
            return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data())
        }
        do {
            _ = try await gate.send(request("POST", "https://fixture.invalid/messages"),
                                    session: makeMockSession(), generation: generation)
            XCTFail("A renewal extended an in-flight attempt")
        } catch let error as URLError {
            XCTAssertTrue([URLError.Code.cancelled, .timedOut].contains(error.code))
        } catch is CancellationError {}
        XCTAssertEqual(attempts.value, 1)
        XCTAssertEqual(try gate.capture(), generation)
        XCTAssertEqual(gate.uncertainWriteCount, 1)
    }

    func testMessageNoncePreservesLogicalSendIdentity() {
        let first = DiscordMessageRESTClient.messageWithNonce(["content": "a"])
        let second = DiscordMessageRESTClient.messageWithNonce(["content": "a"])
        XCTAssertEqual((first["nonce"] as? String)?.count, 24)
        XCTAssertNotEqual(first["nonce"] as? String, second["nonce"] as? String)
        XCTAssertEqual(first["enforce_nonce"] as? Bool, true)
        XCTAssertEqual(DiscordMessageRESTClient.messageWithNonce(["nonce": "existing"])["nonce"] as? String, "existing")
    }

    func testRESTReserveBlocksDispatchWhileVoicePermitIsStillLive() async throws {
        let attempts = Counter()
        TransportMockURLProtocol.setHandler { req in
            _ = attempts.increment()
            return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data())
        }
        let gate = DiscordWritePermit()
        gate.update(enabled: true, deadline: .now + .milliseconds(800))
        let transport = DiscordRESTTransport(session: makeMockSession(), limiter: DiscordRateLimiter(), writePermit: gate)
        do {
            _ = try await transport.perform(request("POST", "https://fixture.invalid/messages"))
            XCTFail("A write was dispatched inside the reserve")
        } catch is CancellationError {}
        XCTAssertNoThrow(try gate.capture())
        XCTAssertEqual(gate.uncertainWriteCount, 0)
        XCTAssertEqual(attempts.value, 0)
    }

    func testRequestTimeoutUsesSmallerOfCallerAndLeaseBudget() async throws {
        let gate = DiscordWritePermit()
        let transport = DiscordRESTTransport(session: makeMockSession(), limiter: DiscordRateLimiter(), writePermit: gate)
        for (lease, timeout, upper) in [(true, 30.0, 4.0), (true, 1.0, 1.0), (false, 30.0, 30.0)] {
            gate.update(enabled: true, deadline: lease ? .now + .seconds(5) : nil)
            TransportMockURLProtocol.setHandler { req in
                XCTAssertGreaterThan(req.timeoutInterval, upper - 1)
                XCTAssertLessThanOrEqual(req.timeoutInterval, upper)
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data())
            }
            var message = request("POST", "https://fixture.invalid/messages")
            message.timeoutInterval = timeout
            _ = try await transport.perform(message)
        }
    }

    func testRateLimitRetryCannotUseAReplacementGrant() async throws {
        let attempts = Counter()
        let gate = DiscordWritePermit()
        gate.update(enabled: true, deadline: .now + .seconds(30))
        TransportMockURLProtocol.setHandler { req in
            _ = attempts.increment()
            return (HTTPURLResponse(url: req.url!, statusCode: 429, httpVersion: nil,
                                    headerFields: ["Retry-After": "0"])!, Data(#"{"retry_after":0.01}"#.utf8))
        }
        let checks = Counter()
        let transport = DiscordRESTTransport(session: makeMockSession(), limiter: DiscordRateLimiter(), writePermit: gate)
        do {
            _ = try await transport.perform(request("POST", "https://fixture.invalid/messages")) {
                if checks.increment() == 2 {
                    gate.update(enabled: false, deadline: nil)
                    gate.update(enabled: true, deadline: .now + .seconds(30))
                }
                return true
            }
            XCTFail("Retry crossed generations")
        } catch is CancellationError {}
        XCTAssertEqual(attempts.value, 1)
    }

    func testRenewalSupersedesEarlierCancellationTimer() async throws {
        let gate = DiscordWritePermit()
        gate.update(enabled: true, deadline: .now + .milliseconds(100))
        let generation = try gate.capture()
        gate.update(enabled: true, deadline: .now + .seconds(10))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(try gate.capture(), generation)
    }

    func testRetriesThrough429AndReturnsTheEventualSuccess() async throws {
        let attempts = Counter()
        TransportMockURLProtocol.setHandler { request in
            let attempt = attempts.increment()
            if attempt == 1 {
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 429,
                    httpVersion: nil,
                    headerFields: ["Retry-After": "0", "X-RateLimit-Scope": "user"]
                )!
                return (response, #"{"message":"You are being rate limited.","retry_after":0.01}"#.data(using: .utf8)!)
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, #"{"id":"7"}"#.data(using: .utf8)!)
        }

        let transport = DiscordRESTTransport(session: makeMockSession(), limiter: DiscordRateLimiter())
        let (data, response) = try await transport.perform(
            request("POST", "https://discord.com/api/v10/channels/111111111111111111/messages")
        )

        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "Callers should never see the 429")
        XCTAssertEqual(String(data: data, encoding: .utf8), #"{"id":"7"}"#)
        XCTAssertEqual(attempts.value, 2)
    }

    func testGivesUpAndSurfacesThe429AfterExhaustingRetries() async throws {
        let attempts = Counter()
        TransportMockURLProtocol.setHandler { request in
            _ = attempts.increment()
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 429,
                httpVersion: nil,
                headerFields: ["Retry-After": "0"]
            )!
            return (response, #"{"retry_after":0.01}"#.data(using: .utf8)!)
        }

        let transport = DiscordRESTTransport(session: makeMockSession(), limiter: DiscordRateLimiter())
        let (_, response) = try await transport.perform(
            request("POST", "https://discord.com/api/v10/channels/111111111111111111/messages")
        )

        // The 429 is handed back in the shape callers already handle, rather than
        // being retried forever.
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 429)
        XCTAssertEqual(attempts.value, DiscordRESTTransport.maxRateLimitRetries + 1)
    }

    func testResponseHeadersSeedTheBucketBudget() async throws {
        TransportMockURLProtocol.setHandler { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: [
                    "X-RateLimit-Bucket": "bucket-a",
                    "X-RateLimit-Limit": "5",
                    "X-RateLimit-Remaining": "4",
                    "X-RateLimit-Reset-After": "5"
                ]
            )!
            return (response, Data("{}".utf8))
        }

        let limiter = DiscordRateLimiter()
        let transport = DiscordRESTTransport(session: makeMockSession(), limiter: limiter)
        let request = request("POST", "https://discord.com/api/v10/channels/111111111111111111/messages")
        _ = try await transport.perform(request)

        let remaining = await limiter.remaining(for: DiscordRoute(request: request))
        XCTAssertEqual(remaining, 4)
    }

    func testUnicodeReactionsAreEncodedExactlyOnce() async throws {
        try await assertReactionPaths([
            "👀": "%F0%9F%91%80",
            "❤️": "%E2%9D%A4%EF%B8%8F", // variation selector
            "👩‍💻": "%F0%9F%91%A9%E2%80%8D%F0%9F%92%BB", // zero-width joiner
            "#️⃣": "%23%EF%B8%8F%E2%83%A3" // starts with a URL delimiter
        ])
    }

    func testCustomReactionsKeepTheirNameAndID() async throws {
        try await assertReactionPaths(["party_blob:123456789012345678": "party_blob:123456789012345678"])
    }

    /// Adds then removes each emoji, checking the raw path sent for both.
    private func assertReactionPaths(_ cases: [String: String]) async throws {
        let client = DiscordMessageRESTClient(session: makeMockSession(), limiter: DiscordRateLimiter())
        for (emoji, encoded) in cases {
            let sent = OSAllocatedUnfairLock(initialState: [String]())
            TransportMockURLProtocol.setHandler { request in
                let path = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.percentEncodedPath
                sent.withLock { $0.append("\(request.httpMethod ?? "") \(path ?? "")") }
                return (HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!, Data())
            }
            try await client.addReaction(channelId: "1", messageId: "2", emoji: emoji, token: "test")
            try await client.removeOwnReaction(channelId: "1", messageId: "2", emoji: emoji, token: "test")
            let path = "/api/v10/channels/1/messages/2/reactions/\(encoded)/@me"
            XCTAssertEqual(sent.withLock { $0 }, ["PUT \(path)", "DELETE \(path)"], emoji)
        }
    }

    func testSweepRejectsWrongGuildAndMapsRawWebhookEngagement() async throws {
        TransportMockURLProtocol.setHandler { req in
            XCTAssertEqual(req.httpMethod, "GET")
            let text = req.url!.path.hasSuffix("/messages") ? """
            [{"id":"123","channel_id":"10","type":19,"author":{"id":"456","username":"ShipHook"},
              "content":"<@42>","timestamp":"2026-01-01T00:00:00Z","pinned":true,"webhook_id":"789",
              "embeds":[{"title":"Game driver release"}],"attachments":[{}],"reactions":[{}],
              "message_reference":{"message_id":"111"}}]
            """ : #"{"id":"10","guild_id":"88","type":0}"#
            return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(text.utf8))
        }
        let service = DiscordService(session: makeMockSession())
        await service.setBotTokenForTesting("test")
        await service.setOutputAllowed(true)
        do {
            try await service.verifySweepChannel("10", guildID: "99")
            XCTFail("Cross-server target accepted")
        } catch is ValidationError {}
        try await service.verifySweepChannel("10", guildID: "88")
        let messages = try await service.sweepFetchRecentMessages(channelId: "10", limit: 300)
        let message = try XCTUnwrap(messages.first)
        XCTAssertEqual(message.webhookID, "789")
        XCTAssertEqual(message.content, "<@42>")
        XCTAssertEqual(message.embedTitle, "Game driver release")
        XCTAssertEqual(message.replyToID, "111")
        XCTAssertTrue(message.isBot && message.hasEmbeds && message.hasAttachments && message.hasReactions && message.isPinned)
        XCTAssertNil(message.duplicateTarget)
    }

    func testSweepStopsIndividualDeletesAtFirstPermissionFailure() async {
        let attempts = Counter()
        TransportMockURLProtocol.setHandler { request in
            let status = attempts.increment() == 1 ? 204 : 403
            return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, Data())
        }
        let service = DiscordService(session: makeMockSession())
        await service.setBotTokenForTesting("test")
        await service.setOutputAllowed(true)
        let count = await service.sweepDeleteMessages(channelId: "10", messageIds: ["1", "2", "3"])
        XCTAssertEqual(count, 1)
        XCTAssertEqual(attempts.value, 2)
    }

    func testSweepStopsAfterOwnershipChangesDuringFirstDelete() async {
        let attempts = Counter()
        let firstRequest = expectation(description: "First delete reached transport")
        let release = DispatchSemaphore(value: 0)
        TransportMockURLProtocol.setHandler { request in
            if attempts.increment() == 1 {
                firstRequest.fulfill()
                _ = release.wait(timeout: .now() + 5)
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!, Data())
        }
        let service = DiscordService(session: makeMockSession())
        await service.setBotTokenForTesting("test")
        await service.setOutputAllowed(true)
        let sweep = Task { await service.sweepDeleteMessages(channelId: "c", messageIds: ["1", "2"]) }
        await fulfillment(of: [firstRequest], timeout: 3)
        await service.setOutputAllowed(false)
        await service.setOutputAllowed(true)
        release.signal()
        let deleted = await sweep.value
        // Once ownership is revoked the in-flight task is cancelled. The
        // external effect is uncertain and cannot count as a confirmed delete.
        XCTAssertEqual(deleted, 0)
        XCTAssertEqual(attempts.value, 1)
    }

    func testRevokedSweepCannotRetryBulkDeleteAfter429() async {
        let attempts = Counter()
        let firstRequest = expectation(description: "Bulk delete reached transport")
        let release = DispatchSemaphore(value: 0)
        TransportMockURLProtocol.setHandler { request in
            if attempts.increment() == 1 {
                firstRequest.fulfill()
                _ = release.wait(timeout: .now() + 5)
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!,
                    Data(#"{"retry_after":0.01}"#.utf8))
        }
        let service = DiscordService(session: makeMockSession())
        await service.setBotTokenForTesting("test")
        await service.setOutputAllowed(true)
        let sweep = Task { await service.sweepDeleteMessages(channelId: "c", messageIds: ["recent-a", "recent-b"]) }
        await fulfillment(of: [firstRequest], timeout: 3)
        await service.setOutputAllowed(false)
        release.signal()
        let deleted = await sweep.value
        XCTAssertEqual(deleted, 0)
        XCTAssertEqual(attempts.value, 1)
    }

    // MARK: - Native setup

    @MainActor
    func testSetupChecksDraftAndRechecksInviteWithoutChangingSavedBot() async throws {
        let app = makeSetupApp()
        app.settings.token = "saved.token"
        app.resolvedClientID = "100"
        let attempts = Counter()
        TransportMockURLProtocol.setHandler { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bot new.token")
            let body: String
            switch request.url!.lastPathComponent {
            case "guilds":
                switch attempts.increment() {
                case 1: body = "{}"
                case 2: body = "[]"
                default: body = #"[{"id":"12"}]"#
                }
            default:
                body = #"{"id":"200","username":"Test Bot"}"#
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }

        let draft = try await app.verifySetupBot("  Bot new.token\n").get()
        XCTAssertEqual(draft.identity.username, "Test Bot")
        XCTAssertTrue(try XCTUnwrap(draft.inviteURL).absoluteString.contains("client_id=200"))
        let malformed = await app.setupServerStatus(for: draft)
        let empty = await app.setupServerStatus(for: draft)
        let joined = await app.setupServerStatus(for: draft)
        XCTAssertEqual(malformed, .unknown)
        XCTAssertEqual(empty, .missing)
        XCTAssertEqual(joined, .joined)
        XCTAssertEqual(app.settings.token, "saved.token")
        XCTAssertEqual(app.resolvedClientID, "100")
        XCTAssertNil(app.lastTokenValidationResult)
    }

    @MainActor
    func testRejectedSetupTokenLeavesExistingCredentialsAlone() async {
        let app = makeSetupApp()
        app.settings.token = "original.token"
        let attempts = Counter()
        TransportMockURLProtocol.setHandler { request in
            attempts.increment()
            return (HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!, Data())
        }
        for input in ["", "an application ID", "revoked.token"] {
            guard case .failure(.invalidToken) = await app.verifySetupBot(input) else {
                return XCTFail("Invalid draft accepted")
            }
        }
        XCTAssertEqual(attempts.value, 1)
        XCTAssertEqual(app.settings.token, "original.token")
    }

    @MainActor
    func testSetupRequiresLocalLoginAndActiveOwnershipAtFinish() async throws {
        let app = makeSetupApp()
        TransportMockURLProtocol.setHandler { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"id":"200","username":"Test Bot"}"#.utf8))
        }
        let draft = try await app.verifySetupBot("new.token").get()
        let missing = await app.completeOnboarding(bot: draft, username: "admin", password: " ", keepLogin: false)
        let unavailable = await app.completeOnboarding(bot: draft, username: "", password: "", keepLogin: true)
        app.clusterSnapshot.mode = .standby
        let managed = await app.completeOnboarding(bot: draft, username: "admin", password: "example", keepLogin: false)
        XCTAssertFalse(missing)
        XCTAssertFalse(unavailable)
        XCTAssertFalse(managed)
        XCTAssertFalse(app.isOnboardingComplete)
        XCTAssertTrue(app.settings.token.isEmpty)
        XCTAssertFalse(app.settings.adminWebUI.localAuthEnabled)
    }

    @MainActor
    func testSetupRerunKeepsSavedLoginAndStoppedBot() async throws {
        let app = makeSetupApp()
        TransportMockURLProtocol.setHandler { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"id":"200","username":"Test Bot"}"#.utf8))
        }
        app.settings.token = "saved.token"
        app.settings.autoStart = false
        app.settings.adminWebUI.localAuthEnabled = true
        app.settings.adminWebUI.localAuthUsername = "operator"
        app.settings.adminWebUI.localAuthPassword = "example"
        app.settings.adminWebUI.internetAccessEnabled = true
        app.settings.adminWebUI.cloudflareAPIToken = "saved-api-token"
        app.settings.adminWebUI.publicAccessTunnelID = "saved-tunnel"
        app.settings.adminWebUI.publicAccessTunnelToken = "saved-tunnel-token"
        app.settings.adminWebUI.selectedZoneName = "example.invalid"
        app.settings.adminWebUI.subdomain = "existing"
        let draft = try await app.verifySetupBot(app.settings.token).get()
        app.isOnboardingComplete = true
        let saved = await app.completeOnboarding(bot: draft, username: "admin", password: "", keepLogin: true)
        XCTAssertTrue(saved)
        XCTAssertEqual(app.settings.adminWebUI.localAuthUsername, "operator")
        XCTAssertEqual(app.settings.adminWebUI.localAuthPassword, "example")
        XCTAssertTrue(app.settings.adminWebUI.localAuthEnabled)
        XCTAssertTrue(app.settings.adminWebUI.internetAccessEnabled)
        XCTAssertEqual(app.settings.adminWebUI.normalizedHostname, "existing.example.invalid")
        XCTAssertEqual(app.settings.adminWebUI.cloudflareAPIToken, "saved-api-token")
        XCTAssertEqual(app.settings.adminWebUI.publicAccessTunnelID, "saved-tunnel")
        XCTAssertEqual(app.settings.adminWebUI.publicAccessTunnelToken, "saved-tunnel-token")
        XCTAssertTrue(app.isOnboardingComplete)
        XCTAssertEqual(app.resolvedClientID, "200")
        XCTAssertFalse(app.settings.autoStart)
        XCTAssertEqual(app.status, .stopped)
    }

    func testSetupCloudflareRequiresVerifiedDomainAndValidLabel() {
        var draft = SetupCloudflareDraft()
        let first = CloudflareDNSProvider.ZoneSummary(id: "1", name: "Example.invalid")
        let second = CloudflareDNSProvider.ZoneSummary(id: "2", name: "second.invalid")
        draft.accept(token: "sample", zones: [], preferredZoneID: "")
        XCTAssertNil(draft.verifiedToken)
        draft.accept(token: "sample", zones: [first, second], preferredZoneID: "unavailable")
        XCTAssertNil(draft.hostname)
        draft.zoneID = first.id
        for label in ["", "a.b", "bad name", "-bad", "bad-", "ü", String(repeating: "a", count: 64)] {
            draft.subdomain = label
            XCTAssertNil(draft.hostname)
        }
        draft.subdomain = "  Bot-2 "
        XCTAssertEqual(draft.hostname, "bot-2.example.invalid")
        draft.changeToken()
        XCTAssertNil(draft.verifiedToken)
        XCTAssertNil(draft.hostname)
        XCTAssertTrue(draft.zones.isEmpty)
        draft.accept(token: "new", zones: [first, second], preferredZoneID: second.id)
        XCTAssertEqual(draft.hostname, "bot-2.second.invalid")
        draft.accept(token: "third", zones: [first], preferredZoneID: second.id)
        XCTAssertEqual(draft.hostname, "bot-2.example.invalid")
    }

    @MainActor
    func testCloudflareProgressFollowsRequestsThroughDNSWithoutClaimingLiveHTTPS() async throws {
        let app = makeSetupApp()
        let session = makeMockSession()
        let calls = Counter()
        let verified = Counter()
        TransportMockURLProtocol.setHandler { request in
            let url = try XCTUnwrap(request.url)
            let reply: String
            switch (request.httpMethod, url.lastPathComponent) {
            case ("GET", "verify"):
                XCTAssertEqual(verified.value, 0)
                reply = #"{"success":true,"result":{"status":"active"}}"#
            case ("GET", "zones"):
                XCTAssertEqual(verified.value, 1)
                reply = #"{"success":true,"result":[{"id":"zone","name":"example.invalid","account":{"id":"account"}}]}"#
            case ("GET", "dns_records"), ("GET", "cfd_tunnel"):
                reply = #"{"success":true,"result":[]}"#
            case ("POST", "cfd_tunnel"):
                reply = #"{"success":true,"result":{"id":"id","name":"swiftbot-bot-example-invalid","token":"sample"}}"#
            case ("PUT", "configurations"):
                reply = #"{"success":true,"result":{}}"#
            case ("POST", "dns_records"):
                reply = #"{"success":true,"result":{"id":"record","type":"CNAME","name":"bot.example.invalid","content":"id.cfargotunnel.com"}}"#
            default:
                throw URLError(.badURL)
            }
            calls.increment()
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(reply.utf8))
        }
        let zones = try await app.verifyCloudflareTokenAndListZones(token: "sample", session: session) {
            verified.increment()
        }
        XCTAssertEqual(verified.value, 1)
        let zone = try XCTUnwrap(zones.first)
        var stages: [CloudflareSetupStage] = [.address]
        var requestCounts = [calls.value]
        _ = try await app.provisionCloudflareTunnel(
            hostname: "bot.example.invalid", apiToken: "sample", zone: zone, source: .onboarding, session: session
        ) { event in
            if let next = CloudflareSetupStage.next(for: event) {
                stages.append(next)
                requestCounts.append(calls.value)
            } else {
                XCTFail("Unexpected progress event during onboarding")
            }
        }
        XCTAssertEqual(stages, [.address, .tunnel, .routing, .dns, .save])
        XCTAssertEqual(stages, CloudflareSetupStage.address.steps)
        XCTAssertEqual(requestCounts, [2, 3, 5, 6, 8])
        XCTAssertEqual(CloudflareSetupStage.next(for: .tunnelDetected(name: "existing")), .routing)
        XCTAssertFalse(app.settings.adminWebUI.internetAccessEnabled)
    }

    @MainActor
    func testRejectedCloudflareTokenNeverAdvancesToDomainLookup() async {
        let app = makeSetupApp()
        let calls = Counter()
        TransportMockURLProtocol.setHandler { request in
            calls.increment()
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.lastPathComponent, "verify")
            let reply = #"{"success":true,"result":{"status":"disabled"}}"#
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(reply.utf8))
        }
        do {
            _ = try await app.verifyCloudflareTokenAndListZones(token: "sample", session: makeMockSession()) {
                XCTFail("A disabled token must not reach the next step")
            }
            XCTFail("Expected a disabled token error")
        } catch {
            XCTAssertEqual(calls.value, 1)
        }
    }

    @MainActor
    func testOnboardingRefusesDNSAndTunnelConflictsBeforeWriting() async throws {
        let app = makeSetupApp()
        let zone = CloudflareDNSProvider.ZoneSummary(id: "zone", name: "example.invalid", accountID: "account")
        for occupiedDNS in [true, false] {
            let calls = Counter()
            TransportMockURLProtocol.setHandler { request in
                let index = calls.increment()
                XCTAssertEqual(request.httpMethod, "GET")
                let url = try XCTUnwrap(request.url)
                let reply: String
                if index == 1 {
                    XCTAssertEqual(url.lastPathComponent, "dns_records")
                    reply = occupiedDNS
                        ? #"{"success":true,"result":[{"id":"old","type":"A","name":"bot.example.invalid","content":"192.0.2.1"}]}"#
                        : #"{"success":true,"result":[]}"#
                } else {
                    XCTAssertEqual(url.lastPathComponent, "cfd_tunnel")
                    reply = #"{"success":true,"result":[{"id":"other","name":"swiftbot-bot-example-invalid","token":"sample"}]}"#
                }
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(reply.utf8))
            }
            do {
                _ = try await app.provisionCloudflareTunnel(
                    hostname: "bot.example.invalid", apiToken: "sample", zone: zone,
                    source: .onboarding, session: makeMockSession()
                ) { _ in }
                XCTFail("Onboarding must stop before changing an existing route")
            } catch is CloudflareDNSProvider.TunnelDNSConflict {
                XCTAssertTrue(occupiedDNS)
            } catch CloudflareTunnelClient.Error.apiFailed(let message) {
                XCTAssertFalse(occupiedDNS)
                XCTAssertTrue(message.contains("already exists"))
            }
            XCTAssertEqual(calls.value, occupiedDNS ? 1 : 2)
            XCTAssertFalse(app.settings.adminWebUI.internetAccessEnabled)
        }
    }

    func testSetupRemoteAccessKeepsLocalLoginAndUsesVerifiedTunnel() {
        var website = AdminWebUISettings()
        website.localAuthUsername = "operator"
        website.localAuthPassword = "local-login"
        let access = SetupRemoteAccess(
            token: "api-token", zone: .init(id: "zone", name: "example.invalid"), subdomain: "bot",
            tunnel: .init(accountID: "account", id: "tunnel", name: "test", token: "tunnel-token")
        )
        access.apply(to: &website)
        XCTAssertTrue(website.internetAccessEnabled)
        XCTAssertEqual(website.hostname, "bot.example.invalid")
        XCTAssertEqual(website.selectedZoneID, "zone")
        XCTAssertEqual(website.cloudflareAPIToken, "api-token")
        XCTAssertEqual(website.publicAccessTunnelAccountID, "account")
        XCTAssertEqual(website.publicAccessTunnelID, "tunnel")
        XCTAssertEqual(website.publicAccessTunnelName, "test")
        XCTAssertEqual(website.publicAccessTunnelToken, "tunnel-token")
        XCTAssertEqual(website.localAuthUsername, "operator")
        XCTAssertEqual(website.localAuthPassword, "local-login")
    }

    @MainActor
    private func makeSetupApp() -> AppModel {
        let session = makeMockSession()
        let app = AppModel(discordRESTSession: session)
        app.identityRESTClient = DiscordIdentityRESTClient(session: session, identitySession: session, limiter: DiscordRateLimiter())
        return app
    }

    // MARK: - Helpers

    private func request(_ method: String, _ url: String) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        return request
    }

    private func makeMockSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TransportMockURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

// MARK: - Most liked message, end to end

/// What the stand-in Discord should do next, and what it has been asked.
private final class LikesDiscord: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String] = []
    private var flags: Set<String> = []

    func note(_ path: String) { lock.withLock { paths.append(path) } }
    func asked(_ path: String) -> Int { lock.withLock { paths.filter { $0 == path }.count } }
    func set(_ flag: String) { lock.withLock { _ = flags.insert(flag) } }
    func has(_ flag: String) -> Bool { lock.withLock { flags.contains(flag) } }
}

extension DiscordRESTTransportTests {
    @MainActor
    func testMostLikedMessageIsReadBackCountedByPersonAndQuotedOnlyWhereEveryoneCanRead() async throws {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12))!
        func id(_ month: Int, _ low: UInt64, year: Int = 2026) -> String {
            let date = Calendar.current.date(from: DateComponents(year: year, month: month, day: 5))!
            return String((UInt64(date.timeIntervalSince1970 * 1_000) - 1_420_070_400_000) << 22 | low)
        }
        let stacked = id(11, 1), best = id(10, 2), vanished = id(9, 3), second = id(6, 4), lastYear = id(3, 5, year: 2025), secret = id(12, 6)
        func message(_ id: String, _ author: String, _ text: String, _ reactions: [(String, Int)] = []) -> String {
            let all = reactions.map { #"{"count":\#($0.1),"emoji":{"id":null,"name":"\#($0.0)"}}"# }.joined(separator: ",")
            return #"{"id":"\#(id)","type":0,"content":"\#(text)","author":{"id":"\#(author)","username":"\#(author)"},"reactions":[\#(all)]}"#
        }
        let messages = [
            stacked: message(stacked, "max", "stacked", [("A", 1), ("B", 1), ("C", 1)]),
            best: message(best, "max", "best one", [("A", 4), ("B", 1)]),
            vanished: message(vanished, "gabe", "vanished", [("A", 9)]),
            second: message(second, "gabe", "second best", [("A", 5)]),
            lastYear: message(lastYear, "gabe", "last year", [("A", 9)]),
            secret: message(secret, "gabe", "secret plans", [("A", 6)])
        ]
        // "max" likes their own message and a bot likes everything; neither counts.
        let people = [
            stacked: ["A": ["sam"], "B": ["sam"], "C": ["sam"]],
            best: ["A": ["gabe", "sam", "alex", "corban"], "B": ["max"]],
            second: ["A": ["max", "sam", "alex", "bot", "gabe"]],
            secret: ["A": ["max", "sam", "alex", "corban", "lance", "daniel"]]
        ]
        let discord = LikesDiscord()
        TransportMockURLProtocol.setHandler { @Sendable request in
            let url = request.url!
            let path = String(url.path.dropFirst("/api/v10/".count))
            let before = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "before" }?.value
            discord.note(path + (before.map { "?" + $0 } ?? ""))
            func reply(_ status: Int, _ body: String) -> (HTTPURLResponse, Data) {
                (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            XCTAssertEqual(request.httpMethod, "GET", "Working this out must never change anything")
            let parts = path.split(separator: "/").map(String.init)
            switch path {
            case "guilds/1": return reply(200, #"{"id":"1","owner_id":"john","roles":[{"id":"1","permissions":"66560"}]}"#)
            case "guilds/1/members": return reply(200, #"[{"user":{"id":"max"},"roles":[]},{"user":{"id":"gabe"},"roles":[]}]"#)
            case "guilds/1/channels":
                return reply(200, #"[{"id":"10"},{"id":"12"},{"id":"13","permission_overwrites":[{"id":"max","allow":"0","deny":"1024"}]}]"#)
            case "channels/10/messages" where before == nil: return reply(200, "[\(messages[stacked]!),\(messages[best]!),\(messages[vanished]!)]")
            case "channels/10/messages": return reply(200, "[\(messages[second]!),\(messages[lastYear]!)]")
            case "channels/11/messages": return reply(403, "{}")
            case "channels/12/messages":
                guard discord.has("online") else { throw URLError(.networkConnectionLost) }
                return reply(200, "[]")
            case "channels/13/messages": return reply(200, "[]")
            default: break
            }
            guard parts.count >= 4, parts[2] == "messages" else { return reply(404, "{}") }
            if parts.count == 4 {
                return discord.has("deleted \(parts[3])") ? reply(404, "{}") : reply(200, messages[parts[3]] ?? "{}")
            }
            // Gone by the time it's counted: this must not end the channel early.
            guard let users = people[parts[3]]?[parts[5]] else { return reply(404, "{}") }
            return reply(200, "[" + users.map { #"{"id":"\#($0)","bot":\#($0 == "bot")}"# }.joined(separator: ",") + "]")
        }

        let app = makeSetupApp()
        await app.service.setBotTokenForTesting("test")
        await app.rewindStore.deleteAll()
        app.settings.rewind.isEnabled = true
        app.connectedServers = ["1": "Server"]
        app.availableTextChannelsByServer = ["1": ["10", "11", "12", "13"].map { GuildTextChannel(id: $0, name: "channel-\($0)") }]
        app.status = .running
        func recap() async -> ServerReplay { await app.serverReplay(guildID: "1", period: .year(2026), includeText: true, now: now) }

        // A dropped connection leaves it unfinished, so nothing is claimed yet.
        await app.refreshRewindLikes(now: now)
        let early = await recap()
        XCTAssertNil(early.topMessage)
        XCTAssertEqual(early.topMessagePending, true)
        app.settings.rewind.retentionDays = 90
        let limited = await recap()
        XCTAssertNil(limited.topMessagePending, "Only 90 days are kept, so waiting won't fill in the year")
        app.settings.rewind.retentionDays = 0

        // The next run only reads what was missed.
        discord.set("online")
        await app.refreshRewindLikes(now: now)
        XCTAssertEqual(discord.asked("channels/10/messages"), 1)
        XCTAssertEqual(discord.asked("channels/11/messages"), 1, "A locked channel is normal and isn't tried again")
        XCTAssertEqual(discord.asked("channels/12/messages"), 2)
        let done = await recap()
        XCTAssertNil(done.topMessagePending)
        XCTAssertEqual(done.topMessage?.text, "best one")
        XCTAssertEqual(done.topMessage?.author, "max")
        XCTAssertEqual(done.topMessage?.people, 4)
        let liked = await app.rewindStore.likedMessages(guildID: "1", start: ReplayPeriod.year(2026).interval(now: now).start, end: now)
        XCTAssertEqual(liked?.map(\.id), [best, second])

        // A reaction in a channel Max can't open: Gabe sees it, nobody else does.
        app.noteRewindLikes(event: "MESSAGE_REACTION_ADD", payload: ["message_id": .string(secret), "channel_id": .string("13")], guildID: "1")
        for _ in 0..<100 where await app.rewindStore.changedReactions(guildID: "1").isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        await app.refreshRewindLikes(now: now)
        let stillShared = await recap()
        XCTAssertEqual(stillShared.topMessage?.text, "best one")
        let own = await app.personalReplay(guildID: "1", userID: "gabe", period: .year(2026), now: now)
        XCTAssertEqual(own.topMessage?.text, "secret plans")
        XCTAssertEqual(own.topMessage?.people, 6)
        let seenByAdmin = await app.personalReplay(guildID: "1", userID: "gabe", period: .year(2026), forAdmin: true, now: now)
        XCTAssertEqual(seenByAdmin.topMessage, .init(kind: "a message in a private channel", people: 6))

        // Deleted while SwiftBot wasn't looking: the runner-up takes over.
        discord.set("deleted \(best)")
        let afterDelete = await recap()
        XCTAssertEqual(afterDelete.topMessage?.text, "second best")
        XCTAssertEqual(afterDelete.topMessage?.people, 3)

        app.settings.rewind.ignoredChannelIDs = ["10"]
        let ignored = await recap()
        XCTAssertNil(ignored.topMessage)
        app.status = .stopped
        await app.rewindStore.deleteAll()
    }
}

/// Thread-safe attempt counter — the handler runs on URLSession's queue.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    @discardableResult
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

private final class TransportMockURLProtocol: URLProtocol {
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

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let handler = Self.handler
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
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

/// A request that never receives a reply. Only expiry or the test timeout ends it.
private final class HeldDiscordRequest: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() {}
}

extension DiscordRESTTransportTests {
    @MainActor
    func testRefusedTokenChangesLeaveTheCurrentBotConnected() async throws {
        let app = makeSetupApp()
        let previous = KeychainHelper.loadToken()
        defer { if let previous { KeychainHelper.saveToken(previous) } else { KeychainHelper.deleteToken() } }
        try KeychainHelper.storeVerified("original.token", account: KeychainHelper.account)
        app.settings.token = "original.token"
        app.settings.cachedBotIdentity.username = "Current"
        app.botUsername = "Current"
        app.status = .reconnecting
        TransportMockURLProtocol.setHandler { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"id":"200","username":"Replacement"}"#.utf8))
        }
        await KeychainHelper.$simulatedFailure.withValue({ operation, name in
            name == KeychainHelper.account && operation != .read ? errSecInteractionNotAllowed : nil
        }) {
            do {
                try await app.replaceBotToken(with: "replacement.token")
                XCTFail("A refused token write must fail")
            } catch AppModel.TokenChangeError.storage {
                XCTAssertNil(app.lastTokenValidationResult)
            } catch {
                XCTFail("Expected a storage error")
            }
            XCTAssertEqual(app.status, .reconnecting)
            XCTAssertEqual(app.settings.cachedBotIdentity.username, "Current")
            await app.clearAPIKey()
            XCTAssertEqual(app.status, .reconnecting)
            XCTAssertEqual(app.botUsername, "Current")
            XCTAssertEqual(app.settings.token, "original.token")
            XCTAssertEqual(KeychainHelper.loadToken(), "original.token")
        }
    }

    @MainActor
    func testFailedReplacementReadbackRestoresTheOriginalToken() async throws {
        let app = makeSetupApp()
        let previous = KeychainHelper.loadToken()
        defer { if let previous { KeychainHelper.saveToken(previous) } else { KeychainHelper.deleteToken() } }
        try KeychainHelper.storeVerified("original.token", account: KeychainHelper.account)
        app.settings.token = "original.token"
        TransportMockURLProtocol.setHandler { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"id":"200","username":"Replacement"}"#.utf8))
        }
        let reads = Counter()
        await KeychainHelper.$simulatedFailure.withValue({ operation, name in
            name == KeychainHelper.account && operation == .read && reads.increment() == 2 ? errSecAuthFailed : nil
        }) {
            do {
                try await app.replaceBotToken(with: "replacement.token")
                XCTFail("Readback should fail")
            } catch AppModel.TokenChangeError.storage {
                XCTAssertEqual(app.settings.token, "original.token")
                XCTAssertEqual(KeychainHelper.loadToken(), "original.token")
            } catch {
                XCTFail("Expected a storage error")
            }
        }
        app.clusterSnapshot.mode = .standby
        do {
            try await app.replaceBotToken(with: "replacement.token")
            XCTFail("Standby must refuse local replacement")
        } catch AppModel.TokenChangeError.unavailable {}
        await app.clearAPIKey()
        XCTAssertEqual(KeychainHelper.loadToken(), "original.token")
    }

    @MainActor
    func testCredentialCommitExcludesHandoverAndStaleAutosaves() async {
        let app = makeSetupApp()
        let old = app.settings
        XCTAssertTrue(app.canPersistSettingsSnapshot(old))
        app.settings.token = "updated.token"
        XCTAssertFalse(app.canPersistSettingsSnapshot(old))
        let beforeLoginChange = app.settings
        app.settings.adminWebUI.localAuthPassword = "updated-password"
        XCTAssertFalse(app.canPersistSettingsSnapshot(beforeLoginChange))
        app.changingBotCredentials = true
        let frozen = await app.freezeMeshWrites()
        XCTAssertFalse(frozen)
        XCTAssertFalse(app.meshWritesPaused)
        XCTAssertFalse(app.canPersistSettingsSnapshot(app.settings))
    }

    @MainActor
    func testRefusedSetupSaveDoesNotInstallDraft() async throws {
        let app = makeSetupApp()
        app.isOnboardingComplete = true
        app.settings.token = "original.token"
        app.settings.cachedBotIdentity.username = "Current"
        TransportMockURLProtocol.setHandler { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"id":"200","username":"Replacement"}"#.utf8))
        }
        let draft = try await app.verifySetupBot("replacement.token").get()
        let accepted = await KeychainHelper.$simulatedFailure.withValue({ operation, _ in
            operation == .write ? errSecInteractionNotAllowed : nil
        }) {
            await app.completeOnboarding(bot: draft, username: "new-login", password: "fixture", keepLogin: false)
        }
        XCTAssertFalse(accepted)
        XCTAssertEqual(app.settings.token, "original.token")
        XCTAssertEqual(app.settings.cachedBotIdentity.username, "Current")
        XCTAssertFalse(app.settings.adminWebUI.localAuthEnabled)
        XCTAssertNil(app.resolvedClientID)
    }
}
