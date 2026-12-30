import Foundation
import SwiftUI
import AppKit

extension AppModel {

    /// Rotate the HMAC secret used by the existing HTTP transport.
    /// All connected nodes must be updated to the new value.
    func rotateSwiftMeshSharedSecret() {
        settings.clusterSharedSecret = UUID().uuidString + UUID().uuidString
        saveSettings()
        logs.append("SwiftMesh transport secret rotated; update connected nodes.")
    }

    // MARK: - Bidirectional config mutations (Failover GUI → Primary)

    /// Failover-side: push a GUI edit up to the Primary (the sole writer).
    /// Fire-and-forget from the synchronous GUI mutators. On success we pull
    /// config straight back so the local UI reconciles fast (works through
    /// residential NAT, where the Primary's outbound push to us may not land).
    /// On failure we surface a blocking error and apply nothing locally.
    /// - Parameter revertOnFailure: when the GUI already applied the edit to a
    ///   local copy optimistically (the whole-section views that bind straight
    ///   to `settings`), pull the Primary's authoritative config on failure too
    ///   so the optimistic change is rolled back rather than left diverged.
    func forwardConfigMutationToPrimary(_ mutation: MeshConfigMutation, revertOnFailure: Bool = false) {
        logs.append("[INFO] SwiftMesh: sending \(mutation.auditDescription) to Primary…")
        Task { [weak self] in
            guard let self else { return }
            let result = await self.cluster.sendConfigMutation(mutation)
            await MainActor.run {
                switch result {
                case .success:
                    self.logs.append("[OK] SwiftMesh: Primary accepted \(mutation.auditDescription).")
                    self.meshConfigMutationError = nil
                case .failure(let error):
                    self.logs.append("[ERR] SwiftMesh: \(error.userMessage)")
                    self.meshConfigMutationError = error.userMessage
                }
            }
            // Reconcile from the Primary's authoritative copy: always on success,
            // and on failure too when the edit was applied optimistically.
            switch result {
            case .success:
                await self.pullConfigFilesFromLeader()
            case .failure:
                if revertOnFailure { await self.pullConfigFilesFromLeader() }
            }
        }
    }

    // MARK: Sweep (separate store — reconciles via its own pull channel)

    /// Failover-side: pull the Primary's authoritative Sweep policies and adopt
    /// them locally. Best-effort; a no-op when the Primary is unreachable.
    func pullSweepPoliciesFromLeader() async {
        guard let data = await cluster.fetchSweepPolicies() else { return }
        sweepService.importSyncData(data)
        logs.append("SwiftMesh: pulled Sweep policies from Primary")
    }

    /// Sweep edit entry points used by the GUI. Sweep is applied locally on
    /// every node (its dispatcher is a no-op off-Primary), so on a Failover we
    /// apply optimistically for instant feedback, forward the intent to the
    /// Primary, then reconcile from the Primary's authoritative copy. A local
    /// divergence while the Primary is unreachable self-heals on the next pull
    /// (registration re-sync).
    func sweepUpsertPolicy(_ policy: SweepPolicy) {
        sweepService.upsert(policy)
        if forwardsConfigEditsToPrimary { forwardSweepMutationToPrimary(.sweepUpsertPolicy(policy)) }
    }

    func sweepDeletePolicy(_ policyID: UUID) {
        sweepService.delete(policyID: policyID)
        if forwardsConfigEditsToPrimary { forwardSweepMutationToPrimary(.sweepDeletePolicy(policyID)) }
    }

    func sweepSetPolicyEnabled(_ policyID: UUID, enabled: Bool) {
        sweepService.setEnabled(enabled, for: policyID)
        if forwardsConfigEditsToPrimary { forwardSweepMutationToPrimary(.sweepSetPolicyEnabled(policyID, enabled)) }
    }

    func sweepSetGlobalPaused(_ paused: Bool) {
        sweepService.globalPaused = paused
        if forwardsConfigEditsToPrimary { forwardSweepMutationToPrimary(.sweepSetGlobalPaused(paused)) }
    }

    private func forwardSweepMutationToPrimary(_ mutation: MeshConfigMutation) {
        logs.append("[INFO] SwiftMesh: sending \(mutation.auditDescription) to Primary…")
        Task { [weak self] in
            guard let self else { return }
            let result = await self.cluster.sendConfigMutation(mutation)
            await MainActor.run {
                switch result {
                case .success:
                    self.logs.append("[OK] SwiftMesh: Primary accepted \(mutation.auditDescription).")
                    self.meshConfigMutationError = nil
                case .failure(let error):
                    self.logs.append("[ERR] SwiftMesh: \(error.userMessage)")
                    self.meshConfigMutationError = error.userMessage
                }
            }
            // Reconcile from the Primary's authoritative Sweep state either way:
            // confirms on success, reverts the optimistic edit on a rejection.
            await self.pullSweepPoliciesFromLeader()
        }
    }

