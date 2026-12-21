import Foundation
import SwiftUI
import AppKit
import libdave_swift

extension AppModel {

    // MARK: - Bot Lifecycle

    // Shared by Overview and Discord: configured placement determines the next
    // Start, while the runtime role determines what Stop actually shuts down.
    var consoleHasActiveBotRuntime: Bool {
        let snapshot = consoleOverviewSnapshot
        let primaryServicesActive = runtimeClusterMode == .leader
            && clusterSnapshot.serverState != .stopped && clusterSnapshot.serverState != .inactive
        return status != .stopped || snapshot.isStandbyServicesActive
            || snapshot.isWaitingForOwnership || primaryServicesActive
    }

    var consoleStartTitle: String {
        if consoleOverviewSnapshot.isWaitingForOwnership { return "Retry Start" }
        return settings.clusterMode == .standby ? "Start Standby Services" : "Start"
    }

    var consoleStopTitle: String {
        if consoleOverviewSnapshot.isWaitingForOwnership { return "Stop Recovery" }
        return runtimeClusterMode == .standby ? "Stop Standby Services" : "Stop Bot"
    }

    var consoleStopMessage: String {
        if settings.requiredRuruService != nil {
            return "This stops SwiftBot on this Mac. Ruru can select another Mac. Use Stop Service in Ruru to stop all instances."
        }
        if consoleOverviewSnapshot.isWaitingForOwnership {
            return "This Mac stops retrying startup. The current owner’s bot keeps running."
        }
        return runtimeClusterMode == .standby
            ? "This Mac stops its SwiftMesh listener and peer sync. The active Primary keeps running."
            : "The bot disconnects from Discord and leaves any voice channels. Commands, automations, and monitors stay paused until you start it again."
    }

    var consoleRestartMessage: String {
        runtimeClusterMode == .leader
            ? "SwiftBot disconnects from Discord for a moment. A Fail Over node may take over while it restarts."
            : "SwiftBot disconnects from Discord for a moment and then reconnects."
    }

    func startBot() async {
        // Worker mode is temporarily disabled pending UX redesign.
        // The underlying code is preserved; re-enable by removing this guard when ready.
        if settings.clusterMode == .worker {
            await MainActor.run {
                logs.append("⚠️ This legacy worker is paused. Pair it with Ruru to join a managed service.")
            }
            return
        }

        // Install credentials and the preflight before enabling candidacy.
        guard hasCurrentConfiguration, !isTerminating, await configureMeshRecovery(),
              hasCurrentConfiguration, !isTerminating else { return }
        await cluster.setDesiredBotRunning(true)
        await cluster.applySettings(
            mode: settings.clusterMode,
            nodeName: settings.clusterNodeName,
            leaderAddress: settings.clusterLeaderAddress,
            leaderPort: settings.clusterLeaderPort,
            listenPort: settings.clusterListenPort,
            sharedSecret: settings.clusterSharedSecret,
            leaderTerm: settings.clusterLeaderTerm
        )
        await cluster.setOffloadPolicy(
            workerOffloadEnabled: settings.clusterWorkerOffloadEnabled,
            aiReplies: settings.clusterOffloadAIReplies,
            wikiLookups: settings.clusterOffloadWikiLookups
        )
        await cluster.setAutoReclaimPolicy(
            isConfiguredPrimary: settings.clusterMode == .leader,
            afterHours: settings.clusterAutoReclaimAfterHours, automaticHandbackEnabled: settings.clusterAutomaticHandbackEnabled
        )
        configureMeshSync()

        let runtime = await cluster.currentSnapshot()
        if runtime.mode == .standby {
            // Failover mode: skip the Discord gateway IDENTIFY entirely. Two
            // bots IDENTIFY'ing with the same token would fight for the
            // single allowed session per token-per-shard; we previously
            // muted output via setOutputAllowed(false) but the gateway was
            // still open and racing the Primary. Now the dashboard data
            // (identity, guilds, voice, counters) flows in via MeshLiveSnapshot
            // from the Primary. On promotion, `connectDiscordAfterPromotion`
            // does a real IDENTIFY for the first time.
            await service.setOutputAllowed(false)
            status = .stopped
            if settings.requiredRuruService != nil {
                logs.append("Waiting for Ruru selection and verified sync. Discord stays disconnected until this Mac owns the service.")
            } else if runtime.isOwnershipRecoveryActive {
                logs.append("Startup is waiting for exclusive Ruru ownership. Discord stays disconnected while ownership retries continue.")
            } else {
                logs.append("Fail Over mode active. Discord gateway NOT opened — dashboard data syncs from Primary via mesh. Will IDENTIFY only on promotion.")
            }
            startMediaMonitor()
            return
        }

        await service.setOutputAllowed(await cluster.hasActiveOwnership())

        let normalizedToken = normalizedDiscordToken(from: settings.token)
        if settings.token != normalizedToken {
            settings.token = normalizedToken
        }

        guard !normalizedToken.isEmpty else {
            logs.append("⚠️ Token is empty; cannot start bot")
            return
        }

        await connectDiscordInternal()
        startMediaMonitor()
    }

