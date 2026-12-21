import Foundation

struct GameTrackingMonitoringSnapshot: Equatable {
    let tracking: GameTrackingSettings
    let connections: GameProviderConnections
    let clusterMode: ClusterMode
    let botStatus: BotStatus
}

private struct GameAnnouncementGroupKey: Hashable {
    let channelID: String
    let game: GameID
    let provider: GameProviderID
}

extension AppModel {
    func gameRankEmojiAliases(for player: GameTrackedPlayer) async -> [String: String] {
        guard GameProviderCatalog.descriptor(for: player.provider)?.badgeGame == player.game else { return [:] }
        return await gameRankEmojiAliases(channelID: player.destinationChannelID)
    }

    func gameRankEmojiAliases(channelID: String) async -> [String: String] {
        var guildID = availableTextChannelsByServer.first { $0.value.contains { $0.id == channelID } }?.key
        if guildID == nil, let channel = try? await service.fetchChannel(channelId: channelID, token: settings.token) {
            if case .string(let id) = channel["guild_id"] { guildID = id }
        }
        guard let guildID else { return [:] }
        return await service.finalsRankEmojiAliases(guildID: guildID, token: settings.token)
    }

    func installGameRankEmojis(guildID: String) async -> Bool {
        guard !isFailoverManagedNode, connectedServers[guildID] != nil,
              ActionDispatcher.canSend(clusterMode: runtimeClusterMode, action: "installRankEmojis", log: { logs.append($0) }) else { return false }
        do {
            var images: [String: Data] = [:]
            for asset in TheFinalsRankLadder.emojiAssetNames {
                guard let url = Bundle.main.url(forResource: asset, withExtension: "png", subdirectory: "admin/assets/ranks/the-finals"),
                      let image = TheFinalsRankLadder.emojiPNG(try Data(contentsOf: url)) else {
                    gameTrackingRankEmojiStatus = "Rank artwork is missing from this app build."
                    return false
                }
                images[TheFinalsRankLadder.emojiName(asset: asset)] = image
            }
            let count = try await service.installFinalsRankEmojis(guildID: guildID, images: images, token: settings.token)
            gameTrackingRankEmojiStatus = "\(count) rank badges ready in \(connectedServers[guildID] ?? "the server")."
            return true
        } catch {
            gameTrackingRankEmojiStatus = error is CancellationError ? "Installation stopped because this node cannot change Discord." : error.localizedDescription
            return false
        }
    }

    /// Persist intent before sending and each acknowledged chunk immediately.
    /// Unknown results older than Discord's nonce window remain held, not replayed.
    private func deliverPendingGameRankPosts(state: inout GameTrackingRuntimeState) async -> Bool {
        publishGameTrackingState(state)
        while !state.pendingRankPosts.isEmpty {
            var post = state.pendingRankPosts[0]
            guard post.canRetry(at: Date()) else {
                gameTrackingStatusText = "Ranked post needs delivery review"
                logs.append("[WARN] Ranked post \(post.nonce) has an unknown delivery result; automatic resend held to prevent duplicates.")
                return false
            }
            // Deleted/disabled players or changed destinations must not leak a queued post.
            let stillAllowed = post.players.allSatisfy { player in
                settings.gameTracking.style(game: player.game, provider: player.provider) == post.style
                    && settings.gameTracking.enabledPlayers.contains(player)
            }
            guard stillAllowed, let game = post.players.first?.game else {
                gameTrackingStatusText = "Queued ranked post needs review: player or destination changed"
                return false
            }
            do {
                let payload = try post.discordPayload()
                if post.attemptedAt == nil { post.attemptedAt = Date() }
                state.pendingRankPosts[0] = post
                try await gameTrackingStateStore.save(state)
                var delivered = await sendPayload(channelId: post.channelID, payload: payload, action: "gameTrackerRankUpdate")
                if !delivered, post.canRetry(at: Date()) {
                    delivered = await sendPayload(channelId: post.channelID, payload: payload, action: "gameTrackerRankUpdate")
                }
                guard delivered else {
                    gameTrackingStatusText = "Ranked delivery unconfirmed; retry within two minutes or review before resending"
                    return false
                }
                state.acknowledgeRankPost(nonce: post.nonce)
                state.record(GameTrackingHistoryEntry(
                    timestamp: Date(), kind: .announcement,
                    title: "\(game.displayName) · Ranked update posted", detail: "\(post.baselines.count) player(s) · channel \(post.channelID)"))
                try await gameTrackingStateStore.save(state)
                publishGameTrackingState(state)
            } catch {
                gameTrackingStatusText = "Ranked delivery paused: journal error"
                logs.append("[ERR] Ranked delivery: \(error.localizedDescription)")
                return false
            }
        }
        return true
    }

