import Foundation

extension AppModel {
    func makeCommandProcessor() -> CommandProcessor {
        CommandProcessor(
            dependencies: .init(
                configuration: { [weak self] in
                    guard let self else {
                        return .init(
                            commandsEnabled: false,
                            prefixCommandsEnabled: false,
                            slashCommandsEnabled: false,
                            wikiEnabled: false,
                            prefix: "/",
                            helpSettings: .init()
                        )
                    }
                    return .init(
                        commandsEnabled: self.settings.commandsEnabled,
                        prefixCommandsEnabled: false,
                        slashCommandsEnabled: self.settings.slashCommandsEnabled,
                        wikiEnabled: self.settings.wikiBot.isEnabled,
                        prefix: "/",
                        helpSettings: self.settings.help
                    )
                },
                canonicalPrefixCommandName: { [weak self] name in
                    self?.canonicalPrefixCommandName(name) ?? name
                },
                isCommandEnabled: { [weak self] name, surface in
                    self?.isCommandEnabled(name: name, surface: surface) ?? false
                },
                buildHelpCatalog: { [weak self] prefix in
                    self?.buildHelpCatalog(prefix: prefix) ?? CommandCatalog(entries: [])
                },
                send: { [weak self] channelId, message in
                    guard let self else { return false }
                    return await self.send(channelId, message)
                },
                sendEmbed: { [weak self] channelId, embed in
                    guard let self else { return false }
                    return await self.sendEmbed(channelId, embed: embed)
                },
                generateHelpReply: { [weak self] messages, systemPrompt in
                    guard let self else { return nil }
                    return await self.aiService.generateHelpReply(messages: messages, systemPrompt: systemPrompt)
                },
                rollDice: { [weak self] notation in
                    self?.rollDice(notation) ?? ""
                },
                authorId: { [weak self] raw in
                    self?.authorId(from: raw) ?? ""
                },
                clusterCommand: { [weak self] action, channelId in
                    guard let self else { return false }
                    return await self.clusterCommand(action: action, channelId: channelId)
                },
                setNotificationChannel: { [weak self] raw, channelId in
                    guard let self else { return false }
                    return await self.setNotificationChannel(for: raw, currentChannelId: channelId)
                },
                updateIgnoredChannels: { [weak self] tokens, raw, channelId in
                    guard let self else { return false }
                    return await self.updateIgnoredChannels(tokens: tokens, raw: raw, responseChannelId: channelId)
                },
                notifyStatus: { [weak self] raw, channelId in
                    guard let self else { return false }
                    return await self.notifyStatus(raw: raw, responseChannelId: channelId)
                },
                canRunDebugCommand: { [weak self] raw in
                    await self?.canRunDebugCommand(raw: raw) ?? false
                },
                refreshDebugSnapshot: { [weak self] in
                    guard let self else { return }
                    await self.pollClusterStatus()
                    self.clusterSnapshot = await self.cluster.currentSnapshot()
                },
                debugSummaryEmbed: { [weak self] in
                    self?.debugSummaryEmbed() ?? .init()
                },
                weeklySummary: { [weak self] in
                    self?.weeklyPlugin?.snapshotSummary() ?? "No data yet."
                },
                fetchFinalsMeta: { [weak self] in
                    guard let self else { return nil }
                    return await self.wikiLookupService.fetchFinalsMetaFromSkycoach()
                },
                resolveWikiCommand: { [weak self] name, raw in
                    self?.resolveWikiCommand(named: name, raw: raw).map { ($0.source, $0.command) }
                },
                defaultWikiCommand: { [weak self] in
                    guard let self else { return nil }
                    for source in self.orderedEnabledWikiSources() {
                        if let first = source.commands.first(where: \.enabled) {
                            return (source: source, command: first)
                        }
                    }
                    return nil
                },
                performWikiLookup: { [weak self] command, source, query, channelId, ownerID in
                    guard let self else { return false }
                    return await self.performWikiLookup(
                        command: command,
                        source: source,
                        query: query,
                        channelId: channelId,
                        ownerID: ownerID
                    )
                },
                lookupFinalsWiki: { [weak self] query in
                    guard let self else { return nil }
                    return await self.wikiLookupService.lookupFinalsWiki(query: query)
                },
                runMusicLookup: { [weak self] query, title, artist, userID, channelID in
                    guard let self else {
                        return (ok: false, message: "Music lookup is unavailable right now.")
                    }
                    return await self.runMusicLookup(
                        query: query,
                        title: title,
                        artist: artist,
                        userID: userID,
                        channelID: channelID
                    )
                },
                pickMusicLookup: { [weak self] selection, userID, channelID in
                    guard let self else {
                        return (ok: false, message: "Music lookup is unavailable right now.")
                    }
                    return await self.pickMusicLookup(
                        selectionIndex: selection,
                        userID: userID,
                        channelID: channelID
                    )
                },
                swiftMinerCommand: { [weak self] action, userID, channelID in
                    guard let self else {
                        return (ok: false, message: "SwiftMiner integration is unavailable right now.")
                    }
                    return await self.swiftMinerCommand(action: action, userId: userID, channelId: channelID)
                },
                swiftMinerSlashCommand: { [weak self] action, game, userID, channelID in
                    guard let self else {
                        return (ok: false, message: "SwiftMiner integration is unavailable right now.", embed: nil)
                    }
                    return await self.swiftMinerSlashCommand(action: action, game: game, userId: userID, channelId: channelID)
                },
                fetchSteamAppInfo: { [weak self] query in
                    guard let self else { return (ok: false, embed: nil) }
                    return await self.fetchSteamAppInfo(query: query)
                },
                sweepCommand: { [weak self] action, raw in
                    guard let self else { return (ok: false, message: "Sweep is unavailable.") }
                    return await self.handleSweepSlash(action: action, raw: raw)
                },
                announceCommand: { [weak self] action, raw in
                    guard let self else { return (ok: false, message: "Announcer is unavailable.") }
                    if action == "rejoin" {
                        return await self.handleAnnounceRejoinSlash(raw: raw)
                    }
                    if action == "disconnect" {
                        return await self.handleAnnounceDisconnectSlash(raw: raw)
                    }
                    return await self.handleAnnounceJoinSlash(raw: raw)
                },
                randomTeamsCommand: { [weak self] teamCount, maxSize, raw in
                    guard let self else { return (ok: false, message: "Random teams are unavailable.") }
                    return await self.suggestRandomTeams(teamCount: teamCount, maxSize: maxSize, raw: raw)
                },
                lookupUserTimeZone: { [weak self] userID in
                    guard let self else { return nil }
                    let value = self.settings.userTimezones[userID]?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return (value?.isEmpty == false) ? value : nil
                },
                rewindCommand: { [weak self] query, raw in
                    guard let self else {
                        return (ok: false, message: "Rewind is unavailable right now.", embed: nil)
                    }
                    return await self.rewindCommand(query: query, raw: raw)
                },
                replayCommand: { [weak self] period, dms, raw in
                    guard let self else {
                        return (ok: false, message: "Replay is unavailable right now.", embed: nil)
                    }
                    return await self.replayCommand(periodOption: period, dmsOption: dms, raw: raw)
                }
            )
        )
    }