    /// Triggered by the "Run Handover Test" button in SwiftMesh. Asks the
    /// Failover to take over for ~1 minute and reclaim automatically — useful
    /// for validating the failover path end-to-end without waiting on a real
    /// outage.
    func runSwiftMeshHandoverTest() async {
        // Schedule rather than start immediately so the Failover learns about
        // the test via the regular pull-sync (works through NAT). The 90s
        // lead time guarantees at least one ~60s sync window between scheduling
        // and the test actually starting.
        let message = await cluster.scheduleHandoverTest(leadTimeSeconds: 90, durationSeconds: 60)
        await MainActor.run {
            logs.append("[INFO] SwiftMesh handover test: \(message)")
        }
    }

    func cancelScheduledHandoverTest() async {
        await cluster.cancelScheduledHandoverTest()
        await MainActor.run {
            logs.append("[INFO] SwiftMesh handover test: scheduled test cancelled.")
        }
    }

    /// Removes a node from the SwiftMesh cluster map and persisted icon-override
    /// table. Invoked from the contextual menu on a disconnected node. The node
    /// will reappear if it re-registers later — this is a "forget for now"
    /// action, not a permanent block.
    func forgetClusterNode(displayName: String) async {
        let removed = await cluster.forgetNode(matching: displayName)
        await MainActor.run {
            // Drop the persisted icon override too so we don't leak the entry.
            if settings.clusterNodeIconOverrides.removeValue(forKey: displayName) != nil {
                saveSettings()
            }
            // Optimistically prune the local cluster-nodes list so the row
            // vanishes immediately; the next /cluster/status poll will be
            // authoritative.
            clusterNodes.removeAll { $0.displayName.caseInsensitiveCompare(displayName) == .orderedSame }
            lastGoodClusterNodes.removeAll { $0.displayName.caseInsensitiveCompare(displayName) == .orderedSame }
            if removed {
                logs.append("[INFO] SwiftMesh: forgot node \(displayName)")
            }
        }
    }

    /// Phase 4: user-initiated promote from the SwiftMesh GUI. Forwards to
    /// the coordinator, which skips the death-confirmation probe and runs
    /// the standard promotion path. Discord output is enabled by
    /// `connectDiscordAfterPromotion()` invoked via the existing onPromotion
    /// callback wired in AppModel.
    func manuallyPromoteToPrimary() async {
        await MainActor.run {
            logs.append("👤 Manual promote to Primary requested.")
        }
        await cluster.manuallyPromote()
    }

    func connectDiscordAfterPromotion() async {
        // Standbys no longer keep a passive Discord gateway connection (see
        // the IDENTIFY-gating change in startBot). On promotion we always
        // need a real connect + IDENTIFY. The trade-off: a few seconds of
        // gateway-connect delay at promotion, in exchange for never having
        // two SwiftBot instances fight over the same token's IDENTIFY slot.
        //
        // By the time we get here, Ruru has granted ownership and our local
        // state contains everything we could pull from the prior leader.
        guard !Task.isCancelled, !meshOwnershipExpired, await cluster.hasActiveOwnership() else { return }
        await service.setOutputAllowed(true)

        if status == .running {
            // Rare path — possibly a stale connection lingering from a
            // previous Primary stint. Just flip the gate; no reconnect needed.
            logs.append("✅ Output enabled. Already-open gateway re-used for promotion.")
            return
        }

        let normalizedToken = normalizedDiscordToken(from: settings.token)
        if settings.token != normalizedToken {
            settings.token = normalizedToken
        }
        guard !normalizedToken.isEmpty else {
            logs.append("⚠️ Token empty at promotion — cannot IDENTIFY. Check that the Standby pulled the token via mesh handshake.")
            return
        }
        logs.append("Promotion: opening Discord gateway (first IDENTIFY on this node)…")
        await connectDiscordInternal()
    }