    /// An operator checks Discord before resolving an ambiguous delivery.
    func resolveGameRankDelivery(nonce: String, resolution: String) async -> Bool {
        guard !gameTrackingCheckInProgress else { return false }
        gameTrackingCheckInProgress = true
        defer { gameTrackingCheckInProgress = false }
        do {
            var state = try await gameTrackingStateStore.loadForDelivery()
            guard let index = state.pendingRankPosts.firstIndex(where: { $0.nonce == nonce }) else { return false }
            let post = state.pendingRankPosts[index]
            switch resolution {
            case "delivered":
                state.acknowledgeRankPost(nonce: post.nonce)
            case "missing":
                state.pendingRankPosts[index].attemptedAt = nil
            case "discard":
                // Do not advance baselines; the next check re-evaluates current settings.
                state.pendingRankPosts.remove(at: index)
            default: return false
            }
            state.record(GameTrackingHistoryEntry(
                timestamp: Date(), kind: .check,
                title: "Ranked delivery reviewed", detail: "\(nonce) · \(resolution)"))
            try await gameTrackingStateStore.save(state)
            publishGameTrackingState(state)
            if resolution == "missing" { return await deliverPendingGameRankPosts(state: &state) }
            gameTrackingStatusText = "Delivery reviewed; ready for next check"
            return true
        } catch {
            logs.append("[ERR] Could not resolve ranked delivery: \(error.localizedDescription)")
            return false
        }
    }