    /// Primary-side: apply a mutation received from a Failover's GUI. Runs on
    /// the main actor (touches @Published settings and the @MainActor stores).
    /// Persistence + replication is flushed *before* returning so that the
    /// Failover's immediate post-success config pull reads a current copy
    /// rather than racing the Primary's throttled/debounced save. The change
    /// also reaches every follower via the normal config-files sync path.
    @MainActor
    func applyMeshConfigMutation(_ request: MeshConfigMutationRequest) async -> MeshConfigMutationResponse {
        switch request.mutation {
        case .patchyUpsertTarget(let target):
            updatePatchyTargetLocally(target)   // upsert
            await flushSettingsToFollowersNow()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .patchyDeleteTarget(let id):
            deletePatchyTargetLocally(id)
            await flushSettingsToFollowersNow()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .patchySetTargetEnabled(let id, let enabled):
            guard settings.patchy.sourceTargets.contains(where: { $0.id == id }) else {
                return MeshConfigMutationResponse(applied: false, reason: "No Patchy target with that id")
            }
            setPatchyTargetEnabledLocally(id, enabled: enabled)
            await flushSettingsToFollowersNow()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .automationUpsertRule(let rule):
            do {
                try rule.validate()
            } catch {
                return MeshConfigMutationResponse(applied: false, reason: "Invalid automation: \(error.localizedDescription)")
            }
            guard automationStore.upsert(rule), await automationStore.saveNow() else {
                return MeshConfigMutationResponse(applied: false, reason: "Couldn’t save the automation or its Keychain credential")
            }
            await notifyConfigFilesChangedIfLeader()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .automationDeleteRule(let id):
            automationStore.remove(id: id)
            await automationStore.saveNow()
            await notifyConfigFilesChangedIfLeader()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .automationToggleRule(let id):
            guard automationStore.rules.contains(where: { $0.id == id }) else {
                return MeshConfigMutationResponse(applied: false, reason: "No automation with that id")
            }
            automationStore.toggleEnabled(id: id)
            await automationStore.saveNow()
            await notifyConfigFilesChangedIfLeader()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .commandSetEnabled(let name, let surfaces, let enabled):
            guard !surfaces.isEmpty else {
                return MeshConfigMutationResponse(applied: false, reason: "No command surfaces specified")
            }
            for surface in surfaces {
                setCommandEnabled(name: name, surface: surface.lowercased(), enabled: enabled)
            }
            await flushSettingsToFollowersNow()
            await registerSlashCommandsIfNeeded()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .replaceWelcomeFlow(let section):
            settings.welcomeFlow = section
            await flushSettingsToFollowersNow()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .replaceVoice(let section):
            settings.voice = section
            await flushSettingsToFollowersNow()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .replaceWikiBot(let section):
            settings.wikiBot = section
            settings.wikiBot.normalizeSources()
            refreshWikiCommands()
            await flushSettingsToFollowersNow()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .replaceMusicLinkWatch(let section):
            settings.musicLinkWatch = section
            await flushSettingsToFollowersNow()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .sweepUpsertPolicy(let policy):
            guard sweepService.upsert(policy) else { return .init(applied: false, reason: "Review in Sweep first") }
            await sweepService.flushPersist()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .sweepDeletePolicy(let id):
            sweepService.delete(policyID: id)
            await sweepService.flushPersist()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .sweepSetPolicyEnabled(let id, let enabled):
            guard sweepService.policies.contains(where: { $0.id == id }) else {
                return MeshConfigMutationResponse(applied: false, reason: "No Sweep policy with that id")
            }
            guard sweepService.setEnabled(enabled, for: id) else { return .init(applied: false, reason: "Review in Sweep first") }
            await sweepService.flushPersist()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        case .sweepSetGlobalPaused(let paused):
            sweepService.globalPaused = paused
            await sweepService.flushPersist()
            return MeshConfigMutationResponse(applied: true, reason: nil)
        }
    }

