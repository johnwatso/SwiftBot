import CryptoKit
import RuruClient
import os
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

    func testLeaderNotificationPersistsTermAndAddressBeforeSuccess() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let node = ClusterCoordinator(recoveryURL: url)
        await node.applySettings(mode: .standalone, nodeName: "Follower", leaderAddress: "", listenPort: 0, sharedSecret: "mesh")
        let change = MeshLeaderChangedPayload(
            term: 9, leaderAddress: "http://127.0.0.1:48100", leaderNodeName: "Owner", sharedSecret: "mesh"
        )
        let body = try JSONEncoder().encode(change)
        let path = "/v1/mesh/leader-changed"
        let reply = await request(node, path: path, body: body)
        XCTAssertEqual(status(reply), 200)
        let checkpoint = try MeshRecoveryState.load(from: url)
        XCTAssertEqual(checkpoint.leaderAddress, change.leaderAddress)
        XCTAssertEqual(checkpoint.term, 9)
        await node.stopAll()

        let restarted = ClusterCoordinator(recoveryURL: url)
        await restarted.applySettings(mode: .standalone, nodeName: "Follower", leaderAddress: "", listenPort: 0, sharedSecret: "mesh", leaderTerm: 1)
        let repeated = await request(restarted, path: path, body: body)
        XCTAssertEqual(status(repeated), 409)
        let term = await restarted.currentLeaderTerm()
        XCTAssertEqual(term, 9)
        await restarted.stopAll()
    }

    func testInterruptedLeaderNotificationCanRetryAfterStorageRepair() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("state.json")
        let node = ClusterCoordinator(recoveryURL: url)
        await node.applySettings(mode: .standalone, nodeName: "Follower", leaderAddress: "", listenPort: 0, sharedSecret: "mesh")
        let change = MeshLeaderChangedPayload(
            term: 3, leaderAddress: "http://127.0.0.1:48100", leaderNodeName: "Owner", sharedSecret: "mesh"
        )
        let body = try JSONEncoder().encode(change)
        let path = "/v1/mesh/leader-changed"
        let failed = await request(node, path: path, body: body)
        XCTAssertEqual(status(failed), 503)
        let term = await node.currentLeaderTerm()
        XCTAssertEqual(term, 0)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let accepted = await request(node, path: path, body: body)
        XCTAssertEqual(status(accepted), 200)
        XCTAssertEqual(try MeshRecoveryState.load(from: url).term, 3)
        await node.stopAll()
    }

    func testUnreadableCheckpointBlocksLeadershipWithoutOverwritingOriginal() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let original = Data(#"{"term":9,"leaderAddress":"#.utf8)
        try original.write(to: url)
        let node = ClusterCoordinator(recoveryURL: url)
        await node.applySettings(mode: .leader, nodeName: "Returning", leaderAddress: "", listenPort: 0, sharedSecret: "mesh")
        let owns = await node.hasActiveOwnership()
        XCTAssertFalse(owns)
        XCTAssertEqual(try Data(contentsOf: url), original)
        await node.stopAll()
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

    func testCredentialResponseCarriesAnOptionalRuruConnectionForNewStandbys() throws {
        let witness = MeshWitnessConfiguration(endpoint: "https://ruru.example.com", clusterID: "swiftbot",
                                                token: String(repeating: "t", count: 40))
        let payload = MeshCredentialsResponse(discordToken: "protected-token", authorizedCredentialGrants: [], ruruWitness: witness)
        let decoded = try JSONDecoder().decode(MeshCredentialsResponse.self, from: JSONEncoder().encode(payload))
        XCTAssertEqual(decoded.ruruWitness, witness)
        XCTAssertTrue(decoded.ruruWitness?.isValid == true)

        var oldShape = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])
        oldShape.removeValue(forKey: "ruruWitness")
        let older = try JSONDecoder().decode(MeshCredentialsResponse.self,
                                             from: JSONSerialization.data(withJSONObject: oldShape))
        XCTAssertNil(older.ruruWitness, "Older Primaries remain compatible")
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
        await node.setOwnershipHandlers(acquire: { _ in nil }, renew: { _ in .lost }, release: { _ in })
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
        let sourcePort = MeshTestPorts.free()
        let sourceURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let targetURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: sourceURL)
            try? FileManager.default.removeItem(at: targetURL)
        }
        let source = ClusterCoordinator(recoveryURL: sourceURL)
        let target = ClusterCoordinator(recoveryURL: targetURL)
        await source.configureHandlers(aiHandler: { _, _, _, _ in nil }, wikiHandler: { _, _ in nil }, onSnapshot: { _ in }, onJobLog: { _ in }, onSync: { _ in }, meshHandler: { _ in nil }, conversationFetcher: { _, _ in ([], false) })
        await source.setHandbackDrainHandler { await order.append("freeze"); return true }
        await source.setDemotionHandler { await order.append("source-closed") }
        await source.applySettings(mode: .leader, nodeName: "Temporary", leaderAddress: "", listenPort: sourcePort, sharedSecret: "mesh", leaderTerm: 4)
        let sourceListening = await source.waitUntilListeningForTesting()
        XCTAssertTrue(sourceListening)
        let targetPort = MeshTestPorts.free()
        await target.setPublicMeshAddress("http://127.0.0.1:\(targetPort)")
        await target.configureHandlers(aiHandler: { _, _, _, _ in nil }, wikiHandler: { _, _ in nil }, onSnapshot: { _ in }, onJobLog: { _ in }, onSync: { _ in }, meshHandler: { _ in nil }, conversationFetcher: { _, _ in ([], false) }, onPromotion: { await order.append("target-open") })
        await target.setHandbackCatchupHandler { _, term in await order.append("catchup"); return term == 4 }
        await target.applySettings(mode: .standby, nodeName: "Preferred", leaderAddress: "http://127.0.0.1:\(sourcePort)", listenPort: targetPort, sharedSecret: "mesh", leaderTerm: 4)
        let targetListening = await target.waitUntilListeningForTesting()
        XCTAssertTrue(targetListening)
        for _ in 0..<60 where !(await source.registeredWorkerNamesForTesting()).contains("Preferred") {
            try? await Task.sleep(for: .milliseconds(50))
        }
        let result = await target.requestCoordinatedHandback()
        let sourceRole = await source.currentSnapshot().mode
        let targetRole = await target.currentSnapshot().mode
        let events = await order.events
        XCTAssertTrue(result)
        XCTAssertEqual(sourceRole, .standby)
        XCTAssertEqual(targetRole, .leader)
        XCTAssertEqual(Array(events.prefix(4)), ["freeze", "catchup", "source-closed", "target-open"])
        XCTAssertEqual(try MeshRecoveryState.load(from: sourceURL).term, 5)
        XCTAssertEqual(try MeshRecoveryState.load(from: sourceURL).leaderAddress, "http://127.0.0.1:\(targetPort)")
        XCTAssertEqual(try MeshRecoveryState.load(from: targetURL).term, 5)
        await target.stopAll()
        await source.stopAll()
    }

    /// A Standby that starts before its Primary is listening must not wait out
    /// the 30 s registration heartbeat once the Primary comes up.
    func testStandbyRegistersSoonAfterPrimaryStartsListening() async {
        let primaryPort = MeshTestPorts.free()
        let primary = ClusterCoordinator()
        let standby = ClusterCoordinator()
        await standby.applySettings(mode: .standby, nodeName: "Early", leaderAddress: "http://127.0.0.1:\(primaryPort)", listenPort: MeshTestPorts.free(), sharedSecret: "mesh", leaderTerm: 1)
        try? await Task.sleep(for: .milliseconds(300))
        await primary.applySettings(mode: .leader, nodeName: "Late", leaderAddress: "", listenPort: primaryPort, sharedSecret: "mesh", leaderTerm: 1)
        var registered = false
        for _ in 0..<100 where !registered {
            registered = await primary.registeredWorkerNamesForTesting().contains("Early")
            if !registered { try? await Task.sleep(for: .milliseconds(50)) }
        }
        XCTAssertTrue(registered)
        await standby.stopAll()
        await primary.stopAll()
    }

    func testFailedCatchupUnfreezesCurrentOwner() async {
        actor Resume { var called = false; func mark() { called = true } }
        let resume = Resume()
        let sourcePort = MeshTestPorts.free()
        let source = ClusterCoordinator()
        let target = ClusterCoordinator()
        await source.setHandbackDrainHandler { true }
        await source.setHandbackResumeHandler { await resume.mark() }
        await source.applySettings(mode: .leader, nodeName: "Current", leaderAddress: "", listenPort: sourcePort, sharedSecret: "mesh", leaderTerm: 2)
        let sourceListening = await source.waitUntilListeningForTesting()
        XCTAssertTrue(sourceListening)
        let targetPort = MeshTestPorts.free()
        await target.setPublicMeshAddress("http://127.0.0.1:\(targetPort)")
        await target.setHandbackCatchupHandler { _, _ in false }
        await target.applySettings(mode: .standby, nodeName: "Returning", leaderAddress: "http://127.0.0.1:\(sourcePort)", listenPort: targetPort, sharedSecret: "mesh", leaderTerm: 2)
        let targetListening = await target.waitUntilListeningForTesting()
        XCTAssertTrue(targetListening)
        for _ in 0..<60 where !(await source.registeredWorkerNamesForTesting()).contains("Returning") {
            try? await Task.sleep(for: .milliseconds(50))
        }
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
        let primaryPort = MeshTestPorts.free()
        let primary = ClusterCoordinator()
        let backup = ClusterCoordinator()
        await primary.configureHandlers(aiHandler: { _, _, _, _ in "local-fallback" }, wikiHandler: { _, _ in nil },
            onSnapshot: { _ in }, onJobLog: { _ in }, onSync: { _ in }, meshHandler: { _ in nil }, conversationFetcher: { _, _ in ([], false) })
        await backup.configureHandlers(aiHandler: { _, _, _, input in
            if let profile = input.profile, input.tools == nil {
                return profile.customTone + (input.context ?? "")
            }
            if let tools = input.tools {
                return try? await tools.lookup(.voiceHistory("Gabe"))
            }
            return input.context.map { "worker received \($0)" } ?? "outbound-worker-result"
        }, wikiHandler: { _, _ in nil },
            onSnapshot: { _ in }, onJobLog: { _ in }, onSync: { _ in }, meshHandler: { _ in nil }, conversationFetcher: { _, _ in ([], false) })
        await primary.applySettings(mode: .leader, nodeName: "Dispatch", leaderAddress: "", listenPort: primaryPort, sharedSecret: "mesh", leaderTerm: 1)
        let primaryListening = await primary.waitUntilListeningForTesting()
        XCTAssertTrue(primaryListening)
        await primary.setOffloadPolicy(workerOffloadEnabled: true, aiReplies: true, wikiLookups: false)
        await backup.setPublicMeshAddress("https://127.0.0.1:1")
        await backup.applySettings(mode: .standby, nodeName: "OutboundOnly", leaderAddress: "http://127.0.0.1:\(primaryPort)", listenPort: MeshTestPorts.free(), sharedSecret: "mesh", leaderTerm: 1)
        for _ in 0..<100 {
            if !(await primary.registeredNodeInfo()).isEmpty { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        let result = await primary.generateAIReply(messages: [])
        XCTAssertEqual(result, "outbound-worker-result")
        let tools = AIChatTools(enabled: [.voiceHistory], read: { query in
            .init(context: query == .voiceHistory("Gabe") ? "owner facts" : "unexpected read")
        })
        let grounded = await primary.generateAIReply(messages: [], tools: tools)
        XCTAssertEqual(grounded, "worker received owner facts")
        let styled = await primary.generateAIReply(messages: [], profile: .init(tone: .custom, customTone: "Dry wit"))
        XCTAssertEqual(styled, "Dry wit")
        let followUpTools = AIChatTools(enabled: [.voiceHistory], read: { _ in .init(context: "facts") })
        let styledFacts = await primary.generateAIReply(messages: [], tools: followUpTools, profile: .init(tone: .custom, customTone: "Warm "))
        XCTAssertEqual(styledFacts, "Warm facts")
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
        await service.setOutputLeaseDeadline(.now - .milliseconds(1))
        let allowed = await service.outputAllowed
        XCTAssertFalse(allowed)
    }

    func testRuruFingerprintOmitsTheToken() {
        let witness = MeshWitnessConfiguration(endpoint: "https://Ruru.Example.com/", clusterID: "swiftmesh", token: String(repeating: "s", count: 40))
        XCTAssertEqual(witness.ownershipFingerprint, "swiftmesh@ruru.example.com")
        XCTAssertNil(MeshWitnessConfiguration().ownershipFingerprint)
    }

    func testSharedDiscoveryExpiresStandbyEvidenceAndForgetsItOnReconfiguration() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WitnessNameURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); WitnessNameURLProtocol.setHandler(nil) }
        WitnessNameURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.path, "/v1/service")
            XCTAssertEqual(request.httpMethod, "GET")
            let reply = #"{"version":1,"authority":"Ruru","clusterID":"cluster","leaseSeconds":30,"recoverySeconds":0,"capabilities":{"standbyEvidence":{"version":1,"enabled":true}},"standbyEvidence":{"readyCount":1,"automaticFailover":true,"validForSeconds":20}}"#
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(reply.utf8))
        }
        let client = MeshWitnessClient(session: session)
        await client.configure(.init(endpoint: "https://ruru.example.com", clusterID: "cluster", token: String(repeating: "t", count: 32)), nodeID: "local")
        _ = try await client.describeService()
        let current = await client.standbySnapshot()
        XCTAssertEqual(current?.0.readyCount, 1)
        let stale = await client.standbySnapshot(now: .now + .seconds(21))
        XCTAssertNil(stale)
        await client.configure(.init(), nodeID: "replacement")
        let replaced = await client.standbySnapshot()
        XCTAssertNil(replaced)
    }

    func testStandbyReportsAuthenticatedPresenceWithoutAcquiringOwnership() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WitnessNameURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); WitnessNameURLProtocol.setHandler(nil) }
        WitnessNameURLProtocol.setHandler { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + String(repeating: "t", count: 32))
            let reply: String
            switch request.url!.path {
            case "/v1/service":
                reply = #"{"version":1,"authority":"Ruru","clusterID":"cluster","capabilities":{"participantPresence":{"version":1,"enabled":true}}}"#
            case "/v1/participants/report":
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: WitnessNameURLProtocol.body(of: request)) as? [String: Any])
                XCTAssertEqual(body["version"] as? Int, 1)
                XCTAssertEqual(body["clusterID"] as? String, "cluster")
                XCTAssertEqual(body["nodeID"] as? String, "stable-backup")
                XCTAssertEqual(body["nodeName"] as? String, "JohnBook Pro")
                XCTAssertEqual(body["role"] as? String, "standby")
                XCTAssertEqual(body["webUIURL"] as? String, "https://failover.website.example")
                XCTAssertNil(body["term"])
                reply = #"{"version":1,"accepted":true}"#
            default:
                XCTFail("Presence must not acquire ownership: \(request.url!.path)")
                reply = "{}"
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(reply.utf8))
        }
        let client = MeshWitnessClient(session: session)
        await client.configure(.init(endpoint: "https://ruru.example.com", clusterID: "cluster", token: String(repeating: "t", count: 32)),
                               nodeID: "stable-backup", nodeName: "JohnBook Pro")
        let accepted = await client.reportPresence(role: .standby, webUIURL: "https://Failover.Website.Example:443/")
        XCTAssertTrue(accepted)
    }

    @MainActor
    func testPostImportReportRequiresAnArmedCurrentRecoverySession() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WitnessNameURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); WitnessNameURLProtocol.setHandler(nil) }
        let reported = OSAllocatedUnfairLock(initialState: [Bool]())
        WitnessNameURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.path, "/v1/service/candidate")
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: WitnessNameURLProtocol.body(of: request)) as? [String: Any])
            let ready = try XCTUnwrap(payload["ready"] as? Bool)
            reported.withLock { $0.append(ready) }
            let reply = #"{"running":true,"revision":1,"selectedNodeID":"owner","automaticFailback":true}"#
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(reply.utf8))
        }
        let model = AppModel()
        model.settings.requiredRuruService = "test"
        model.settings.clusterMode = .standby
        model.meshLocalNodeID = "a"
        let client = RuruLeaseClient(configuration: .init(endpoint: URL(string: "https://fixture.invalid")!,
            clusterID: "test", nodeID: "a", token: String(repeating: "T", count: 40)), session: session)
        model.ruruLeaseClient = client
        model.ruruSyncState.verifiedTerm = 5
        model.ruruSyncState.lastOwnerTerm = 5
        let coordinator = model.cluster
        await coordinator.setDesiredBotRunning(false)
        await coordinator.setRuruManaged(true)
        await coordinator.setPromotionReadinessHandler { nil }
        await coordinator.setOwnershipHandlers(acquire: { _ in nil }, renew: { _ in .lost }, release: { _ in },
                                               witnessFingerprint: "test@fixture.invalid")
        await coordinator.applySettings(mode: .standby, nodeName: "A", leaderAddress: "", listenPort: 0, sharedSecret: "")
        for phase in ["cold", "armed", "import", "stop", "termination"] {
            await coordinator.setDesiredBotRunning(phase != "cold" && phase != "stop")
            model.ruruSyncState.importing = phase == "import"
            model.isTerminating = phase == "termination"
            do {
                _ = try await model.submitRuruCandidate(.confirmImport(5), client: client)
                XCTAssertEqual(phase, "armed")
            } catch RuruError.ownershipLost {
                XCTAssertNotEqual(phase, "armed")
            }
        }
        _ = try await model.submitRuruCandidate(.withdraw, client: client)
        XCTAssertEqual(reported.withLock { $0 }, [true, false])
        await coordinator.stopAll()
    }

    @MainActor
    func testPermanentDiscordRejectionRevokesActivationWithoutReleasingOwnership() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WitnessNameURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); WitnessNameURLProtocol.setHandler(nil) }
        WitnessNameURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.path, "/v1/lease/acquire")
            let reply = #"{"ownerNodeID":"a","term":4,"leaseSessions":true,"expiresInSeconds":30}"#
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(reply.utf8))
        }
        let model = AppModel()
        model.settings.requiredRuruService = "test"
        model.settings.clusterMode = .standby
        model.meshLocalNodeID = "a"
        let client = RuruLeaseClient(configuration: .init(endpoint: URL(string: "https://fixture.invalid")!,
            clusterID: "test", nodeID: "a", token: String(repeating: "T", count: 40)), session: session)
        model.ruruLeaseClient = client
        let lease = try await client.acquire()
        await model.installRuruLease(lease, generation: model.ruruConnectionGeneration, deadline: lease.deadline)
        XCTAssertFalse(model.activationAllowsOutput)
        model.ruruSyncState.activation.permitted = true
        await model.service.setOutputAllowed(true)
        await model.discordActivationRejected(code: 4009)
        XCTAssertTrue(model.activationAllowsOutput)
        await model.discordActivationRejected(code: 4004)
        XCTAssertFalse(model.activationAllowsOutput)
        XCTAssertNil(model.service.voiceOutputGeneration())
        XCTAssertTrue(model.ruruActivationDiagnostics.contains("4004"))
        XCTAssertEqual(model.currentRuruLease, lease)
    }

    func testDiscoveredPresenceRejectsReplacedEndpointAndRetainsHTTPClass() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WitnessNameURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); WitnessNameURLProtocol.setHandler(nil) }
        let witness = MeshWitnessConfiguration(endpoint: "https://fixture.invalid", clusterID: "test",
                                               token: String(repeating: "T", count: 40))
        let client = MeshWitnessClient(session: session)
        await client.configure(witness, nodeID: "n")
        let count = OSAllocatedUnfairLock(initialState: 0)
        WitnessNameURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.path, "/v1/participants/report")
            count.withLock { $0 += 1 }
            return (HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!, Data())
        }
        do {
            try await client.submitPresence(role: .standby, webUIURL: nil, power: nil, expected: witness)
            XCTFail("Rejected presence marked accepted")
        } catch { XCTAssertEqual(RuruReportSample.failure(error), "HTTP 429") }
        var changed = witness
        changed.endpoint = "https://other.invalid"
        await client.configure(changed, nodeID: "n")
        do {
            try await client.submitPresence(role: .standby, webUIURL: nil, power: nil, expected: witness)
            XCTFail("Stale observation submitted to another authority")
        } catch is CancellationError {}
        XCTAssertEqual(count.withLock { $0 }, 1)
    }

    func testOperationalStatusReportsReadinessWithoutLeaseRequests() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WitnessNameURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); WitnessNameURLProtocol.setHandler(nil) }
        WitnessNameURLProtocol.setHandler { request in
            let reply: String
            switch request.url!.path {
            case "/v1/service":
                reply = #"{"version":1,"authority":"Ruru","clusterID":"cluster","leaseSeconds":300,"recoverySeconds":0,"capabilities":{"operationalStatus":{"version":1,"enabled":true}},"lease":null}"#
            case "/v1/operational-status/report":
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: WitnessNameURLProtocol.body(of: request)) as? [String: Any])
                XCTAssertEqual(body["nodeID"] as? String, "stable-backup")
                XCTAssertEqual(body["state"] as? String, "degraded")
                let components = try XCTUnwrap(body["components"] as? [[String: Any]])
                XCTAssertEqual(components.first { $0["id"] as? String == "peer-sync" }?["reasonCode"] as? String, "peer_unreachable")
                reply = #"{"version":1,"accepted":true}"#
            default:
                XCTFail("Operational status must not acquire or renew: \(request.url!.path)")
                reply = "{}"
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(reply.utf8))
        }
        let client = MeshWitnessClient(session: session)
        await client.configure(.init(endpoint: "https://ruru.example.com", clusterID: "cluster", token: String(repeating: "t", count: 32)),
                               nodeID: "stable-backup", nodeName: "Backup Mac")
        let readiness = MeshOperationalReadiness.evaluate(automationsLoaded: true, hasDiscordToken: true,
                                                           hasSnapshot: true, credentialsApproved: true,
                                                           peerState: .degraded, discordStatus: .running)
        XCTAssertEqual(readiness.state, .degraded)
        let accepted = await client.reportOperationalStatus(readiness)
        XCTAssertTrue(accepted)
    }

    func testGatewayReasonsDescribeOnlyTheReportedPhaseAndDoNotChangeReadiness() {
        let phases: [(BotStatus, String)] = [(.stopped, "not_connected"), (.connecting, "connecting"),
                                             (.reconnecting, "reconnecting"), (.running, "connected")]
        for (phase, label) in phases {
            for token in [true, false] {
                for passive in [true, false] {
                    let report = MeshOperationalReadiness.evaluate(
                        automationsLoaded: true, hasDiscordToken: token, hasSnapshot: true,
                        credentialsApproved: true, peerState: .ready, discordStatus: phase, passive: passive)
                    let gateway = report.components.first { $0.id == "discord" }
                    let expected: RuruOperationalState = !token ? .outdated : passive || phase == .running ? .ready : .unknown
                    XCTAssertEqual(report.state, expected)
                    XCTAssertEqual(gateway?.state, expected)
                    XCTAssertEqual(gateway?.reasonCode, !token ? "token_missing" : passive ? "standby" : label)
                }
            }
        }
    }

    func testOperationalReportingSkipsAnOlderRuruWithoutTheCapability() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WitnessNameURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); WitnessNameURLProtocol.setHandler(nil) }
        WitnessNameURLProtocol.setHandler { request in
            guard request.url!.path == "/v1/service" else {
                XCTFail("Unsupported operational status must not use a lease route or report endpoint: \(request.url!.path)")
                return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
            }
            let reply = #"{"version":1,"authority":"Ruru","clusterID":"cluster","leaseSeconds":30,"recoverySeconds":0,"capabilities":{"lease":{"version":1,"enabled":true}},"lease":null}"#
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(reply.utf8))
        }
        let client = MeshWitnessClient(session: session)
        await client.configure(.init(endpoint: "https://ruru.example.com", clusterID: "cluster", token: String(repeating: "t", count: 32)),
                               nodeID: "stable-backup", nodeName: "Backup Mac")
        let readiness = MeshOperationalReadiness.evaluate(automationsLoaded: true, hasDiscordToken: true,
                                                           hasSnapshot: true, credentialsApproved: true,
                                                           peerState: .ready, discordStatus: .running)
        let accepted = await client.reportOperationalStatus(readiness)
        XCTAssertFalse(accepted)
    }

    func testOperationalReadinessMapsSyncAndCredentialProblemsWithoutAuthorityEffects() {
        let readiness = MeshOperationalReadiness.evaluate(automationsLoaded: false, hasDiscordToken: false,
                                                           hasSnapshot: false, credentialsApproved: false,
                                                           peerState: .synchronizing, discordStatus: .stopped)
        XCTAssertEqual(readiness.state, .outdated)
        XCTAssertEqual(readiness.components.first { $0.id == "configuration" }?.state, .synchronizing)
        XCTAssertEqual(readiness.components.first { $0.id == "credentials" }?.reasonCode, "approval_missing")
    }

    func testPresenceWebsiteOmitsCredentialsAndInvalidAddresses() {
        XCTAssertEqual(MeshWitnessClient.reportedWebUIURL("https://Failover.Example.com:443/"), "https://failover.example.com")
        for value in ["http://example.com", "https://user:secret@example.com", "https://example.com?token=secret",
                      "https://example.com#secret", "https://example.com/login", "https://example.com)/[link]",
                      "https://example.com\n", String(repeating: "a", count: 257)] {
            XCTAssertNil(MeshWitnessClient.reportedWebUIURL(value), value)
        }
        XCTAssertNil(MeshWitnessClient.reportedWebUIURL(nil))
    }

    func testUnsupportedOrUnauthorizedPresenceReturnsFalse() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WitnessNameURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); WitnessNameURLProtocol.setHandler(nil) }
        for supported in [false, true] {
            WitnessNameURLProtocol.setHandler { request in
                let reply: String
                var status = 200
                switch request.url!.path {
                case "/v1/service":
                    reply = supported
                        ? #"{"version":1,"authority":"Ruru","clusterID":"cluster","capabilities":{"participantPresence":{"version":1,"enabled":true}}}"#
                        : #"{"version":1,"authority":"Ruru","clusterID":"cluster","capabilities":{"lease":{"version":1,"enabled":true}}}"#
                case "/v1/participants/report":
                    XCTAssertTrue(supported, "Old Ruru must not receive presence reports")
                    status = 401; reply = #"{"error":"unauthorized"}"#
                default: XCTFail("Unexpected route: \(request.url!.path)"); reply = "{}"
                }
                return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(reply.utf8))
            }
            let client = MeshWitnessClient(session: session)
            await client.configure(.init(endpoint: "https://ruru.example.com", clusterID: "cluster", token: String(repeating: "t", count: 32)), nodeID: "node")
            let reported = await client.reportPresence(role: .active)
            XCTAssertFalse(reported)
        }
    }

    func testInvalidWitnessDisplayNameIsOmittedFromPresence() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WitnessNameURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel(); WitnessNameURLProtocol.setHandler(nil) }
        WitnessNameURLProtocol.setHandler { request in
            let reply: String
            switch request.url!.path {
            case "/v1/service":
                reply = #"{"version":1,"authority":"Ruru","clusterID":"cluster","capabilities":{"participantPresence":{"version":1,"enabled":true}}}"#
            case "/v1/participants/report":
                let body = try JSONSerialization.jsonObject(with: WitnessNameURLProtocol.body(of: request)) as? [String: Any]
                XCTAssertNil(body?["nodeName"])
                reply = #"{"version":1,"accepted":true}"#
            default:
                XCTFail("Unexpected route: \(request.url!.path)"); reply = "{}"
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(reply.utf8))
        }
        let client = MeshWitnessClient(session: session)
        let settings = MeshWitnessConfiguration(endpoint: "https://witness.example.com", clusterID: "cluster", token: String(repeating: "t", count: 32))
        await client.configure(settings, nodeID: "stable-node-id", nodeName: "two\nlines")
        let reported = await client.reportPresence(role: .unknown)
        XCTAssertTrue(reported)
    }

    func testRuruDeadlineClosesWritesEvenBeforeTheRenewalCallback() async {
        let coordinator = ClusterCoordinator()
        await coordinator.applySettings(mode: .leader, nodeName: "Primary", leaderAddress: "", listenPort: MeshTestPorts.free(), sharedSecret: "secret")
        await coordinator.setOwnershipDeadline(.now - .seconds(1))
        let owns = await coordinator.hasActiveOwnership()
        let writes = await coordinator.acceptsClusterWrites()
        XCTAssertFalse(owns)
        XCTAssertFalse(writes)
        await coordinator.stopAll()
    }

    func testRuruUnreachablePolicyStandbyAlwaysPausesWhenLeaseExpires() async {
        let coordinator = ClusterCoordinator()

        await coordinator.setOwnershipTimingForTesting(renewal: .seconds(3600), retry: .seconds(3600), recovery: .seconds(3600))
        await coordinator.setAutoReclaimPolicy(isConfiguredPrimary: false, afterHours: 0, automaticHandbackEnabled: true)
        await coordinator.setDesiredBotRunning(true)

        await coordinator.applySettings(mode: .leader, nodeName: "Failover", leaderAddress: "", listenPort: MeshTestPorts.free(), sharedSecret: "secret")
        await coordinator.setOwnershipHandlers(
            acquire: { term in max(term, 1) },
            renew: { _ in .unreachable(stillValid: false) },
            release: { _ in },
            witnessFingerprint: "cluster@ruru.example.com",
            preservingOwnership: false
        )

        await coordinator.renewOwnershipForTesting()
        let snapshot = await coordinator.currentSnapshot()
        let hasOwnership = await coordinator.hasActiveOwnership()
        XCTAssertEqual(snapshot.mode, .standby)
        XCTAssertFalse(hasOwnership)
        await coordinator.stopAll()
    }

    func testRuruUnreachablePolicyDemotesOnExplicitLoss() async {
        let coordinator = ClusterCoordinator()

        await coordinator.setOwnershipTimingForTesting(renewal: .seconds(3600), retry: .seconds(3600), recovery: .seconds(3600))
        await coordinator.setAutoReclaimPolicy(isConfiguredPrimary: true, afterHours: 0, automaticHandbackEnabled: true)
        await coordinator.setDesiredBotRunning(true)

        let acquiredOnce = OSAllocatedUnfairLock(initialState: false)
        await coordinator.applySettings(mode: .leader, nodeName: "Primary", leaderAddress: "", listenPort: MeshTestPorts.free(), sharedSecret: "secret")
        await coordinator.setOwnershipHandlers(
            acquire: { term in
                let shouldGrant = acquiredOnce.withLock { granted -> Bool in
                    guard !granted else { return false }
                    granted = true
                    return true
                }
                return shouldGrant ? max(term, 1) : nil
            },
            renew: { _ in .lost },
            release: { _ in },
            witnessFingerprint: "cluster@ruru.example.com",
            preservingOwnership: false
        )

        await coordinator.renewOwnershipForTesting()
        let snapshot = await coordinator.currentSnapshot()
        let hasOwnership = await coordinator.hasActiveOwnership()
        XCTAssertEqual(snapshot.mode, .standby)
        XCTAssertFalse(hasOwnership)
        await coordinator.stopAll()
    }

    func testDiscordServiceOutputAllowedRespectsPastDeadlinePolicy() async {
        let service = DiscordService()
        await service.setOutputAllowed(true)
        await service.setOutputLeaseDeadline(ContinuousClock.now - .seconds(5))

        let allowedDefault = await service.outputAllowed
        XCTAssertFalse(allowedDefault)

        await service.setOutputAllowed(true)
        let allowedAfterEnabling = await service.outputAllowed
        XCTAssertFalse(allowedAfterEnabling)

        // Explicit output gate off must always close output regardless of policy.
        await service.setOutputAllowed(false)
        let allowedWhenDisabled = await service.outputAllowed
        XCTAssertFalse(allowedWhenDisabled)
    }

    func testBotSettingsRuruUnreachablePolicyDefaultsAndRoundTrips() throws {
        let empty = try JSONDecoder().decode(BotSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(empty.clusterRuruUnreachablePolicy, .pauseOnLeaseExpiry)

        var custom = BotSettings()
        custom.clusterRuruUnreachablePolicy = .stayPrimary
        let encoded = try JSONEncoder().encode(custom)
        let decoded = try JSONDecoder().decode(BotSettings.self, from: encoded)
        XCTAssertEqual(decoded.clusterRuruUnreachablePolicy, .stayPrimary)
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

/// Two-node mesh tests used fixed listen ports, and `-test-iterations` rebinds
/// them while the previous iteration's listener may still hold the port. The
/// standby's first registration also races the owner's listener start. These
/// helpers give each pair fresh ports and let a test wait until a node is
/// actually listening, so registration doesn't depend on retry timing.
enum MeshTestPorts {
    /// A port the kernel just handed out as free. Binding and closing an
    /// unconnected socket leaves no TIME_WAIT behind.
    static func free() -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        precondition(fd >= 0, "socket() failed")
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = INADDR_ANY
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, length) == 0 && getsockname(fd, $0, &length) == 0
            }
        }
        precondition(bound, "bind()/getsockname() failed")
        return Int(UInt16(bigEndian: address.sin_port))
    }
}