    func connectDiscordInternal() async {
        if !serviceCallbacksConfigured {
            await configureServiceCallbacks()
        }

        let token = normalizedDiscordToken(from: settings.token)
        if settings.token != token {
            settings.token = token
        }
        guard !token.isEmpty else {
            logs.append("⚠️ Token is empty; cannot connect")
            status = .stopped
            return
        }

        let tokenValidation = await identityRESTClient.validateBotTokenRich(token)
        guard !Task.isCancelled else { return }
        lastTokenValidationResult = tokenValidation
        guard tokenValidation.isValid else {
            status = .stopped
            logs.append("❌ Token validation failed: \(tokenValidation.errorMessage)")
            return
        }
        applyBotIdentity(from: tokenValidation)

        guard !meshOwnershipExpired, await cluster.hasActiveOwnership() else {
            status = .stopped
            return
        }

        status = .connecting
        uptime = UptimeInfo(startedAt: Date())
        await clearVoicePresence()
        patchyTargetValidationCache.removeAll()
        userAvatarHashById.removeAll()
        guildAvatarHashByMemberKey.removeAll()
        gatewayEventCount = 0
        voiceStateEventCount = 0
        readyEventCount = 0
        guildCreateEventCount = 0
        lastGatewayEventName = "-"
        lastVoiceStateAt = nil
        lastVoiceStateSummary = "-"
        startUptimeTicker()
        startConnectionHealthMonitor()

        let weekly = WeeklySummaryPlugin()
        self.weeklyPlugin = weekly
        // Start can follow a rejected gateway, which never went through stopBot.
        Task {
            await pluginManager.removeAll()
            await pluginManager.add(weekly)
        }

        startRewindIfNeeded()

        await service.connect(token: token) { [weak self] in
            await self?.settings.discordStatus.render("idle") ?? DiscordBotPresence.idle
        }
        logs.append("Connecting to Discord Gateway")
    }

    /// Applies a Primary-pushed snapshot to the Standby's live dashboard
    /// state. Identity fields fall back to existing cached values when the
    /// snapshot omits them, so we never blank a working avatar/name just
    /// because the Primary couldn't fill in a slot.
    @MainActor
    func applyMeshLiveSnapshot(_ snapshot: MeshLiveSnapshot) {
        if let userId = snapshot.botUserId, !userId.isEmpty {
            botUserId = userId
        }
        if let username = snapshot.botUsername, !username.isEmpty {
            botUsername = username
        }
        if let discriminator = snapshot.botDiscriminator, !discriminator.isEmpty, discriminator != "0" {
            botDiscriminator = discriminator
        }
        if let hash = snapshot.botAvatarHash, !hash.isEmpty {
            botAvatarHash = hash
        }
        persistCachedBotIdentityIfNeeded()

        if let servers = snapshot.connectedServers {
            connectedServers = servers
            guildIconHashes = snapshot.guildIconHashes ?? [:]
        }
        if let count = snapshot.gatewayEventCount { gatewayEventCount = count }
        if let count = snapshot.voiceStateEventCount { voiceStateEventCount = count }
        if let count = snapshot.readyEventCount { readyEventCount = count }
        if let count = snapshot.guildCreateEventCount { guildCreateEventCount = count }
        if let name = snapshot.lastGatewayEventName, !name.isEmpty {
            lastGatewayEventName = name
        }
        if let at = snapshot.lastVoiceStateAt {
            lastVoiceStateAt = at
        }
        if let summary = snapshot.lastVoiceStateSummary, !summary.isEmpty {
            lastVoiceStateSummary = summary
        }
        if let startedAt = snapshot.uptimeStartedAt {
            // Mirror the Primary's uptime so the Failover dashboard agrees
            // with the running bot, not the local "watch started" timestamp.
            if uptime?.startedAt != startedAt {
                uptime = UptimeInfo(startedAt: startedAt)
            }
        }
        // Mirror handover-test state into the local snapshot so the same
        // banner/countdown primitives the Primary uses light up here too.
        if let active = snapshot.isHandoverTestActive {
            if clusterSnapshot.isHandoverTestActive != active {
                clusterSnapshot.isHandoverTestActive = active
            }
        }
        if clusterSnapshot.handoverTestEndsAt != snapshot.handoverTestEndsAt {
            clusterSnapshot.handoverTestEndsAt = snapshot.handoverTestEndsAt
        }
        if clusterSnapshot.scheduledHandoverTestAt != snapshot.scheduledHandoverTestAt {
            clusterSnapshot.scheduledHandoverTestAt = snapshot.scheduledHandoverTestAt
        }
        if clusterSnapshot.scheduledHandoverTargetNodeName != snapshot.scheduledHandoverTargetNodeName {
            clusterSnapshot.scheduledHandoverTargetNodeName = snapshot.scheduledHandoverTargetNodeName
        }
        // If this Standby is the named target of an upcoming handover test,
        // arm a local task that fires at T0 to promote without waiting for an
        // inbound HTTP callback from the Primary. That callback is what fails
        // on residential NAT today. If the scheduled time vanished from the
        // snapshot (Primary cancelled) we must also disarm — otherwise the
        // local task fires anyway and promotes against a still-alive Primary.
        if settings.clusterMode == .standby {
            if let scheduledAt = snapshot.scheduledHandoverTestAt,
               let target = snapshot.scheduledHandoverTargetNodeName,
               target == settings.clusterNodeName {
                armLocalHandoverTrigger(at: scheduledAt, durationSeconds: handoverTestDurationFromSnapshot(snapshot))
            } else {
                disarmLocalHandoverTrigger()
            }
        }
        let nextPeerURL = snapshot.primaryPublicURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if peerPrimaryPublicURL != nextPeerURL {
            peerPrimaryPublicURL = nextPeerURL
        }
    }

