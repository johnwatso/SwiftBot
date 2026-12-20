import CryptoKit
import Foundation
import RuruClient

enum RuruCheckpointFailure: Error {
    case historyPending, tooLarge, timeout

    var instruction: String {
        switch self {
        case .historyPending: return "Standby is catching up on history. Wait for sync before switching."
        case .tooLarge: return "Checkpoint exceeds Ruru’s 2 MiB limit. Reduce the shared configuration or wiki before switching."
        case .timeout: return "Standby did not confirm the transfer. Check both connections and retry once sync is current."
        }
    }
}

struct RuruSyncState {
    struct Pending {
        let id: UUID
        let sent: ContinuousClock.Instant
        let cursor: String?
        let digest: Data
        let term: Int64
    }
    var pending = [String: Pending]()
    var cursors = [String: String]()
    var savedVersion: MeshSnapshotVersion?
    var verifiedTerm: Int64?
    var transferTo: String?
    var switching = false
    var lastAttempt: ContinuousClock.Instant?
    var lastOwnerTerm: Int64?
    var importing = false

    static func validateFinalPage(hasMore: Bool, byteCount: Int) throws {
        guard !hasMore else { throw RuruCheckpointFailure.historyPending }
        guard byteCount <= 2 * 1024 * 1024 - 28 else { throw RuruCheckpointFailure.tooLarge }
    }

    static func allowsRelease(_ decision: RuruServiceDecision?, owner: String, target: String) -> Bool {
        guard let decision, decision.running, owner != target else { return false }
        return decision.selectedNodeID == owner && decision.transferTo == target
    }
}

struct RuruBotCheckpoint: Codable, Sendable {
    let configuration: Data
    let credentials: MeshCredentialsResponse
    let wiki: [WikiContextEntry]
    let history: MeshSyncPayload

    func validatedVersion(term: Int64) throws -> MeshSnapshotVersion {
        let files = try JSONDecoder().decode(MeshSyncedFilesPayload.self, from: configuration)
        guard term > 0, credentials.leaderTerm == Int(term), history.leaderTerm == Int(term),
              files.leaderTerm == Int(term), let revision = files.revision, revision > 0,
              credentials.configRevision == revision, credentials.ruruWitness == nil,
              credentials.authorizedCredentialGrants == nil, credentials.discordOAuthClientSecret == nil,
              credentials.discordToken?.isEmpty == false,
              history.configFiles == nil, history.conversations.count <= 100 else { throw RuruError.invalidRequest }
        return MeshSnapshotVersion(leaderTerm: Int(term), revision: revision)
    }
}

extension BotSettings {
    var isManagedStandby: Bool {
        clusterMode == .standby && requiredRuruService?.isEmpty == false
    }
}

extension MeshCredentialEnrollment {
    func transferIdentity() throws -> RuruTransferIdentity {
        guard let seed = Data(base64Encoded: token) else { throw RuruError.invalidRequest }
        return try RuruTransferIdentity(seed: seed)
    }
}

extension AppModel {
    /// An ACK after READY/RESUMED is evidence even on a quiet Discord server.
    /// Snapshot the write permit at the ACK, then recheck it after all awaits.
    func observeRuruRecovery() {
        guard let client = ruruLeaseClient, let serviceID = settings.requiredRuruService,
              let lease = currentRuruLease, lease.isValid, lease.ownerNodeID == meshLocalNodeID,
              meshHasValidLocalLease, shouldProcessPrimaryGatewayActions, status == .running,
              ruruSyncState.verifiedTerm == lease.term, !ruruSyncState.switching,
              !ruruSyncState.importing, ruruSyncState.transferTo == nil,
              // Voice and REST share this revocable write permit.
              let permit = service.voiceOutputGeneration() else { return }
        let connection = ruruConnectionGeneration
        let gateway = recoveryGatewayGeneration
        Task { [weak self, swiftBotRecovery] in
            _ = await swiftBotRecovery.heartbeatAcknowledged(
                client: client, lease: lease, serviceID: serviceID, connection: connection
            ) {
                guard let self else { return nil }
                let readiness = await self.currentMeshOperationalReadiness()
                let owns = await self.cluster.hasActiveOwnership()
                guard self.ruruConnectionGeneration == connection, self.recoveryGatewayGeneration == gateway,
                      self.ruruLeaseClient === client, self.settings.requiredRuruService == serviceID,
                      let current = self.currentRuruLease, current.term == lease.term,
                      current.leaseID == lease.leaseID, current.isValid else { return nil }
                let sync = self.ruruSyncState
                return .init(verifiedTerm: sync.verifiedTerm, gatewayRunning: self.status == .running,
                             applicationReady: readiness.state == .ready,
                             activeOwner: owns && self.meshHasValidLocalLease,
                             outputAllowed: self.shouldProcessPrimaryGatewayActions && self.service.voiceOutputGeneration() == permit,
                             transferring: sync.switching || sync.importing || sync.transferTo != nil)
            }
        }
    }

