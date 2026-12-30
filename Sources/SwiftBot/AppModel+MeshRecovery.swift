import Foundation
import RuruClient

struct RuruReportSchedule {
    var due: ContinuousClock.Instant = .now
    let interval: Duration

    /// Follow the original monotonic cadence, skipping any missed intervals.
    mutating func advance(after now: ContinuousClock.Instant = .now) {
        let periods = max(1, Int(due.duration(to: now) / interval) + 1)
        due += interval * periods
    }
}

enum RuruReportChannel: String, CaseIterable {
    case health, discovery, candidate, presence, operational, policy, relay
}

struct RuruReportSample {
    var attempted: Date?
    var accepted: Date?
    var slip: Duration = .zero
    private(set) var scheduled: Date?
    private var started: ContinuousClock.Instant?
    private(set) var duration: Duration?
    var result = "pending"

    mutating func begin(due: ContinuousClock.Instant, now: ContinuousClock.Instant = .now, date: Date = Date()) {
        attempted = date
        slip = max(.zero, due.duration(to: now))
        scheduled = date.addingTimeInterval(-(slip / .seconds(1)))
        started = now
        duration = nil
        result = "sending"
    }

    mutating func finish(_ label: String, success: Bool, date: Date = Date(), now: ContinuousClock.Instant = .now) {
        duration = started.map { max(.zero, $0.duration(to: now)) }
        started = nil
        result = label
        if success { accepted = date }
    }

    static func failure(_ error: Error) -> String {
        if error is CancellationError { return "cancelled" }
        if error is DecodingError { return "invalid reply" }
        if error is EncodingError { return "encoding failed" }
        if error is RuruCheckpointFailure { return "checkpoint blocked" }
        switch error as? RuruError {
        case .unauthorized: return "HTTP 401"
        case .forbidden: return "HTTP 403"
        case .server(let status, _): return status == 200 ? "invalid reply" : "HTTP \(status)"
        case .invalidRequest: return "invalid request"
        case .recovering: return "recovering"
        case .ownershipHeld, .ownershipLost: return "ownership changed"
        default: return "transport error"
        }
    }
}

enum RuruCandidateAction {
    case periodic, withdraw, confirmImport(Int64), recheckOwner(RuruLease)
}

extension AppModel {
    /// Called when the app is about to terminate. A confirmed system logout or
    /// power-off is reported before the existing stop/drain/release sequence.
    /// The lease is released only if local work and settings drain successfully;
    /// otherwise it expires under its existing deadline after this process exits.
    func prepareForApplicationTermination(systemEnding: Bool) async -> Bool {
        isTerminating = true
        guard hasLoadedSettings, settingsLoadFailure == nil else { return false }
        let relay = ruruSyncTask
        relay?.cancel()
        ruruSyncTask = nil
        await relay?.value
        let presenceTask = meshWitnessHealthTask
        meshWitnessHealthTask?.cancel()
        meshWitnessHealthTask = nil
        await presenceTask?.value

        if systemEnding {
            let role: MeshWitnessClient.ParticipantRole
            switch runtimeClusterMode {
            case .leader: role = meshOwnershipExpired ? .unknown : .active
            case .standby: role = .standby
            case .worker: role = .worker
            default: role = .unknown
            }
            let power = PowerSourceMonitor.current()
            _ = await meshWitnessClient.reportPresence(
                role: role, webUIURL: localMeshPublicAddress, power: power.source != .unknown ? power : nil, sessionEnding: true
            )
        }

        guard automationStore.isLoaded, await freezeMeshWrites() else { return false }
        if settings.requiredRuruService != nil, let client = ruruLeaseClient {
            if let lease = currentRuruLease, lease.isValid {
                do {
                    let target = try await client.planDeparture(lease: lease)
                    let identity = try await meshCredentialStore.loadOrCreateLocalEnrollment().transferIdentity()
                    try await finalRuruCheckpoint(client, identity: identity, lease: lease, target: target)
                } catch {
                    logs.append("Quit could not confirm a successor. Ruru will wait for the current permission to expire.")
                    return false
                }
            } else { _ = try? await submitRuruCandidate(.withdraw, client: client) }
        }
        return true
    }

    /// The witness settings live in the Keychain; read them off the main
    /// thread so a Keychain prompt can't freeze the app during launch.
    @concurrent nonisolated static func loadWitnessSettingsOffMain() async throws -> MeshWitnessConfiguration {
        try MeshWitnessSettingsStore.read()
    }