    /// Returns the test duration derived from the snapshot. Today the Primary
    /// publishes `handoverTestEndsAt` only after the test is active; while
    /// merely *scheduled* we default to the well-known 60s so the Standby can
    /// arm its post-promote demote timer.
    @MainActor
    private func handoverTestDurationFromSnapshot(_ snapshot: MeshLiveSnapshot) -> Int {
        if let endsAt = snapshot.handoverTestEndsAt,
           let scheduledAt = snapshot.scheduledHandoverTestAt,
           endsAt > scheduledAt {
            return max(5, Int(endsAt.timeIntervalSince(scheduledAt)))
        }
        return 60
    }

    @MainActor
    private func armLocalHandoverTrigger(at scheduledAt: Date, durationSeconds: Int) {
        Task {
            await cluster.armLocalHandoverPromotion(at: scheduledAt, durationSeconds: durationSeconds)
        }
    }

    @MainActor
    private func disarmLocalHandoverTrigger() {
        Task {
            await cluster.disarmLocalHandoverPromotion()
        }
    }

    private func applyBotIdentity(from validation: DiscordService.TokenValidationResult) {
        let previousUserID = botUserId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextUserID = validation.userId?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let previousUserID, let nextUserID, previousUserID != nextUserID {
            purgeDaveIdentity(for: previousUserID, reason: "Discord bot account switched")
        }
        if let userId = validation.userId, !userId.isEmpty {
            botUserId = userId
        }
        if let username = validation.username, !username.isEmpty {
            botUsername = username
        }
        if let discriminator = validation.discriminator,
           !discriminator.isEmpty,
           discriminator != "0" {
            botDiscriminator = discriminator
        } else {
            botDiscriminator = nil
        }
        if let avatarURL = validation.avatarURL {
            let filename = avatarURL.deletingPathExtension().lastPathComponent
            botAvatarHash = filename.isEmpty ? nil : filename
        } else {
            botAvatarHash = nil
        }
        persistCachedBotIdentityIfNeeded()
        // Bot identity just became known. Failover dashboards display this
        // from the mesh snapshot — push immediately so they don't render the
        // placeholder "SwiftBot" name for up to 60 s after the Primary
        // identifies.
        Task { await pushLiveSnapshotEagerly(reason: "bot identity resolved") }
    }

    // MARK: - Onboarding integration

    struct SetupBot {
        let token: String
        let identity: DiscordService.TokenValidationResult
        let clientID: String
        let inviteURL: URL?
    }

    enum SetupServerStatus {
        case joined, missing, unknown
    }

