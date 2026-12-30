import CryptoKit
import Foundation
import RuruClient

/// The WebUI's SwiftMesh page: the same state and actions as `SwiftMeshView`.
extension AppModel {
    func adminWebSwiftMeshSnapshot() async -> AdminWebSwiftMeshPayload {
        // The native view polls while it's open; the web page polls this
        // endpoint instead, so refresh here too.
        await pollClusterStatus()
        let snapshot = await cluster.currentSnapshot()
        clusterSnapshot = snapshot

        let evidence = await meshWitnessClient.standbySnapshot()
        let followers = Array(snapshot.followerStates.values)
        let nodes = clusterNodes.map { node -> AdminWebSwiftMeshPayload.Node in
            let follower = followers.first { $0.nodeName.caseInsensitiveCompare(node.displayName) == .orderedSame }
            var result = AdminWebSwiftMeshPayload.Node(
                id: node.id,
                displayName: node.displayName,
                hostname: node.hostname,
                role: node.role.rawValue,
                status: node.status.rawValue,
                hardwareModel: node.hardwareModel,
                cpuName: node.cpuName,
                memoryBytes: node.physicalMemoryBytes,
                uptimeSeconds: node.uptime,
                jobsActive: node.jobsActive,
                latencyMs: node.latencyMs,
                isThisNode: node.displayName.caseInsensitiveCompare(settings.clusterNodeName) == .orderedSame,
                follower: follower.map {
                    AdminWebSwiftMeshPayload.Follower(
                        mode: $0.mode,
                        gatewayConnected: $0.gatewayConnected,
                        outputAllowed: $0.outputAllowed,
                        lastEventAt: $0.lastEventAt,
                        activeVoiceMembers: $0.activeVoiceMembers,
                        discordLatencyMs: $0.discordGatewayLatencyMs,
                        collectedAt: $0.collectedAt
                    )
                }
            )
            result.operatorID = operatorID(forNode: node.displayName)
            result.iconOverride = settings.clusterNodeIconOverrides[node.displayName]
            return result
        }

        let isTestPending = snapshot.isHandoverTestActive || snapshot.scheduledHandoverTestAt != nil
        return AdminWebSwiftMeshPayload(
            configuredMode: settings.clusterMode.rawValue,
            runtimeMode: snapshot.mode.rawValue,
            runtimeState: snapshot.runtimeState.rawValue,
            nodeName: settings.clusterNodeName,
            leaderAddress: settings.clusterLeaderAddress,
            leaderPort: settings.clusterLeaderPort,
            listenPort: settings.clusterListenPort,
            leaderTerm: snapshot.leaderTerm,
            workerOffloadEnabled: settings.clusterWorkerOffloadEnabled,
            offloadAIReplies: settings.clusterOffloadAIReplies,
            offloadWikiLookups: settings.clusterOffloadWikiLookups,
            automaticHandbackEnabled: settings.clusterAutomaticHandbackEnabled,
            autoReclaimAfterHours: settings.clusterAutoReclaimAfterHours,
            autoReclaimRemainingSeconds: autoReclaimRemainingSeconds,
            ruruUnreachablePolicy: effectiveRuruUnreachablePolicy.rawValue,
            holdingPrimaryWhileWitnessUnreachable: meshHoldingPrimaryWhileWitnessUnreachable,
            server: .init(state: snapshot.serverState.rawValue, text: snapshot.serverStatusText),
            worker: .init(state: snapshot.workerState.rawValue, text: snapshot.workerStatusText),
            diagnostics: snapshot.diagnostics,
            lastJobRoute: snapshot.lastJobRoute.rawValue,
            lastJobNode: snapshot.lastJobNode,
            lastJobSummary: snapshot.lastJobSummary,
            registeredWorkers: registeredWorkersDebugCount,
            localGatewayLatencyMs: connectionDiagnostics.heartbeatLatencyMs,
            handover: .init(
                isActive: snapshot.isHandoverTestActive,
                scheduledAt: snapshot.scheduledHandoverTestAt,
                endsAt: snapshot.handoverTestEndsAt,
                lastRunAt: settings.clusterLastHandoverTestAt,
                lastRunOK: settings.clusterLastHandoverTestOK,
                canRun: settings.clusterMode == .leader && registeredWorkersDebugCount > 0 && !isTestPending
            ),
            nodes: nodes,
            iconOptions: SwiftMeshNodeIconCatalog.all.map { .init(symbol: $0.symbol, label: $0.label) },
            witness: await adminWebSwiftMeshWitness(),
            ruruPairing: ruruWebPairing,
            ruruManaged: settings.requiredRuruService != nil,
            canPairBackup: canPairBackup,
            syncStatus: settings.requiredRuruService == nil ? nil : ruruSyncStatus,
            gatewayState: status.rawValue,
            gatewayProgress: gatewayProgress,
            reportDiagnostics: ruruReportDiagnostics,
            checkpointDiagnostics: ruruCheckpointDiagnostics,
            activationDiagnostics: ruruActivationDiagnostics,
            automaticFailover: evidence?.0.automaticFailover,
            readyStandbys: evidence?.0.readyCount,
            evidenceSeconds: evidence?.1,
            serviceEvents: Array(serviceEvents.suffix(12).reversed())
        )
    }