    /// Persist the fail-closed mode independently of Keychain availability.
    /// A failed enrolment cannot restart this Mac as a standalone writer.
    func adoptRuruService(_ connection: MeshWitnessConfiguration) async throws {
        guard connection.isValid, let source = connection.initialSource,
              settings.requiredRuruService == nil || settings.requiredRuruService == connection.clusterID else {
            throw RuruError.invalidRequest
        }
        guard await freezeMeshWrites() else {
            ruruSyncStatus = "Could not pause and save this Mac. Check storage before retrying setup."
            throw RuruError.ownershipLost
        }
        await stopBot()
        settings.requiredRuruService = connection.clusterID
        settings.clusterMode = .standby
        settings.clusterLeaderAddress = ""
        settings.clusterAutoReclaimAfterHours = 0
        settings.clusterAutomaticHandbackEnabled = false
        do {
            // Install the managed startup requirement before writing connection
            // credentials. A partial setup must remain passive after relaunch.
            try await swiftMeshConfigStore.save(settings.swiftMeshSettings)
            guard MeshWitnessSettingsStore.save(connection), MeshWitnessSettingsStore.load() == connection else {
                throw CocoaError(.fileWriteUnknown)
            }
            try await store.save(settings)
        } catch {
            ruruSyncStatus = "Setup is incomplete. Keep this Mac stopped and retry pairing after checking storage and Keychain."
            throw error
        }
        ruruSyncStatus = source ? "Waiting for Ruru to grant ownership" : "Waiting for the active Mac to send configuration"
        // Adoption saves directly, bypassing saveSettings' onboarding refresh.
        // Complete the handoff only after the passive mode and Keychain write stick.
        isOnboardingComplete = onboardingCompleted(for: settings)
        await startBot()
    }

