import Foundation

/// Presence-driven play-session detection for Game Tracker.
///
/// Discord already sends `PRESENCE_UPDATE` for members of guilds the bot shares
/// — the `GUILD_PRESENCES` intent is part of the identify bitmask — so this adds
/// no new gateway cost. Sessions are inferred from the "Playing <game>" activity
/// and closed after a grace window so client restarts do not double-report.
extension AppModel {

    func handlePresenceUpdate(_ event: GatewayPresenceUpdateEvent) async {
        if !knownBotUserIds.contains(event.userID), event.userID != botUserId {
            wikiPresence.receive(event, settings: settings.wikiBot)
        }
        recordRewindPresence(event)
        guard settings.gameTracking.sessionTrackingEnabled else { return }
        let mode = runtimeClusterMode
        guard mode == .standalone || mode == .leader else { return }
        // Only members linked to a tracked profile are of interest.
        guard settings.gameTracking.presenceLinkedPlayers.contains(where: { $0.discordUserID == event.userID }) else { return }

        let now = Date()
        let started = gameSessionTracker.apply(event, now: now)
        for case let .started(session) in started {
            guard let player = settings.gameTracking.sessionPlayer(userID: session.userID, gameName: session.gameName) else { continue }
            await recordSessionHistory(
                kind: .sessionStarted,
                title: "Session started",
                detail: "\(player.resolvedDisplayName) started \(session.gameName).",
                at: now
            )
        }
        ensureGameSessionSweeper()
    }

    /// Periodically closes sessions whose grace window has elapsed. Presence
    /// stops arriving once someone quits, so an end can only be detected on a
    /// timer rather than from another event.
    func ensureGameSessionSweeper() {
        guard gameSessionSweeperTask == nil else { return }
        gameSessionSweeperTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30 * 1_000_000_000)
                guard let self else { return }
                let finished = await MainActor.run { self.gameSessionTracker.tick(now: Date()) }
                if finished.isEmpty {
                    let idle = await MainActor.run { self.gameSessionTracker.activeSessionCount == 0 }
                    if idle {
                        await MainActor.run { self.gameSessionSweeperTask = nil }
                        return
                    }
                    continue
                }
                for case let .ended(session) in finished {
                    await self.handleSessionEnded(session)
                }
            }
        }
    }

    func cancelGameSessionSweeper() {
        gameSessionSweeperTask?.cancel()
        gameSessionSweeperTask = nil
        gameSessionTracker.reset()
    }

    private func handleSessionEnded(_ session: GameSession) async {
        guard settings.gameTracking.sessionTrackingEnabled,
              let player = settings.gameTracking.sessionPlayer(userID: session.userID, gameName: session.gameName) else { return }

        await recordSessionHistory(
            kind: .sessionEnded,
            title: "Session ended",
            detail: "\(player.resolvedDisplayName) played \(session.gameName) for \(GameSessionSummaryBuilder.durationText(session.duration)).",
            at: session.endedAt ?? Date()
        )

        // Give the game backend time to publish the final match before asking
        // the provider for it.
        let settle = max(0, settings.gameTracking.sessionSettleDelaySeconds)
        if settle > 0 {
            try? await Task.sleep(nanoseconds: UInt64(settle) * 1_000_000_000)
        }

        guard !Task.isCancelled, settings.gameTracking.sessionTrackingEnabled,
              settings.gameTracking.sessionPlayer(userID: session.userID, gameName: session.gameName) == player else { return }
        let totals = await sessionTotals(for: session, player: player)
        let providerName = totals == nil ? nil : player.provider.displayName

        // Kept whatever the post style shares.
        let recorded = totals ?? GameSessionSummaryBuilder.Totals()
        await communityStatsStore.recordSession(playerID: player.id.uuidString, CommunitySessionRecord(
            startedAt: session.startedAt,
            endedAt: session.endedAt ?? Date(),
            game: player.game.displayName,
            matches: recorded.matches,
            rankedMatches: recorded.rankedMatches,
            wins: recorded.wins,
            kills: recorded.kills,
            deaths: recorded.deaths,
            damage: recorded.damage
        ))

        let baseline = gameTrackingBaselines[player.id]
        let rankEmojis = await gameRankEmojiAliases(for: player)
        guard !Task.isCancelled, settings.gameTracking.sessionTrackingEnabled,
              settings.gameTracking.sessionPlayer(userID: session.userID, gameName: session.gameName) == player else { return }
        let payload = GameAnnouncementRenderer.sessionMessage(
            .init(
                session: session,
                displayName: player.resolvedDisplayName,
                game: player.game,
                providerName: providerName,
                totals: totals,
                rankName: baseline?.rankName,
                score: baseline?.score,
                rankIndex: baseline?.metrics[.rankTier].map { Int($0) },
                discordUserID: player.discordUserID,
                season: baseline?.season
            ),
            style: settings.gameTracking.style(game: player.game, provider: player.provider),
            rankEmojis: rankEmojis
        )

        let sent = await sendPayload(
            channelId: player.destinationChannelID,
            payload: payload,
            action: "gameTrackerSessionSummary"
        )
        if sent {
            logs.append("[OK] Game Tracker session summary sent for \(player.resolvedDisplayName).")
        } else {
            logs.append("[ERR] Game Tracker could not deliver the session summary for \(player.resolvedDisplayName).")
        }
    }

    /// Pulls the session's matches from the provider when it can supply them.
    /// Returns `nil` for presence-only games, where the summary falls back to
    /// duration alone rather than inventing statistics.
    private func sessionTotals(
        for session: GameSession,
        player: GameTrackedPlayer
    ) async -> GameSessionSummaryBuilder.Totals? {
        guard let descriptor = GameProviderCatalog.descriptor(for: player.provider),
              descriptor.capabilities.contains(.latestSession) else { return nil }
        let connectionSettings = settings.gameProviders[player.provider]
        guard connectionSettings.configurationIssue(for: descriptor) == nil else { return nil }
        guard player.provider == .finalsID else { return nil }

        // Team key first: other players' rounds are only readable through a
        // scope they consented to share match history with.
        var connections = connectionSettings.connections(for: descriptor)
        if connections.isEmpty { connections = [connectionSettings.connection(for: descriptor)] }
        let client = finalsIDLatestRoundClient
        let playerID = player.playerID

        // finals.id's own sessions first: they carry SR change and weapons.
        // Rounds remain the fallback when sessions are hidden or don't line up.
        if let response = try? await Self.firstVisible(connections, { connection in
            try await client.fetchPlaySessions(playerID: playerID, connection: connection)
        }), let totals = GameSessionSummaryBuilder.totals(for: session, playSessions: response.allSessions) {
            return totals
        }

        do {
            let response = try await Self.firstVisible(connections) { connection in
                try await client.fetchLatestRound(playerID: playerID, connection: connection)
            }
            return GameSessionSummaryBuilder.totals(for: session, matches: response.matches)
        } catch {
            logs.append("[WARN] Game Tracker could not load session rounds: \(error.localizedDescription)")
            return nil
        }
    }

    private func recordSessionHistory(
        kind: GameTrackingHistoryKind,
        title: String,
        detail: String,
        at timestamp: Date
    ) async {
        do {
            let state = try await gameTrackingStateStore.appendHistory(GameTrackingHistoryEntry(
                timestamp: timestamp, kind: kind, title: title, detail: detail
            ))
            gameTrackingHistory = state.history
        } catch {
            logs.append("[ERR] Could not save Game Tracker session history: \(error.localizedDescription)")
        }
    }
}