    private func adminWebSwiftMeshWitness() async -> AdminWebSwiftMeshPayload.Witness? {
        guard let map = ClusterMapWitness(app: self) else { return nil }
        let preference = meshPrimaryPreference
        let preferredID = preference.policy?.preferredPrimaryNodeID
        let grants = await meshCredentialStore.allGrants()
        return .init(
            host: map.host, health: map.health.webValue, leaseHeld: map.leaseHeld,
            preferenceStatus: preference.status == .notConfigured ? "checking" : preference.status.rawValue,
            preferredPrimary: preferredID.map { meshNodeName(forNodeID: $0, grants: grants) },
            preferredIsThisMac: preferredID != nil && preferredID == meshLocalNodeID,
            currentOwner: meshCurrentOwnerName
        )
    }

    /// Runs a SwiftMesh action from the web page. Returns nil when done, or
    /// why it couldn't run.
    func runAdminWebSwiftMeshAction(_ request: AdminWebSwiftMeshAction) async -> String? {
        if settings.requiredRuruService != nil, request.action != "setIcon" {
            return "Manage pairing, service ownership and handover in Ruru."
        }
        switch request.action {
        case "handoverTest":
            guard settings.clusterMode == .leader else { return "Only the Primary can run a handover test." }
            guard registeredWorkersDebugCount > 0 else { return "There's no Fail Over node to hand over to." }
            let snapshot = await cluster.currentSnapshot()
            guard !snapshot.isHandoverTestActive, snapshot.scheduledHandoverTestAt == nil else {
                return "A handover test is already scheduled or running."
            }
            await runSwiftMeshHandoverTest()
        case "cancelHandoverTest":
            let snapshot = await cluster.currentSnapshot()
            guard snapshot.scheduledHandoverTestAt != nil, !snapshot.isHandoverTestActive else {
                return "Only a test that hasn't started yet can be cancelled."
            }
            await cancelScheduledHandoverTest()
        case "promote":
            guard settings.clusterMode == .standby else { return "Only a Fail Over node can be promoted." }
            await manuallyPromoteToPrimary()
        case "forget":
            let name = request.node?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let node = clusterNodes.first(where: { $0.displayName.caseInsensitiveCompare(name) == .orderedSame }) else {
                return "That node isn't in the cluster."
            }
            guard node.status == .disconnected else { return "Only disconnected nodes can be forgotten." }
            await forgetClusterNode(displayName: node.displayName)
        case "setIcon":
            let name = request.node?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let node = clusterNodes.first(where: { $0.displayName.caseInsensitiveCompare(name) == .orderedSame }) else {
                return "That node isn't in the cluster."
            }
            if let icon = request.icon {
                guard SwiftMeshNodeIconCatalog.all.contains(where: { $0.symbol == icon }) else { return "Unknown icon." }
                settings.clusterNodeIconOverrides[node.displayName] = icon
            } else {
                settings.clusterNodeIconOverrides.removeValue(forKey: node.displayName)
            }
            saveSettings()
        case "setRuruUnreachablePolicy":
            guard settings.clusterMode == .leader else {
                return "Only the configured Primary can change the Ruru unreachable policy."
            }
            guard let raw = request.ruruUnreachablePolicy,
                  let policy = RuruUnreachablePolicy(rawValue: raw), policy == .pauseOnLeaseExpiry else {
                return "Managed instances must pause when the Ruru lease expires."
            }
            settings.clusterRuruUnreachablePolicy = policy
            saveSettings()
            await applyRuruUnreachablePolicy()
            logs.append("SwiftMesh Ruru unreachable policy set to \(policy.displayName).")
        case "ruruPair":
            return startAdminWebRuruPairing(request.pairingCode ?? "")
        case "ruruPairCancel":
            ruruWebPairingTask?.cancel()
            ruruWebPairingTask = nil
            ruruWebPairing = nil
            return nil
        default:
            return "Unknown action."
        }
        refreshClusterStatus()
        return nil
    }

