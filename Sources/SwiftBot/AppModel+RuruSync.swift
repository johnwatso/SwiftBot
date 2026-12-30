import CryptoKit
import Foundation
import RuruClient

enum RuruCheckpointFailure: Error {
    case historyPending, tooLarge, timeout, storage

    var instruction: String {
        switch self {
        case .storage: return "Cannot export or save the checkpoint. Check shared files and available disk space."
        case .historyPending: return "Standby is catching up on history. Wait for sync before switching."
        case .tooLarge: return "Checkpoint exceeds Ruru’s 2 MiB limit. Reduce the shared configuration or wiki before switching."
        case .timeout: return "Standby did not confirm the transfer. Check both connections and retry once sync is current."
        }
    }
}

struct RuruSyncState {
    static let maximumBytes = 2 * 1024 * 1024 - 28

    struct Peer {
        let term: Int64
        let key: Data
        var nextCheck: ContinuousClock.Instant?
        var bytes: Int?
        var lowerBound = false
        var failures = 0
        var result = "waiting"

        mutating func success(_ label: String, now: ContinuousClock.Instant = .now) {
            failures = 0
            result = label
            nextCheck = now + .seconds(20)
        }

        mutating func fail(_ error: Error, now: ContinuousClock.Instant = .now) {
            failures = min(failures + 1, 5)
            let delay: Int
            switch error as? RuruCheckpointFailure {
            case .tooLarge: delay = 120
            case .storage: delay = 60
            default: delay = min(120, 5 << failures)
            }
            result = (error as? RuruCheckpointFailure)?.instruction ?? RuruReportSample.failure(error)
            nextCheck = now + .seconds(delay)
        }

        var summary: String {
            var text = result
            if let bytes {
                let remaining = RuruSyncState.maximumBytes - bytes
                let units = abs(remaining) == 1 ? "byte" : "bytes"
                let qualifier = lowerBound ? "at least " : ""
                text += " · \(qualifier)\(bytes) bytes · \(qualifier)\(abs(remaining)) \(units) \(remaining < 0 ? "over limit" : "free")"
            }
            if failures > 0, let nextCheck {
                let wait = max(0, ContinuousClock.now.duration(to: nextCheck).components.seconds)
                text += " · retry in \(wait)s"
            }
            return text
        }
    }
    var peers = [String: Peer]()

    mutating func scheduledPeers(_ directory: RuruRelayDirectory, now: ContinuousClock.Instant = .now) -> [String] {
        let names = directory.keys.keys.filter { $0 != directory.owner }.sorted()
        let approved = Set(names)
        pending = pending.filter { approved.contains($0.key) }
        cursors = cursors.filter { approved.contains($0.key) }
        peers = peers.filter { approved.contains($0.key) }
        var due = [String]()
        for name in names {
            guard let key = directory.keys[name] else { continue }
            if peers[name]?.term != directory.term || peers[name]?.key != key {
                peers[name] = Peer(term: directory.term, key: key)
                pending[name] = nil
                cursors[name] = nil
            }
            if let sent = pending[name], sent.term == directory.term {
                if directory.receipts[name] == sent.id {
                    cursors[name] = sent.cursor
                    if peers[name]?.result == "sent" { peers[name]?.result = "confirmed" }
                } else if sent.sent.duration(to: now) < .seconds(90) { continue }
            }
            if let next = peers[name]?.nextCheck, next > now { continue }
            due.append(name)
        }
        return due
    }

    /// One unavailable standby must not monopolize the relay. Leave capacity
    /// for lease renewals and reporting by bounding uploads to two at a time.
    static func uploadScheduledPeers(_ names: [String], send: @escaping @Sendable (String) async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            for (index, peer) in names.enumerated() {
                if index >= 2 { _ = await group.next() }
                guard !Task.isCancelled else { break }
                group.addTask { await send(peer) }
            }
        }
    }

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
    var candidateSubmission: Task<RuruServiceDecision?, Error>?
    var reports = [RuruReportChannel: RuruReportSample]()
    var activation = DiscordActivation()

    static func validateFinalPage(hasMore: Bool, byteCount: Int) throws {
        guard !hasMore else { throw RuruCheckpointFailure.historyPending }
        guard byteCount <= maximumBytes else { throw RuruCheckpointFailure.tooLarge }
    }

    static func allowsRelease(_ decision: RuruServiceDecision?, owner: String, target: String) -> Bool {
        guard let decision, decision.running, owner != target else { return false }
        return decision.selectedNodeID == owner && decision.transferTo == target
    }
}