    func handleSweepSlash(
        action: String,
        raw: [String: DiscordJSON]
    ) async -> (ok: Bool, message: String) {
        guard let guildID = guildId(from: raw) else {
            return (false, "Sweep commands can only be used in a server.")
        }

        let sweep = self.sweepService
        let guildPolicies = sweep.policies.filter { $0.guildID == guildID }
        let normalised = action.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalised {
        case "pause":
            sweep.setScheduledPause(true, for: guildID)
            return (true, "Scheduled Sweep runs paused for this server.")
        case "resume":
            sweep.setScheduledPause(false, for: guildID)
            return (true, sweep.globalPaused ? "This server is ready. The bot-wide pause is still active." : "Sweep resumed for this server.")
        case "preview":
            guard let first = guildPolicies.first(where: { $0.isEnabled }) else {
                return (false, "No enabled Sweep rules to preview for this server.")
            }
            if let report = await sweep.preview(policyID: first.id) {
                let matched = report.matched
                let summary = report.summary.map { "\n\n\($0)" } ?? ""
                return (true, "Preview · \(first.name): \(report.scanned) scanned, \(matched) would be tidied.\(summary)")
            }
            return (false, "Preview failed for \(first.name).")
        case "run", "":
            let enabled = guildPolicies.filter(\.isEnabled)
            guard !enabled.isEmpty else { return (false, "No enabled Sweep rules for this server.") }
            var total = 0
            for policy in enabled {
                if let report = await sweep.run(policyID: policy.id, manual: true) {
                    total += report.executed
                }
            }
            return (true, "Ran \(enabled.count) rule(s) · \(total) message(s) tidied.")
        case "status":
            let enabled = guildPolicies.filter(\.isEnabled).count
            let total = guildPolicies.count
            let paused = sweep.globalPaused || sweep.pausedGuildIDs.contains(guildID) ? " (paused)" : ""
            return (true, "Sweep · \(enabled)/\(total) rules enabled in this server\(paused)")
        default:
            return (false, "Unknown action ‘\(action)’. Try run · preview · pause · resume · status.")
        }
    }
}