    /// Pairs with Ruru from the web page: the browser sends only Ruru's
    /// address and a single-use code, and the token Ruru releases after
    /// approval goes straight to Keychain. Only a first connection is allowed
    /// here; changing or removing Ruru stays on this Mac.
    private func startAdminWebRuruPairing(_ text: String) -> String? {
        guard let existing = try? MeshWitnessSettingsStore.read() else {
            return "Cannot verify the current Ruru connection. Check Keychain access on this Mac."
        }
        guard !existing.isConfigured else {
            return "Ruru is already connected. Change it on this Mac in SwiftMesh → Ruru."
        }
        guard ruruWebPairingTask == nil else { return "A pairing request is already waiting for approval in Ruru." }
        guard let invite = RuruPairingInvite(text) else {
            return "Paste the whole line Ruru shows under Pair a Server, such as ruru.example.com 7KQ4-M2XP."
        }
        let nodeID = meshLocalNodeID, nodeName = settings.clusterNodeName
        guard !nodeID.isEmpty else { return "This Mac's SwiftMesh identity isn't ready yet. Try again in a moment." }
        ruruWebPairing = .init(state: "waiting")
        ruruWebPairingTask = Task { [weak self] in
            let result: AdminWebSwiftMeshPayload.RuruPairing
            do {
                let config = try await RuruPairing.pair(endpoint: invite.endpoint, code: invite.code,
                                                        nodeID: nodeID, nodeName: nodeName)
                let saved = MeshWitnessConfiguration(endpoint: config.endpoint.absoluteString,
                                                     clusterID: config.clusterID, token: config.token)
                if (try? MeshWitnessSettingsStore.read()) == existing, MeshWitnessSettingsStore.save(saved),
                   await self?.configureMeshRecovery() == true {
                    result = .init(state: "connected")
                } else {
                    result = .init(state: "failed", message: "Ruru approved this Mac, but its settings couldn't be saved to Keychain.")
                }
            } catch is CancellationError {
                return
            } catch {
                result = .init(state: "failed", message: error.localizedDescription)
            }
            guard let self, !Task.isCancelled else { return }
            self.ruruWebPairing = result
            self.ruruWebPairingTask = nil
            self.logs.append(result.state == "connected" ? "Ruru connected from the Web UI." : "Ruru pairing from the Web UI failed: \(result.message ?? "")")
        }
        return nil
    }
}

// A new Mac supplies its public transfer identity and a disposable reply key.
// No public enrollment listener or shared cluster password is needed.
struct BackupJoin {
    struct Request: Codable, Sendable {
        let nodeID: String
        let name: String
        let transferKey: Data
        let replyKey: Data