struct RuruCheckpointSource: Sendable {
    let configuration: Data
    let version: MeshSnapshotVersion
    let credentials: MeshCredentialsResponse
    let wiki: [WikiContextEntry]
    let commandLog: [CommandLogEntry]
    let voiceLog: [VoiceEventLogEntry]

    enum Encoding: Sendable {
        case unchanged
        case oversizedConfiguration(minimumBytes: Int)
        case payload(Data, digest: Data)
    }

    /// Keep hashing and large base64 buffers off the UI and lease callback
    /// executor. Do not allocate another full copy of a known oversize export.
    @concurrent nonisolated func encode(history: MeshSyncPayload, priorDigest: Data?) async throws -> Encoding {
        let minimum = 4 * ((configuration.count + 2) / 3)
        guard minimum <= RuruSyncState.maximumBytes else { return .oversizedConfiguration(minimumBytes: minimum) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let content = RuruBotCheckpoint(configuration: Data(String(version.revision).utf8), credentials: credentials,
                                        wiki: wiki, history: history)
        let digest = Data(SHA256.hash(data: try encoder.encode(content)))
        if digest == priorDigest { return .unchanged }
        try Task.checkCancellation()
        let checkpoint = RuruBotCheckpoint(configuration: configuration, credentials: credentials, wiki: wiki, history: history)
        return .payload(try encoder.encode(checkpoint), digest: digest)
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
    var ruruCheckpointDiagnostics: String {
        guard currentRuruLease != nil, !ruruSyncState.peers.isEmpty else { return ruruSyncStatus }
        return ruruSyncState.peers.keys.sorted().compactMap { name in
            guard let peer = ruruSyncState.peers[name] else { return nil }
            return "\(name.prefix(8)) · \(peer.summary)"
        }.joined(separator: "\n")
    }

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
            var schedule = RuruReportSchedule(interval: .seconds(4))
            while !Task.isCancelled {
                guard let self, self.ruruConnectionGeneration == generation else { return }
                self.beginRuruReport(.relay, due: schedule.due)
                do {
                    try await self.syncRuruOnce(client, identity: identity)
                    guard !Task.isCancelled, self.ruruConnectionGeneration == generation else { return }
                    self.endRuruReport(.relay)
                } catch {
                    guard !Task.isCancelled, self.ruruConnectionGeneration == generation else { return }
                    self.endRuruReport(.relay, RuruReportSample.failure(error), success: false)
                    self.ruruSyncStatus = (error as? RuruCheckpointFailure)?.instruction
                        ?? "Waiting for a verified checkpoint. Check the active Mac and Ruru connection."
                }
                schedule.advance()
                try? await Task.sleep(until: schedule.due, clock: .continuous)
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
            guard ownsRuruSession(client, lease), !Task.isCancelled else { throw RuruError.ownershipLost }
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
            let due = ruruSyncState.scheduledPeers(directory)
            if ruruSyncState.peers.isEmpty {
                ruruSyncStatus = "Active · No approved standby"
            } else if ruruSyncState.peers.values.allSatisfy({ $0.result == "confirmed" }) {
                ruruSyncStatus = "All standbys confirmed the latest checkpoint"
            }
            guard !due.isEmpty else { return }
            let source: RuruCheckpointSource
            do {
                source = try await ruruCheckpointSource(client, lease: lease, final: false)
            } catch {
                if ownsRuruSession(client, lease), !Task.isCancelled {
                    for name in due { ruruSyncState.peers[name]?.fail(error) }
                }
                throw error
            }
            await RuruSyncState.uploadScheduledPeers(due) { peer in
                await self.sendScheduledCheckpoint(client, identity: identity, lease: lease,
                                                   directory: directory, target: peer, source: source)
            }
            try Task.checkCancellation()
            guard ownsRuruSession(client, lease) else { throw RuruError.ownershipLost }
            let failures = ruruSyncState.peers.values.filter { $0.failures > 0 }.count
            if failures > 0 {
                let label = failures == 1 ? "standby" : "standbys"
                ruruSyncStatus = "Checkpoint delayed for \(failures) \(label). See transfer details."
            }
        } else if directory.owner != meshLocalNodeID, await cluster.currentSnapshot().mode == .standby {
            // An expired receipt or a newer outstanding snapshot invalidates
            // readiness while the owner is online. A disconnected authority
            // never grants permission to take over.
            if directory.term != ruruSyncState.verifiedTerm || directory.receipts[meshLocalNodeID] == nil {
                ruruSyncState.verifiedTerm = nil
            }
            // A stopped Mac can still report presence. Leave the slot for Start
            // instead of repeatedly installing an import it cannot confirm.
            guard await cluster.canAdvertiseCandidate(), !isTerminating, client === ruruLeaseClient,
                  !Task.isCancelled, let transfer = try await client.receive(using: identity, directory: directory) else { return }
            try Task.checkCancellation()
            let current = try await client.relayDirectory()
            guard current.owner == transfer.owner, current.term == transfer.term,
                  current.keys == directory.keys, client === ruruLeaseClient else { throw RuruError.ownershipLost }
            try await importRuruCheckpoint(transfer, client: client)
        }
    }

    private func ruruCheckpointSource(_ client: RuruLeaseClient, lease: RuruLease,
                                      final: Bool) async throws -> RuruCheckpointSource {
        let term = Int(lease.term)
        guard ownsRuruSession(client, lease), !meshWritesPaused || final,
              !changingBotCredentials, let id = settings.requiredRuruService else { throw RuruError.ownershipLost }
        guard let snapshot = await store.exportMeshSnapshot(excludingFileNames: [], leaderTerm: term) else {
            throw RuruCheckpointFailure.storage
        }
        let wiki = await wikiContextCache.allEntries()
        try Task.checkCancellation()
        guard ownsRuruSession(client, lease), !meshWritesPaused || final, !changingBotCredentials,
              settings.requiredRuruService == id else { throw RuruError.ownershipLost }
        let credentials = meshCredentials(term: term, revision: snapshot.version.revision, managed: true)
        guard credentials.discordToken?.isEmpty == false else { throw RuruError.invalidRequest }
        let source = RuruCheckpointSource(configuration: snapshot.data, version: snapshot.version,
                                          credentials: credentials, wiki: wiki,
                                          commandLog: Array(commandLog.prefix(100)), voiceLog: Array(voiceLog.prefix(100)))
        if ruruSyncState.savedVersion != snapshot.version {
            do {
                try await swiftMeshConfigStore.recordCheckpoint(snapshot.version, service: id, node: meshLocalNodeID)
            } catch { throw RuruCheckpointFailure.storage }
            guard ownsRuruSession(client, lease) else { throw RuruError.ownershipLost }
            ruruSyncState.savedVersion = snapshot.version
        }
        return source
    }

    private func sendScheduledCheckpoint(_ client: RuruLeaseClient, identity: RuruTransferIdentity,
                                         lease: RuruLease, directory: RuruRelayDirectory, target: String,
                                         source: RuruCheckpointSource) async {
        do {
            try await sendRuruCheckpoint(client, identity: identity, lease: lease, directory: directory,
                                         target: target, final: false, source: source)
        } catch {
            guard !Task.isCancelled, ownsRuruSession(client, lease) else { return }
            ruruSyncState.peers[target]?.fail(error)
        }
    }

    private func sendRuruCheckpoint(_ client: RuruLeaseClient, identity: RuruTransferIdentity, lease: RuruLease,
                                    directory: RuruRelayDirectory, target: String, final: Bool,
                                    source: RuruCheckpointSource) async throws {
        try Task.checkCancellation()
        guard ownsRuruSession(client, lease), !meshWritesPaused || final, let key = directory.keys[target],
              directory.owner == meshLocalNodeID, directory.term == lease.term else { throw RuruError.ownershipLost }
        if ruruSyncState.peers[target]?.key != key || ruruSyncState.peers[target]?.term != lease.term {
            ruruSyncState.peers[target] = .init(term: lease.term, key: key)
            ruruSyncState.cursors[target] = nil
            ruruSyncState.pending[target] = nil
        }
        let cursor = ruruSyncState.cursors[target]
        let page = await conversationStore.recordsSince(fromRecordID: cursor, limit: 100)
        try Task.checkCancellation()
        guard ownsRuruSession(client, lease), !meshWritesPaused || final else { throw RuruError.ownershipLost }
        let next = page.records.last?.id ?? cursor
        let history = MeshSyncPayload(conversations: page.records, commandLog: source.commandLog, voiceLog: source.voiceLog,
                                      leaderTerm: Int(lease.term), cursorRecordID: next,
                                      hasMore: page.hasMore, fromCursorRecordID: cursor)
        var previous: Data?
        if !final, let sent = ruruSyncState.pending[target], sent.term == lease.term,
           sent.id == directory.receipts[target], sent.sent.duration(to: .now) < .seconds(120) {
            previous = sent.digest
        }
        let encoded = try await source.encode(history: history, priorDigest: previous)
        try Task.checkCancellation()
        guard ownsRuruSession(client, lease), !meshWritesPaused || final else { throw RuruError.ownershipLost }
        let data: Data
        let digest: Data
        switch encoded {
        case .unchanged:
            ruruSyncState.peers[target]?.success("confirmed")
            return
        case .oversizedConfiguration(let minimumBytes):
            ruruSyncState.peers[target]?.bytes = minimumBytes
            ruruSyncState.peers[target]?.lowerBound = true
            throw RuruCheckpointFailure.tooLarge
        case .payload(let buffer, let hash):
            data = buffer
            digest = hash
            ruruSyncState.peers[target]?.bytes = data.count
            ruruSyncState.peers[target]?.lowerBound = false
        }
        try RuruSyncState.validateFinalPage(hasMore: final && page.hasMore, byteCount: data.count)
        try Task.checkCancellation()
        guard ownsRuruSession(client, lease), let current = currentRuruLease, !meshWritesPaused || final else {
            throw RuruError.ownershipLost
        }
        ruruSyncStatus = "Sending revision \(source.version.revision)"
        let id = try await client.publish(data, to: target, using: identity, directory: directory, lease: current)
        try Task.checkCancellation()
        guard ownsRuruSession(client, lease) else { throw RuruError.ownershipLost }
        ruruSyncState.pending[target] = .init(id: id, sent: .now, cursor: next, digest: digest, term: lease.term)
        ruruSyncState.peers[target]?.success("sent")
    }

    private func importRuruCheckpoint(_ transfer: RuruTransfer, client: RuruLeaseClient) async throws {
        let packet = try JSONDecoder().decode(RuruBotCheckpoint.self, from: transfer.payload)
        let version = try packet.validatedVersion(term: transfer.term)
        guard await cluster.currentSnapshot().mode == .standby, await cluster.canAdvertiseCandidate(),
              !isTerminating, !Task.isCancelled, client === ruruLeaseClient,
              currentRuruLease == nil, !ruruSyncState.importing else { throw RuruError.ownershipLost }
        let generation = ruruConnectionGeneration
        ruruSyncState.importing = true
        ruruSyncState.verifiedTerm = nil
        defer {
            if generation == ruruConnectionGeneration { ruruSyncState.importing = false }
        }
        guard let serviceID = settings.requiredRuruService else { throw RuruError.invalidRequest }
        guard generation == ruruConnectionGeneration, client === ruruLeaseClient,
              let owner = try await submitRuruCandidate(.withdraw, client: client),
              owner.running, owner.selectedNodeID == transfer.owner else { throw RuruError.ownershipLost }
        try Task.checkCancellation()
        guard generation == ruruConnectionGeneration, currentRuruLease == nil else { throw RuruError.ownershipLost }
        try await swiftMeshConfigStore.recordCheckpoint(nil, service: serviceID, node: meshLocalNodeID)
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
            guard let decision = try await submitRuruCandidate(.confirmImport(transfer.term), client: client),
                  decision.running, decision.selectedNodeID == transfer.owner,
                  await mayReportRuruReady(client, generation: generation),
                  ruruSyncState.verifiedTerm == transfer.term else { throw RuruError.ownershipLost }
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
        do {
            let source = try await ruruCheckpointSource(client, lease: lease, final: true)
            try await sendRuruCheckpoint(client, identity: identity, lease: lease, directory: directory,
                                         target: target, final: true, source: source)
        } catch {
            if ownsRuruSession(client, lease), !Task.isCancelled { ruruSyncState.peers[target]?.fail(error) }
            throw error
        }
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
            let decision = try await submitRuruCandidate(.recheckOwner(lease), client: client)
            try Task.checkCancellation()
            guard let decision, RuruSyncState.allowsRelease(decision, owner: directory.owner, target: target),
                  ownsRuruSession(client, lease), ContinuousClock.now < end else { throw RuruError.ownershipLost }
            await cluster.applyServiceDecision(decision, node: meshLocalNodeID)
            return
        }
        throw RuruCheckpointFailure.timeout
    }
}