    func startRuruSync(identity: RuruTransferIdentity, client: RuruLeaseClient) {
        ruruSyncTask?.cancel()
        guard !Self.isRunningUnderXCTest else { return }
        let generation = ruruConnectionGeneration
        ruruSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.ruruConnectionGeneration == generation else { return }
                do {
                    try await self.syncRuruOnce(client, identity: identity)
                } catch {
                    guard !Task.isCancelled, self.ruruConnectionGeneration == generation else { return }
                    self.ruruSyncStatus = (error as? RuruCheckpointFailure)?.instruction
                        ?? "Waiting for a verified checkpoint. Check the active Mac and Ruru connection."
                }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    func syncRuruOnce(_ client: RuruLeaseClient, identity: RuruTransferIdentity) async throws {
        let lease = currentRuruLease
        let directory = try await client.relayDirectory(lease: lease)
        try Task.checkCancellation()
        guard client === ruruLeaseClient, directory.keys[meshLocalNodeID] == identity.publicKey else {
            throw RuruError.ownershipLost
        }
        if let lease, lease.isValid, directory.owner == meshLocalNodeID, directory.term == lease.term,
           await cluster.hasActiveOwnership() {
            ruruSyncState.verifiedTerm = lease.term
            if let target = ruruSyncState.transferTo, !ruruSyncState.switching,
               ruruSyncState.lastAttempt.map({ $0.duration(to: .now) > .seconds(60) }) ?? true {
                ruruSyncState.switching = true
                ruruSyncState.lastAttempt = .now
                defer { ruruSyncState.switching = false }
                do {
                    guard await freezeMeshWrites() else { throw RuruError.ownershipLost }
                    try await finalRuruCheckpoint(client, identity: identity, lease: lease, target: target)
                    guard await cluster.finishRuruTransfer(term: Int(lease.term), to: target) else {
                        throw RuruError.ownershipLost
                    }
                    ruruSyncState.transferTo = nil
                } catch {
                    if !Task.isCancelled, ownsRuruSession(client, lease) {
                        await resumeMeshWrites()
                    }
                    throw error
                }
                return
            }
            guard !meshWritesPaused else { return }
            let peers = directory.keys.keys.filter { $0 != meshLocalNodeID }.sorted()
            for peer in peers {
                try Task.checkCancellation()
                if let sent = ruruSyncState.pending[peer], sent.term == directory.term {
                    if directory.receipts[peer] == sent.id {
                        ruruSyncState.cursors[peer] = sent.cursor
                        ruruSyncStatus = "Standby confirmed the latest checkpoint"
                        if sent.sent.duration(to: .now) < .seconds(20) { continue }
                    } else if sent.sent.duration(to: .now) < .seconds(90) { continue }
                }
                try await sendRuruCheckpoint(client, identity: identity, lease: lease, directory: directory, target: peer, final: false)
            }
            if peers.isEmpty { ruruSyncStatus = "Active · No approved standby" }
        } else if directory.owner != meshLocalNodeID, await cluster.currentSnapshot().mode == .standby {
            // An expired receipt or a newer outstanding snapshot invalidates
            // readiness while the owner is online. A disconnected authority
            // never grants permission to take over.
            if directory.term != ruruSyncState.verifiedTerm || directory.receipts[meshLocalNodeID] == nil {
                ruruSyncState.verifiedTerm = nil
            }
            guard let transfer = try await client.receive(using: identity, directory: directory) else { return }
            try Task.checkCancellation()
            let current = try await client.relayDirectory()
            guard current.owner == transfer.owner, current.term == transfer.term,
                  current.keys == directory.keys, client === ruruLeaseClient else { throw RuruError.ownershipLost }
            try await importRuruCheckpoint(transfer, client: client)
        }
    }

    private func sendRuruCheckpoint(_ client: RuruLeaseClient, identity: RuruTransferIdentity, lease: RuruLease,
                                    directory: RuruRelayDirectory, target: String, final: Bool) async throws {
        let term = Int(lease.term)
        var credentials = await meshCredentialsSnapshot()
        credentials.authorizedCredentialGrants = nil
        credentials.discordOAuthClientSecret = nil
        guard let configuration = await store.exportMeshSyncedFiles(excludingFileNames: [], leaderTerm: term),
              currentRuruLease?.term == lease.term, client === ruruLeaseClient, !meshWritesPaused || final else {
            throw RuruError.ownershipLost
        }
        let cursor = ruruSyncState.cursors[target]
        let page = await conversationStore.recordsSince(fromRecordID: cursor, limit: 100)
        let next = page.records.last?.id ?? cursor
        let history = MeshSyncPayload(conversations: page.records, commandLog: Array(commandLog.prefix(100)),
                                      voiceLog: Array(voiceLog.prefix(100)), leaderTerm: term, cursorRecordID: next,
                                      hasMore: page.hasMore, fromCursorRecordID: cursor)
        let checkpoint = RuruBotCheckpoint(configuration: configuration, credentials: credentials,
                                           wiki: await wikiContextCache.allEntries(), history: history)
        let version = try checkpoint.validatedVersion(term: lease.term)
        if let id = settings.requiredRuruService, ruruSyncState.savedVersion != version {
            try await swiftMeshConfigStore.recordCheckpoint(version, service: id, node: meshLocalNodeID)
            ruruSyncState.savedVersion = version
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(checkpoint)
        try RuruSyncState.validateFinalPage(hasMore: final && page.hasMore, byteCount: data.count)
        // Ignore the export timestamp when comparing two verified snapshots.
        let revision = version.revision
        let content = RuruBotCheckpoint(configuration: Data(String(revision).utf8), credentials: credentials,
                                        wiki: checkpoint.wiki, history: history)
        let digest = Data(SHA256.hash(data: try encoder.encode(content)))
        if !final, let sent = ruruSyncState.pending[target], sent.term == lease.term, sent.digest == digest,
           sent.id == directory.receipts[target], sent.sent.duration(to: .now) < .seconds(120) { return }
        try Task.checkCancellation()
        guard ownsRuruSession(client, lease), let current = currentRuruLease else { throw RuruError.ownershipLost }
        ruruSyncStatus = "Sending revision \(revision)"
        let id = try await client.publish(data, to: target, using: identity, directory: directory, lease: current)
        try Task.checkCancellation()
        guard ownsRuruSession(client, lease) else { throw RuruError.ownershipLost }
        ruruSyncState.pending[target] = .init(id: id, sent: .now, cursor: next, digest: digest, term: lease.term)
    }

    private func importRuruCheckpoint(_ transfer: RuruTransfer, client: RuruLeaseClient) async throws {
        let packet = try JSONDecoder().decode(RuruBotCheckpoint.self, from: transfer.payload)
        let version = try packet.validatedVersion(term: transfer.term)
        guard await cluster.currentSnapshot().mode == .standby, client === ruruLeaseClient,
              currentRuruLease == nil, !ruruSyncState.importing else { throw RuruError.ownershipLost }
        let generation = ruruConnectionGeneration
        ruruSyncState.importing = true
        ruruSyncState.verifiedTerm = nil
        defer {
            if generation == ruruConnectionGeneration { ruruSyncState.importing = false }
        }
        guard let serviceID = settings.requiredRuruService else { throw RuruError.invalidRequest }
        try await swiftMeshConfigStore.recordCheckpoint(nil, service: serviceID, node: meshLocalNodeID)
        guard generation == ruruConnectionGeneration, client === ruruLeaseClient,
              let owner = try await client.reportCandidate(ready: false),
              owner.running, owner.selectedNodeID == transfer.owner else { throw RuruError.ownershipLost }
        try Task.checkCancellation()
        guard generation == ruruConnectionGeneration, currentRuruLease == nil else { throw RuruError.ownershipLost }
        ruruSyncState.savedVersion = nil
        ruruSyncStatus = "Verifying revision \(version.revision)"
        await cluster.updateLeaderTerm(version.leaderTerm)
        guard await applyMeshSyncedConfigFiles(packet.configuration, sourceDescription: "Ruru"),
              await store.meshSnapshotVersion() == version, !Task.isCancelled,
              client === ruruLeaseClient else { throw RuruError.invalidRequest }
        let local = try await meshCredentialStore.loadOrCreateLocalEnrollment()
        try await meshCredentialStore.authorize(enrollment: local, nodeName: settings.clusterNodeName)
        var payload = packet.credentials
        payload.authorizedCredentialGrants = try await meshCredentialStore.verifiedGrants()
        payload.discordOAuthClientSecret = settings.adminWebUI.discordOAuth.clientSecret
        try Task.checkCancellation()
        guard generation == ruruConnectionGeneration, currentRuruLease == nil,
              await installMeshCredentials(payload) else { throw RuruError.invalidRequest }
        for entry in packet.wiki {
            try Task.checkCancellation()
            guard generation == ruruConnectionGeneration else { throw RuruError.ownershipLost }
            await wikiContextCache.upsertEntry(entry)
        }
        await handleMeshSync(packet.history, paginate: false)
        try Task.checkCancellation()
        let active = try await client.relayDirectory()
        guard active.term == transfer.term, active.owner == transfer.owner,
              generation == ruruConnectionGeneration, client === ruruLeaseClient,
              currentRuruLease == nil else { throw RuruError.ownershipLost }
        if !packet.history.hasMore {
            // During a large import a status poll can withdraw our candidacy.
            // Confirm local readiness before telling the owner it can release.
            guard await meshPromotionReadiness(verifyingCheckpointFor: transfer.term) == nil,
                  client === ruruLeaseClient, await store.meshSnapshotVersion() == version else {
                throw RuruError.invalidRequest
            }
            try await swiftMeshConfigStore.recordCheckpoint(version, service: serviceID, node: meshLocalNodeID)
            try Task.checkCancellation()
            guard client === ruruLeaseClient else { throw RuruError.ownershipLost }
            guard generation == ruruConnectionGeneration, currentRuruLease == nil else { throw RuruError.ownershipLost }
            ruruSyncState.lastOwnerTerm = transfer.term
            ruruSyncState.verifiedTerm = transfer.term
            ruruSyncState.importing = false
            guard let decision = try await client.reportCandidate(ready: true),
                  decision.running, decision.selectedNodeID == transfer.owner else { throw RuruError.ownershipLost }
        }
        try Task.checkCancellation()
        guard client === ruruLeaseClient else { throw RuruError.ownershipLost }
        guard generation == ruruConnectionGeneration, currentRuruLease == nil else { throw RuruError.ownershipLost }
        try await client.acknowledge(transfer)
        guard generation == ruruConnectionGeneration else { throw RuruError.ownershipLost }
        meshLastSuccessfulSync = Date()
        ruruSyncStatus = packet.history.hasMore ? "Catching up on history" : "Verified revision \(version.revision)"
    }

    func ownsRuruSession(_ client: RuruLeaseClient, _ original: RuruLease) -> Bool {
        guard client === ruruLeaseClient, let current = currentRuruLease,
              let id = original.leaseID, current.leaseID == id else { return false }
        return current.isValid && !meshOwnershipExpired && current.term == original.term
    }

    func finalRuruCheckpoint(_ client: RuruLeaseClient, identity: RuruTransferIdentity, lease: RuruLease,
                             target: String) async throws {
        // Include upload, download and slow requests in one monotonic budget.
        // The authority still owns the reservation and can end it earlier.
        let end = ContinuousClock.now + .seconds(45)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await Task.sleep(until: end, clock: .continuous)
                throw RuruCheckpointFailure.timeout
            }
            group.addTask {
                try await self.confirmRuruCheckpoint(client, identity: identity, lease: lease, target: target, end: end)
            }
            defer { group.cancelAll() }
            _ = try await group.next()
        }
        try Task.checkCancellation()
        guard ContinuousClock.now < end, ownsRuruSession(client, lease) else { throw RuruError.ownershipLost }
    }