    /// Keep verification and invite generation separate from the running bot.
    /// Cancel, retry and background settings saves must never install a draft.
    func verifySetupBot(_ rawToken: String) async -> Result<SetupBot, DiscordService.TokenValidationError> {
        let token = normalizedDiscordToken(from: rawToken)
        guard token.contains("."), !token.contains(where: \.isWhitespace) else {
            return .failure(.invalidToken)
        }
        let identity = await identityRESTClient.validateBotTokenRich(token)
        guard identity.isValid else { return .failure(identity.errorCategory ?? .invalidToken) }
        guard let id = identity.userId, !id.isEmpty else { return .failure(.networkFailure) }
        let clientID = await identityRESTClient.resolveClientID(token: token) ?? id
        let link = service.generateInviteURL(
            clientId: clientID,
            includeSlashCommands: settings.commandsEnabled && settings.slashCommandsEnabled
        )
        return .success(SetupBot(token: token, identity: identity, clientID: clientID, inviteURL: link.flatMap(URL.init(string:))))
    }

    func setupServerStatus(for bot: SetupBot) async -> SetupServerStatus {
        guard let guilds = await identityRESTClient.fetchBotGuilds(token: bot.token) else { return .unknown }
        return guilds.isEmpty ? .missing : .joined
    }

    private var canEditBotCredentials: Bool {
        hasCurrentConfiguration && !isTerminating && !isFailoverManagedNode && !changingBotCredentials
    }

    /// Commit a single settings snapshot. A recent autosave must not swallow
    /// Finish, and reviewing an existing setup must respect a deliberate Stop.
    func completeOnboarding(
        bot: SetupBot, username: String, password: String, keepLogin: Bool,
        remoteAccess: SetupRemoteAccess? = nil
    ) async -> Bool {
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canEditBotCredentials, bot.identity.isValid,
              remoteAccess == nil || !settings.adminWebUI.internetAccessEnabled,
              keepLogin ? settings.adminWebUI.hasSetupLogin : (!username.isEmpty && !password.isEmpty)
        else { return false }

        let firstRun = !isOnboardingComplete
        let replacing = !settings.token.isEmpty && normalizedDiscordToken(from: settings.token) != bot.token
        func applySetup(to draft: inout BotSettings) {
            if firstRun {
                draft.launchMode = .standaloneBot
                draft.autoStart = true
            }
            draft.token = bot.token
            draft.adminWebUI.enabled = true
            if !keepLogin {
                draft.adminWebUI.localAuthEnabled = true
                draft.adminWebUI.localAuthUsername = username
                draft.adminWebUI.localAuthPassword = password
            }
            remoteAccess?.apply(to: &draft.adminWebUI)
        }

        changingBotCredentials = true
        defer { changingBotCredentials = false }
        var draft = settings
        applySetup(to: &draft)
        if replacing { draft.cachedBotIdentity = CachedBotIdentity() }
        do {
            try await store.saveSetup(draft, replacing: settings)
        } catch {
            logs.append("Could not save setup: \(error.localizedDescription)")
            return false
        }
        // Preserve unrelated preferences edited during the save and let
        // disconnect retire the previous identity only after the commit.
        // Decide before disconnect, which expires this node's Ruru lease.
        // startBot() must reacquire ownership before opening the gateway.
        let shouldStart = !isFailoverManagedNode && (firstRun || (replacing && status != .stopped))
        applySetup(to: &settings)
        if replacing { await disconnectForTokenChange() }
        lastTokenValidationResult = bot.identity
        resolvedClientID = bot.clientID
        saveSettings(force: true)
        if shouldStart {
            Task { await startBot() }
        }
        return true
    }

    enum TokenChangeError: LocalizedError {
        case unavailable, rejected(String), storage

        var errorDescription: String? {
            switch self {
            case .unavailable: "Token changes are unavailable. Check the active node and try again."
            case .rejected(let reason): reason
            case .storage: "Discord accepted the token, but SwiftBot couldn’t save it. Check Keychain access and try again."
            }
        }
    }

