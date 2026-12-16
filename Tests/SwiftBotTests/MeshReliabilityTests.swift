import CryptoKit
import XCTest
@testable import SwiftBot

final class MeshReliabilityTests: XCTestCase {
    private func request(_ coordinator: ClusterCoordinator, path: String, body: Data = Data(), method: String = "POST", credential: String? = nil, nodeID: String = "approved", proofPath: String? = nil) async -> Data {
        var headers = await coordinator.testMakeHMACHeaders(method: method, path: path, body: body)
        if let credential {
            let nonce = headers["X-Mesh-Nonce"]!
            let timestamp = headers["X-Mesh-Timestamp"]!
            let proof = "SwiftMesh-credential-v1:\(nodeID):\(method):\(proofPath ?? path):\(nonce):\(timestamp)"
            let key = try! Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64Encoded: credential)!)
            headers["X-Mesh-Credential-Node-ID"] = nodeID
            headers["X-Mesh-Credential-Signature"] = try! key.signature(for: Data(proof.utf8)).base64EncodedString()
        }
        var raw = "\(method) \(path) HTTP/1.1\r\nHost: localhost\r\nContent-Length: \(body.count)\r\n"
        for (key, value) in headers { raw += "\(key): \(value)\r\n" }
        var bytes = Data((raw + "\r\n").utf8)
        bytes.append(body)
        return await coordinator.processHTTPRequest(bytes)
    }
    private func status(_ response: Data) -> Int {
        Int(String(decoding: response.prefix(40), as: UTF8.self).split(separator: " ")[1]) ?? -1
    }

    func testComputePermissionCannotFetchCredentials() async {
        let node = ClusterCoordinator()
        await node.applySettings(mode: .leader, nodeName: "CredentialBoundary", leaderAddress: "", listenPort: 48101, sharedSecret: "mesh")
        let denied = await request(node, path: "/v1/mesh/credentials", method: "GET")
        let deniedToken = await request(node, path: "/v1/mesh/discord-token", method: "GET")
        XCTAssertEqual(status(denied), 403)
        XCTAssertEqual(status(deniedToken), 403)
        await node.stopAll()
    }

    func testApprovedCredentialProofIsBoundToRequestAndCanBeRevoked() async throws {
        let privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(repeating: 7, count: 32))
        let publicKey = privateKey.publicKey.rawRepresentation.base64EncodedString()
        let credential = privateKey.rawRepresentation.base64EncodedString()
        let node = ClusterCoordinator()
        await node.applySettings(mode: .leader, nodeName: "Approved", leaderAddress: "", listenPort: 48102, sharedSecret: "mesh")
        await node.setCredentialAuthorization(provider: { $0 == "approved" ? publicKey : nil }, localNodeID: "", localToken: "")
        await node.setCredentialsProvider { MeshCredentialsResponse(discordToken: "protected-token") }
        let allowed = await request(node, path: "/v1/mesh/credentials", method: "GET", credential: credential)
        XCTAssertEqual(status(allowed), 200)
        XCTAssertNil(allowed.range(of: Data("protected-token".utf8)))
        let badProof = await request(node, path: "/v1/mesh/credentials", method: "GET", credential: Data(repeating: 8, count: 32).base64EncodedString())
        XCTAssertEqual(status(badProof), 403)
        let wrongPath = await request(node, path: "/v1/mesh/credentials", method: "GET", credential: credential, proofPath: "/v1/mesh/discord-token")
        XCTAssertEqual(status(wrongPath), 403)
        await node.setCredentialAuthorization(provider: { _ in nil }, localNodeID: "", localToken: "")
        let revoked = await request(node, path: "/v1/mesh/credentials", method: "GET", credential: credential)
        XCTAssertEqual(status(revoked), 403)
        await node.stopAll()
    }

    func testReplicatedApprovalsCannotImpersonateAnotherNodeAfterRevocation() async throws {
        let store = MeshCredentialEnrollmentStore(account: "mesh-signing-test-\(UUID().uuidString)")
        let revoked = try await store.issueGrant(nodeName: "Revoked")
        let approved = try await store.issueGrant(nodeName: "Approved")
        let grants = await store.allGrants()
        let encoded = try JSONEncoder().encode(grants)
        XCTAssertNil(encoded.range(of: Data(revoked.token.utf8)))
        XCTAssertNil(encoded.range(of: Data(approved.token.utf8)))
        try await store.revoke(nodeID: revoked.nodeID)
        let node = ClusterCoordinator()
        await node.applySettings(mode: .leader, nodeName: "PublicApprovals", leaderAddress: "", listenPort: 48115, sharedSecret: "mesh")
        await node.setCredentialAuthorization(provider: { await store.authorizedPublicKey(nodeID: $0) }, localNodeID: "", localToken: "")
        let publicKey = try XCTUnwrap(grants.first { $0.nodeID == approved.nodeID }?.publicKey)
        // Both the revoked private key and shared public metadata are insufficient
        // to sign for the still-approved identity, despite knowing the mesh key.
        for attemptedKey in [revoked.token, publicKey] {
            let forged = await request(node, path: "/v1/mesh/credentials", method: "GET", credential: attemptedKey, nodeID: approved.nodeID)
            XCTAssertEqual(status(forged), 403)
        }
        let legitimate = await request(node, path: "/v1/mesh/credentials", method: "GET", credential: approved.token, nodeID: approved.nodeID)
        XCTAssertEqual(status(legitimate), 200)
        await node.stopAll()
    }

    func testOrdinarySettingsSavePreservesElectedRole() async {
        let node = ClusterCoordinator()
        await node.applySettings(mode: .standby, nodeName: "Preference", leaderAddress: "http://127.0.0.1:48100", listenPort: 48103, sharedSecret: "mesh", leaderTerm: 2)
        await node.promoteToLeader()
        await node.applySettings(mode: .standby, nodeName: "Preference", leaderAddress: "http://127.0.0.1:48100", listenPort: 48103, sharedSecret: "mesh", leaderTerm: 2)
        let role = await node.currentSnapshot().mode
        let term = await node.currentLeaderTerm()
        XCTAssertEqual(role, .leader)
        XCTAssertEqual(term, 3)
        await node.stopAll()
    }

    func testWitnessRefusalPreventsPromotion() async {
        let node = ClusterCoordinator()
        await node.applySettings(mode: .standby, nodeName: "DeniedOwner", leaderAddress: "http://127.0.0.1:48100", listenPort: 48104, sharedSecret: "mesh")
        await node.setOwnershipHandlers(acquire: { _ in nil }, renew: { _ in false }, release: { _ in })
        await node.promoteToLeader()
        let snapshot = await node.currentSnapshot()
        XCTAssertEqual(snapshot.mode, .standby)
        XCTAssertTrue(snapshot.diagnostics.contains("ownership unavailable"))
        await node.stopAll()
    }

    func testReadinessFailurePreventsPromotion() async {
        let node = ClusterCoordinator()
        await node.applySettings(mode: .standby, nodeName: "Unready", leaderAddress: "http://127.0.0.1:48100", listenPort: 48105, sharedSecret: "mesh")
        await node.setPromotionReadinessHandler { "missing snapshot" }
        await node.promoteToLeader()
        let role = await node.currentSnapshot().mode
        XCTAssertEqual(role, .standby)
        await node.stopAll()
    }

    func testCoordinatedHandbackClosesSourceBeforeTargetOpens() async {
        actor Order {
            var events: [String] = []
            func append(_ value: String) { events.append(value) }
        }
        let order = Order()
        let source = ClusterCoordinator()
        let target = ClusterCoordinator()
        await source.configureHandlers(aiHandler: { _, _, _, _ in nil }, wikiHandler: { _, _ in nil }, onSnapshot: { _ in }, onJobLog: { _ in }, onSync: { _ in }, meshHandler: { _ in nil }, conversationFetcher: { _, _ in ([], false) })
        await source.setHandbackDrainHandler { await order.append("freeze"); return true }
        await source.setDemotionHandler { await order.append("source-closed") }
        await source.applySettings(mode: .leader, nodeName: "Temporary", leaderAddress: "", listenPort: 48106, sharedSecret: "mesh", leaderTerm: 4)
        await target.configureHandlers(aiHandler: { _, _, _, _ in nil }, wikiHandler: { _, _ in nil }, onSnapshot: { _ in }, onJobLog: { _ in }, onSync: { _ in }, meshHandler: { _ in nil }, conversationFetcher: { _, _ in ([], false) }, onPromotion: { await order.append("target-open") })
        await target.setHandbackCatchupHandler { _, term in await order.append("catchup"); return term == 4 }
        await target.applySettings(mode: .standby, nodeName: "Preferred", leaderAddress: "http://127.0.0.1:48106", listenPort: 48107, sharedSecret: "mesh", leaderTerm: 4)
        try? await Task.sleep(for: .milliseconds(400))
        let result = await target.requestCoordinatedHandback()
        let sourceRole = await source.currentSnapshot().mode
        let targetRole = await target.currentSnapshot().mode
        let events = await order.events
        XCTAssertTrue(result)
        XCTAssertEqual(sourceRole, .standby)
        XCTAssertEqual(targetRole, .leader)
        XCTAssertEqual(Array(events.prefix(4)), ["freeze", "catchup", "source-closed", "target-open"])
        await target.stopAll()
        await source.stopAll()
    }

    func testFailedCatchupUnfreezesCurrentOwner() async {
        actor Resume { var called = false; func mark() { called = true } }
        let resume = Resume()
        let source = ClusterCoordinator()
        let target = ClusterCoordinator()
        await source.setHandbackDrainHandler { true }
        await source.setHandbackResumeHandler { await resume.mark() }
        await source.applySettings(mode: .leader, nodeName: "Current", leaderAddress: "", listenPort: 48108, sharedSecret: "mesh", leaderTerm: 2)
        await target.setHandbackCatchupHandler { _, _ in false }
        await target.applySettings(mode: .standby, nodeName: "Returning", leaderAddress: "http://127.0.0.1:48108", listenPort: 48109, sharedSecret: "mesh", leaderTerm: 2)
        try? await Task.sleep(for: .milliseconds(400))
        let handedBack = await target.requestCoordinatedHandback()
        let resumed = await resume.called
        let owns = await source.hasActiveOwnership()
        XCTAssertFalse(handedBack)
        XCTAssertTrue(resumed)
        XCTAssertTrue(owns)
        await target.stopAll()
        await source.stopAll()
    }

    func testOffloadWorksWhenWorkerCannotBeReachedInbound() async {
        let primary = ClusterCoordinator()
        let backup = ClusterCoordinator()
        await primary.configureHandlers(aiHandler: { _, _, _, _ in "local-fallback" }, wikiHandler: { _, _ in nil },
            onSnapshot: { _ in }, onJobLog: { _ in }, onSync: { _ in }, meshHandler: { _ in nil }, conversationFetcher: { _, _ in ([], false) })
        await backup.configureHandlers(aiHandler: { _, _, _, _ in "outbound-worker-result" }, wikiHandler: { _, _ in nil },
            onSnapshot: { _ in }, onJobLog: { _ in }, onSync: { _ in }, meshHandler: { _ in nil }, conversationFetcher: { _, _ in ([], false) })
        await primary.applySettings(mode: .leader, nodeName: "Dispatch", leaderAddress: "", listenPort: 48110, sharedSecret: "mesh", leaderTerm: 1)
        await primary.setOffloadPolicy(workerOffloadEnabled: true, aiReplies: true, wikiLookups: false)
        await backup.setPublicMeshAddress("https://127.0.0.1:1")
        await backup.applySettings(mode: .standby, nodeName: "OutboundOnly", leaderAddress: "http://127.0.0.1:48110", listenPort: 48111, sharedSecret: "mesh", leaderTerm: 1)
        for _ in 0..<100 {
            if !(await primary.registeredNodeInfo()).isEmpty { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        let result = await primary.generateAIReply(messages: [])
        XCTAssertEqual(result, "outbound-worker-result")
        let role = await backup.currentSnapshot().mode
        XCTAssertEqual(role, .standby)
        await backup.stopAll()
        await primary.stopAll()
    }

    func testWebUIProxyStillRequiresMeshAuthentication() async {
        let node = ClusterCoordinator()
        let server = AdminWebServer()
        await node.applySettings(mode: .standby, nodeName: "PublicBackup", leaderAddress: "http://127.0.0.1:48100", listenPort: 48112, sharedSecret: "mesh")
        await server.setMeshRequestHandler { data, peer in await node.processHTTPRequest(data, remoteHost: peer) }
        let unsigned = Data("GET /v1/mesh/health HTTP/1.1\r\nHost: backup.example.com\r\n\r\n".utf8)
        let denied = await server.testProcessRequest(unsigned)
        XCTAssertEqual(status(denied), 401)
        let headers = await node.testMakeHMACHeaders(method: "GET", path: "/v1/mesh/health")
        var signed = "GET /v1/mesh/health HTTP/1.1\r\nHost: backup.example.com\r\n"
        for (key, value) in headers { signed += "\(key): \(value)\r\n" }
        let allowed = await server.testProcessRequest(Data((signed + "\r\n").utf8))
        XCTAssertEqual(status(allowed), 200)
        await node.stopAll()
    }

    func testOpaqueConversationCursorsAdvanceChronologicallyAndKeepScope() async {
        let store = ConversationStore()
        let later = MemoryRecord(id: "a-uuid", scope: .directMessageUser("user"), userID: "user", content: "new", timestamp: Date(timeIntervalSince1970: 20), role: .assistant)
        let earlier = MemoryRecord(id: "z-uuid", scope: .directMessageUser("user"), userID: "user", content: "old", timestamp: Date(timeIntervalSince1970: 10), role: .user)
        await store.appendMeshRecordIfAbsent(earlier)
        await store.appendMeshRecordIfAbsent(later)
        await store.appendMeshRecordIfAbsent(later)
        let advances = await store.cursorIsAfter(later.id, previous: earlier.id)
        let regresses = await store.cursorIsAfter(earlier.id, previous: later.id)
        let messages = await store.messages(in: .directMessageUser("user"))
        let replay = await store.recordsSince(fromRecordID: "missing-after-restart", limit: 1)
        XCTAssertTrue(advances)
        XCTAssertFalse(regresses)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(replay.records.map(\.id), [earlier.id])
        XCTAssertTrue(replay.hasMore)
    }

    func testTimestampedReplicationCursorRejectsDelayedOlderPage() async {
        let node = ClusterCoordinator()
        await node.updateReplicationCursor(for: "Backup", lastSentRecordID: "z-old", term: 1)
        await node.updateReplicationCursor(for: "Backup", lastSentRecordID: "a-new", term: 1,
            lastSentRecordTimestamp: Date(timeIntervalSince1970: 20), fromRecordID: "z-old")
        await node.updateReplicationCursor(for: "Backup", lastSentRecordID: "z-old", term: 1,
            lastSentRecordTimestamp: Date(timeIntervalSince1970: 10), fromRecordID: "a-new")
        let cursor = await node.currentReplicationCursor(for: "Backup")
        XCTAssertEqual(cursor?.lastSentRecordID, "a-new")
        XCTAssertEqual(cursor?.lastSentRecordTimestamp, Date(timeIntervalSince1970: 20))
    }

    @MainActor
    func testRequestedHistoryPageFillsOlderGapWithoutRegressingLocalCursor() async {
        let model = AppModel(discordRESTSession: URLSession.shared)
        let latest = MemoryRecord(id: "a-latest", scope: .guildTextChannel("channel"), userID: "user", content: "latest", timestamp: Date(timeIntervalSince1970: 20), role: .user)
        let older = MemoryRecord(id: "z-older", scope: .guildTextChannel("channel"), userID: "user", content: "older", timestamp: Date(timeIntervalSince1970: 10), role: .user)
        await model.conversationStore.appendMeshRecordIfAbsent(latest)
        model.localLastMergedRecordID = latest.id
        let page = MeshSyncPayload(conversations: [older], leaderTerm: 0, cursorRecordID: older.id, fromCursorRecordID: "missing-prior-cursor")
        await model.handleMeshSync(page, paginate: false)
        let records = await model.conversationStore.allRecordsSorted()
        XCTAssertEqual(records.map(\.id), [older.id, latest.id])
        XCTAssertEqual(model.localLastMergedRecordID, latest.id)
        XCTAssertFalse(model.logs.lines.contains { $0.contains("gap detected") })
    }

    func testLeaseDeadlineClosesOutputWithoutRenewalTask() async {
        let service = DiscordService(aiService: DiscordAIService())
        await service.setOutputAllowed(true)
        await service.setOutputLeaseDeadline(ContinuousClock.now.advanced(by: .milliseconds(30)))
        try? await Task.sleep(for: .milliseconds(60))
        let allowed = await service.outputAllowed
        XCTAssertFalse(allowed)
    }

    func testWitnessNameChangePreservesLeaseAndStableIdentity() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WitnessNameURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); WitnessNameURLProtocol.setHandler(nil) }
        WitnessNameURLProtocol.setHandler { request in
            let data = WitnessNameURLProtocol.body(of: request)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(body["nodeID"] as? String, "stable-node-id")
            XCTAssertEqual(body["clusterID"] as? String, "cluster")
            let path = request.url!.lastPathComponent
            XCTAssertEqual(body["nodeName"] as? String, path == "acquire" ? "Primary Mac" : "Office Mac")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let reply = path == "release" ? #"{"released":true}"# : #"{"ownerNodeID":"stable-node-id","term":4,"expiresInSeconds":30}"#
            return (response, Data(reply.utf8))
        }
        let settings = MeshWitnessConfiguration(endpoint: "https://witness.example.com", clusterID: "cluster", token: String(repeating: "t", count: 32))
        let client = MeshWitnessClient(session: session)
        await client.configure(settings, nodeID: "stable-node-id", nodeName: " Primary Mac ")
        let term = await client.acquire(minimumTerm: 3)
        XCTAssertEqual(term, 4)
        let existingDeadline = await client.leaseDeadline()
        let before = try XCTUnwrap(existingDeadline)
        await client.configure(settings, nodeID: "stable-node-id", nodeName: "Office Mac")
        let afterRename = await client.leaseDeadline()
        XCTAssertEqual(afterRename, before)
        let renewed = await client.renew(term: 4)
        XCTAssertTrue(renewed)
        await client.release(term: 4)
        let afterRelease = await client.leaseDeadline()
        XCTAssertNil(afterRelease)
    }

    func testInvalidWitnessDisplayNameIsOmittedWithoutBlockingOwnership() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WitnessNameURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); WitnessNameURLProtocol.setHandler(nil) }
        WitnessNameURLProtocol.setHandler { request in
            let body = try JSONSerialization.jsonObject(with: WitnessNameURLProtocol.body(of: request)) as? [String: Any]
            XCTAssertNil(body?["nodeName"])
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"ownerNodeID":"stable-node-id","term":1,"expiresInSeconds":30}"#.utf8))
        }
        let client = MeshWitnessClient(session: session)
        let settings = MeshWitnessConfiguration(endpoint: "https://witness.example.com", clusterID: "cluster", token: String(repeating: "t", count: 32))
        await client.configure(settings, nodeID: "stable-node-id", nodeName: "two\nlines")
        let acquired = await client.acquire(minimumTerm: 0)
        XCTAssertEqual(acquired, 1)
    }

    func testDelayedGrantsCannotCrossWitnessConfiguration() async {
        for action in ["acquire", "renew"] {
            let pending = PendingWitnessReply()
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [DelayedWitnessURLProtocol.self]
            let session = URLSession(configuration: configuration)
            let client = MeshWitnessClient(session: session)
            let original = MeshWitnessConfiguration(endpoint: "https://old.example.com", clusterID: "old-service", token: String(repeating: "a", count: 43))
            await client.configure(original, nodeID: "node-a")
            DelayedWitnessURLProtocol.setHandler { request in
                if request.request.url?.lastPathComponent == action { pending.capture(request) }
                else { request.reply() }
            }
            if action == "renew" {
                let term = await client.acquire(minimumTerm: 1)
                XCTAssertEqual(term, 7)
            }
            let operation = Task {
                if action == "acquire" { return await client.acquire(minimumTerm: 1) != nil }
                return await client.renew(term: 7)
            }
            await fulfillment(of: [pending.started], timeout: 2)
            await client.configure(.init(endpoint: "https://new.example.com", clusterID: "new-service", token: String(repeating: "b", count: 43)), nodeID: "node-a")
            pending.reply()
            let accepted = await operation.value
            let deadline = await client.leaseDeadline()
            XCTAssertFalse(accepted, action)
            XCTAssertNil(deadline, action)
            session.invalidateAndCancel()
            DelayedWitnessURLProtocol.setHandler(nil)
        }
    }

    func testReleaseFencesPendingRenewal() async {
        let pending = PendingWitnessReply()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DelayedWitnessURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); DelayedWitnessURLProtocol.setHandler(nil) }
        DelayedWitnessURLProtocol.setHandler { request in
            if request.request.url?.lastPathComponent == "renew" { pending.capture(request) }
            else { request.reply() }
        }
        let client = MeshWitnessClient(session: session)
        await client.configure(.init(endpoint: "https://ruru.example.com", clusterID: "service", token: String(repeating: "a", count: 43)), nodeID: "node-a")
        let term = await client.acquire(minimumTerm: 1)
        XCTAssertEqual(term, 7)
        let renewal = Task { await client.renew(term: 7) }
        await fulfillment(of: [pending.started], timeout: 2)
        await client.release(term: 7)
        pending.reply()
        let renewed = await renewal.value
        let deadline = await client.leaseDeadline()
        XCTAssertFalse(renewed)
        XCTAssertNil(deadline)
    }

    func testOldReleaseCompletionPreservesNewServiceLease() async {
        let pending = PendingWitnessReply()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DelayedWitnessURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); DelayedWitnessURLProtocol.setHandler(nil) }
        DelayedWitnessURLProtocol.setHandler { request in
            if request.request.url?.lastPathComponent == "release" { pending.capture(request) }
            else { request.reply() }
        }
        let client = MeshWitnessClient(session: session)
        await client.configure(.init(endpoint: "https://old.example.com", clusterID: "old", token: String(repeating: "a", count: 43)), nodeID: "node-a")
        _ = await client.acquire(minimumTerm: 1)
        let release = Task { await client.release(term: 7) }
        await fulfillment(of: [pending.started], timeout: 2)
        await client.configure(.init(endpoint: "https://new.example.com", clusterID: "new", token: String(repeating: "b", count: 43)), nodeID: "node-a")
        let term = await client.acquire(minimumTerm: 1)
        XCTAssertEqual(term, 7)
        let before = await client.leaseDeadline()
        XCTAssertNotNil(before)
        pending.reply()
        await release.value
        let after = await client.leaseDeadline()
        XCTAssertEqual(after, before)
    }
}

