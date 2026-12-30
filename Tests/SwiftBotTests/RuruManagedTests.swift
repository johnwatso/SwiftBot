import Foundation
import RuruClient
import XCTest
@testable import SwiftBot

final class RuruManagedTests: XCTestCase {
    @MainActor
    func testManagedStandbyOnboardsBeforeCredentialsWithoutGrantingOwnership() async throws {
        let app = AppModel()
        var settings = BotSettings()
        settings.token = ""
        settings.clusterMode = .standby
        XCTAssertFalse(app.onboardingCompleted(for: settings))
        settings.requiredRuruService = "test"
        XCTAssertTrue(app.onboardingCompleted(for: settings))
        app.settings = settings
        app.lastPublishedRole = .standby
        XCTAssertFalse(app.canPairBackup)
        XCTAssertFalse(app.shouldProcessPrimaryGatewayActions)
        XCTAssertFalse(app.meshHasValidLocalLease)
        let response = app.pairBackup(.init(operation: "start"), sessionID: "test")
        XCTAssertEqual(response.state, "failed")
        XCTAssertNil(app.backupPairing)
        XCTAssertNil(app.currentRuruLease)
        settings.clusterMode = .standalone
        XCTAssertFalse(app.onboardingCompleted(for: settings))
    }

    @MainActor
    func testAdoptingABackupExitsOnboardingBeforeSyncAndSurvivesReload() async throws {
        let old = MeshWitnessSettingsStore.load()
        defer { MeshWitnessSettingsStore.save(old) }
        let model = AppModel()
        let previousMesh = try await model.swiftMeshConfigStore.load()
        let previousSettings = try await model.store.load()
        model.settings.token = ""
        model.settings.clusterListenPort = 0
        model.settings.adminWebUI.enabled = false
        model.isOnboardingComplete = false
        let connection = MeshWitnessConfiguration(initialSource: false, endpoint: "https://127.0.0.1:1",
                                                  clusterID: "join-fixture", token: String(repeating: "B", count: 43))
        try await model.adoptRuruService(connection)
        XCTAssertTrue(model.isOnboardingComplete)
        XCTAssertEqual(model.settings.clusterMode, .standby)
        XCTAssertTrue(model.settings.token.isEmpty)
        XCTAssertFalse(model.shouldProcessPrimaryGatewayActions)
        XCTAssertNil(model.currentRuruLease)
        var reloaded = try await model.store.load()
        let persistedMesh = try await model.swiftMeshConfigStore.load()
        reloaded.swiftMeshSettings = try XCTUnwrap(persistedMesh)
        XCTAssertTrue(model.onboardingCompleted(for: reloaded))
        XCTAssertEqual(reloaded.requiredRuruService, connection.clusterID)
        XCTAssertTrue(reloaded.token.isEmpty)
        await model.stopBot()
        try await model.store.save(previousSettings)
        try await model.swiftMeshConfigStore.save(previousMesh ?? previousSettings.swiftMeshSettings)
    }