    /// Install recovery hooks before applying the configured placement. The
    /// coordinator, rather than saved preferences, owns the live output role.
    @discardableResult
    func configureMeshRecovery() async -> Bool {
        let previousWitness = recordingWitnessConfiguration
        let previousNodeID = meshLocalNodeID
        await cluster.setPromotionReadinessHandler { [weak self] in
            guard let self else { return "host unavailable" }
            return await self.meshPromotionReadiness()
        }
        do {
            let enrollment = try await meshCredentialStore.loadOrCreateLocalEnrollment()
            if settings.clusterMode == .leader {
                try await meshCredentialStore.authorize(enrollment: enrollment, nodeName: settings.clusterNodeName)
            }
            await cluster.setCredentialAuthorization(provider: { [weak self] id in
                await self?.meshCredentialStore.authorizedPublicKey(nodeID: id)
            }, localNodeID: enrollment.nodeID, localToken: enrollment.token)
            let witness = try await Self.loadWitnessSettingsOffMain()
            let managed = settings.requiredRuruService != nil || witness.initialSource != nil
            await cluster.setRuruManaged(managed)
            if managed {
                guard settings.requiredRuruService == witness.clusterID, witness.initialSource != nil,
                      witness.isValid, settings.clusterMode != .worker else { throw RuruError.invalidRequest }
                settings.clusterMode = .standby
                try await meshCredentialStore.authorize(enrollment: enrollment, nodeName: settings.clusterNodeName)
            }
            recordingWitnessConfiguration = witness
            await meshWitnessClient.configure(witness, nodeID: enrollment.nodeID, nodeName: settings.clusterNodeName)
            meshLocalNodeID = enrollment.nodeID
            let sameConnection = witness == previousWitness && enrollment.nodeID == previousNodeID && ruruLeaseClient != nil
            if !sameConnection {
                closeBackupPairing()
                ruruSyncTask?.cancel()
                ruruSyncTask = nil
                ruruSyncState = RuruSyncState()
                ruruLeaseClient = witness.toRuruConfiguration(nodeID: enrollment.nodeID, nodeName: settings.clusterNodeName)
                    .map { RuruLeaseClient(configuration: $0) }
                ruruConnectionGeneration = UUID()
                currentRuruLease = nil
                if managed || settings.clusterMode != .standalone {
                    await service.setOutputAllowed(false)
                    await updateMeshOwnershipDeadline(witness.isConfigured ? ContinuousClock.now : nil)
                }
            }
            let generation = ruruConnectionGeneration
            let leaseClient = ruruLeaseClient
            if managed, let leaseClient, ruruSyncTask == nil {
                if let version = await store.meshSnapshotVersion(),
                   let stamp = try await swiftMeshConfigStore.verifiedCheckpoint(service: witness.clusterID, node: enrollment.nodeID),
                   stamp == version {
                    ruruSyncState.verifiedTerm = Int64(version.leaderTerm)
                }
                startRuruSync(identity: try enrollment.transferIdentity(), client: leaseClient)
            }
            updateMeshWitnessMonitoring(witness)
            if witness.isConfigured && settings.clusterMode != .standalone {
                await cluster.setOwnershipHandlers(acquire: { [weak self] term in
                    guard let self, let leaseClient else { return nil }
                    do {
                        let lease = try await leaseClient.acquire(minimumTerm: Int64(term))
                        guard await self.installRuruLease(lease, generation: generation, deadline: lease.deadline) else {
                            try? await leaseClient.release(lease)
                            return nil
                        }
                        return Int(lease.term)
                    } catch {
                        return nil
                    }
                }, renew: { [weak self] term in
                    guard let self, let leaseClient else { return .lost }
                    let lease = await self.currentRuruLease
                    guard let lease, lease.term == Int64(term),
                          await self.ruruConnectionGeneration == generation else { return .lost }
                    do {
                        let renewed = try await leaseClient.renew(lease)
                        guard lease.isValid, renewed.term == lease.term,
                              await self.installRuruLease(renewed, generation: generation, deadline: renewed.deadline, replacing: lease) else {
                            try? await leaseClient.release(renewed)
                            return .lost
                        }
                        return .renewed
                    } catch RuruError.ownershipLost, RuruError.unauthorized, RuruError.forbidden {
                        _ = await self.installRuruLease(nil, generation: generation, deadline: .now, replacing: lease)
                        return .lost
                    } catch {
                        return .unreachable(stillValid: lease.isValid)
                    }
                }, release: { [weak self] term in
                    guard let self, let lease = await self.retireRuruLease(term: term, generation: generation) else { return }
                    if let leaseClient { try? await leaseClient.release(lease) }
                }, witnessFingerprint: witness.ownershipFingerprint, preservingOwnership: sameConnection)
            } else {
                await cluster.setOwnershipHandlers(acquire: nil, renew: nil, release: nil)
                await updateMeshOwnershipDeadline(nil)
            }
        } catch {
            closeBackupPairing()
            ruruConnectionGeneration = UUID()
            currentRuruLease = nil
            ruruLeaseClient = nil
            recordingWitnessConfiguration = .init()
            ruruSyncTask?.cancel()
            ruruSyncTask = nil
            // The local role cannot prove that no witness was configured.
            // Invalidate even an existing lease on enrollment or read failure.
            await service.setOutputAllowed(false)
            await updateMeshOwnershipDeadline(.now)
            await cluster.setRuruManaged(true)
            await cluster.setOwnershipHandlers(acquire: { _ in nil }, renew: { _ in .lost },
                                               release: { _ in }, preservingOwnership: false)
            updateMeshWitnessMonitoring(.init())
            logs.append("SwiftMesh credential setup failed: \(error.localizedDescription)")
            return false
        }
        await cluster.setServiceHealthProvider { [weak self] in
            await self?.status == .running
        }
        await cluster.setDemotionHandler { [weak self] in await self?.meshDidDemote() }
        await cluster.setHandbackDrainHandler { [weak self] in
            guard let self else { return false }
            return await self.freezeMeshWrites()
        }
        await cluster.setHandbackResumeHandler { [weak self] in await self?.resumeMeshWrites() }
        await cluster.setHandbackCatchupHandler { [weak self] _, term in
            guard let self else { return false }
            return await self.catchUpForHandback(term: term)
        }
        await cluster.setPublicMeshAddress(localMeshPublicAddress)
        await cluster.setAutoReclaimPolicy(
            isConfiguredPrimary: settings.clusterMode == .leader,
            afterHours: settings.clusterAutoReclaimAfterHours,
            automaticHandbackEnabled: settings.clusterAutomaticHandbackEnabled
        )
        await applyRuruUnreachablePolicy()
        await configureRecordingCoordination()
        return true
    }