final class MeshWitnessRecoveryTests: XCTestCase {
    private actor Authority {
        var available = true
        var term = 0
        func setAvailable(_ value: Bool) { available = value }
        func observeOtherOwner() { term += 1 }
        func acquire(_ minimumTerm: Int) -> Int? {
            guard available else { return nil }
            // Match Ruru LeaseStore: increment max(stored, requested).
            term = max(term, minimumTerm) + 1
            return term
        }
        func renew(_ expected: Int) -> Bool { available && expected == term }
    }

    private func primary(port: Int, onPromotion: @escaping @Sendable () async -> Void = {}) async -> (ClusterCoordinator, Authority) {
        let node = ClusterCoordinator()
        let authority = Authority()
        await node.configureHandlers(aiHandler: { _, _, _, _ in nil }, wikiHandler: { _, _ in nil }, onSnapshot: { _ in }, onJobLog: { _ in }, onSync: { _ in }, meshHandler: { _ in nil }, conversationFetcher: { _, _ in ([], false) }, onPromotion: onPromotion)
        await node.setOwnershipHandlers(acquire: { await authority.acquire($0) }, renew: { await authority.renew($0) }, release: { _ in })
        await node.applySettings(mode: .leader, nodeName: "Lone Primary", leaderAddress: "", listenPort: port, sharedSecret: "mesh")
        // A lone Primary has no replicated snapshot from a peer. Resuming its
        // existing local state must not require that failover-only prerequisite.
        await node.setPromotionReadinessHandler { "no peer snapshot" }
        return (node, authority)
    }

