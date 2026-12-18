import Foundation
import RuruClient
import XCTest
@testable import SwiftBot

final class RuruManagedTests: XCTestCase {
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
            credentialsApproved: true, peerState: .ready, discordConnected: false, passive: true)
        XCTAssertEqual(ready.state, .ready)
        let syncing = MeshOperationalReadiness.evaluate(automationsLoaded: true, hasDiscordToken: true, hasSnapshot: false,
            credentialsApproved: true, peerState: .synchronizing, discordConnected: false, passive: true)
        XCTAssertEqual(syncing.state, .synchronizing)
    }
}