    var ruruReportDiagnostics: String {
        let rows = RuruReportChannel.allCases.compactMap { channel -> String? in
            guard let sample = ruruSyncState.reports[channel] else { return nil }
            func stamp(_ time: Date?) -> String {
                time?.formatted(date: .abbreviated, time: .standard) ?? "never"
            }
            let elapsed = sample.duration.map { String(format: "%.0f ms", $0 / .milliseconds(1)) } ?? "—"
            return "\(channel.rawValue.capitalized) · \(sample.result) · due \(stamp(sample.scheduled)) · attempt \(stamp(sample.attempted)) · duration \(elapsed) · accepted \(stamp(sample.accepted))"
        }
        return rows.isEmpty ? "Waiting for the first report" : rows.joined(separator: "\n")
    }

    func beginRuruReport(_ channel: RuruReportChannel, due: ContinuousClock.Instant) {
        ruruSyncState.reports[channel, default: .init()].begin(due: due)
    }

    func endRuruReport(_ channel: RuruReportChannel, _ result: String = "accepted", success: Bool = true) {
        let last = ruruSyncState.reports[channel]
        if last?.result != "sending" {
            // A skipped dependent request must not inherit the previous start.
            let accepted = last?.accepted
            ruruSyncState.reports[channel] = .init()
            ruruSyncState.reports[channel]?.accepted = accepted
        }
        ruruSyncState.reports[channel, default: .init()].finish(result, success: success)
    }

    func mayReportRuruReady(_ client: RuruLeaseClient, generation: UUID) async -> Bool {
        guard await cluster.canAdvertiseCandidate() else { return false }
        return !isTerminating && !Task.isCancelled && ruruConnectionGeneration == generation
            && client === ruruLeaseClient && settings.clusterMode != .worker
            && hasCurrentConfiguration && !changingBotCredentials
    }

    /// Serialize periodic reports with local installation and Stop. Re-evaluate
    /// eligibility after queueing so a delayed poll cannot override a veto.
    func submitRuruCandidate(_ action: RuruCandidateAction, client: RuruLeaseClient,
                             due: ContinuousClock.Instant = .now) async throws -> RuruServiceDecision? {
        let generation = ruruConnectionGeneration
        let previous = ruruSyncState.candidateSubmission
        let task = Task<RuruServiceDecision?, Error> { [weak self] in
            _ = await previous?.result
            guard let self, generation == self.ruruConnectionGeneration, client === self.ruruLeaseClient,
                  !Task.isCancelled else { throw CancellationError() }
            let ready: Bool
            switch action {
            case .withdraw:
                ready = false
            case .periodic:
                guard !self.ruruSyncState.importing else { return nil }
                let local = await self.meshPromotionReadiness() == nil
                let armed = await self.mayReportRuruReady(client, generation: generation)
                guard !self.ruruSyncState.importing else { return nil }
                ready = local && armed
            case .confirmImport(let term):
                guard await self.mayReportRuruReady(client, generation: generation),
                      self.currentRuruLease == nil, self.ruruSyncState.verifiedTerm == term,
                      self.ruruSyncState.lastOwnerTerm == term else { throw RuruError.ownershipLost }
                ready = true
            case .recheckOwner(let lease):
                let armed = await self.mayReportRuruReady(client, generation: generation)
                guard self.ownsRuruSession(client, lease), armed || self.isTerminating else { throw RuruError.ownershipLost }
                // A retiring owner can check its reservation while withdrawing.
                ready = armed
            }
            guard !Task.isCancelled, generation == self.ruruConnectionGeneration,
                  client === self.ruruLeaseClient else { throw CancellationError() }
            self.beginRuruReport(.candidate, due: due)
            do {
                let decision = try await client.reportCandidate(ready: ready)
                guard !Task.isCancelled, generation == self.ruruConnectionGeneration,
                      client === self.ruruLeaseClient else { throw CancellationError() }
                self.endRuruReport(.candidate, ready ? "ready" : "withheld")
                return decision
            } catch {
                if generation == self.ruruConnectionGeneration {
                    self.endRuruReport(.candidate, RuruReportSample.failure(error), success: false)
                }
                throw error
            }
        }
        ruruSyncState.candidateSubmission = task
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
    }