        static func decode(_ text: String, check: String) throws -> Self {
            guard text.utf8.count <= 2048, text.hasPrefix("SBJ1."),
                  BackupJoin.fingerprint(text) == check.uppercased(),
                  let data = Data(base64Encoded: String(text.dropFirst(5))),
                  let request = try? JSONDecoder().decode(Self.self, from: data),
                  UUID(uuidString: request.nodeID) != nil,
                  !request.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  request.name.utf8.count <= 128, request.name.rangeOfCharacter(from: .controlCharacters) == nil,
                  request.transferKey.count == 32, request.replyKey.count == 32,
                  request.transferKey != request.replyKey else { throw RuruError.invalidRequest }
            // Reject unusable public keys before consuming a code or asking for approval.
            for raw in [request.transferKey, request.replyKey] {
                let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: raw)
                _ = try Curve25519.KeyAgreement.PrivateKey().sharedSecretFromKeyAgreement(with: peer)
            }
            return request
        }
    }

    let text: String
    private let key = Curve25519.KeyAgreement.PrivateKey()
    private let deadline: ContinuousClock.Instant
    private let request: Request

    init(enrollment: MeshCredentialEnrollment, name: String, now: ContinuousClock.Instant = .now) throws {
        deadline = now + .seconds(900)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        request = Request(nodeID: enrollment.nodeID, name: trimmed.isEmpty ? "SwiftBot" : trimmed,
                          transferKey: try enrollment.transferIdentity().publicKey, replyKey: key.publicKey.rawRepresentation)
        text = "SBJ1." + (try JSONEncoder().encode(request)).base64EncodedString()
    }

    static func fingerprint(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(5).map { String(format: "%02X", $0) }.joined()
    }

    private static func shared(_ local: Curve25519.KeyAgreement.PrivateKey, _ remote: Data, _ text: String) throws -> SymmetricKey {
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: remote)
        let secret = try local.sharedSecretFromKeyAgreement(with: peer)
        return secret.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data("SwiftBot/backup-reply/v1".utf8), sharedInfo: Data(text.utf8), outputByteCount: 32
        )
    }

    static func seal(_ connection: MeshWitnessConfiguration, request: Request, text: String) throws -> String {
        guard connection.isValid, connection.initialSource == false else { throw RuruError.invalidRequest }
        let sender = Curve25519.KeyAgreement.PrivateKey()
        let secret = try shared(sender, request.replyKey, text)
        let box = try ChaChaPoly.seal(JSONEncoder().encode(connection), using: secret)
        return "SBR1." + (sender.publicKey.rawRepresentation + box.combined).base64EncodedString()
    }

    func open(_ reply: String, check: String, enrollment: MeshCredentialEnrollment,
              now: ContinuousClock.Instant = .now) throws -> MeshWitnessConfiguration {
        guard now < deadline, reply.utf8.count <= 8192, reply.hasPrefix("SBR1."),
              Self.fingerprint(reply) == check.uppercased(),
              enrollment.nodeID == request.nodeID,
              try enrollment.transferIdentity().publicKey == request.transferKey,
              let data = Data(base64Encoded: String(reply.dropFirst(5))), data.count > 60 else {
            throw RuruError.invalidRequest
        }
        let secret = try Self.shared(key, data.prefix(32), text)
        let clear = try ChaChaPoly.open(.init(combined: data.dropFirst(32)), using: secret)
        let connection = try JSONDecoder().decode(MeshWitnessConfiguration.self, from: clear)
        guard connection.initialSource == false, connection.isValid,
              URL(string: connection.endpoint)?.scheme == "https" else { throw RuruError.invalidRequest }
        return connection
    }
}

struct BackupPairingCommand: Decodable, Sendable {
    let operation: String
    var request: String?
    var check: String?
    var code: String?
}

struct BackupPairingResult: Codable, Sendable {
    let state: String
    var message: String?
    var verification: String?
    var reply: String?
    var check: String?

    static func failed(_ message: String) -> Self { .init(state: "failed", message: message) }
}

@MainActor
final class BackupPairingSession {
    let sessionID: String
    let lease: RuruLease
    let generation: UUID
    var result = BackupPairingResult(state: "waiting")
    var task: Task<Void, Never>?
    var expiry: Task<Void, Never>?

    init(sessionID: String, lease: RuruLease, generation: UUID) {
        self.sessionID = sessionID
        self.lease = lease
        self.generation = generation
    }

    func cancel() {
        task?.cancel()
        expiry?.cancel()
        result = .init(state: "closed")
    }
}

extension AppModel {
    var canPairBackup: Bool {
        settings.requiredRuruService != nil && runtimeClusterMode == .leader &&
        !isFailoverManagedNode && meshHasValidLocalLease && currentRuruLease?.isValid == true &&
        currentRuruLease?.isSessionBound == true &&
        currentRuruLease?.ownerNodeID == meshLocalNodeID && !ruruSyncState.switching &&
        ruruSyncState.transferTo == nil && recordingWitnessConfiguration.initialSource != nil &&
        URL(string: recordingWitnessConfiguration.endpoint)?.scheme == "https"
    }