    func testLonePrimaryAutomaticallyReacquiresAfterWitnessReturns() async {
        let promoted = expectation(description: "Local Primary resumed by retry loop")
        let (node, authority) = await primary(port: 48301, onPromotion: { promoted.fulfill() })
        let before = await node.currentLeaderTerm()
        await authority.setAvailable(false)
        await node.renewOwnershipForTesting()
        let demoted = await node.currentSnapshot()
        let ownsAfterFailure = await node.hasActiveOwnership()
        XCTAssertEqual(demoted.mode, .standby)
        XCTAssertFalse(ownsAfterFailure)
        await node.resumeLocalOwnershipForTesting()
        let ownsWhileUnavailable = await node.hasActiveOwnership()
        XCTAssertFalse(ownsWhileUnavailable)

        await authority.setAvailable(true)
        await fulfillment(of: [promoted], timeout: 8)
        let ownsAfterRecovery = await node.hasActiveOwnership()
        let after = await node.currentLeaderTerm()
        XCTAssertTrue(ownsAfterRecovery)
        XCTAssertGreaterThan(after, before)
        await node.stopAll()
    }

    func testStoppedPrimaryDoesNotRecoverAutomatically() async {
        let (node, authority) = await primary(port: 48302)
        await authority.setAvailable(false)
        await node.renewOwnershipForTesting()
        await node.setDesiredBotRunning(false)
        await node.stopAll()
        await authority.setAvailable(true)
        await node.resumeLocalOwnershipForTesting()
        let owns = await node.hasActiveOwnership()
        XCTAssertFalse(owns)
    }