    /// Public health has no authority over leases. The authenticated discovery
    /// result is shared by the three submissions, which run independently.
    func updateMeshWitnessMonitoring(_ witness: MeshWitnessConfiguration) {
        meshWitnessHealthTask?.cancel()
        meshWitnessHealthTask = nil
        restartMeshPrimaryPolicyPolling(configured: witness.isValid && settings.clusterMode != .standalone)
        guard witness.isValid, settings.clusterMode != .standalone else {
            meshWitnessHealth = nil
            meshWitnessEndpoint = ""
            return
        }
        if meshWitnessEndpoint != witness.endpoint { meshWitnessHealth = .checking }
        meshWitnessEndpoint = witness.endpoint
        guard !Self.isRunningUnderXCTest else { return }
        let generation = ruruConnectionGeneration
        meshWitnessHealthTask = Task { [weak self] in
            var schedule = RuruReportSchedule(interval: .seconds(15))
            while !Task.isCancelled {
                guard let self, self.ruruConnectionGeneration == generation else { return }
                await self.runRuruReportCycle(witness, due: schedule.due)
                schedule.advance()
                try? await Task.sleep(until: schedule.due, clock: .continuous)
            }
        }
    }

    func runRuruReportCycle(_ witness: MeshWitnessConfiguration, due: ContinuousClock.Instant) async {
        guard let client = ruruLeaseClient, !Task.isCancelled else { return }
        let generation = ruruConnectionGeneration
        async let health: Void = reportRuruHealth(generation, due: due)
        beginRuruReport(.discovery, due: due)
        do {
            let info = try await meshWitnessClient.describeService()
            guard generation == ruruConnectionGeneration, client === ruruLeaseClient, !Task.isCancelled else { return }
            guard info.version == 1, info.authority == "Ruru", info.clusterID == witness.clusterID else {
                throw RuruError.server(status: 200, code: "wrong_service")
            }
            endRuruReport(.discovery)
            async let candidate: Void = reportRuruSelection(client, info: info, due: due)
            async let presence: Void = reportRuruPresence(witness, info: info, generation: generation, due: due)
            async let status: Void = reportRuruOperational(client, info: info, generation: generation, due: due)
            _ = await (candidate, presence, status)
        } catch {
            guard generation == ruruConnectionGeneration, !Task.isCancelled else { return }
            endRuruReport(.discovery, RuruReportSample.failure(error), success: false)
            for channel in [RuruReportChannel.candidate, .presence, .operational] {
                endRuruReport(channel, "discovery failed", success: false)
            }
        }
        _ = await health
    }

    private func reportRuruHealth(_ generation: UUID, due: ContinuousClock.Instant) async {
        guard generation == ruruConnectionGeneration, !Task.isCancelled else { return }
        beginRuruReport(.health, due: due)
        let (health, outcome) = await meshWitnessClient.healthResult()
        guard generation == ruruConnectionGeneration, !Task.isCancelled else { return }
        endRuruReport(.health, outcome, success: health == .ready || health == .recovering)
        if let health, let message = health.transitionMessage(from: meshWitnessHealth) {
            addEvent(ActivityEvent(timestamp: Date(), kind: health == .unreachable ? .warning : .info, message: message))
        }
        meshWitnessHealth = health
        meshPrimaryPreferenceTracker.setAuthorityReady(health == .ready)
        await publishMeshPrimaryPreference()
    }

    private func reportRuruSelection(_ client: RuruLeaseClient, info: RuruServiceDescription,
                                     due: ContinuousClock.Instant) async {
        guard !Task.isCancelled, client === ruruLeaseClient else { return }
        guard info.supports("serviceControl") else {
            endRuruReport(.candidate, "unsupported", success: false)
            return
        }
        if settings.requiredRuruService != nil { ruruSyncState.lastOwnerTerm = info.lease?.term ?? 0 }
        guard let decision = try? await submitRuruCandidate(.periodic, client: client, due: due),
              !Task.isCancelled, client === ruruLeaseClient else { return }
        if settings.requiredRuruService != nil {
            ruruSyncState.transferTo = decision.running ? decision.transferTo : nil
            if !decision.running { ruruSyncStatus = "Stopped in Ruru" }
        }
        await cluster.applyServiceDecision(decision, node: meshLocalNodeID)
    }

    private func reportRuruPresence(_ witness: MeshWitnessConfiguration, info: RuruServiceDescription,
                                    generation: UUID, due: ContinuousClock.Instant) async {
        guard generation == ruruConnectionGeneration, !Task.isCancelled else { return }
        guard info.supports("participantPresence"), info.capabilities["participantPresence"]?.version == 1 else {
            endRuruReport(.presence, "unsupported", success: false)
            return
        }
        let role: MeshWitnessClient.ParticipantRole
        switch runtimeClusterMode {
        case .leader: role = meshOwnershipExpired ? .unknown : .active
        case .standby: role = .standby
        case .worker: role = .worker
        default: role = .unknown
        }
        let power = PowerSourceMonitor.current()
        beginRuruReport(.presence, due: due)
        do {
            try await meshWitnessClient.submitPresence(
                role: role, webUIURL: localMeshPublicAddress, power: power.source != .unknown ? power : nil, expected: witness
            )
            guard generation == ruruConnectionGeneration, !Task.isCancelled else { return }
            endRuruReport(.presence)
        } catch {
            guard generation == ruruConnectionGeneration, !Task.isCancelled else { return }
            endRuruReport(.presence, RuruReportSample.failure(error), success: false)
        }
    }