    /// Persist `settings` to disk now (bypassing the `saveSettings()` throttle)
    /// and push the refreshed config files to followers. Used by the config
    /// mutation handler so a Failover's immediate reconciliation pull is fresh.
    @MainActor
    private func flushSettingsToFollowersNow() async {
        let snapshot = settings
        do {
            try await store.save(snapshot)
        } catch {
            logs.append("[ERR] SwiftMesh: failed to persist mutation: \(error.localizedDescription)")
        }
        await notifyConfigFilesChangedIfLeader()
    }

    /// Automation edit entry points used by the GUI (native + web). On a
    /// Failover these forward to the Primary; otherwise they apply locally.
    @MainActor
    @discardableResult
    func applyAutomationUpsert(_ rule: Automations.Rule) -> Bool {
        if forwardsConfigEditsToPrimary {
            forwardConfigMutationToPrimary(.automationUpsertRule(rule))
            return true
        }
        return automationStore.upsert(rule)
    }

    @MainActor
    func applyAutomationRemove(id: String) {
        if forwardsConfigEditsToPrimary {
            forwardConfigMutationToPrimary(.automationDeleteRule(id))
            return
        }
        automationStore.remove(id: id)
    }

    @MainActor
    func applyAutomationToggle(id: String) {
        if forwardsConfigEditsToPrimary {
            forwardConfigMutationToPrimary(.automationToggleRule(id))
            return
        }
        automationStore.toggleEnabled(id: id)
    }

    // MARK: - Cluster / SwiftMesh

    func refreshClusterStatus() {
        Task {
            await pollClusterStatus()
            let snapshot = await cluster.currentSnapshot()
            await MainActor.run {
                self.clusterSnapshot = snapshot
                self.lastClusterStatusRefreshAt = Date()
                self.logSwiftMeshStatus(snapshot, context: "Refresh")
            }
        }
    }

    func testWorkerLeaderConnection(leaderAddress: String? = nil, leaderPort: Int? = nil) {
        let address = leaderAddress ?? settings.clusterLeaderAddress
        let port = leaderPort ?? settings.clusterLeaderPort

        Task {
            await MainActor.run {
                self.workerConnectionTestInProgress = true
                self.workerConnectionTestIsSuccess = false
                self.workerConnectionTestStatus = "Testing connection..."
                self.workerConnectionTestOutcome = nil
            }

            let outcome = await performWorkerConnectionTest(
                leaderAddress: address,
                leaderPort: port
            )

            await MainActor.run {
                self.workerConnectionTestInProgress = false
                self.workerConnectionTestIsSuccess = outcome.isSuccess
                self.workerConnectionTestStatus = outcome.message
                self.workerConnectionTestOutcome = outcome
                self.lastClusterStatusRefreshAt = Date()
                self.logs.append("SwiftMesh worker connection test: \(outcome.message)")
            }
        }
    }

    func refreshClusterStatusNow() async -> ClusterSnapshot {
        await pollClusterStatus()
        let snapshot = await cluster.currentSnapshot()
        self.clusterSnapshot = snapshot
        logSwiftMeshStatus(snapshot, context: "Refresh")
        return snapshot
    }