    func testHigherPeerTermInvalidatesLocalOwnershipRecovery() async {
        let (node, authority) = await primary(port: 48303)
        await authority.setAvailable(false)
        await node.renewOwnershipForTesting()
        let term = await node.currentLeaderTerm()
        await node.updateLeaderTerm(term + 1)
        await authority.setAvailable(true)
        await node.resumeLocalOwnershipForTesting()
        let owns = await node.hasActiveOwnership()
        XCTAssertFalse(owns)
        await node.stopAll()
    }

    func testInterveningWitnessOwnershipRequiresPeerCatchup() async {
        let (node, authority) = await primary(port: 48305)
        await authority.setAvailable(false)
        await node.renewOwnershipForTesting()
        await authority.observeOtherOwner()
        await authority.setAvailable(true)
        await node.resumeLocalOwnershipForTesting()
        let owns = await node.hasActiveOwnership()
        let snapshot = await node.currentSnapshot()
        XCTAssertFalse(owns)
        XCTAssertTrue(snapshot.diagnostics.contains("peer catchup"))
        await node.stopAll()
    }

    func testStopDiscardsInFlightRecoveryGrant() async {
        actor PendingAcquire {
            let started: XCTestExpectation
            var continuation: CheckedContinuation<Int?, Never>?
            init(_ started: XCTestExpectation) { self.started = started }
            func acquire() async -> Int? {
                await withCheckedContinuation {
                    continuation = $0
                    started.fulfill()
                }
            }
            func finish(_ term: Int) { continuation?.resume(returning: term); continuation = nil }
        }
        let (node, authority) = await primary(port: 48304)
        await authority.setAvailable(false)
        await node.renewOwnershipForTesting()
        let term = await node.currentLeaderTerm()
        let started = expectation(description: "Recovery acquire is in flight")
        let pending = PendingAcquire(started)
        await node.setOwnershipHandlers(acquire: { _ in await pending.acquire() }, renew: { _ in false }, release: { _ in })
        let recovery = Task { await node.resumeLocalOwnershipForTesting() }
        await fulfillment(of: [started], timeout: 2)
        await node.setDesiredBotRunning(false)
        await node.stopAll()
        await pending.finish(term + 1)
        await recovery.value
        let owns = await node.hasActiveOwnership()
        let finalTerm = await node.currentLeaderTerm()
        XCTAssertFalse(owns)
        XCTAssertEqual(finalTerm, term)
    }
}