    func configureGameTrackingMonitoring() {
        let snapshot = GameTrackingMonitoringSnapshot(
            tracking: settings.gameTracking,
            connections: settings.gameProviders,
            clusterMode: runtimeClusterMode,
            botStatus: status
        )
        guard snapshot != lastGameTrackingMonitoringSnapshot else { return }
        lastGameTrackingMonitoringSnapshot = snapshot

        gameTrackingMonitorTask?.cancel()
        gameTrackingMonitorTask = nil
        gameTrackingNextCheckAt = nil

        // Presence-driven sessions are configured independently of the daily
        // poll, so reset the sweeper whenever the tracking config changes.
        if !settings.gameTracking.sessionTrackingEnabled {
            cancelGameSessionSweeper()
        }

        guard settings.gameTracking.enabled else {
            gameTrackingStatusText = "Not running"
            return
        }
        // The daily poll is its own switch now; sessions can run without it.
        guard settings.gameTracking.dailyCheckEnabled else {
            gameTrackingStatusText = settings.gameTracking.sessionTrackingEnabled
                ? "Play sessions only"
                : "Not running"
            return
        }
        if let issue = settings.gameTracking.rankPollingIssue(connections: settings.gameProviders) {
            gameTrackingStatusText = issue
            logs.append("[INFO] Game Tracker paused: \(issue)")
            return
        }
        let mode = runtimeClusterMode
        guard mode == .standalone || mode == .leader else {
            gameTrackingStatusText = "Paused on this SwiftMesh node"
            logs.append("[INFO] Game Tracker paused on non-Primary runtime.")
            return
        }
        guard status == .running else {
            gameTrackingStatusText = "Waiting for SwiftBot to start"
            return
        }

        gameTrackingStatusText = "Scheduled"
        gameTrackingMonitorTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let state = await self.gameTrackingStateStore.load()
                self.publishGameTrackingState(state)
                let now = Date()
                let runAt = GameTrackingDailySchedule.nextRun(
                    after: now,
                    lastAttemptAt: state.lastAttemptAt,
                    hour: self.settings.gameTracking.checkHour,
                    minute: self.settings.gameTracking.checkMinute,
                    timeZoneIdentifier: self.settings.gameTracking.timeZoneIdentifier
                )
                self.gameTrackingNextCheckAt = runAt

                let delay = max(0, runAt.timeIntervalSinceNow)
                if delay > 0 {
                    let nanoseconds = UInt64(min(delay, 86_400 * 2) * 1_000_000_000)
                    do {
                        try await Task.sleep(nanoseconds: nanoseconds)
                    } catch {
                        return
                    }
                }
                guard !Task.isCancelled else { return }
                await self.runGameTrackingCheck(trigger: "Scheduled")
            }
        }
        logs.append("[INFO] Game Tracker daily ranked-score monitoring scheduled.")
    }

    func runGameTrackingCheck(trigger: String = "Manual") async {
        guard !gameTrackingCheckInProgress else { return }
        // Reserve before the first await (club sync), including manual checks.
        gameTrackingCheckInProgress = true
        defer { gameTrackingCheckInProgress = false }
        // Club sync first: it can add the players this check is about to poll,
        // including the first ones on an otherwise empty list.
        if status == .running {
            await syncGameTrackingClub()
        }
        guard settings.gameTracking.enabled else {
            gameTrackingStatusText = "Not running"
            return
        }
        // A ranked poll always needs a usable provider, even when the daily
        // schedule itself is switched off.
        if let issue = settings.gameTracking.rankPollingIssue(connections: settings.gameProviders) {
            gameTrackingStatusText = issue
            return
        }
        guard status == .running else {
            gameTrackingStatusText = "Start SwiftBot before checking"
            return
        }
        let mode = runtimeClusterMode
        guard mode == .standalone || mode == .leader else {
            gameTrackingStatusText = "Blocked on non-Primary node"
            return
        }

        gameTrackingStatusText = "Checking…"

        let checkedAt = Date()
        var runtimeState: GameTrackingRuntimeState
        do {
            runtimeState = try await gameTrackingStateStore.loadForDelivery()
            guard await deliverPendingGameRankPosts(state: &runtimeState) else { return }
            runtimeState.lastAttemptAt = checkedAt
            try await gameTrackingStateStore.save(runtimeState)
        } catch {
            gameTrackingStatusText = "Ranked delivery paused: state could not be saved or read"
            logs.append("[ERR] Game Tracker delivery journal: \(error.localizedDescription)")
            return
        }

        let checkedSettings = settings.gameTracking
        var changedSnapshots: [(change: GameRankChange, baseline: GameRankBaseline)] = []
        var successfulFetches = 0
        var failures: [String] = []

        let targets = checkedSettings.rankTargets(connections: settings.gameProviders)
        let rankedProfiles = checkedSettings.players.filter {
            $0.isEnabled && GameProviderCatalog.supports(.rankedScore, provider: $0.provider)
        }
        let skipped = rankedProfiles.count - targets.count
        for target in targets {
            guard !Task.isCancelled else { return }
            do {
                let snapshot = try await fetchGameRankSnapshot(for: target)
                successfulFetches += 1
                await communityStatsStore.recordRank(
                    playerID: target.id.uuidString,
                    displayName: target.resolvedDisplayName,
                    game: target.game.displayName,
                    score: snapshot.score,
                    rankName: snapshot.rankName,
                    metrics: snapshot.metrics,
                    at: checkedAt
                )
                gameProviderConnectionFailures[target.provider] = nil
                let key = target.id.uuidString
                runtimeState.rankUnavailableByTargetID[key] = nil
                let baseline = GameRankBaseline(
                    snapshot: snapshot,
                    displayName: target.resolvedDisplayName,
                    recordedAt: checkedAt
                )
                let evaluation = GameRankEvaluator.evaluate(
                    target: target,
                    current: snapshot,
                    previous: runtimeState.baselinesByTargetID[key],
                    announceOn: checkedSettings.style(game: target.game, provider: target.provider).effectiveAnnounceOn
                )
                switch evaluation {
                case .establishBaseline:
                    runtimeState.baselinesByTargetID[key] = baseline
                    logs.append(
                        "[INFO] Game Tracker baseline established for \(target.resolvedDisplayName): \(snapshot.score) \(target.game.scoreUnit)."
                    )
                case .unchanged:
                    runtimeState.baselinesByTargetID[key] = baseline
                case .seasonChanged:
                    runtimeState.baselinesByTargetID[key] = baseline
                    runtimeState.record(GameTrackingHistoryEntry(
                        timestamp: checkedAt,
                        kind: .seasonReset,
                        title: "Season baseline reset",
                        detail: "\(target.resolvedDisplayName) · \(target.game.displayName)"
                    ))
                    logs.append(
                        "[INFO] Game Tracker season changed for \(target.resolvedDisplayName); baseline reset without an announcement."
                    )
                case .changed(let change):
                    changedSnapshots.append((change, baseline))
                }
            } catch let error as FinalsIDAPIError where error.rankUnavailableLabel != nil {
                // The provider answered; this profile just has no score to
                // track. Show it on the player instead of failing every check.
                gameProviderConnectionFailures[target.provider] = nil
                runtimeState.rankUnavailableByTargetID[target.id.uuidString] = error.rankUnavailableLabel
                successfulFetches += 1
            } catch {
                gameProviderConnectionFailures[target.provider] = error.localizedDescription
                failures.append("\(target.resolvedDisplayName): \(error.localizedDescription)")
            }
        }

        var sentAnnouncements = 0
        let groups = Dictionary(grouping: changedSnapshots) { entry in
            GameAnnouncementGroupKey(channelID: entry.change.destinationChannelID, game: entry.change.game, provider: entry.change.provider)
        }
        for (key, entries) in groups.sorted(by: { $0.key.channelID < $1.key.channelID }) {
            let style = checkedSettings.style(game: key.game, provider: key.provider)
            let aliases = GameProviderCatalog.descriptor(for: key.provider)?.badgeGame == key.game
                ? await gameRankEmojiAliases(channelID: key.channelID) : [:]
            let messages = GameAnnouncementRenderer.rankUpdateMessages(changes: entries.map(\.change), checkedAt: checkedAt, style: style, rankEmojis: aliases)
            for message in messages {
                do {
                    let ids = Set(message.targetIDs)
                    let baselines = Dictionary(uniqueKeysWithValues: entries.filter { ids.contains($0.change.targetID) }.map { ($0.change.targetID.uuidString, $0.baseline) })
                    let data = try JSONSerialization.data(withJSONObject: message.payload, options: [.sortedKeys])
                    runtimeState.pendingRankPosts.append(GameRankPendingPost(
                        channelID: key.channelID, style: style,
                        players: checkedSettings.enabledPlayers.filter { ids.contains($0.id) }, payload: data, baselines: baselines))
                } catch {
                    failures.append("Could not prepare ranked update: \(error.localizedDescription)")
                }
            }
        }
        do { try await gameTrackingStateStore.save(runtimeState) } catch {
            gameTrackingStatusText = "Ranked delivery paused: could not save prepared posts"
            logs.append("[ERR] Game Tracker: \(error.localizedDescription)")
            return
        }
        let preparedCount = runtimeState.pendingRankPosts.count
        guard await deliverPendingGameRankPosts(state: &runtimeState) else { return }
        sentAnnouncements = preparedCount

        if successfulFetches > 0 {
            runtimeState.lastSuccessfulCheckAt = checkedAt
            gameTrackingLastCheckAt = checkedAt
            if changedSnapshots.isEmpty {
                runtimeState.record(GameTrackingHistoryEntry(
                    timestamp: checkedAt,
                    kind: .check,
                    title: "Daily check complete",
                    detail: "No ranked-score changes across \(successfulFetches) profile\(successfulFetches == 1 ? "" : "s")."
                ))
            }
        }
        if !failures.isEmpty {
            runtimeState.record(GameTrackingHistoryEntry(
                timestamp: checkedAt,
                kind: .error,
                title: "Check completed with errors",
                detail: failures.joined(separator: " · ")
            ))
        }

        do {
            try await gameTrackingStateStore.save(runtimeState)
        } catch {
            failures.append("Could not persist Game Tracker baselines: \(error.localizedDescription)")
        }
        publishGameTrackingState(runtimeState)

        let zone = TimeZone(identifier: settings.gameTracking.timeZoneIdentifier) ?? .current
        if settings.gameTracking.clubRecap.isDue(now: checkedAt, timeZone: zone) {
            await postClubRecap()
        }

        if failures.isEmpty {
            gameTrackingStatusText = skipped > 0
                ? "Checked \(successfulFetches) · \(skipped) skipped"
                : (sentAnnouncements == 0 ? "Checked · no rank changes" : "Checked · update sent")
        } else {
            gameTrackingStatusText = "Check completed with errors"
            for failure in failures {
                logs.append("[ERR] Game Tracker \(trigger.lowercased()) check: \(failure)")
            }
        }
    }

    func upsertTrackedGamePlayer(_ player: GameTrackedPlayer) {
        var normalized = player
        normalized.normalize()
        var shouldClearBaseline = false
        if let index = settings.gameTracking.players.firstIndex(where: { $0.id == normalized.id }) {
            let existing = settings.gameTracking.players[index]
            shouldClearBaseline = existing.game != normalized.game
                || existing.provider != normalized.provider
                || existing.playerID != normalized.playerID
            if shouldClearBaseline {
                // Club membership belongs to the old account, never to its replacement.
                settings.gameTracking.clubSync.syncedPlayerIDs.removeAll { $0 == normalized.id }
                settings.gameTracking.clubSync.departedPlayerIDs.removeAll { $0 == normalized.id }
            }
            settings.gameTracking.players[index] = normalized
        } else {
            settings.gameTracking.players.append(normalized)
        }
        // Adding someone by hand undoes an earlier "don't re-add" from club sync.
        let name = normalized.playerID.lowercased()
        if GameProviderCatalog.descriptor(for: normalized.provider)?.clubGame == normalized.game {
            settings.gameTracking.clubSync.excludedIdentifiers.removeAll { $0 == name }
        }
        gameTrackingSettingsDidChange()
        if shouldClearBaseline {
            clearGameTrackingBaseline(for: normalized.id)
        }
    }

    func setTrackedGamePlayerEnabled(_ playerID: UUID, enabled: Bool) {
        guard let index = settings.gameTracking.players.firstIndex(where: { $0.id == playerID }) else { return }
        settings.gameTracking.players[index].isEnabled = enabled
        gameTrackingSettingsDidChange()
    }

    func removeTrackedGamePlayer(_ playerID: UUID) {
        // Deleting a player club sync added means "stop tracking them", so
        // the next sync must not add them straight back.
        if settings.gameTracking.clubSync.syncedPlayerIDs.contains(playerID),
           let player = settings.gameTracking.players.first(where: { $0.id == playerID }) {
            let name = player.playerID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !name.isEmpty, !settings.gameTracking.clubSync.excludedIdentifiers.contains(name) {
                settings.gameTracking.clubSync.excludedIdentifiers.append(name)
            }
        }
        settings.gameTracking.players.removeAll { $0.id == playerID }
        gameTrackingSettingsDidChange()
        clearGameTrackingBaseline(for: playerID)
    }

    func loadGameTrackingStateForDisplay() async {
        let state = await gameTrackingStateStore.load()
        publishGameTrackingState(state)
    }

    /// Status shown for a provider in Settings › Integrations.
    func integrationStatus(for providerID: GameProviderID) -> IntegrationConnectionStatus {
        guard let descriptor = GameProviderCatalog.descriptor(for: providerID) else {
            return .notConfigured
        }
        return .gameProvider(
            connection: settings.gameProviders[providerID],
            descriptor: descriptor,
            lastFailure: gameProviderConnectionFailures[providerID]
        )
    }

    /// Stores a provider connection edited in its configuration sheet. The
    /// credential lands in the Keychain via `ConfigStore`; a stale failure from
    /// a previous credential is cleared so the row reflects the new attempt.
    func applyGameProviderConnection(
        _ connection: GameProviderConnectionSettings,
        for providerID: GameProviderID
    ) {
        var normalized = connection
        normalized.normalize()
        if normalized.token != settings.gameProviders[providerID].token {
            normalized.credentialUpdatedAt = Date()
        }
        settings.gameProviders[providerID] = normalized
        gameProviderConnectionFailures[providerID] = nil
        gameTrackingSettingsDidChange()
    }

    /// Sets (or, with `nil`, removes) a provider's credential from the WebUI.
    /// A new credential is tried against the provider first and only saved if
    /// it's accepted, so a typo can't quietly stop tracking.
    func setGameProviderCredential(_ token: String?, for providerID: GameProviderID) async -> GameProviderCredentialResult {
        guard let descriptor = GameProviderCatalog.descriptor(for: providerID) else { return .unsupported }
        var connection = settings.gameProviders[providerID]

        if let token {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 512, !trimmed.contains(where: \.isNewline) else { return .invalid }
            connection.token = trimmed
            let verdict = await verifyGameProviderCredential(connection.connection(for: descriptor), descriptor: descriptor)
            guard verdict == .saved else { return verdict }
        } else {
            guard connection.hasPersonalCredential else { return .saved }
            connection.token = ""
        }

        connection.normalize()
        connection.credentialUpdatedAt = Date()
        var staged = settings
        staged.gameProviders[providerID] = connection
        do {
            try await store.save(staged)
        } catch {
            logs.append("Could not persist game provider credentials: \(error.localizedDescription)")
            return .storageUnavailable
        }
        settings.gameProviders[providerID] = connection
        gameProviderConnectionFailures[providerID] = nil
        gameTrackingSettingsDidChange()
        return .saved
    }

    /// Sets (or, with `nil`, removes) the scoped team key. Verified the same
    /// way as the personal key before it's saved.
    func setGameProviderTeamCredential(_ token: String?, for providerID: GameProviderID) async -> GameProviderCredentialResult {
        guard let descriptor = GameProviderCatalog.descriptor(for: providerID) else { return .unsupported }
        var connection = settings.gameProviders[providerID]

        if let token {
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 512, !trimmed.contains(where: \.isNewline) else { return .invalid }
            connection.teamToken = trimmed
            guard let candidate = connection.teamConnection(for: descriptor) else { return .invalid }
            let verdict = await verifyGameProviderCredential(candidate, descriptor: descriptor)
            guard verdict == .saved else { return verdict }
        } else {
            guard connection.hasTeamCredential else { return .saved }
            connection.teamToken = nil
        }

        connection.normalize()
        connection.teamCredentialUpdatedAt = Date()
        var staged = settings
        staged.gameProviders[providerID] = connection
        do {
            try await store.save(staged)
        } catch {
            logs.append("Could not persist game provider credentials: \(error.localizedDescription)")
            return .storageUnavailable
        }
        settings.gameProviders[providerID] = connection
        gameProviderConnectionFailures[providerID] = nil
        gameTrackingSettingsDidChange()
        return .saved
    }

    /// One real request with the candidate credential. Only an explicit
    /// rejection (401) fails it: "no such player" or "rank hidden" still prove
    /// the provider accepted the key. Uses a tracked player when there is one.
    private func verifyGameProviderCredential(
        _ connection: GameProviderConnection,
        descriptor: GameProviderDescriptor
    ) async -> GameProviderCredentialResult {
        var probe = settings.gameTracking.players.first { $0.provider == descriptor.id } ?? GameTrackedPlayer()
        if probe.provider != descriptor.id || probe.playerID.isEmpty {
            probe.provider = descriptor.id
            probe.game = descriptor.supportedGames.sorted { $0.rawValue < $1.rawValue }.first ?? probe.game
            probe.playerID = descriptor.credentialProbeID
        }
        do {
            _ = try await gameProviderRegistry.fetchRankSnapshot(for: probe, connection: connection)
            return .saved
        } catch FinalsIDAPIError.unauthorized {
            return .rejected
        } catch FinalsIDAPIError.httpStatus(let status) where status == 429 || status >= 500 {
            return .unreachable
        } catch let error as FinalsIDAPIError {
            switch error {
            case .invalidBaseURL, .endpointContractMissing, .invalidEndpoint: return .misconfigured
            default: return .saved
            }
        } catch is URLError {
            return .unreachable
        } catch {
            return .unreachable
        }
    }

    /// Adds the finals.id key owner's club members as tracked players, pauses
    /// synced players who left, and resumes those who came back. Runs before
    /// every check and when club sync is switched on. Primary only.
    func syncGameTrackingClub() async {
        let sync = settings.gameTracking.clubSync
        guard sync.isEnabled, !sync.destinationChannelID.isEmpty else { return }
        let mode = runtimeClusterMode
        guard mode == .standalone || mode == .leader else { return }
        guard let descriptor = GameProviderCatalog.descriptor(for: .finalsID) else { return }
        let connectionSettings = settings.gameProviders[.finalsID]
        // Finding the club starts from `/v1/me`, which only a personal key answers.
        guard connectionSettings.hasPersonalCredential else {
            settings.gameTracking.clubSync.lastSyncNote = "Add a personal finals.id key to sync the club."
            saveGameTrackingSettingsFromSync()
            return
        }

        let rosters: [FinalsIDClubRoster]
        do {
            rosters = try await finalsIDLatestRoundClient.keyOwnerClubRosters(
                connection: connectionSettings.connection(for: descriptor)
            )
        } catch {
            settings.gameTracking.clubSync.lastSyncNote = "Couldn't read the club: \(error.localizedDescription)"
            saveGameTrackingSettingsFromSync()
            logs.append("[WARN] Game Tracker club sync failed: \(error.localizedDescription)")
            return
        }

        // Planned against the settings as they are now, after the await.
        let outcome = GameClubSyncPlanner.plan(
            rosters: rosters,
            players: settings.gameTracking.players,
            sync: settings.gameTracking.clubSync
        )
        var updated = outcome.sync
        updated.lastSyncedAt = Date()
        updated.clubName = rosters.first?.name ?? updated.clubName
        if rosters.isEmpty {
            updated.lastSyncNote = "The finals.id key's account isn't in a club."
        } else {
            var parts: [String] = []
            if !outcome.added.isEmpty { parts.append("Added \(outcome.added.joined(separator: ", "))") }
            if !outcome.paused.isEmpty { parts.append("Paused \(outcome.paused.joined(separator: ", ")) (left the club)") }
            if !outcome.resumed.isEmpty { parts.append("Resumed \(outcome.resumed.joined(separator: ", "))") }
            updated.lastSyncNote = parts.isEmpty ? "Up to date." : parts.joined(separator: " · ")
        }
        settings.gameTracking.players = outcome.players
        settings.gameTracking.clubSync = updated
        saveGameTrackingSettingsFromSync()
        if outcome.hasChanges, let note = updated.lastSyncNote {
            logs.append("[INFO] Game Tracker club sync (\(updated.clubName ?? "club")): \(note)")
        }
    }

    /// Posts the weekly club recap now. Used by the daily check on the
    /// chosen weekday and by the WebUI's "Post now". Returns whether it posted.
    @discardableResult
    func postClubRecap(isTest: Bool = false) async -> Bool {
        let recap = settings.gameTracking.clubRecap
        guard !recap.destinationChannelID.isEmpty else { return false }
        let mode = runtimeClusterMode
        guard mode == .standalone || mode == .leader, status == .running else { return false }
        guard let descriptor = GameProviderCatalog.descriptor(for: .finalsID) else { return false }
        let connectionSettings = settings.gameProviders[.finalsID]
        // Finding the club starts from `/v1/me`, which only a personal key answers.
        guard connectionSettings.hasPersonalCredential else {
            logs.append("[WARN] Game Tracker club recap needs a personal finals.id key.")
            return false
        }
        let connection = connectionSettings.connection(for: descriptor)

        let analytics: FinalsIDClubAnalytics
        let roster: FinalsIDClubRoster?
        do {
            let rosters = try await finalsIDLatestRoundClient.keyOwnerClubRosters(connection: connection)
            roster = rosters.first
            guard let clubID = roster?.clubId, !clubID.isEmpty else {
                logs.append("[WARN] Game Tracker club recap: the finals.id key's account isn't in a club.")
                return false
            }
            analytics = try await finalsIDLatestRoundClient.fetchClubAnalytics(clubID: clubID, connection: connection)
        } catch {
            logs.append("[WARN] Game Tracker club recap failed: \(error.localizedDescription)")
            return false
        }

        let payload = GameAnnouncementRenderer.clubRecapMessage(
            analytics: analytics,
            roster: roster,
            previousRank: recap.lastClubRank,
            style: settings.gameTracking.style(game: .theFinals, provider: .finalsID),
            isTest: isTest
        )
        let sent = await sendPayload(
            channelId: recap.destinationChannelID,
            payload: payload,
            action: "gameTrackerClubRecap"
        )
        guard sent else {
            logs.append("[ERR] Game Tracker could not deliver the weekly club recap.")
            return false
        }
        // A test post doesn't move the weekly schedule or the "since last
        // week" comparison.
        if !isTest {
            settings.gameTracking.clubRecap.lastPostedAt = Date()
            settings.gameTracking.clubRecap.lastClubRank = analytics.standing?.rank.map { Int($0.rounded()) }
            settings.gameTracking.clubRecap.lastCombinedRankedScore = analytics.standing?.combinedRankedScore.map { Int($0.rounded()) }
            saveGameTrackingSettingsFromSync()
        }
        logs.append("[OK] Game Tracker posted the \(isTest ? "test " : "")weekly club recap for \(analytics.club?.name ?? roster?.name ?? "the club").")
        return true
    }

    /// Saves without restarting the scheduler: sync runs inside the scheduled
    /// check, and restarting would cancel that very check. When nothing is
    /// scheduled yet (e.g. the list was empty), a full reconfigure is wanted.
    private func saveGameTrackingSettingsFromSync() {
        if gameTrackingMonitorTask == nil {
            gameTrackingSettingsDidChange()
            return
        }
        lastGameTrackingMonitoringSnapshot = GameTrackingMonitoringSnapshot(
            tracking: settings.gameTracking,
            connections: settings.gameProviders,
            clusterMode: runtimeClusterMode,
            botStatus: status
        )
        saveSettings()
        scheduleGameTrackingSettingsSave()
    }

    func gameTrackingSettingsDidChange() {
        saveSettings()
        configureGameTrackingMonitoring()
        scheduleGameTrackingSettingsSave()
    }

    /// `saveSettings` skips saves closer than a few seconds apart; this
    /// follow-up makes sure the last change still lands on disk.
    private func scheduleGameTrackingSettingsSave() {
        gameTrackingSettingsSaveTask?.cancel()
        gameTrackingSettingsSaveTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(4))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.saveSettings()
        }
    }

    private func clearGameTrackingBaseline(for playerID: UUID) {
        gameTrackingBaselines[playerID] = nil
        gameTrackingRankUnavailable[playerID] = nil
        Task {
            do {
                let state = try await gameTrackingStateStore.clearBaseline(for: playerID.uuidString)
                publishGameTrackingState(state)
            } catch {
                logs.append("[ERR] Could not clear Game Tracker baseline: \(error.localizedDescription)")
            }
        }
    }

    private func fetchGameRankSnapshot(for target: GameTrackedPlayer) async throws -> GameRankSnapshot {
        guard let descriptor = GameProviderCatalog.descriptor(for: target.provider) else {
            throw GameProviderRegistryError.unsupportedProvider(target.provider)
        }
        let connections = settings.gameProviders[target.provider].connections(for: descriptor)
        guard !connections.isEmpty else {
            return try await gameProviderRegistry.fetchRankSnapshot(
                for: target,
                connection: settings.gameProviders[target.provider].connection(for: descriptor)
            )
        }
        return try await Self.firstVisible(connections) { connection in
            try await self.gameProviderRegistry.fetchRankSnapshot(for: target, connection: connection)
        }
    }

    /// Tries each key in turn (team first). "Not visible to this key"
    /// answers fall through to the next key; anything else, including a
    /// genuine "unranked", is the answer. The last key's error wins.
    static func firstVisible<T>(
        _ connections: [GameProviderConnection],
        _ fetch: (GameProviderConnection) async throws -> T
    ) async throws -> T {
        var lastError: Error = FinalsIDAPIError.invalidResponse
        for (index, connection) in connections.enumerated() {
            do {
                return try await fetch(connection)
            } catch let error as FinalsIDAPIError
                where index < connections.count - 1
                && [.rankHidden, .playerNotFound, .unauthorized].contains(error) {
                lastError = error
            }
        }
        throw lastError
    }

    private func publishGameTrackingState(_ state: GameTrackingRuntimeState) {
        gameTrackingPendingRankPosts = state.pendingRankPosts
        gameTrackingLastCheckAt = state.lastSuccessfulCheckAt
        gameTrackingHistory = state.history
        gameTrackingBaselines = Dictionary(uniqueKeysWithValues: state.baselinesByTargetID.compactMap { key, value in
            guard let id = UUID(uuidString: key) else { return nil }
            return (id, value)
        })
        gameTrackingRankUnavailable = Dictionary(uniqueKeysWithValues: state.rankUnavailableByTargetID.compactMap { key, value in
            guard let id = UUID(uuidString: key) else { return nil }
            return (id, value)
        })
    }
}