    private func reportRuruOperational(_ client: RuruLeaseClient, info: RuruServiceDescription,
                                       generation: UUID, due: ContinuousClock.Instant) async {
        let readiness = await currentMeshOperationalReadiness()
        guard generation == ruruConnectionGeneration, !Task.isCancelled else { return }
        meshOperationalReadiness = readiness
        guard info.supports("operationalStatus") else {
            endRuruReport(.operational, "unsupported", success: false)
            return
        }
        beginRuruReport(.operational, due: due)
        do {
            try await client.reportOperationalStatus(state: readiness.state, components: readiness.components)
            guard generation == ruruConnectionGeneration, !Task.isCancelled else { return }
            endRuruReport(.operational)
        } catch {
            guard generation == ruruConnectionGeneration, !Task.isCancelled else { return }
            endRuruReport(.operational, RuruReportSample.failure(error), success: false)
        }
    }

    /// Clears cached intent (any endpoint, cluster or token change, or stop)
    /// and, when configured, polls `POST /v1/service/policy` every 5 s. Results
    /// from an earlier generation are dropped by the tracker.
    func restartMeshPrimaryPolicyPolling(configured: Bool) {
        meshPrimaryPolicyTask?.cancel()
        meshPrimaryPolicyTask = nil
        let generation = meshPrimaryPreferenceTracker.reset(configured: configured)
        meshPrimaryPreferenceTracker.setAuthorityReady(meshWitnessHealth == .ready)
        Task { await publishMeshPrimaryPreference() }
        guard configured, !Self.isRunningUnderXCTest else { return }
        meshPrimaryPolicyTask = Task { [weak self] in
            var schedule = RuruReportSchedule(interval: .seconds(5))
            while !Task.isCancelled {
                guard let client = self?.meshWitnessClient else { return }
                self?.beginRuruReport(.policy, due: schedule.due)
                let (fetch, outcome) = await client.primaryPolicyResult()
                guard !Task.isCancelled, let self else { return }
                if case .policy = fetch { self.endRuruReport(.policy) } else {
                    self.endRuruReport(.policy, outcome, success: false)
                }
                if let fetch, self.meshPrimaryPreferenceTracker.ingest(fetch, generation: generation, at: .now) {
                    await self.publishMeshPrimaryPreference()
                }
                schedule.advance()
                try? await Task.sleep(until: schedule.due, clock: .continuous)
            }
        }
    }

    var effectiveRuruUnreachablePolicy: RuruUnreachablePolicy { .pauseOnLeaseExpiry }

    func applyRuruUnreachablePolicy() async {
        if settings.clusterRuruUnreachablePolicy == .stayPrimary {
            settings.clusterRuruUnreachablePolicy = .pauseOnLeaseExpiry
            saveSettings()
            logs.append("Ruru now pauses managed output on lease expiry. The old Stay as Primary setting has been retired.")
        }
    }

    /// The Mac that runs the bot now, from the cluster map.
    var meshCurrentOwnerName: String {
        if runtimeClusterMode == .leader, !meshOwnershipExpired {
            return settings.clusterNodeName.isEmpty ? "This Mac" : "\(settings.clusterNodeName) (this Mac)"
        }
        return clusterNodes.first { $0.role == .leader && $0.status != .disconnected }?.displayName ?? "None"
    }

    // Retained for the existing admin status response.
    var meshHoldingPrimaryWhileWitnessUnreachable: Bool { false }

    func meshNodeName(forNodeID id: String, grants: [MeshCredentialGrant]) -> String {
        if id == meshLocalNodeID {
            return settings.clusterNodeName.isEmpty ? "This Mac" : "\(settings.clusterNodeName) (this Mac)"
        }
        if let grant = grants.first(where: { $0.nodeID == id }), !grant.nodeName.isEmpty {
            return grant.nodeName
        }
        return "Node \(id.prefix(8))"
    }

    func meshPreferredPrimaryText(grants: [MeshCredentialGrant]) -> String {
        let preference = meshPrimaryPreference
        let preferred = preference.policy?.preferredPrimaryNodeID.map { meshNodeName(forNodeID: $0, grants: grants) }
        switch preference.status {
        case .notConfigured: return "—"
        case .checking: return "Checking Ruru…"
        case .unsupported: return "Not supported by this Ruru"
        case .unavailable: return preferred.map { "Unavailable (last: \($0))" } ?? "Unavailable"
        case .current: return preferred ?? "None set in Ruru"
        }
    }

    func publishMeshPrimaryPreference() async {
        let preference = meshPrimaryPreferenceTracker.preference
        if meshPrimaryPreference != preference { meshPrimaryPreference = preference }
        await cluster.setPrimaryPreference(preference)
    }

    /// Drops replies from a replaced connection or a stopped session. A delayed
    /// grant must be released by its original client rather than installed here.
    @discardableResult
    func installRuruLease(_ lease: RuruLease?, generation: UUID, deadline: ContinuousClock.Instant?,
                          replacing previous: RuruLease? = nil) async -> Bool {
        guard generation == ruruConnectionGeneration, previous == nil || currentRuruLease == previous else { return false }
        if previous == nil || lease == nil { invalidateDiscordActivation() }
        if lease == nil { closeBackupPairing() }
        currentRuruLease = lease
        await updateMeshOwnershipDeadline(deadline)
        return generation == ruruConnectionGeneration && currentRuruLease == lease
    }