private final class PendingWitnessReply: @unchecked Sendable {
    let started = XCTestExpectation(description: "Witness request is in flight")
    private let lock = NSLock()
    private var pending: DelayedWitnessURLProtocol?

    func capture(_ request: DelayedWitnessURLProtocol) {
        lock.withLock { pending = request }
        started.fulfill()
    }

    func reply() {
        let request = lock.withLock { let value = pending; pending = nil; return value }
        request?.reply()
    }
}

private final class DelayedWitnessURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: (@Sendable (DelayedWitnessURLProtocol) -> Void)?

    static func setHandler(_ value: (@Sendable (DelayedWitnessURLProtocol) -> Void)?) {
        lock.withLock { handler = value }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.lock.withLock({ Self.handler }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        handler(self)
    }
    override func stopLoading() {}

    func reply() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let body = request.url?.lastPathComponent == "release"
            ? #"{"released":true}"# : #"{"ownerNodeID":"node-a","term":7,"expiresInSeconds":30}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class WitnessNameURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func setHandler(_ value: ((URLRequest) throws -> (HTTPURLResponse, Data))?) {
        lock.withLock { handler = value }
    }
    static func body(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            result.append(contentsOf: buffer.prefix(count))
        }
        return result
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.lock.withLock({ Self.handler }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