    /// Verify with Discord and commit to Keychain before retiring the current session.
    func replaceBotToken(with rawToken: String) async throws {
        let token = normalizedDiscordToken(from: rawToken)
        guard !token.isEmpty else { throw TokenChangeError.rejected("Enter a bot token.") }
        guard canEditBotCredentials else { throw TokenChangeError.unavailable }
        let original = settings.token
        let result = await identityRESTClient.validateBotTokenRich(token)
        guard result.isValid else { throw TokenChangeError.rejected(result.errorMessage) }
        guard canEditBotCredentials, settings.token == original else { throw TokenChangeError.unavailable }

        changingBotCredentials = true
        defer { changingBotCredentials = false }
        do {
            try await store.persistDiscordToken(token)
        } catch {
            logs.append("Could not save the replacement Discord token: \(error.localizedDescription)")
            throw TokenChangeError.storage
        }
        // A rejected gateway has stopped itself, and a new token is the fix.
        let shouldRestart = !isFailoverManagedNode && (status != .stopped
            || ConnectionDiagnostics.isUnrecoverableGatewayCloseCode(connectionDiagnostics.lastGatewayCloseCode))
        settings.token = token
        if !normalizedDiscordToken(from: original).isEmpty {
            await disconnectForTokenChange()
        }
        saveSettings(force: true)
        lastTokenValidationResult = result
        resolvedClientID = await resolveClientID(token: token, fallbackUserID: result.userId)
        if shouldRestart {
            await startBot()
        }
    }

    /// A refused deletion must leave the existing session and voice identity intact.
    func clearAPIKey() async {
        guard canEditBotCredentials else { return }
        changingBotCredentials = true
        defer { changingBotCredentials = false }
        do {
            try await store.persistDiscordToken("")
        } catch {
            logs.append("Could not remove the Discord token: \(error.localizedDescription)")
            return
        }
        settings.token = ""
        await disconnectForTokenChange()
        saveSettings(force: true)
        resolvedClientID = nil
        lastTokenValidationResult = nil
        logs.append("API key cleared. Please enter a new token to reconnect.")
    }

    private func disconnectForTokenChange() async {
        await service.disconnect()
        uptimeTask?.cancel()
        uptime = nil
        await clearVoicePresence()
        userAvatarHashById.removeAll()
        guildAvatarHashByMemberKey.removeAll()
        lastGatewayEventName = "-"
        lastVoiceStateAt = nil
        lastVoiceStateSummary = "-"
        let daveIdentityUserID = botUserId
            ?? settings.cachedBotIdentity.userId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !daveIdentityUserID.isEmpty {
            purgeDaveIdentity(for: daveIdentityUserID, reason: "Discord bot account signed out")
        }
        botUserId = nil
        botUsername = "OnlineBot"
        botDiscriminator = nil
        botAvatarHash = nil
        settings.cachedBotIdentity = CachedBotIdentity()
        await pluginManager.removeAll()
        await cluster.stopAll()
        await meshDidStop()
        connectionDiagnostics.lastGatewayCloseCode = nil
        status = .stopped
    }

    private func purgeDaveIdentity(for userID: String, reason: String) {
        let authSessionId = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authSessionId.isEmpty else { return }
        do {
            let purged = try DavePersistedIdentityStore.purge(authSessionId: authSessionId)
            logs.append("[INFO] \(reason): purged \(purged) persisted DAVE identity file(s).")
        } catch {
            logs.append("[WARN] \(reason): could not purge persisted DAVE identity: \(error.localizedDescription)")
        }
    }