    func testBackupJoinBindsTheReplyToOneRequestAndOneInstallation() throws {
        let enrollment = MeshCredentialEnrollment(nodeID: UUID().uuidString, token: Data(repeating: 5, count: 32).base64EncodedString())
        let now = ContinuousClock.now
        let join = try BackupJoin(enrollment: enrollment, name: "Backup", now: now)
        let request = try BackupJoin.Request.decode(join.text, check: BackupJoin.fingerprint(join.text))
        XCTAssertEqual(request.nodeID, enrollment.nodeID)
        XCTAssertEqual(request.transferKey, try enrollment.transferIdentity().publicKey)
        XCTAssertThrowsError(try BackupJoin.Request.decode(join.text, check: "wrong"))
        var connection = MeshWitnessConfiguration(initialSource: false, endpoint: "https://ruru.example.test",
                                                  clusterID: "test", token: String(repeating: "X", count: 48))
        let reply = try BackupJoin.seal(connection, request: request, text: join.text)
        let check = BackupJoin.fingerprint(reply)
        XCTAssertFalse(reply.contains(connection.token))
        XCTAssertEqual(try join.open(reply, check: check, enrollment: enrollment), connection)
        XCTAssertThrowsError(try join.open(reply, check: "wrong", enrollment: enrollment))
        XCTAssertThrowsError(try join.open(reply, check: check, enrollment: enrollment, now: now + .seconds(900)))
        let other = try BackupJoin(enrollment: enrollment, name: "Backup")
        XCTAssertThrowsError(try other.open(reply, check: check, enrollment: enrollment))
        let changed = MeshCredentialEnrollment(nodeID: UUID().uuidString, token: enrollment.token)
        XCTAssertThrowsError(try join.open(reply, check: check, enrollment: changed))
        let altered = reply.prefix(16) + (reply.dropFirst(16).first == "a" ? "b" : "a") + reply.dropFirst(17)
        let tampered = String(altered)
        XCTAssertThrowsError(try join.open(tampered, check: BackupJoin.fingerprint(tampered), enrollment: enrollment))
        connection.initialSource = true
        XCTAssertThrowsError(try BackupJoin.seal(connection, request: request, text: join.text))
    }

    func testApplicationConfirmationRequiresCurrentActiveAndWritableGateway() {
        let ready = SwiftBotRecovery.Evidence(verifiedTerm: 42, gatewayRunning: true, applicationReady: true,
                                              activeOwner: true, outputAllowed: true, transferring: false)
        XCTAssertTrue(ready.permitsConfirmation(term: 42))
        XCTAssertFalse(ready.permitsConfirmation(term: 43))
        for field in [\SwiftBotRecovery.Evidence.gatewayRunning, \.applicationReady, \.activeOwner, \.outputAllowed] {
            var blocked = ready
            blocked[keyPath: field] = false
            XCTAssertFalse(blocked.permitsConfirmation(term: 42))
        }
        var moving = ready
        moving.transferring = true
        XCTAssertFalse(moving.permitsConfirmation(term: 42))
        var unsynced = ready
        unsynced.verifiedTerm = nil
        XCTAssertFalse(unsynced.permitsConfirmation(term: 42))
    }

    private func decision(_ selected: String?, revision: Int = 1, running: Bool = true) throws -> RuruServiceDecision {
        var data: [String: Any] = ["revision": revision, "running": running, "automaticFailback": false]
        data["selectedNodeID"] = selected
        return try JSONDecoder().decode(RuruServiceDecision.self, from: JSONSerialization.data(withJSONObject: data))
    }

    @MainActor
    func testStopDrainsImportAndRetiresThePreviousRecoveryGeneration() async {
        let model = AppModel()
        let original = model.ruruConnectionGeneration
        model.settings.clusterMode = .standby
        model.settings.requiredRuruService = "fixture"
        model.ruruSyncState.importing = true
        model.ruruSyncState.verifiedTerm = 1
        model.ruruSyncState.transferTo = "another"
        model.ruruSyncTask = Task {
            try? await Task.sleep(for: .seconds(2))
            XCTAssertTrue(Task.isCancelled)
            XCTAssertEqual(model.ruruConnectionGeneration, original)
        }
        await model.cluster.setDesiredBotRunning(false)
        await model.meshDidStop()
        XCTAssertNotEqual(model.ruruConnectionGeneration, original)
        XCTAssertNil(model.ruruSyncTask)
        XCTAssertNil(model.ruruSyncState.verifiedTerm)
        XCTAssertNil(model.ruruSyncState.transferTo)
        XCTAssertFalse(model.ruruSyncState.importing)
        XCTAssertTrue(model.hasCurrentConfiguration)
        XCTAssertFalse(model.activationAllowsOutput)
    }