    func closeBackupPairing() {
        backupPairing?.cancel()
        backupPairing = nil
    }

    private func isCurrent(_ pairing: BackupPairingSession) -> Bool {
        guard backupPairing === pairing, canPairBackup, let client = ruruLeaseClient else { return false }
        return pairing.generation == ruruConnectionGeneration && ownsRuruSession(client, pairing.lease)
    }

    func pairBackup(_ command: BackupPairingCommand, sessionID: String,
                    transport: URLSession = RuruLeaseClient.defaultSession) -> BackupPairingResult {
        if let current = backupPairing, !isCurrent(current) { closeBackupPairing() }
        guard canPairBackup, let lease = currentRuruLease, let client = ruruLeaseClient,
              let clusterID = settings.requiredRuruService, clusterID == recordingWitnessConfiguration.clusterID,
              let endpoint = URL(string: recordingWitnessConfiguration.endpoint) else {
            return .failed("Open the active Primary with a valid Ruru lease and HTTPS authority.")
        }
        if let current = backupPairing {
            guard current.sessionID == sessionID else { return .failed("Another administrator is pairing a backup.") }
            if command.operation == "close" {
                closeBackupPairing()
                return .init(state: "closed")
            }
            guard command.operation == "status" else { return .failed("Finish or cancel the existing request first.") }
            return current.result
        }
        if command.operation == "status" { return .init(state: "idle") }
        if command.operation == "close" { return .init(state: "closed") }
        guard command.operation == "start", let text = command.request, let check = command.check,
              let request = try? BackupJoin.Request.decode(text, check: check),
              request.nodeID.caseInsensitiveCompare(meshLocalNodeID) != .orderedSame else {
            return .failed("Check the request and matching verification number on the backup Mac.")
        }
        guard let rawCode = command.code, let code = RuruPairing.normalizedCode(rawCode) else {
            return .failed("Enter the eight-character code for this service in Ruru.")
        }
        let pairing = BackupPairingSession(sessionID: sessionID, lease: lease, generation: ruruConnectionGeneration)
        backupPairing = pairing
        pairing.expiry = Task { [weak self, weak pairing] in
            do { try await Task.sleep(for: .seconds(600)) } catch { return }
            guard let self, let pairing, self.backupPairing === pairing else { return }
            self.closeBackupPairing()
        }
        pairing.task = Task { [weak self, weak pairing] in
            guard let self, let pairing else { return }
            do {
                let directory = try await client.relayDirectory(lease: lease)
                guard self.isCurrent(pairing), directory.owner == self.meshLocalNodeID, directory.term == lease.term,
                      directory.keys[request.nodeID] == nil, !directory.keys.values.contains(request.transferKey) else {
                    pairing.result = .failed("Check ownership and existing pairings in Ruru. An existing node cannot be replaced here.")
                    return
                }
                let config = try await RuruPairing.request(
                    endpoint: endpoint, code: code, nodeID: request.nodeID,
                    nodeName: request.name, transferKey: request.transferKey, session: transport
                ) { verification in
                    await MainActor.run { pairing.result.verification = verification }
                }
                try Task.checkCancellation()
                guard self.isCurrent(pairing), config.clusterID == clusterID,
                      config.nodeID == request.nodeID, config.endpoint == endpoint else { throw RuruError.ownershipLost }
                let connection = MeshWitnessConfiguration(initialSource: false, endpoint: endpoint.absoluteString,
                                                          clusterID: clusterID, token: config.token)
                let reply = try BackupJoin.seal(connection, request: request, text: text)
                pairing.result = .init(state: "approved", reply: reply, check: BackupJoin.fingerprint(reply))
                self.logs.append("SwiftMesh prepared an encrypted backup reply after Ruru approval.")
            } catch {
                guard !Task.isCancelled else { return }
                pairing.result = .failed("Could not complete pairing. Check the service, approval and lease in Ruru before retrying with a new code.")
            }
        }
        return pairing.result
    }
}