    private func resolveClientID(token: String, fallbackUserID: String?) async -> String? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallbackUserID }

        if let appID = await identityRESTClient.resolveClientID(token: trimmed) {
            return appID
        }

        return fallbackUserID
    }

    /// Generates a Discord invite URL for the bot, resolving/storing client ID on demand.
    func generateInviteURL(includeSlashCommands: Bool? = nil) async -> String? {
        let cid: String
        if let existing = resolvedClientID {
            cid = existing
        } else {
            let token = normalizedDiscordToken(from: settings.token)
            guard !token.isEmpty else { return nil }
            let resolved = await resolveClientID(token: token, fallbackUserID: nil)
            if let resolved {
                resolvedClientID = resolved
                cid = resolved
            } else {
                let validation = await identityRESTClient.validateBotTokenRich(token)
                guard validation.isValid else {
                    lastTokenValidationResult = validation
                    return nil
                }
                lastTokenValidationResult = validation
                guard let fallback = await resolveClientID(token: token, fallbackUserID: validation.userId) else {
                    return nil
                }
                resolvedClientID = fallback
                cid = fallback
            }
        }
        let includeSlash = includeSlashCommands ?? (settings.commandsEnabled && settings.slashCommandsEnabled)
        // Pass the admin Discord redirect URI (if configured) so the invite
        // URL is accepted even when the bot's Discord application has
        // "Requires OAuth2 Code Grant" enabled. The redirect must be one
        // already registered in the Discord Developer Portal.
        let redirect = adminWebDiscordRedirectURL()
        return service.generateInviteURL(
            clientId: cid,
            includeSlashCommands: includeSlash,
            codeGrantRedirectURI: redirect.isEmpty ? nil : redirect
        )
    }

    // MARK: - Diagnostics

    /// Whether the 10-second Test Connection UI cooldown has elapsed.
    var canRunTestConnection: Bool {
        guard let until = testConnectionCooldownUntil else { return true }
        return Date() >= until
    }

    /// Derived: gateway intents were accepted when Discord sent READY.
    var intentsAccepted: Bool? {
        switch status {
        case .running where readyEventCount > 0: return true
        case .stopped: return nil
        default: return nil
        }
    }

    /// Runs an on-demand REST health probe and updates `connectionDiagnostics`.
    /// Enforces a 10-second UI rate limit — callers must check `canRunTestConnection` first.
    func runTestConnection() async {
        guard canRunTestConnection else { return }
        testConnectionCooldownUntil = Date().addingTimeInterval(10)
        let token = normalizedDiscordToken(from: settings.token)
        guard !token.isEmpty else {
            connectionDiagnostics.lastTestAt = Date()
            connectionDiagnostics.lastTestMessage = "No token configured."
            connectionDiagnostics.restHealth = .error(0, "No token")
            return
        }
        let (isOK, httpStatus, remaining) = await identityRESTClient.restHealthProbe(token: token)
        let now = Date()
        connectionDiagnostics.lastTestAt = now
        connectionDiagnostics.rateLimitRemaining = remaining
        if isOK {
            connectionDiagnostics.restHealth = .ok
            connectionDiagnostics.lastTestMessage = "REST probe OK."
        } else {
            let code = httpStatus ?? 0
            let message = diagnosticsRemediationMessage(httpStatus: code)
            connectionDiagnostics.restHealth = .error(code, message)
            connectionDiagnostics.lastTestMessage = message
        }
    }

    func diagnosticsRemediationMessage(httpStatus: Int) -> String {
        switch httpStatus {
        case 401: return "401 Unauthorized — Token is invalid or revoked. Use Clear API Key to reset."
        case 403: return "403 Forbidden — Bot lacks required permissions. Re-invite with correct permissions."
        case 429: return "429 Rate Limited — Reduce request frequency. Discord will reset the limit automatically."
        case 0:   return "Network failure — Check your internet connection."
        default:  return "HTTP \(httpStatus) — Unexpected error from Discord REST API."
        }
    }

    func gatewayCloseRemediationMessage(code: Int) -> String {
        switch code {
        case 4004: return "Close 4004 — Authentication failed. Token is invalid. Use Clear API Key to reset."
        case 4014: return "Close 4014 — Privileged intent not enabled. Enable PRESENCE INTENT, SERVER MEMBERS INTENT and MESSAGE CONTENT INTENT in the Discord Developer Portal → Bot tab."
        case 4013: return "Close 4013 — Invalid intents specified. Check the gateway intents bitmask (required: 16891855)."
        case 4009: return "Close 4009 — Session timed out. The bot will reconnect automatically."
        case 4000: return "Close 4000 — Unknown gateway error. The bot will attempt to reconnect."
        default:   return "Close \(code) — Gateway closed with error. The bot will attempt to reconnect."
        }
    }

    func normalizedDiscordToken(from raw: String) -> String {
        var token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.lowercased().hasPrefix("bot ") {
            token = String(token.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return token
    }

}

extension AdminWebUISettings {
    var hasSetupLogin: Bool {
        localAuthEnabled
            && !localAuthUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !localAuthPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Only the selected, verified Cloudflare account and its matching tunnel
/// are committed. Other website settings may have changed during setup.
struct SetupRemoteAccess {
    let token: String
    let zone: CloudflareDNSProvider.ZoneSummary
    let subdomain: String
    let tunnel: CloudflareTunnelClient.TunnelSummary

    func apply(to website: inout AdminWebUISettings) {
        website.cloudflareAPIToken = token
        website.selectedZoneID = zone.id
        website.selectedZoneName = zone.name
        website.subdomain = subdomain
        website.hostname = website.normalizedHostname
        website.publicAccessTunnelID = tunnel.id
        website.publicAccessTunnelName = tunnel.name
        website.publicAccessTunnelAccountID = tunnel.accountID
        website.publicAccessTunnelToken = tunnel.token
        website.internetAccessEnabled = true
    }
}