    func scheduleClusterNodesRefresh() {
        clusterNodesRefreshTask?.cancel()
        clusterNodesRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self else { return }
            await self.pollClusterStatus()
        }
    }

    func handleClusterRoleChange() async {
        // 1. Reconfigure mesh sync (to switch between pushing and pulling)
        configureMeshSync()

        // 2. Reconfigure Patchy (to ensure it starts/pauses correctly)
        configurePatchyMonitoring()

        // 3. Ensure Media Monitor is running or paused correctly
        startMediaMonitor()

        // 4. Update UI state (triggers refresh of banners and status indicators)
        await MainActor.run {
            self.objectWillChange.send()
        }
    }

    func configureMeshSync() {
        meshSyncTask?.cancel()
        meshSyncTask = nil
        guard settings.requiredRuruService == nil else { return }

        let mode = runtimeClusterMode
        guard mode == .leader || mode == .standby else { return }

        meshSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                // Leader pushes, Standby pulls
                // Sync every 60 seconds.
                try? await Task.sleep(for: .seconds(15))
                if Task.isCancelled { break }

                guard let self else { break }

                let currentMode = self.runtimeClusterMode
                if currentMode == .leader {
                    // 1. Push worker registry to all nodes
                    await self.cluster.pushWorkerRegistryToStandbys()
                    // 2. Push incremental conversation batches per node
                    await self.pushIncrementalConversationsToAllNodes()
                } else if currentMode == .standby {
                    // 3. Standby: Pull config files and wiki cache from Primary
                    await self.pullConfigFilesFromLeader()
                    await self.pullWikiCacheFromLeader()
                    await self.pullCredentialsIfNeeded()
                    await self.requestResyncFromLeader(fromRecordID: self.localLastMergedRecordID)
                }
            }
        }
    }

    func setupBackgroundRefreshScheduler() {
        let scheduler = NSBackgroundActivityScheduler(identifier: "com.swiftbot.meshBackgroundRefresh")
        scheduler.repeats = true
        scheduler.interval = 15 * 60        // 15 minutes
        scheduler.tolerance = 5 * 60        // 5-minute tolerance window
        scheduler.qualityOfService = .background
        scheduler.schedule { [weak self] completion in
            guard let self else { completion(.finished); return }
            Task {
                await self.runBackgroundMeshRefresh()
                completion(.finished)
            }
        }
        backgroundRefreshScheduler = scheduler
    }

    func runBackgroundMeshRefresh() async {
        guard runtimeClusterMode == .standby || runtimeClusterMode == .worker else { return }
        await pullConfigFilesFromLeader()
        await requestResyncFromLeader(fromRecordID: localLastMergedRecordID)
    }

    func pushIncrementalConversationsToAllNodes() async {
        let nodes = await cluster.registeredNodeInfo()
        guard !nodes.isEmpty else { return }
        let currentTerm = await cluster.currentLeaderTerm()
        let liveSnapshot = await MainActor.run { buildMeshLiveSnapshot() }
        for (nodeName, baseURL) in nodes {
            let cursor = await cluster.currentReplicationCursor(for: nodeName)
            let fromID = cursor?.lastSentRecordID ?? ""
            let (records, hasMore) = await conversationStore.recordsSince(fromRecordID: fromID, limit: 500)
            let lastID = records.last?.id
            let payload = MeshSyncPayload(
                conversations: records,
                commandLog: Array(commandLog.prefix(200)),
                voiceLog: Array(voiceLog.prefix(200)),
                activeVoice: activeVoice,
                leaderTerm: currentTerm,
                cursorRecordID: lastID,
                hasMore: hasMore,
                fromCursorRecordID: fromID,
                liveSnapshot: liveSnapshot
            )
            let ok = await cluster.pushConversationsToSingleNode(baseURL, payload)
            if ok, lastID != nil {
                await cluster.updateReplicationCursor(
                    for: nodeName, lastSentRecordID: lastID, term: currentTerm,
                    lastSentRecordTimestamp: records.last?.timestamp, fromRecordID: cursor?.lastSentRecordID
                )
            }
        }
    }

    /// Pushes the live snapshot (bot identity, guilds, counters, etc.) to all
    /// registered Standbys *immediately*, bypassing the 60s sync tick. Use
    /// from event handlers where the Failover dashboard would feel stale
    /// otherwise (identity change at READY, GUILD_CREATE, GUILD_DELETE,
    /// promotion/demotion). Conversations are NOT included — they go via the
    /// incremental path on the next tick. Quiet no-op when not Primary or
    /// when no nodes are registered.
    func pushLiveSnapshotEagerly(reason: String) async {
        let isLeader = await cluster.hasActiveOwnership()
        guard isLeader else { return }
        let nodes = await cluster.registeredNodeInfo()
        guard !nodes.isEmpty else { return }
        let currentTerm = await cluster.currentLeaderTerm()
        let liveSnapshot = await MainActor.run { buildMeshLiveSnapshot() }
        let payload = MeshSyncPayload(
            conversations: [],
            commandLog: nil,
            voiceLog: nil,
            activeVoice: nil,
            leaderTerm: currentTerm,
            liveSnapshot: liveSnapshot
        )
        for (_, baseURL) in nodes {
            _ = await cluster.pushConversationsToSingleNode(baseURL, payload)
        }
        await MainActor.run {
            logs.append("[SwiftMesh] Pushed live snapshot eagerly (reason: \(reason))")
        }
    }

    /// Captures the "feel-alive" snapshot for Standby dashboards (bot identity,
    /// connected guilds, gateway counters, uptime). MainActor-only — all the
    /// source fields are `@Published` on AppModel.
    @MainActor
    func buildMeshLiveSnapshot() -> MeshLiveSnapshot {
        MeshLiveSnapshot(
            botUserId: botUserId,
            botUsername: botUsername.isEmpty ? nil : botUsername,
            botDiscriminator: botDiscriminator,
            botAvatarHash: botAvatarHash,
            connectedServers: connectedServers.isEmpty ? nil : connectedServers,
            gatewayEventCount: gatewayEventCount,
            voiceStateEventCount: voiceStateEventCount,
            readyEventCount: readyEventCount,
            guildCreateEventCount: guildCreateEventCount,
            lastGatewayEventName: lastGatewayEventName,
            lastVoiceStateAt: lastVoiceStateAt,
            lastVoiceStateSummary: lastVoiceStateSummary,
            botStatusRaw: status.rawValue,
            uptimeStartedAt: uptime?.startedAt,
            isHandoverTestActive: clusterSnapshot.isHandoverTestActive,
            handoverTestEndsAt: clusterSnapshot.handoverTestEndsAt,
            scheduledHandoverTestAt: clusterSnapshot.scheduledHandoverTestAt,
            scheduledHandoverTargetNodeName: clusterSnapshot.scheduledHandoverTargetNodeName,
            primaryPublicURL: publicPrimaryURLForSnapshot(),
            runtimeState: clusterSnapshot.runtimeState.rawValue,
            guildIconHashes: guildIconHashes
        )
    }

    private struct PrimaryLiveProbePayload: Decodable {
        let status: String
        let discordConnected: Bool?
    }

    /// Standby-side `/live` HTTPS probe. Used as a second opinion alongside
    /// the direct mesh socket before promoting:
    /// - `true`  → Primary is connected to Discord (abort promotion)
    /// - `false` → Primary is reachable but Discord is offline (promote)
    /// - `nil`   → no public URL configured / probe inapplicable (fall back
    ///   to mesh-only behavior)
    func probePrimaryLiveEndpoint() async -> Bool? {
        let base = await MainActor.run { peerPrimaryPublicURL }
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed) else {
            return nil
        }
        // Append /live to whatever path is configured. publicBaseURL is
        // usually bare ("https://swiftbot.example.com"), but tolerate a
        // trailing slash or pre-existing path.
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = basePath + "/live"
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 6
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return nil
            }
            if let payload = try? JSONDecoder().decode(PrimaryLiveProbePayload.self, from: data) {
                if let connected = payload.discordConnected {
                    return connected
                }
                switch payload.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "online", "passive": return true
                case "offline": return false
                default: return nil
                }
            }
            let body = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased() ?? ""
            switch body {
            case "online", "passive": return true
            case "offline": return false
            default: return nil
            }
        } catch {
            return nil
        }
    }

    /// Returns the Primary's publicly-reachable admin URL when one is actively
    /// serving (Cloudflare tunnel or user-configured public base URL). Returns
    /// `nil` when the Primary only listens locally — in that case the Failover
    /// has no usable secondary reachability path anyway.
    @MainActor
    private func publicPrimaryURLForSnapshot() -> String? {
        if adminWebPublicAccessStatus.isEnabled {
            let url = adminWebPublicAccessStatus.publicURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !url.isEmpty { return url }
        }
        let explicit = settings.adminWebUI.publicBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !explicit.isEmpty { return explicit }
        return nil
    }

    func pullWikiCacheFromLeader() async {
        guard let data = await cluster.fetchWikiCache() else { return }
        if let entries = try? JSONDecoder().decode([WikiContextEntry].self, from: data) {
            for entry in entries {
                await wikiContextCache.upsertEntry(entry)
            }
            logs.append("SwiftMesh: pulled \(entries.count) wiki entry(s) from Primary")
        }
    }

    func pullConfigFilesFromLeader() async {
        _ = await pullMeshConfiguration()
    }

    @discardableResult
    func applyMeshSyncedConfigFiles(_ data: Data, sourceDescription: String) async -> Bool {
        meshConfigurationSyncsInFlight += 1
        defer { meshConfigurationSyncsInFlight -= 1 }
        let local = await cluster.currentSnapshot()
        guard local.mode == .standby, local.runtimeState != .promoting, local.runtimeState != .demoting else { return false }
        let result = await store.importMeshSnapshot(data, minimumLeaderTerm: await cluster.currentLeaderTerm())
        guard result.accepted else {
            logs.append("SwiftMesh rejected configuration: \(result.rejectionReason ?? "invalid snapshot")")
            return false
        }
        if result.importedFileCount > 0 {
            logs.append("SwiftMesh: \(sourceDescription) \(result.importedFileCount) shared files")
            configReloadPending = true
        }
        if configReloadPending {
            do {
                try await reloadSyncedConfigFromDisk()
                configReloadPending = false
            } catch {
                logs.append("SwiftMesh configuration reload failed: \(error.localizedDescription)")
                return false
            }
        }
        return true
    }

    func reloadSyncedConfigFromDisk() async throws {
        // Keep local mesh identity authoritative on this node.
        let currentLocalMesh = settings.swiftMeshSettings
        let currentLocalMedia = mediaLibrarySettings
        var reloaded = try await store.load()
        let meshFromFile = try await swiftMeshConfigStore.load()
        let effectiveLocalMesh = meshFromFile ?? currentLocalMesh
        reloaded.swiftMeshSettings = effectiveLocalMesh
        if meshFromFile == nil {
            // Self-heal missing mesh file so future reloads remain stable.
            try await swiftMeshConfigStore.save(effectiveLocalMesh)
        }
        reloaded.wikiBot.normalizeSources()
        settings = reloaded
        mediaLibrarySettings = currentLocalMedia
        await mediaLibraryIndexer.invalidate()
        // Re-read automations from the replicated file so a Failover's GUI
        // reflects rule edits that were applied on the Primary (and any the
        // Failover itself just pushed up and reconciled back down).
        automationStore.load()
        await voiceSessionStore.load()
        await communityStatsStore.reloadFromDisk()
        restoreMeshCommandCooldowns()
        await aiService.configureLocalAIDMReplies(
            enabled: settings.localAIDMReplyEnabled || settings.behavior.useAIInGuildChannels,
            profile: settings.botProfile
        )
        configurePatchyMonitoring()
        await configureAdminWebServer()
        await refreshAIStatus()
        await pullCredentialsIfNeeded()
    }

    /// Standby: copy the Primary's Keychain-held credentials (Game Tracker
    /// keys, SwiftMiner pairing) into this node's Keychain, so they keep
    /// working after a failover. Runs once after launch and again whenever a
    /// change date in the synced settings moves, never on every routine sync.
    func pullCredentialsIfNeeded() async {
        guard settings.requiredRuruService == nil else { return }
        _ = await syncMeshCredentials()
    }

    func applyClusterSettingsRuntime(mode: ClusterMode, nodeName: String, leaderAddress: String, leaderPort: Int, listenPort: Int, sharedSecret: String) async {
        // Phase 5 Safety Guard: Prevent invalid mesh ports from being used.
        guard listenPort > 0 && listenPort <= 65535 else {
            logs.append("❌ [SwiftMesh] Invalid port '\(listenPort)' — aborting mesh connection.")
            return
        }

        await cluster.applySettings(
            mode: mode,
            nodeName: nodeName,
            leaderAddress: leaderAddress,
            leaderPort: leaderPort,
            listenPort: listenPort,
            sharedSecret: sharedSecret,
            leaderTerm: settings.clusterLeaderTerm
        )

        // Phase 4: Configuration Consistency - log final mesh endpoint only
        // when mode or port actually changes to avoid spam during rapid saves.
        let snapshot = await cluster.currentSnapshot()
        if mode != .standalone, (snapshot.mode != mode || snapshot.listenPort != listenPort) {
            let host = ProcessInfo.processInfo.hostName
            logs.append("SwiftMesh listening on \(host):\(listenPort)")
        }

        await cluster.setOffloadPolicy(
            workerOffloadEnabled: settings.clusterWorkerOffloadEnabled,
            aiReplies: settings.clusterOffloadAIReplies,
            wikiLookups: settings.clusterOffloadWikiLookups
        )
        await cluster.setAutoReclaimPolicy(
            isConfiguredPrimary: settings.clusterMode == .leader,
            afterHours: settings.clusterAutoReclaimAfterHours, automaticHandbackEnabled: settings.clusterAutomaticHandbackEnabled
        )
        await applyRuruUnreachablePolicy()
        // Sync secondary safety guard from the reconciled runtime role, not
        // only the configured role. A returning Primary may start as Standby
        // when another healthy Primary already exists.
        let runtimeMode = await cluster.currentSnapshot().mode
        let isPrimary = runtimeMode == .standalone || runtimeMode == .leader
        let owns = await cluster.hasActiveOwnership()
        await service.setOutputAllowed(isPrimary && !meshWritesPaused && owns && activationAllowsOutput)
        configureMeshSync()
        if mode == .standby {
            await pullConfigFilesFromLeader()
        }
        await pollClusterStatus()
    }

    func pollClusterStatus() async {
        if settings.requiredRuruService != nil {
            // Managed peers report to Ruru. The legacy loopback server can be
            // disabled and cannot establish who is eligible to take over.
            let snapshot = await cluster.currentSnapshot()
            clusterSnapshot = snapshot
            var local = Array(fallbackClusterNodes().prefix(1))
            if !local.isEmpty {
                local[0].id = meshLocalNodeID.isEmpty ? "this-mac" : meshLocalNodeID
                local[0].role = snapshot.mode == .leader ? .leader : .standby
                local[0].status = snapshot.mode == .leader && status != .running ? .degraded : .healthy
            }
            clusterNodes = local
            autoReclaimRemainingSeconds = nil
            return
        }
        // Phase 4: refresh auto-reclaim countdown on every poll tick so the
        // SwiftMesh GUI can show a live "Auto-reclaim in Xh Ym" indicator.
        autoReclaimRemainingSeconds = await cluster.autoReclaimCountdownSeconds()
        guard settings.clusterMode != .standalone else {
            clusterNodes = []
            await refreshRegisteredWorkersDebugInfo()
            return
        }

        let emptyBody = Data()
        let localStatusHeaders = await meshStatusAuthHeaders(path: "/cluster/status", method: "GET", body: emptyBody)
        let localURL = URL(string: "http://127.0.0.1:\(settings.clusterListenPort)/cluster/status")

        if settings.clusterMode == .standby,
           let remoteNodes = await fetchRemoteLeaderNodesIfAvailable() {
            await applyClusterNodes(remoteNodes)
            return
        }

        if let localURL,
           let response = await clusterStatusService.fetchStatus(from: localURL, headers: localStatusHeaders) {
            let resolvedNodes = response.nodes.isEmpty ? fallbackClusterNodes() : response.nodes
            await applyClusterNodes(resolvedNodes)
            return
        }

        if settings.clusterMode == .worker || settings.clusterMode == .standby,
           let remoteNodes = await fetchRemoteLeaderNodesIfAvailable() {
            await applyClusterNodes(remoteNodes)
            return
        }

        let graceWindow: TimeInterval = 12
        if let lastSuccess = lastClusterStatusSuccessAt,
           Date().timeIntervalSince(lastSuccess) <= graceWindow,
           !lastGoodClusterNodes.isEmpty {
            clusterNodes = lastGoodClusterNodes
        } else {
            clusterNodes = fallbackClusterNodes()
        }
        await refreshRegisteredWorkersDebugInfo()
    }

    private func applyClusterNodes(_ nodes: [ClusterNodeStatus]) async {
        clusterNodes = nodes
        lastGoodClusterNodes = nodes
        lastClusterStatusSuccessAt = Date()
        await refreshRegisteredWorkersDebugInfo()
    }

    private func refreshRegisteredWorkersDebugInfo() async {
        let info = await cluster.registeredWorkersDebugInfo()
        registeredWorkersDebugCount = info.count
        registeredWorkersDebugSummary = info.summary
    }

    private func fetchRemoteLeaderNodesIfAvailable() async -> [ClusterNodeStatus]? {
        guard let baseURL = normalizedSwiftMeshBaseURL(from: settings.clusterLeaderAddress, defaultPort: settings.clusterLeaderPort),
              let statusURL = URL(string: baseURL.absoluteString + "/cluster/status"),
              let host = baseURL.host else {
            return nil
        }

        let emptyBody = Data()
        let statusHeaders = await meshStatusAuthHeaders(path: "/cluster/status", method: "GET", body: emptyBody)
        if let response = await clusterStatusService.fetchStatus(from: statusURL, headers: statusHeaders) {
            let nodes = response.nodes.isEmpty ? fallbackClusterNodes() : response.nodes
            if settings.clusterMode == .standby {
                return ensureLocalStandbyNodePresent(in: nodes)
            }
            return nodes
        }

        guard let pingURL = URL(string: baseURL.absoluteString + "/cluster/ping") else {
            return nil
        }
        let pingHeaders = await meshStatusAuthHeaders(path: "/cluster/ping", method: "GET", body: emptyBody)
        guard let ping = await clusterStatusService.fetchPing(from: pingURL, headers: pingHeaders),
              ping.response.status.caseInsensitiveCompare("ok") == .orderedSame,
              ping.response.role.caseInsensitiveCompare("leader") == .orderedSame else {
            return nil
        }

        var nodes = fallbackClusterNodes()
        if let leaderIndex = nodes.firstIndex(where: { $0.role == .leader }) {
            nodes[leaderIndex].status = .healthy
            nodes[leaderIndex].latencyMs = ping.latencyMs
            nodes[leaderIndex].displayName = ping.response.node
            nodes[leaderIndex].hostname = host
            return nodes
        }

        nodes.append(
            ClusterNodeStatus(
                id: "leader-\(host.lowercased())",
                hostname: host,
                displayName: ping.response.node,
                role: .leader,
                hardwareModel: "Unknown",
                cpu: 0,
                mem: 0,
                cpuName: "Unknown CPU",
                physicalMemoryBytes: 0,
                uptime: 0,
                latencyMs: ping.latencyMs,
                status: .healthy,
                jobsActive: 0
            )
        )
        if settings.clusterMode == .standby {
            return ensureLocalStandbyNodePresent(in: nodes)
        }
        return nodes
    }

    private func ensureLocalStandbyNodePresent(in nodes: [ClusterNodeStatus]) -> [ClusterNodeStatus] {
        guard settings.clusterMode == .standby else { return nodes }
        guard let localWorker = fallbackClusterNodes().first(where: { $0.role != .leader }) else {
            return nodes
        }

        // Match on the non-leader entry that represents *us* in the leader's
        // payload. The leader doesn't know our hardware/cpu/mem (it just
        // emits an `unreachableWorkerNode` stub), so when we find ourselves
        // we *replace* the impoverished entry with our local-rich one,
        // preserving the leader-observed latency.
        let matchIndex = nodes.firstIndex { node in
            guard node.role != .leader else { return false }
            if node.displayName.caseInsensitiveCompare(localWorker.displayName) == .orderedSame {
                return true
            }
            return node.hostname.caseInsensitiveCompare(localWorker.hostname) == .orderedSame
        }

        if let idx = matchIndex {
            var merged = nodes
            var enriched = localWorker
            // Keep the leader's observed latency if we have nothing better locally.
            if enriched.latencyMs == nil { enriched.latencyMs = nodes[idx].latencyMs }
            merged[idx] = enriched
            return merged
        }

        var merged = nodes
        merged.append(localWorker)
        return merged
    }

    private func meshStatusAuthHeaders(path: String, method: String, body: Data) async -> [String: String] {
        let secret = settings.clusterSharedSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { return [:] }

        let nonce = UUID().uuidString
        let timestamp = Int(Date().timeIntervalSince1970)
        let signature = await cluster.meshSignature(
            method: method,
            nonce: nonce,
            timestamp: timestamp,
            path: path,
            body: body
        )
        return [
            "X-Mesh-Nonce": nonce,
            "X-Mesh-Timestamp": String(timestamp),
            "X-Mesh-Signature": signature
        ]
    }

    func fallbackClusterNodes() -> [ClusterNodeStatus] {
        let localNodeName = settings.clusterNodeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (Host.current().localizedName ?? "SwiftBot Node")
            : settings.clusterNodeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let hostname = ProcessInfo.processInfo.hostName
        let role: ClusterNodeRole = {
            switch settings.clusterMode {
            case .leader:  return .leader
            case .standby: return .standby
            default:       return .worker
            }
        }()
        let uptime = max(0, Date().timeIntervalSince(launchedAt))
        let hardwareInfo = HardwareInfo.current()
        var nodes: [ClusterNodeStatus] = [
            ClusterNodeStatus(
                id: "\(role.rawValue)-\(hostname.lowercased())-\(settings.clusterListenPort)",
                credentialNodeID: meshLocalNodeID.isEmpty ? nil : meshLocalNodeID,
                hostname: hostname,
                displayName: localNodeName,
                role: role,
                hardwareModel: hardwareInfo.modelIdentifier,
                cpu: 0,
                mem: 0,
                cpuName: hardwareInfo.cpuName,
                physicalMemoryBytes: hardwareInfo.physicalMemoryBytes,
                uptime: uptime,
                latencyMs: nil,
                status: clusterSnapshot.serverState.nodeHealthStatus,
                jobsActive: 0
            )
        ]

        if settings.clusterMode == .worker || settings.clusterMode == .standby,
           !settings.clusterLeaderAddress.isEmpty {
            let host = URL(string: settings.clusterLeaderAddress)?.host ?? "Primary"
            nodes.append(
                ClusterNodeStatus(
                    id: "leader-\(host.lowercased())",
                    hostname: host,
                    displayName: host,
                    role: .leader,
                    hardwareModel: "Unknown",
                    cpu: 0,
                    mem: 0,
                    cpuName: "Unknown CPU",
                    physicalMemoryBytes: 0,
                    uptime: 0,
                    latencyMs: nil,
                    status: .disconnected,
                    jobsActive: 0
                )
            )
        }

        return nodes
    }

}