extension ClusterCoordinator {
    /// Polls until the mesh listener reports ready. Returns false on timeout.
    /// The limit is generous because a full suite run can delay the listener
    /// by seconds; a ready listener still returns at once.
    func waitUntilListeningForTesting(timeout: Duration = .seconds(10)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if currentSnapshot().serverState == .listening { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return currentSnapshot().serverState == .listening
    }
}

extension MeshReliabilityTests {
    func testInitialLeaderReleasesGrantIfCheckpointCannotBeCreated() async throws {
        let missingFolder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let node = ClusterCoordinator(recoveryURL: missingFolder.appendingPathComponent("state.json"))
        let released = OSAllocatedUnfairLock(initialState: [Int]())
        await node.setOwnershipTimingForTesting(renewal: .seconds(3600), retry: .seconds(3600), recovery: .seconds(3600))
        await node.setOwnershipHandlers(
            acquire: { _ in 19 }, renew: { _ in .lost },
            release: { term in released.withLock { $0.append(term) } }
        )
        await node.setDesiredBotRunning(true)
        await node.applySettings(mode: .leader, nodeName: "Fixture", leaderAddress: "", listenPort: 0, sharedSecret: "fixture")
        let owned = await node.hasActiveOwnership()
        XCTAssertFalse(owned)
        XCTAssertTrue(released.withLock { $0.contains(19) })
        await node.stopAll()
    }
}