    private func confirmRuruCheckpoint(_ client: RuruLeaseClient, identity: RuruTransferIdentity, lease: RuruLease,
                                       target: String, end: ContinuousClock.Instant) async throws {
        guard ownsRuruSession(client, lease) else { throw RuruError.ownershipLost }
        let directory = try await client.relayDirectory(lease: lease)
        try await sendRuruCheckpoint(client, identity: identity, lease: lease, directory: directory, target: target, final: true)
        guard let sent = ruruSyncState.pending[target], sent.term == lease.term else { throw RuruError.invalidRequest }
        ruruSyncStatus = "Waiting for the standby to confirm the final checkpoint"
        while ContinuousClock.now < end {
            try await Task.sleep(for: .seconds(1))
            guard ownsRuruSession(client, lease), let current = currentRuruLease else { throw RuruError.ownershipLost }
            let updated = try await client.relayDirectory(lease: current)
            guard updated.owner == directory.owner, updated.term == sent.term,
                  updated.keys[target] == directory.keys[target], ownsRuruSession(client, lease),
                  ruruSyncState.pending[target]?.id == sent.id else { throw RuruError.ownershipLost }
            guard updated.receipts[target] == sent.id else { continue }
            let decision = try await client.reportCandidate(ready: true)
            try Task.checkCancellation()
            guard let decision, RuruSyncState.allowsRelease(decision, owner: directory.owner, target: target),
                  ownsRuruSession(client, lease), ContinuousClock.now < end else { throw RuruError.ownershipLost }
            await cluster.applyServiceDecision(decision, node: meshLocalNodeID)
            return
        }
        throw RuruCheckpointFailure.timeout
    }
}