    /// Withdraw permission before suspending. A pending renewal cannot reinstall
    /// the retired grant, and the remote release has no local state left to clear.
    func retireRuruLease(term: Int, generation: UUID) async -> RuruLease? {
        guard generation == ruruConnectionGeneration, let lease = currentRuruLease, lease.term == Int64(term) else { return nil }
        closeBackupPairing()
        invalidateDiscordActivation()
        currentRuruLease = nil
        await updateMeshOwnershipDeadline(.now)
        await service.setOutputAllowed(false)
        await service.drainDiscordWrites()
        return lease
    }

    var meshOwnershipExpired: Bool {
        meshOwnershipDeadline.map { ContinuousClock.now >= $0 } ?? false
    }

    /// Diagnostic only: missing permission is not a valid lease, even before an expiry is known.
    var meshHasValidLocalLease: Bool {
        runtimeClusterMode == .leader && currentRuruLease != nil
            && meshOwnershipDeadline.map { ContinuousClock.now < $0 } == true
    }

    func updateMeshOwnershipDeadline(_ deadline: ContinuousClock.Instant?) async {
        meshOwnershipDeadline = deadline
        await service.setOutputLeaseDeadline(deadline)
        guard meshOwnershipDeadline == deadline else { return }
        await cluster.setOwnershipDeadline(deadline)
    }

    var localMeshPublicAddress: String {
        guard settings.adminWebUI.enabled else { return "" }
        if settings.adminWebUI.internetAccessEnabled, !settings.adminWebUI.normalizedHostname.isEmpty {
            return "https://" + settings.adminWebUI.normalizedHostname
        }
        let active = adminWebPublicAccessStatus.publicURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return active.isEmpty ? settings.adminWebUI.publicBaseURL.trimmingCharacters(in: .whitespacesAndNewlines) : active
    }