    func testCandidateReadinessRequiresRunIntentAndReadableRecoveryBeforeSelection() async throws {
        let badState = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: badState) }
        try Data("broken".utf8).write(to: badState)
        for broken in [false, true] {
            let coordinator = ClusterCoordinator(recoveryURL: broken ? badState : nil)
            await coordinator.setDesiredBotRunning(false)
            await coordinator.setRuruManaged(true)
            await coordinator.setPromotionReadinessHandler { nil }
            await coordinator.setOwnershipHandlers(acquire: { _ in nil }, renew: { _ in .lost }, release: { _ in },
                                                   witnessFingerprint: "bot@ruru")
            await coordinator.applySettings(mode: .standby, nodeName: "A", leaderAddress: "", listenPort: 0, sharedSecret: "")
            let cold = await coordinator.canAdvertiseCandidate()
            XCTAssertFalse(cold)
            await coordinator.setDesiredBotRunning(true)
            let armed = await coordinator.canAdvertiseCandidate()
            let owner = await coordinator.canActivateDiscord()
            XCTAssertEqual(armed, !broken)
            XCTAssertFalse(owner)
            await coordinator.setDesiredBotRunning(false)
            let stopped = await coordinator.canAdvertiseCandidate()
            XCTAssertFalse(stopped)
            await coordinator.stopAll()
        }
    }

    @MainActor
    func testDiscordPreflightRecoversTransientFailureAndRefusesTerminalResponses() async {
        let valid = DiscordService.TokenValidationResult(isValid: true, userId: "test", username: "Fixture",
                                                         discriminator: nil, avatarURL: nil, errorCategory: nil, errorMessage: "")
        var attempts = 0
        var delays = [Duration]()
        let recovered = await DiscordActivation.validate(
            retryTransient: true, current: { true },
            attempt: { attempts += 1; return attempts == 1 ? .failure(.serverError(503)) : valid },
            waiting: { attempt, delay in XCTAssertEqual(attempt, 2); delays.append(delay) }, sleep: { _ in })
        XCTAssertTrue(recovered?.isValid == true)
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(delays.count, 1)
        XCTAssertTrue(delays.allSatisfy { $0 >= .seconds(2) && $0 < .seconds(3) })
        for terminal in [DiscordService.TokenValidationError.invalidToken, .serverError(403)] {
            let denied = await DiscordActivation.validate(retryTransient: true, current: { true },
                attempt: { .failure(terminal) }, waiting: { _, _ in XCTFail("Terminal errors must stop") }, sleep: { _ in })
            XCTAssertFalse(denied?.isValid ?? true)
        }
        attempts = 0
        let exhausted = await DiscordActivation.validate(retryTransient: true, current: { true },
            attempt: { attempts += 1; return .failure(.rateLimited) }, waiting: { _, _ in }, sleep: { _ in })
        XCTAssertFalse(exhausted?.isValid ?? true)
        XCTAssertEqual(attempts, 5)
    }

    @MainActor
    func testRevocationDuringPreflightOrRetryDiscardsLateActivation() async {
        for revokeInAttempt in [false, true] {
            var current = true
            var calls = 0
            let result = await DiscordActivation.validate(retryTransient: true, current: { current }, attempt: {
                calls += 1
                if revokeInAttempt {
                    current = false
                    return .init(isValid: true, userId: "test", username: "test", discriminator: nil,
                                 avatarURL: nil, errorCategory: nil, errorMessage: "")
                }
                return .failure(.networkFailure)
            }, waiting: { _, _ in }, sleep: { _ in current = false })
            XCTAssertNil(result)
            XCTAssertEqual(calls, 1)
        }
        let cancelled = await DiscordActivation.validate(retryTransient: true, current: { true },
            attempt: { .failure(.serverError(503)) }, waiting: { _, _ in }, sleep: { _ in throw CancellationError() })
        XCTAssertNil(cancelled)
    }

    func testReportCadenceSkipsMissedTicksAndRejectsDoNotExtendAcceptance() {
        let start = ContinuousClock.now
        var cadence = RuruReportSchedule(due: start, interval: .seconds(15))
        cadence.advance(after: start + .seconds(7))
        XCTAssertEqual(cadence.due, start + .seconds(15))
        cadence.advance(after: start + .seconds(46))
        XCTAssertEqual(cadence.due, start + .seconds(60))
        let date = Date(timeIntervalSince1970: 1_000)
        var sample = RuruReportSample()
        sample.begin(due: start, now: start, date: date)
        sample.finish("ok", success: true, date: date, now: start + .milliseconds(431))
        XCTAssertEqual(sample.duration, .milliseconds(431))
        sample.begin(due: cadence.due, now: start + .seconds(62), date: date.addingTimeInterval(62))
        for code in [429, 503] {
            sample.finish(RuruReportSample.failure(RuruError.server(status: code, code: "private")), success: false)
            XCTAssertEqual(sample.result, "HTTP \(code)")
            XCTAssertEqual(sample.accepted, date)
        }
        XCTAssertEqual(sample.scheduled, date.addingTimeInterval(60))
        XCTAssertEqual(sample.slip, .seconds(2))
        XCTAssertEqual(sample.attempted, date.addingTimeInterval(62))
        XCTAssertEqual(RuruReportSample.failure(RuruError.transport("private")), "transport error")
    }

    func testPeerBackoffAndReceiptTrackingRemainIndependentAcrossKeyChange() throws {
        let sent = UUID()
        let now = ContinuousClock.now
        func directory(_ key: UInt8) throws -> RuruRelayDirectory {
            let keys = ["owner": "AQ==", "slow": "Ag==", "healthy": Data([key]).base64EncodedString()]
            let payload: [String: Any] = ["owner": "owner", "term": 9, "keys": keys, "receipts": ["healthy": sent.uuidString]]
            return try JSONDecoder().decode(RuruRelayDirectory.self, from: JSONSerialization.data(withJSONObject: payload))
        }
        var sync = RuruSyncState()
        let roster = try directory(3)
        XCTAssertEqual(sync.scheduledPeers(roster, now: now), ["healthy", "slow"])
        sync.pending["healthy"] = .init(id: sent, sent: now, cursor: "first", digest: Data(), term: 9)
        sync.peers["healthy"]?.success("sent", now: now)
        sync.peers["slow"]?.fail(RuruCheckpointFailure.tooLarge, now: now)
        XCTAssertTrue(sync.scheduledPeers(roster, now: now + .seconds(4)).isEmpty)
        XCTAssertEqual(sync.cursors["healthy"], "first")
        XCTAssertEqual(sync.peers["healthy"]?.result, "confirmed")
        XCTAssertEqual(sync.scheduledPeers(roster, now: now + .seconds(20)), ["healthy"])
        sync.peers["healthy"]?.success("confirmed", now: now + .seconds(20))
        XCTAssertTrue(sync.scheduledPeers(roster, now: now + .seconds(24)).isEmpty)
        XCTAssertEqual(try sync.scheduledPeers(directory(4), now: now + .seconds(24)), ["healthy"])
        XCTAssertNil(sync.cursors["healthy"])
        XCTAssertNil(sync.pending["healthy"])
        XCTAssertEqual(sync.scheduledPeers(roster, now: now + .seconds(120)), ["healthy", "slow"])
    }

    func testSlowFirstUploadLeavesRoomForHealthyStandbys() async {
        actor Uploads {
            var concurrent = 0
            var peak = 0
            var completed = [String]()

            func send(_ peer: String) async {
                concurrent += 1
                peak = max(peak, concurrent)
                if peer == "slow" {
                    let limit = ContinuousClock.now + .seconds(2)
                    while !completed.contains("second"), ContinuousClock.now < limit {
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                }
                completed.append(peer)
                concurrent -= 1
            }
        }
        let uploads = Uploads()
        await RuruSyncState.uploadScheduledPeers(["slow", "first", "second"]) { name in
            await uploads.send(name)
        }
        let completed = await uploads.completed
        let peak = await uploads.peak
        XCTAssertEqual(completed.last, "slow")
        XCTAssertEqual(Set(completed), ["slow", "first", "second"])
        XCTAssertLessThanOrEqual(peak, 2)
    }

    func testCheckpointEncodingSkipsRepeatedContentButChecksFinalAndOversizeExports() async throws {
        let credentials = MeshCredentialsResponse(discordToken: "fixture", leaderTerm: 2, configRevision: 1)
        let history = MeshSyncPayload(conversations: [], leaderTerm: 2)
        func source(bytes: Int) -> RuruCheckpointSource {
            .init(configuration: Data(count: bytes), version: .init(leaderTerm: 2, revision: 1),
                  credentials: credentials, wiki: [], commandLog: [], voiceLog: [])
        }
        let snapshot = source(bytes: 100)
        guard case .payload(_, let digest) = try await snapshot.encode(history: history, priorDigest: nil) else {
            return XCTFail("A new revision must be encoded")
        }
        guard case .unchanged = try await snapshot.encode(history: history, priorDigest: digest) else {
            return XCTFail("Repeated content should skip the full encoding")
        }
        guard case .payload = try await snapshot.encode(history: history, priorDigest: nil) else {
            return XCTFail("The final page must be transmitted even if an earlier page was identical")
        }
        let tooBig = source(bytes: RuruSyncState.maximumBytes)
        guard case .oversizedConfiguration(let minimum) = try await tooBig.encode(history: history, priorDigest: digest) else {
            return XCTFail("An oversized snapshot cannot use a previous confirmation")
        }
        XCTAssertGreaterThan(minimum, RuruSyncState.maximumBytes)
    }

    func testActualEncodedCheckpointAtLimitAndOneByteOver() throws {
        let manifest = MeshSyncedFilesPayload(generatedAt: .now, files: [], leaderTerm: 2, revision: 1, deletedFileNames: [])
        let data = try JSONEncoder().encode(manifest)
        func packet(_ size: Int) -> RuruBotCheckpoint {
            let entry = WikiContextEntry(id: "x", sourceName: "source", query: "query", title: "fixture",
                                         extract: String(repeating: "x", count: size), url: "", cachedAt: .distantPast)
            return .init(configuration: data, credentials: .init(discordToken: "test", leaderTerm: 2, configRevision: 1),
                         wiki: [entry], history: .init(conversations: [], leaderTerm: 2))
        }
        let encoder = JSONEncoder()
        let available = RuruSyncState.maximumBytes - (try encoder.encode(packet(0)).count)
        let exact = try encoder.encode(packet(available))
        let over = try encoder.encode(packet(available + 1))
        XCTAssertEqual(exact.count, RuruSyncState.maximumBytes)
        XCTAssertEqual(over.count, RuruSyncState.maximumBytes + 1)
        try RuruSyncState.validateFinalPage(hasMore: false, byteCount: exact.count)
        XCTAssertThrowsError(try RuruSyncState.validateFinalPage(hasMore: false, byteCount: over.count))
        var peer = RuruSyncState.Peer(term: 2, key: Data())
        peer.bytes = over.count
        XCTAssertTrue(peer.summary.contains("1 byte over limit"))
    }

    func testImmutableExportSkipsUnchangedStampAndFailsClosedOnUnreadableStamp() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(SwiftBotStorage.settingsFileName)
        try JSONEncoder().encode(BotSettings()).write(to: file)
        let store = ConfigStore(folderURL: folder)
        let initial = await store.exportMeshSnapshot(excludingFileNames: [], leaderTerm: 5)
        let first = try XCTUnwrap(initial)
        let manifest = try JSONDecoder().decode(MeshSyncedFilesPayload.self, from: first.data)
        XCTAssertEqual(first.version.revision, manifest.revision)
        let stamp = folder.appendingPathComponent("mesh-config-revision.json")
        let sentinel = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: sentinel], ofItemAtPath: stamp.path)
        let repeated = await store.exportMeshSnapshot(excludingFileNames: [], leaderTerm: 5)
        XCTAssertEqual(repeated?.version, first.version)
        let date = try FileManager.default.attributesOfItem(atPath: stamp.path)[.modificationDate] as? Date
        XCTAssertEqual(date, sentinel)
        try Data("unreadable stamp".utf8).write(to: stamp)
        let corrupt = await store.exportMeshSnapshot(excludingFileNames: [], leaderTerm: 5)
        XCTAssertNil(corrupt)
    }

    func testManagedRuntimeRequiresSelectionAndStopsWithoutAnElection() async throws {
        actor Log {
            var acquisitions = 0
            var releases = 0
            func grant(_ minimum: Int) -> Int { acquisitions += 1; return max(1, minimum) }
            func release() { releases += 1 }
        }
        let log = Log()
        let coordinator = ClusterCoordinator()
        await coordinator.setRuruManaged(true)
        await coordinator.setCredentialAuthorization(provider: { _ in nil }, localNodeID: "a", localToken: "local")
        await coordinator.setPromotionReadinessHandler { nil }
        await coordinator.setOwnershipHandlers(acquire: { await log.grant($0) }, renew: { _ in .renewed },
            release: { _ in await log.release() }, witnessFingerprint: "bot@ruru")
        await coordinator.applySettings(mode: .leader, nodeName: "A", leaderAddress: "", listenPort: 0, sharedSecret: "")
        await coordinator.applyServiceDecision(try decision("b"), node: "a")
        await coordinator.promoteToLeader()
        let attempts = await log.acquisitions
        XCTAssertEqual(attempts, 0)
        await coordinator.applyServiceDecision(try decision("a"), node: "a")
        for _ in 0..<100 {
            if await coordinator.hasActiveOwnership() { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let active = await coordinator.hasActiveOwnership()
        XCTAssertTrue(active)
        await coordinator.applyServiceDecision(try decision(nil, revision: 2, running: false), node: "a")
        await coordinator.applyServiceDecision(try decision("a"), node: "a")
        await coordinator.promoteToLeader()
        let after = await coordinator.hasActiveOwnership()
        let acquisitions = await log.acquisitions
        let releases = await log.releases
        XCTAssertFalse(after)
        XCTAssertEqual(acquisitions, 1)
        XCTAssertEqual(releases, 1)
        await coordinator.stopAll()
    }

    func testStopDuringAcquireRejectsLateGrantBeforeActivation() async throws {
        actor Gate {
            var started = false
            var unlocked = false
            var released = false
            func open() { unlocked = true }
            func release() { released = true }
            func acquire(_ minimum: Int) async -> Int? {
                started = true
                while !unlocked && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
                return minimum
            }
        }
        let gate = Gate()
        let coordinator = ClusterCoordinator()
        await coordinator.setRuruManaged(true)
        await coordinator.setCredentialAuthorization(provider: { _ in nil }, localNodeID: "a", localToken: "local")
        await coordinator.setPromotionReadinessHandler { nil }
        await coordinator.setOwnershipHandlers(acquire: { await gate.acquire($0) }, renew: { _ in .renewed },
                                               release: { _ in await gate.release() }, witnessFingerprint: "bot@ruru")
        await coordinator.applySettings(mode: .standby, nodeName: "A", leaderAddress: "", listenPort: 0, sharedSecret: "")
        await coordinator.applyServiceDecision(try decision("a"), node: "a")
        for _ in 0..<150 {
            if await gate.started { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let started = await gate.started
        XCTAssertTrue(started)
        await coordinator.applyServiceDecision(try decision(nil, revision: 2, running: false), node: "a")
        await gate.open()
        for _ in 0..<150 {
            if await gate.released { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let released = await gate.released
        let active = await coordinator.hasActiveOwnership()
        XCTAssertTrue(released)
        XCTAssertFalse(active)
        await coordinator.stopAll()
    }

    func testCheckpointRequiresOneRevisionAndExcludesAuthorityCredentials() throws {
        let manifest = MeshSyncedFilesPayload(generatedAt: .now, files: [], leaderTerm: 7, revision: 3, deletedFileNames: [])
        let data = try JSONEncoder().encode(manifest)
        func packet(_ credentials: MeshCredentialsResponse) -> RuruBotCheckpoint {
            .init(configuration: data, credentials: credentials, wiki: [], history: .init(conversations: [], leaderTerm: 7))
        }
        var credentials = MeshCredentialsResponse(discordToken: "fixture", leaderTerm: 7, configRevision: 3)
        XCTAssertEqual(try packet(credentials).validatedVersion(term: 7), .init(leaderTerm: 7, revision: 3))
        XCTAssertThrowsError(try packet(credentials).validatedVersion(term: 8))
        credentials.configRevision = 2
        XCTAssertThrowsError(try packet(credentials).validatedVersion(term: 7))
        credentials.configRevision = 3
        credentials.discordOAuthClientSecret = "must stay local"
        XCTAssertThrowsError(try packet(credentials).validatedVersion(term: 7))
        credentials.discordOAuthClientSecret = nil
        credentials.ruruWitness = .init()
        XCTAssertThrowsError(try packet(credentials).validatedVersion(term: 7))
    }

    func testFinalCheckpointRequiresCompleteHistoryAndBoundedPayload() throws {
        let maxBytes = 2 * 1024 * 1024 - 28
        try RuruSyncState.validateFinalPage(hasMore: false, byteCount: maxBytes)
        XCTAssertThrowsError(try RuruSyncState.validateFinalPage(hasMore: false, byteCount: maxBytes + 1))
        XCTAssertThrowsError(try RuruSyncState.validateFinalPage(hasMore: true, byteCount: 42))
    }

    func testFreshReleaseDecisionMustMatchBothParticipants() throws {
        func reservation(_ owner: String, _ target: String, _ running: Bool = true) throws -> RuruServiceDecision {
            let data: [String: Any] = ["running": running, "selectedNodeID": owner, "transferTo": target,
                                      "automaticFailback": false, "revision": 1]
            return try JSONDecoder().decode(RuruServiceDecision.self, from: JSONSerialization.data(withJSONObject: data))
        }
        let active = try reservation("a", "b")
        XCTAssertTrue(RuruSyncState.allowsRelease(active, owner: "a", target: "b"))
        XCTAssertFalse(RuruSyncState.allowsRelease(active, owner: "a", target: "c"))
        XCTAssertFalse(RuruSyncState.allowsRelease(active, owner: "c", target: "b"))
        XCTAssertFalse(RuruSyncState.allowsRelease(try reservation("a", "b", false), owner: "a", target: "b"))
        XCTAssertFalse(RuruSyncState.allowsRelease(nil, owner: "a", target: "b"))
    }

    func testInterruptedImportStaysUnverifiedAfterRelaunch() async throws {
        let file = "test-ruru-" + UUID().uuidString
        let before = SwiftMeshConfigStore(filename: file)
        let previous = MeshSnapshotVersion(leaderTerm: 2, revision: 17)
        try await before.recordCheckpoint(previous, service: "bot", node: "b")
        let verified = try await before.verifiedCheckpoint(service: "bot", node: "b")
        XCTAssertEqual(verified, previous)
        try await before.recordCheckpoint(nil, service: "bot", node: "b")
        let restarted = SwiftMeshConfigStore(filename: file)
        let stamp = try await restarted.verifiedCheckpoint(service: "bot", node: "b")
        XCTAssertNil(stamp)
    }

    func testPassiveReadinessDoesNotRequireSecondDiscordSession() {
        let ready = MeshOperationalReadiness.evaluate(automationsLoaded: true, hasDiscordToken: true, hasSnapshot: true,
            credentialsApproved: true, peerState: .ready, discordStatus: .stopped, passive: true)
        XCTAssertEqual(ready.state, .ready)
        let syncing = MeshOperationalReadiness.evaluate(automationsLoaded: true, hasDiscordToken: true, hasSnapshot: false,
            credentialsApproved: true, peerState: .synchronizing, discordStatus: .stopped, passive: true)
        XCTAssertEqual(syncing.state, .synchronizing)
    }
}