    func restoreMeshCommandCooldowns() {
        let url = SwiftBotStorage.folderURL().appendingPathComponent("bot-command-cooldowns.json")
        guard let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: Date].self, from: data) else { return }
        lastCommandTimeByUserId = values.filter { Date().timeIntervalSince($0.value) < commandCooldown }
    }

    func persistMeshCommandCooldowns() {
        let url = SwiftBotStorage.folderURL().appendingPathComponent("bot-command-cooldowns.json")
        let recent = lastCommandTimeByUserId.filter { Date().timeIntervalSince($0.value) < commandCooldown }
        try? JSONEncoder().encode(recent).write(to: url, options: .atomic)
    }

    func meshPromotionReadiness(verifyingCheckpointFor incomingTerm: Int64? = nil) async -> String? {
        guard !configReloadPending, meshConfigurationSyncsInFlight == 0 else { return "shared configuration or credentials are being installed" }
        guard !automationStore.hasLoadFailure else { return "automation rules could not be loaded" }
        guard automationStore.isLoaded else { return "automation rules are not loaded" }
        guard !settings.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "Discord token has not been paired" }
        if settings.requiredRuruService != nil {
            if let incomingTerm {
                guard ruruSyncState.importing, incomingTerm > 0, currentRuruLease == nil,
                      await cluster.currentLeaderTerm() == Int(incomingTerm) else { return "checkpoint ownership changed" }
            } else {
                guard !ruruSyncState.importing else { return "installing Ruru checkpoint" }
                if let lease = currentRuruLease, lease.isValid { return nil }
                guard let term = ruruSyncState.lastOwnerTerm else { return "waiting for Ruru service state" }
                if term == 0, recordingWitnessConfiguration.initialSource == true { return nil }
                guard term > 0, ruruSyncState.verifiedTerm == term else { return "waiting for verified Ruru sync" }
            }
        }
        guard await store.meshSnapshotVersion() != nil else { return "shared configuration has not completed its first sync" }
        guard let enrollment = try? await meshCredentialStore.loadOrCreateLocalEnrollment(),
              await meshCredentialStore.authorizedPublicKey(nodeID: enrollment.nodeID) != nil else { return "this failover has no credential approval" }
        guard !configReloadPending, meshConfigurationSyncsInFlight == 0 else { return "shared configuration or credentials are being installed" }
        return nil
    }

    /// Builds a local report only. No caller may use this result to change
    /// cluster ownership, output gating, or a Ruru lease.
    func currentMeshOperationalReadiness() async -> MeshOperationalReadiness {
        let hasSnapshot = await store.meshSnapshotVersion() != nil
        let credentialsApproved: Bool
        if let enrollment = try? await meshCredentialStore.loadOrCreateLocalEnrollment() {
            credentialsApproved = await meshCredentialStore.authorizedPublicKey(nodeID: enrollment.nodeID) != nil
        } else {
            credentialsApproved = false
        }
        let peerState: RuruOperationalState
        if settings.requiredRuruService != nil {
            if meshHasValidLocalLease {
                peerState = .ready
            } else if ruruSyncState.importing || ruruSyncState.verifiedTerm == nil {
                peerState = .synchronizing
            } else if ruruSyncState.lastOwnerTerm != ruruSyncState.verifiedTerm {
                peerState = .outdated
            } else { peerState = .ready }
        } else if settings.clusterMode == .standalone {
            peerState = .unknown
        } else if clusterNodes.contains(where: { $0.status == .disconnected }) {
            peerState = .degraded
        } else if settings.clusterMode == .standby, meshLastSuccessfulSync == nil {
            peerState = .synchronizing
        } else if let lastSync = meshLastSuccessfulSync, Date().timeIntervalSince(lastSync) > 60 {
            peerState = .degraded
        } else if clusterNodes.isEmpty {
            peerState = .unknown
        } else {
            peerState = .ready
        }
        return MeshOperationalReadiness.evaluate(automationsLoaded: automationStore.isLoaded && !automationStore.hasLoadFailure,
                                                 hasDiscordToken: !settings.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                                 hasSnapshot: hasSnapshot, credentialsApproved: credentialsApproved,
                                                 peerState: peerState, discordConnected: status == .running,
                                                 passive: settings.requiredRuruService != nil && runtimeClusterMode == .standby)
    }

    func meshCredentialsSnapshot() async -> MeshCredentialsResponse {
        let term = await cluster.currentLeaderTerm()
        _ = await store.exportMeshSyncedFiles(excludingFileNames: [], leaderTerm: term)
        let version = await store.meshSnapshotVersion()
        let grants = try? await meshCredentialStore.verifiedGrants()
        return meshCredentials(term: term, revision: version?.revision ?? 0, peerGrants: grants, managed: false)
    }

    func meshCredentials(term: Int, revision: Int64, peerGrants: [MeshCredentialGrant]? = nil,
                         managed: Bool) -> MeshCredentialsResponse {
        MeshCredentialsResponse(
            // Team keys ride along under "<provider>.team"; older nodes ignore them.
            gameProviderTokens: Dictionary(uniqueKeysWithValues: GameProviderID.allCases.flatMap { id -> [(String, String)] in
                [(id.rawValue, settings.gameProviders.token(for: id)),
                 (id.rawValue + ".team", settings.gameProviders.teamToken(for: id))]
            }),
            discordOAuthClientSecret: managed ? nil : settings.adminWebUI.discordOAuth.clientSecret,
            discordToken: settings.token,
            automationWebhookURLs: AutomationWebhookVault.urls(for: automationStore.rules),
            authorizedCredentialGrants: managed ? nil : peerGrants,
            leaderTerm: term, configRevision: revision
        )
    }

    @discardableResult
    func pullMeshConfiguration() async -> Bool {
        guard await cluster.currentSnapshot().mode == .standby,
              let data = await cluster.fetchConfigFiles() else { return false }
        return await applyMeshSyncedConfigFiles(data, sourceDescription: "pulled")
    }

    func catchUpForHandback(term: Int) async -> Bool {
        guard await pullMeshConfiguration(), await syncMeshCredentials() else { return false }
        var cursor = localLastMergedRecordID
        // Bounded iterative paging: a frozen owner cannot grow this history.
        for _ in 0..<100 {
            guard let page = await cluster.fetchResyncPage(fromRecordID: cursor, pageSize: 500),
                  page.leaderTerm == term else { return false }
            await handleMeshSync(page, paginate: false)
            let next = page.cursorRecordID ?? page.conversations.last?.id
            if page.hasMore, next == nil || next == cursor { return false }
            cursor = next
            if !page.hasMore {
                await pullWikiCacheFromLeader()
                guard await pullMeshConfiguration(), await syncMeshCredentials() else { return false }
                meshLastSuccessfulSync = Date()
                return await cluster.currentLeaderTerm() == term
            }
        }
        return false
    }

    func freezeMeshWrites() async -> Bool {
        guard hasCurrentConfiguration, !changingBotCredentials else { return false }
        meshWritesPaused = true
        await service.setOutputAllowed(false)
        await service.drainDiscordWrites()
        guard await automationService.pauseAndDrain() else { return false }
        patchyMonitorTask?.cancel()
        patchyMonitorTask = nil
        gameTrackingMonitorTask?.cancel()
        gameTrackingMonitorTask = nil
        cancelGameSessionSweeper()
        guard hasCurrentConfiguration, await communityStatsStore.flush(), hasCurrentConfiguration else { return false }
        if automationStore.isLoaded {
            guard await automationStore.saveNow(), hasCurrentConfiguration else { return false }
        }
        do { try await store.save(settings) } catch {
            logs.append("SwiftMesh could not save settings before handover: \(error.localizedDescription)")
            return false
        }
        return true
    }

    func resumeMeshWrites() async {
        let owns = await cluster.hasActiveOwnership()
        guard owns else { return }
        meshWritesPaused = false
        await automationService.resume()
        if !activationAllowsOutput {
            await connectDiscordInternal()
            guard activationAllowsOutput else { return }
        }
        await service.setOutputAllowed(true)
        configurePatchyMonitoring()
        lastGameTrackingMonitoringSnapshot = nil
        configureGameTrackingMonitoring()
        await automationService.resumePendingExecutions(token: settings.token, rules: automationStore.rules)
    }

    func meshDidPromote() async {
        lastPublishedRole = .leader
        restoreMeshCommandCooldowns()
        meshWritesPaused = false
        await automationService.resume()
        if let id = settings.requiredRuruService, let lease = currentRuruLease {
            ruruSyncState.verifiedTerm = lease.term
            _ = await store.exportMeshSyncedFiles(excludingFileNames: [], leaderTerm: Int(lease.term))
            if let version = await store.meshSnapshotVersion(), version.leaderTerm == Int(lease.term) {
                try? await swiftMeshConfigStore.recordCheckpoint(version, service: id, node: meshLocalNodeID)
            }
        }
        logs.append("This Mac became active after checking shared state and ownership.")
        await handleClusterRoleChange()
        await connectDiscordAfterPromotion()
    }

    /// A deliberate Stop is not a demotion. `ClusterCoordinator.stopAll()` runs
    /// the demotion handler to close output, which marks this Mac as Standby
    /// and leaves the released lease's deadline to expire; either one locked a
    /// stopped Primary's settings as "managed by the Primary node". Output is
    /// already closed here, and Start acquires ownership again before enabling it.
    func meshDidStop() async {
        closeBackupPairing()
        let relay = ruruSyncTask
        let reports = meshWitnessHealthTask
        relay?.cancel()
        reports?.cancel()
        ruruSyncTask = nil
        meshWitnessHealthTask = nil
        // Complete cancellation before replacing the generation. An interrupted
        // import must not strand Start behind a previous installation flag.
        await relay?.value
        await reports?.value
        if !isTerminating, ruruSyncState.reports[.candidate]?.attempted != nil,
           settings.requiredRuruService != nil, let client = ruruLeaseClient {
            _ = try? await submitRuruCandidate(.withdraw, client: client)
        }
        // Stale intent must not survive a stop; Start polls again.
        meshPrimaryPolicyTask?.cancel()
        meshPrimaryPolicyTask = nil
        meshPrimaryPreferenceTracker.reset(configured: meshWitnessHealth != nil)
        await publishMeshPrimaryPreference()
        lastPublishedRole = nil
        clusterSnapshot = await cluster.currentSnapshot()
        ruruConnectionGeneration = UUID()
        ruruSyncState = RuruSyncState()
        currentRuruLease = nil
        await updateMeshOwnershipDeadline(settings.requiredRuruService == nil ? nil : .now)
    }

    func meshDidDemote() async {
        invalidateDiscordActivation()
        closeBackupPairing()
        meshWritesPaused = true
        await service.setOutputAllowed(false)
        await service.drainDiscordWrites()
        _ = await automationService.pauseAndDrain()
        await service.disconnect()
        lastPublishedRole = .standby
        connectionDiagnostics.lastGatewayCloseCode = nil
        status = .stopped
        logs.append("SwiftMesh returned to Standby; Discord output closed.")
        await handleClusterRoleChange()
        meshWritesPaused = false
    }

    @discardableResult
    func syncMeshCredentials() async -> Bool {
        guard settings.requiredRuruService == nil, await cluster.currentSnapshot().mode == .standby,
              let payload = await cluster.fetchCredentials() else { return false }
        return await installMeshCredentials(payload)
    }

    func installMeshCredentials(_ payload: MeshCredentialsResponse) async -> Bool {
        guard let term = payload.leaderTerm, term == (await cluster.currentLeaderTerm()),
              let revision = payload.configRevision,
              let version = await store.meshSnapshotVersion(), version.leaderTerm == term,
              revision >= version.revision, let grants = payload.authorizedCredentialGrants,
              let token = payload.discordToken, !token.isEmpty,
              payload.ruruWitness?.isValid ?? true else { return false }
        guard let existing = try? await Self.loadWitnessSettingsOffMain(),
              MeshWitnessSettingsStore.canInherit(payload.ruruWitness, existing: existing) else {
            logs.append("SwiftMesh credential sync stopped: cannot verify the local Ruru pairing.")
            return false
        }
        meshConfigurationSyncsInFlight += 1
        defer { meshConfigurationSyncsInFlight -= 1 }
        let local = await cluster.currentSnapshot()
        guard local.mode == .standby, local.runtimeState != .promoting, local.runtimeState != .demoting else { return false }
        do {
            try await meshCredentialStore.replaceGrants(grants)
            var staged = settings
            staged.token = token
            staged.adminWebUI.discordOAuth.clientSecret = payload.discordOAuthClientSecret ?? ""
            for id in GameProviderID.allCases {
                staged.gameProviders.setToken(payload.gameProviderTokens[id.rawValue] ?? "", for: id)
                staged.gameProviders.setTeamToken(payload.gameProviderTokens[id.rawValue + ".team"] ?? "", for: id)
            }
            for (id, url) in payload.automationWebhookURLs ?? [:] where !url.isEmpty {
                guard AutomationWebhookVault.store(url, id: id), AutomationWebhookVault.url(for: id) == url else {
                    return false
                }
            }
            // Companion credentials and tunnel routes belong to their host Mac.
            try await store.save(staged)
            guard await store.verifySyncedSecrets(staged) else { return false }
            guard await cluster.currentLeaderTerm() == term else { return false }
            settings.token = token
            settings.adminWebUI.discordOAuth.clientSecret = payload.discordOAuthClientSecret ?? ""
            for id in GameProviderID.allCases {
                settings.gameProviders.setToken(payload.gameProviderTokens[id.rawValue] ?? "", for: id)
                settings.gameProviders.setTeamToken(payload.gameProviderTokens[id.rawValue + ".team"] ?? "", for: id)
            }
            // Each Mac pairs with Ruru itself. A connection sent by an older
            // Primary is never saved: its token can be bound to that Primary.
            meshLastSuccessfulSync = Date()
            return true
        } catch {
            logs.append("SwiftMesh could not persist paired credentials: \(error.localizedDescription)")
            return false
        }
    }
}
