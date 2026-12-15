import Foundation

extension AppModel {
    func handlePayload(_ payload: GatewayPayload) async {
        await gatewayEventDispatcher.dispatch(
            payload,
            shouldProcessPrimaryGatewayActions: shouldProcessPrimaryGatewayActions
        )
    }

    func makeGatewayEventDispatcher() -> GatewayEventDispatcher {
        GatewayEventDispatcher(
            onEventReceived: { [weak self] eventName in
                guard let self else { return }
                await self.recordGatewayEvent(named: eventName)
            },
            onMessageCreate: { [weak self] event in
                await self?.handleMessageCreate(event)
            },
            onMessageReactionAdd: { [weak self] raw in
                await self?.handleMessageReactionAdd(raw)
            },
            onInteractionCreate: { [weak self] event in
                await self?.handleInteractionCreate(event)
            },
            onVoiceStateUpdate: { [weak self] event in
                await self?.handleVoiceStateUpdateDispatch(event)
            },
            onVoiceServerUpdate: { [weak self] event in
                await self?.handleVoiceServerUpdate(event)
            },
            onReady: { [weak self] event, shouldRegisterSlashCommands in
                await self?.handleReadyDispatch(event, shouldRegisterSlashCommands: shouldRegisterSlashCommands)
            },
            onGuildCreate: { [weak self] event in
                await self?.handleGuildCreate(event)
            },
            onChannelCreate: { [weak self] event in
                await self?.handleChannelCreate(event)
            },
            onMemberJoin: { [weak self] event in
                await self?.handleMemberJoin(event)
            },
            onMemberLeave: { [weak self] event in
                await self?.handleMemberLeave(event)
            },
            onGuildDelete: { [weak self] event in
                await self?.handleGuildDelete(event)
            },
            onPresenceUpdate: { [weak self] event in
                await self?.handlePresenceUpdate(event)
            },
            onRawEvent: { [weak self] name, payload in
                await self?.recordRewindGatewayEvent(name: name, payload: payload)
                await self?.expressionUsageStore.recordGatewayEvent(name: name, payload: payload)
            },
            onGuildUpdate: { [weak self] event in
                await self?.handleGuildUpdate(event)
            }
        )
    }

    private func recordGatewayEvent(named eventName: String) {
        gatewayEventCount += 1
        lastGatewayEventName = eventName
        // READY clears the close code in handleReadyDispatch, but most reconnects
        // resume the old session instead and never emit one. Without this a single
        // transient close stayed on the dashboard until the bot was restarted.
        if eventName == "RESUMED" {
            connectionDiagnostics.lastGatewayCloseCode = nil
        }
    }

    private func handleVoiceStateUpdateDispatch(_ event: GatewayVoiceStateUpdateEvent) async {
        voiceStateEventCount += 1
        await handleVoiceStateUpdate(event)
    }

    private func handleReadyDispatch(_ event: GatewayReadyEvent, shouldRegisterSlashCommands: Bool) async {
        readyEventCount += 1
        connectionDiagnostics.lastGatewayCloseCode = nil
        updateBotIdentity(event.identity)
        await handleReady(event)
        logs.append("Discord gateway connected")
        if shouldRegisterSlashCommands {
            await registerSlashCommandsIfNeeded()
        }
    }

    private func updateBotIdentity(_ identity: GatewayBotIdentity?) {
        botUserId = identity?.id
        if let username = identity?.username {
            botUsername = username
        }
        botDiscriminator = identity?.discriminator
        botAvatarHash = identity?.avatarHash
        persistCachedBotIdentityIfNeeded()
    }

    func handleMeshSync(_ payload: MeshSyncPayload, paginate: Bool = true) async {
        guard payload.leaderTerm >= (await cluster.currentLeaderTerm()) else { return }
        // Adopt newer leader term to ensure clean failover.
        if payload.leaderTerm > settings.clusterLeaderTerm {
            await MainActor.run {
                settings.clusterLeaderTerm = payload.leaderTerm
                saveSettings()
            }
            await cluster.updateLeaderTerm(payload.leaderTerm)
        }

        // Gap detection: if leader assumed we held cursor X but we actually hold Y, resync from Y.
        if paginate, let expectedFrom = payload.fromCursorRecordID,
           expectedFrom != localLastMergedRecordID {
            logs.append("SwiftMesh: gap detected — requesting resync from \(localLastMergedRecordID ?? "start")")
            await requestResyncFromLeader(fromRecordID: localLastMergedRecordID)
            return
        }

        // Idempotent merge.
        for record in payload.conversations {
            await conversationStore.appendMeshRecordIfAbsent(record)
        }

        // Image-usage merge removed with /image command. Ignore any
        // payload.imageUsage from older nodes still in the mesh.

        if let lastID = payload.conversations.last?.id,
           await conversationStore.cursorIsAfter(lastID, previous: localLastMergedRecordID) {
            localLastMergedRecordID = lastID
        }
        if let remoteCommandLog = payload.commandLog {
            commandLog = Array(remoteCommandLog.prefix(200))
        }
        if let remoteVoiceLog = payload.voiceLog {
            voiceLog = Array(remoteVoiceLog.prefix(200))
        }
        if payload.commandLog != nil || payload.voiceLog != nil {
            persistAnalyticsRuntime()
        }
        if let remoteActiveVoice = payload.activeVoice {
            await replaceVoicePresence(remoteActiveVoice)
        }
        if let snapshot = payload.liveSnapshot, runtimeClusterMode == .standby {
            applyMeshLiveSnapshot(snapshot)
        }
        if payload.configFilesChanged, runtimeClusterMode == .standby {
            if let configFiles = payload.configFiles {
                await applyMeshSyncedConfigFiles(configFiles, sourceDescription: "received")
            } else {
                await pullConfigFilesFromLeader()
            }
        }
        if !payload.conversations.isEmpty {
            logs.append("SwiftMesh: merged \(payload.conversations.count) record(s) (term \(payload.leaderTerm))")
        } else if payload.configFilesChanged {
            logs.append("SwiftMesh: config updated on Primary — pulled latest config files")
        }
        // Fetch next page immediately if more records exist.
        if paginate && payload.hasMore {
            await requestResyncFromLeader(fromRecordID: payload.cursorRecordID ?? payload.conversations.last?.id)
        }
    }

    /// Standby requests a bounded page of records from the leader starting after `fromRecordID`.
    func requestResyncFromLeader(fromRecordID: String?) async {
        var cursor = fromRecordID
        for _ in 0..<100 {
            guard let payload = await cluster.fetchResyncPage(fromRecordID: cursor, pageSize: 500) else { return }
            await handleMeshSync(payload, paginate: false)
            guard payload.hasMore else { return }
            let next = payload.cursorRecordID ?? payload.conversations.last?.id
            guard let next, next != cursor else { return }
            cursor = next
        }
    }

    func handleMeshRequest(type: String) async -> Data? {
        switch type {
        case "wiki-cache":
            let all = await wikiContextCache.allEntries()
            return try? JSONEncoder().encode(all)
        case "config-files":
            return await store.exportMeshSyncedFiles(
                excludingFileNames: Set([
                    SwiftBotStorage.swiftMeshConfigFileName,
                    SwiftBotStorage.clusterStateFileName
                ]),
                leaderTerm: await cluster.currentLeaderTerm()
            )
        case "live-snapshot":
            return try? JSONEncoder().encode(buildMeshLiveSnapshot())
        case "sweep-policies":
            return sweepService.exportSyncData()
        default:
            return nil
        }
    }

    /// Checks if a user is rate limited.
    /// - Parameters:
    ///   - userId: The Discord user ID.
    ///   - username: The Discord username (for logging).
    ///   - channelId: The channel ID to send feedback to if DM.
    ///   - isDM: Whether the message is a DM.
    /// - Returns: True if the command is allowed, false if rate limited.
    /// Note: Throttled commands in guild channels are silently dropped.
    /// DMs receive a "Cooldown active" feedback message.
    func checkRateLimit(userId: String, username: String, channelId: String, isDM: Bool) async -> Bool {
        if let lastTime = lastCommandTimeByUserId[userId] {
            let elapsed = Date().timeIntervalSince(lastTime)
            if elapsed < commandCooldown {
                logs.append("⚠️ Throttling \(username) (elapsed: \(String(format: "%.1fs", elapsed)))")
                if isDM {
                    _ = await send(channelId, "Cooldown active. Please wait a few seconds.")
                }
                return false
            }
        }
        lastCommandTimeByUserId[userId] = Date()
        persistMeshCommandCooldowns()
        return true
    }

    func startRateLimitCleanupTask() async {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000) // 60 seconds
                if Task.isCancelled { break }
                guard let self = self else { return }
                await MainActor.run {
                    self.cleanupRateLimitCache()
                }
            }
        }
    }

    func cleanupRateLimitCache() {
        let now = Date()
        let expired = lastCommandTimeByUserId.filter { now.timeIntervalSince($1) > 60.0 }.map { $0.key }
        for key in expired {
            lastCommandTimeByUserId.removeValue(forKey: key)
        }
        if !expired.isEmpty {
            logs.append("🧹 Cleaned up \(expired.count) rate limit cache entries")
        }
    }

    func handleMessageCreate(_ event: GatewayMessageCreateEvent) async {
        let map = event.rawMap
        let content = event.content
        let username = event.username
        let channelId = event.channelID
        let userId = event.userID
        if let avatarHash = event.avatarHash, !avatarHash.isEmpty {
            userAvatarHashById[userId] = avatarHash
        }
        let messageId = event.messageID
        let isBot = event.isBot
        let channelType = await resolvedChannelType(from: map, channelID: channelId)
        let isDMChannel = (channelType == 1 || channelType == 3)
        let isGuildTextChannel = (channelType == 0)
        let guildID = event.guildID
        await upsertDiscordCacheFromMessage(
            map: map,
            guildID: guildID,
            channelID: channelId,
            channelType: channelType,
            userID: userId,
            fallbackUsername: username
        )

        // Rules fire before the announcer/AI paths so `wasMessageHandledByRules`
        // can short-circuit a downstream AI reply. Previously DiscordService
        // re-parsed the raw payload to build this same rule event; now we hand
        // it the already-parsed gateway event to keep MESSAGE_CREATE on one
        // JSON pass.
        await service.processMessageRuleEvent(event: event, channelType: channelType)

        // Voice announcer: read configured text channel aloud. This sits
        // before the bot-message guard because the announcer enforces its
        // own self-message skip (see `forwardMessageToVoiceAnnouncer`).
        await forwardMessageToVoiceAnnouncer(event)

        // Rewind archives guild message text. It sits above the bot guard so the
        // `includeBotMessages` setting can actually see bot traffic, and above
        // every early return below so a watched music link or an AI reply path
        // can't silently drop a message from the archive.
        recordRewindMessage(event: event, isDirectMessage: isDMChannel)

        // Ignore messages from bots (including this bot) to prevent reply loops.
        if isBot {
            return
        }

        if isGuildTextChannel,
           await handleWatchedMusicLink(content: content, channelID: channelId, messageID: messageId) {
            return
        }

        if isDMChannel, !settings.behavior.allowDMs {
            _ = await send(channelId, "DM support is disabled. If you need help, use `/help` in a server channel.")
            return
        }

        if isDMChannel {
            // Reply-to-dismiss: "ignore"/"dismiss"/… replying to a
            // "Link Twitch for {game}" DM mutes that game's reminders.
            if await handleSwiftMinerLinkWarningDismiss(
                discordUserId: userId,
                channelId: channelId,
                rawMap: event.rawMap,
                content: content
            ) {
                return
            }

            if let memoryText = extractAIMemoryInstruction(from: content) {
                _ = await rememberAIMemory(
                    text: memoryText,
                    userId: userId,
                    username: username,
                    channelId: channelId
                )
                return
            }

            if settings.localAIDMReplyEnabled {
                guard await checkRateLimit(userId: userId, username: username, channelId: channelId, isDM: true) else { return }

                // Skip AI reply if message was already handled by rule actions
                if await service.wasMessageHandledByRules(messageId: messageId) {
                    logs.append("AI DM reply skipped: message \(messageId) was handled by rule actions")
                    return
                }

                let scope = MemoryScope.directMessageUser(userId)
                let (messages, baseContext) = await aiMessagesForScope(
                    scope: scope,
                    currentUserID: userId,
                    currentContent: content
                )
                let activity = await aiActivityLookup(question: content, askerID: userId, guildID: nil)
                let wikiContext = [baseContext, activity.context].filter { !$0.isEmpty }.joined(separator: "\n\n")

                var serverName: String?
                if let gid = guildID {
                    serverName = await discordCache.guildName(for: gid)
                }
                let channelName = await discordCache.channelName(for: channelId)

                let outcome: AIReplyOutcome
                if let deterministicReply = activity.deterministicReply {
                    outcome = .reply(deterministicReply)
                } else {
                    outcome = await generateAIReplyWithTimeout(
                        channelId: channelId,
                        messages: messages,
                        serverName: serverName,
                        channelName: channelName,
                        wikiContext: wikiContext
                    )
                }
                switch outcome {
                case .reply(let aiReply):
                    await conversationStore.append(
                        scope: scope,
                        messageID: messageId,
                        userID: userId,
                        content: content,
                        role: .user
                    )
                    let sent = await send(channelId, aiReply)
                    if sent { await appendAssistantMessage(scope: scope, content: aiReply) }
                    return
                case .handledFallback:
                    // Timeout fallback already sent — do not emit a second message.
                    return
                case .noReply:
                    break
                }
            }

            _ = await send(channelId, "If you need help, use `/help` in a server channel.")
            return
        }

        await eventBus.publish(MessageReceived(
            guildId: guildID,
            channelId: channelId,
            userId: userId,
            username: username,
            content: content,
            isDirectMessage: isDMChannel
        ))


        if isGuildTextChannel,
           settings.behavior.useAIInGuildChannels,
           isMentioningBot(map) {
            let prompt = contentWithoutBotMention(content)
            if !prompt.isEmpty {
                if let memoryText = extractAIMemoryInstruction(from: prompt) {
                    _ = await rememberAIMemory(
                        text: memoryText,
                        userId: userId,
                        username: username,
                        channelId: channelId
                    )
                    return
                }

                guard await checkRateLimit(userId: userId, username: username, channelId: channelId, isDM: false) else { return }

                let scope = MemoryScope.guildTextChannel(channelId)
                let (messages, baseContext) = await aiMessagesForScope(
                    scope: scope,
                    currentUserID: userId,
                    currentContent: prompt
                )
                let activity = await aiActivityLookup(question: content, askerID: userId, guildID: guildID)
                let wikiContext = [baseContext, activity.context].filter { !$0.isEmpty }.joined(separator: "\n\n")
                var serverName: String?
                if let gid = guildID {
                    serverName = await discordCache.guildName(for: gid)
                }
                let channelName = await discordCache.channelName(for: channelId)

                let outcome: AIReplyOutcome
                if let deterministicReply = activity.deterministicReply {
                    outcome = .reply(deterministicReply)
                } else {
                    outcome = await generateAIReplyWithTimeout(
                        channelId: channelId,
                        messages: messages,
                        serverName: serverName,
                        channelName: channelName,
                        wikiContext: wikiContext
                    )
                }
                if case .reply(let aiReply) = outcome {
                    await conversationStore.append(
                        scope: scope,
                        messageID: messageId,
                        userID: userId,
                        content: prompt,
                        role: .user
                    )
                    let sent = await send(channelId, aiReply)
                    if sent { await appendAssistantMessage(scope: scope, content: aiReply) }
                    return
                }
            }
        }
    }

    func handleMessageReactionAdd(_ raw: DiscordJSON?) async {
        await handleAutomationReaction(raw)
    }

    func handleInteractionCreate(_ event: GatewayInteractionCreateEvent) async {
        guard ActionDispatcher.canSend(clusterMode: runtimeClusterMode, action: "respondToInteraction", log: { logs.append($0) }) else { return }
        let context = interactionContext(from: event.rawMap)

        // Safeguard: only allow interactions from users who share at least one connected guild
        // with this bot. Guild-context interactions are pre-validated by Discord (the user must
        // already be a guild member to invoke a slash command in that guild). DM-context
        // interactions need an explicit check.
        if event.interactionType == 2, !(await isInteractionAllowed(event: event, context: context)) {
            do {
                try await service.respondToInteraction(
                    interactionID: event.interactionID,
                    interactionToken: event.interactionToken,
                    payload: [
                        "type": 4,
                        "data": [
                            "content": "This bot can only be used by members of a server it's installed in.",
                            "flags": 64 // EPHEMERAL
                        ]
                    ]
                )
            } catch {
                logs.append("⚠️ Failed to reject unauthorized interaction: \(error.localizedDescription)")
            }
            logs.append("🚫 Rejected slash command from non-member user \(context.username)")
            return
        }

        switch event.interactionType {
        case 2:
            if event.data["type"] == .int(3), event.commandName == HighlighterQuote.command {
                await handleHighlighterQuote(event)
                return
            }
            let slashName = (event.commandName ?? "").lowercased()
            if slashName == "music" {
                await handleInteractiveMusicSlash(event: event, context: context)
                return
            }
            if slashName == "playlist" {
                await handlePlaylistImportSlash(event: event, context: context)
                return
            }
            // `/miner action:games` opens a modal, which must be the initial interaction
            // response — so it cannot go through the deferred-ACK path below.
            if slashName == "miner",
               (slashOptionString(named: "action", in: event.data) ?? "").lowercased() == "games" {
                await handleSwiftMinerEditGamesButton(event: event, context: context)
                return
            }
            // Lookup commands answer with the card (and its buttons) directly.
            if !builtInSlashCommandNames().contains(slashName),
               let resolvedWiki = resolveWikiCommand(named: slashName) {
                await handleWikiSlash(event: event, context: context, resolved: resolvedWiki)
                return
            }
            if settings.commandsEnabled, settings.slashCommandsEnabled,
               automationSlashCommandNames().contains(slashName) {
                await handleAutomationSlash(event: event, name: slashName)
                return
            }

            do {
                // Personal recaps are only shown to the member who asked.
                let ackPayload: [String: Any] = slashName == "replay" ? ["type": 5, "data": ["flags": 64]] : ["type": 5]
                try await service.respondToInteraction(
                    interactionID: event.interactionID,
                    interactionToken: event.interactionToken,
                    payload: ackPayload
                )
            } catch {
                logs.append("❌ Failed ACK for slash command: \(error.localizedDescription)")
                return
            }

            let response: SlashResponsePayload
            if settings.commandsEnabled && settings.slashCommandsEnabled {
                response = await executeSlashCommand(
                    command: slashName,
                    data: event.data,
                    context: context
                )
            } else {
                response = (
                    content: nil,
                    embeds: [[
                        "title": "Slash Commands Disabled",
                        "description": "Slash commands are turned off in SwiftBot settings.",
                        "color": 15_790_767
                    ]]
                )
            }
            stats.commandsRun += 1
            let slashCommandForLog = formatSlashCommandForLog(name: event.commandName ?? "unknown", data: event.data)
            let slashOk = response.embeds != nil || (response.content?.isEmpty == false)
            let slashExecutionDetails = await commandExecutionDetails(for: slashName)
            addCommandLogEntry(CommandLogEntry(
                time: Date(),
                user: context.username,
                server: commandServerName(from: context.rawLikeMessage),
                command: slashCommandForLog,
                channel: context.channelId,
                executionRoute: slashExecutionDetails.route,
                executionNode: slashExecutionDetails.node,
                ok: slashOk
            ))

            guard let applicationID = botUserId, !applicationID.isEmpty else { return }
            guard ActionDispatcher.canSend(clusterMode: runtimeClusterMode, action: "editOriginalInteractionResponse", log: { logs.append($0) }) else { return }
            do {
                nonisolated(unsafe) var payload: [String: Any] = [:]
                if let content = response.content {
                    payload["content"] = String(content.prefix(1900))
                }
                if let embeds = response.embeds, !embeds.isEmpty {
                    payload["embeds"] = Array(embeds.prefix(10))
                }
                if payload.isEmpty {
                    payload["content"] = "Done."
                }
                try await service.editOriginalInteractionResponse(
                    applicationID: applicationID,
                    interactionToken: event.interactionToken,
                    payload: payload
                )
            } catch {
                logs.append("❌ Failed editing slash response: \(error.localizedDescription)")
            }

            // The read-aloud thread hangs off the `/announce` reply, so it can
            // only be opened once that reply exists. `textChannelSourceEnabled`
            // is set by `activateAnnouncerConfig` and cleared on teardown, which
            // makes it the honest signal that a session actually came up.
            if slashName == "announce" {
                let action = (slashOptionString(named: "action", in: event.data) ?? "join").lowercased()
                var connectionFailed = false
                if case .failed = voiceConnectionStatus { connectionFailed = true }

                if action != "join" && action != "rejoin" {
                    // `disconnect` and anything unrecognised: nothing to open.
                } else if !settings.voice.textChannelSourceEnabled {
                    noteReadAloudThreadSkipped("the announcer session did not activate (textChannelSourceEnabled is false).")
                } else if connectionFailed {
                    noteReadAloudThreadSkipped("the voice connection reported failure.")
                } else {
                    let activeChannelID = settings.voice.voiceChannelID
                    let channelName = settings.voice.announcerConfigs
                        .first(where: { $0.voiceChannelID == activeChannelID })?.voiceChannelName ?? "voice"
                    await openAnnouncerReadAloudThread(
                        interactionToken: event.interactionToken,
                        channelName: channelName
                    )
                }
            }
        case 3:
            let customID = slashCustomID(in: event.data)
            if customID == SwiftMinerDMEmbedBuilders.linkWarningDismissCustomID ||
                customID == SwiftMinerDMEmbedBuilders.linkWarningDismissTestCustomID {
                await handleSwiftMinerLinkWarningDismissButton(
                    event: event,
                    context: context,
                    isDebug: customID == SwiftMinerDMEmbedBuilders.linkWarningDismissTestCustomID
                )
                return
            }
            if customID == SwiftMinerDMEmbedBuilders.pauseLinkWarningCustomID ||
                customID == SwiftMinerDMEmbedBuilders.pauseLinkWarningTestCustomID {
                await handleSwiftMinerLinkWarningPauseButton(
                    event: event,
                    context: context,
                    isDebug: customID == SwiftMinerDMEmbedBuilders.pauseLinkWarningTestCustomID
                )
                return
            }
            if customID == SwiftMinerDMEmbedBuilders.statusRefreshCustomID {
                await handleSwiftMinerStatusRefreshButton(event: event, context: context)
                return
            }
            if customID == PatchySwiftMinerCampaignRouter.setupMinerCustomID {
                await handleSwiftMinerSetupButton(event: event, context: context)
                return
            }
            if customID == SwiftMinerDMEmbedBuilders.prioritiesCustomID {
                await handleSwiftMinerPrioritiesButton(event: event, context: context)
                return
            }
            if customID == SwiftMinerDMEmbedBuilders.editGamesCustomID {
                await handleSwiftMinerEditGamesButton(event: event, context: context)
                return
            }
            if customID == Self.replayDMOptOutCustomID {
                var userID = ""
                if case let .object(author)? = context.rawLikeMessage["author"], case let .string(id)? = author["id"] { userID = id }
                guard !userID.isEmpty else { return }
                await handleReplayDMOptOutButton(event: event, userID: userID)
                return
            }
            if customID == SwiftMinerDMEmbedBuilders.quietModeCustomID {
                await handleSwiftMinerQuietModeButton(event: event)
                return
            }
            if customID == SwiftMinerDMEmbedBuilders.whyBlockedCustomID {
                await handleSwiftMinerWhyBlockedButton(event: event, context: context)
                return
            }
            if customID.hasPrefix(SwiftMinerDMEmbedBuilders.prioritiseGameCustomIDPrefix) ||
                customID.hasPrefix(SwiftMinerDMEmbedBuilders.prioritiseGameTestCustomIDPrefix) {
                await handleSwiftMinerPrioritiseGameButton(
                    event: event,
                    context: context,
                    customID: customID,
                    isDebug: customID.hasPrefix(SwiftMinerDMEmbedBuilders.prioritiseGameTestCustomIDPrefix)
                )
                return
            }
            if customID.hasPrefix(SwiftMinerDMEmbedBuilders.campaignDismissCustomIDPrefix) ||
                customID.hasPrefix(SwiftMinerDMEmbedBuilders.campaignDismissTestCustomIDPrefix) {
                await handleSwiftMinerCampaignDismissButton(
                    event: event,
                    context: context,
                    customID: customID,
                    isDebug: customID.hasPrefix(SwiftMinerDMEmbedBuilders.campaignDismissTestCustomIDPrefix)
                )
                return
            }
            if customID.hasPrefix("music:") {
                await handleMusicComponentInteraction(event: event, context: context)
                return
            }
            if customID.hasPrefix("wiki:") {
                await handleWikiComponentInteraction(event: event, context: context)
                return
            }
            if customID.hasPrefix("playlist:") {
                await handlePlaylistComponentInteraction(event: event, context: context)
                return
            }
        case 4: // APPLICATION_COMMAND_AUTOCOMPLETE
            await handleWikiAutocomplete(event: event)
        case 5: // MODAL_SUBMIT
            let customID = slashCustomID(in: event.data)
            if customID.hasPrefix(HighlighterQuote.modalPrefix) {
                await handleHighlighterQuote(event)
                return
            }
            if customID == SwiftMinerDMEmbedBuilders.editGamesModalCustomID {
                await handleSwiftMinerEditGamesModalSubmit(event: event, context: context)
                return
            }
        default:
            return
        }
    }

    private func handleInteractiveMusicSlash(event: GatewayInteractionCreateEvent, context: SlashContext) async {
        let usageText = "Usage: `/music query:<text>` or `/music title:<title> artist:<artist>`"
        guard settings.commandsEnabled, settings.slashCommandsEnabled else {
            do {
                try await service.respondToInteraction(
                    interactionID: event.interactionID,
                    interactionToken: event.interactionToken,
                    payload: [
                        "type": 4,
                        "data": [
                            "flags": 64,
                            "content": "Slash commands are disabled. \(usageText)"
                        ]
                    ]
                )
            } catch {
                logs.append("❌ Failed /music disabled response: \(error.localizedDescription)")
            }
            return
        }

        let userID = authorId(from: context.rawLikeMessage) ?? "unknown-user"
        let helpRequested = slashOptionBool(named: "help", in: event.data) ?? false
        let query = slashOptionString(named: "query", in: event.data)
        let title = slashOptionString(named: "title", in: event.data)
        let artist = slashOptionString(named: "artist", in: event.data)

        let effectiveQuery = [query, title, artist]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        let normalizedQuery = effectiveQuery.lowercased()
        if helpRequested || ["help", "-h", "--help"].contains(normalizedQuery) {
            do {
                try await service.respondToInteraction(
                    interactionID: event.interactionID,
                    interactionToken: event.interactionToken,
                    payload: [
                        "type": 4,
                        "data": [
                            "flags": 64,
                            "content": HelpRenderer.detailedMusicGuide(prefix: "/")
                        ]
                    ]
                )
            } catch {
                logs.append("❌ Failed /music help response: \(error.localizedDescription)")
            }
            return
        }

        guard !effectiveQuery.isEmpty else {
            do {
                try await service.respondToInteraction(
                    interactionID: event.interactionID,
                    interactionToken: event.interactionToken,
                    payload: [
                        "type": 4,
                        "data": [
                            "flags": 64,
                            "content": usageText
                        ]
                    ]
                )
            } catch {
                logs.append("❌ Failed /music usage response: \(error.localizedDescription)")
            }
            return
        }

        do {
            try await service.respondToInteraction(
                interactionID: event.interactionID,
                interactionToken: event.interactionToken,
                payload: [
                    "type": 5,
                    "data": ["flags": 64]
                ]
            )
        } catch {
            logs.append("❌ Failed ACK for /music: \(error.localizedDescription)")
            return
        }

        let results = await musicLookupService.searchTracks(query: effectiveQuery, limit: 5)
        stats.commandsRun += 1
        let commandName = event.commandName ?? "music"
        let slashCommandForLog = formatSlashCommandForLog(name: commandName, data: event.data)
        let slashExecutionDetails = await commandExecutionDetails(for: "music")
        addCommandLogEntry(CommandLogEntry(
            time: Date(),
            user: context.username,
            server: commandServerName(from: context.rawLikeMessage),
            command: slashCommandForLog,
            channel: context.channelId,
            executionRoute: slashExecutionDetails.route,
            executionNode: slashExecutionDetails.node,
            ok: !results.isEmpty
        ))

        guard let applicationID = botUserId, !applicationID.isEmpty else { return }
        guard ActionDispatcher.canSend(clusterMode: runtimeClusterMode, action: "editOriginalInteractionResponse", log: { logs.append($0) }) else { return }

        do {
            if results.isEmpty {
                try await service.editOriginalInteractionResponse(
                    applicationID: applicationID,
                    interactionToken: event.interactionToken,
                    payload: [
                        "content": "🎵 No matches for `\(effectiveQuery)`.\nTry refining title and artist.",
                        "embeds": [],
                        "components": []
                    ]
                )
                return
            }

            pruneExpiredMusicSelections()
            let sessionID = UUID().uuidString
            musicInteractionSessionsByID[sessionID] = MusicInteractionSession(
                id: sessionID,
                query: effectiveQuery,
                userID: userID,
                channelID: context.channelId,
                createdAt: Date(),
                results: results
            )

            let components = musicPickerComponents(sessionID: sessionID, results: results)
            let content = "🎵 Matches for `\(effectiveQuery)`\nChoose a track below. Only you can see this."
            let payloadData = try JSONSerialization.data(withJSONObject: [
                "content": String(content.prefix(1900)),
                "embeds": [musicSearchSummaryEmbed(query: effectiveQuery, results: results)],
                "components": components
            ])
            try await service.editOriginalInteractionResponse(
                applicationID: applicationID,
                interactionToken: event.interactionToken,
                payloadData: payloadData
            )
        } catch {
            logs.append("❌ Failed interactive /music response: \(error.localizedDescription)")
        }
    }

    private func handleMusicComponentInteraction(event: GatewayInteractionCreateEvent, context: SlashContext) async {
        let customID = slashCustomID(in: event.data)
        guard customID.hasPrefix("music:") else { return }

        let userID = authorId(from: context.rawLikeMessage) ?? "unknown-user"
        pruneExpiredMusicSelections()

        if customID.hasPrefix("music:pick:") {
            let parts = customID.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3 else { return }
            let sessionID = parts[2]
            guard let session = musicInteractionSessionsByID[sessionID], session.userID == userID else {
                await respondToMusicComponentError(event: event, message: "This picker is no longer valid for you.")
                return
            }

            guard let selectedValue = slashComponentValues(in: event.data).first,
                  let selectedIndex = Int(selectedValue),
                  session.results.indices.contains(selectedIndex) else {
                await respondToMusicComponentError(event: event, message: "Invalid selection.")
                return
            }

            let track = session.results[selectedIndex]
            let trackEmbed = musicTrackEmbed(for: track)
            let components = musicPostComponents(
                sessionID: sessionID,
                selectedIndex: selectedIndex,
                results: session.results
            )
            await updateMusicComponent(
                event: event,
                content: "Preview selected. Click **Post To Channel** to publish it.",
                embed: trackEmbed,
                components: components
            )
            return
        }

        if customID.hasPrefix("music:post:") {
            let parts = customID.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 4 else { return }
            let sessionID = parts[2]
            guard let selectedIndex = Int(parts[3]),
                  let session = musicInteractionSessionsByID[sessionID],
                  session.userID == userID,
                  session.results.indices.contains(selectedIndex) else {
                await respondToMusicComponentError(event: event, message: "This post action is no longer valid.")
                return
            }

            let track = session.results[selectedIndex]
            let payload = musicTrackPayload(for: track)
            let sent = await sendPayload(channelId: session.channelID, payload: payload, action: "sendMessage")
            let statusPrefix = sent ? "✅ Posted to channel." : "❌ Failed to post to channel."
            await updateMusicComponent(
                event: event,
                content: statusPrefix,
                embed: musicTrackEmbed(for: track),
                components: musicPostComponents(sessionID: sessionID, selectedIndex: selectedIndex, results: session.results)
            )
        }
    }

    private func respondToMusicComponentError(event: GatewayInteractionCreateEvent, message: String) async {
        do {
            try await service.respondToInteraction(
                interactionID: event.interactionID,
                interactionToken: event.interactionToken,
                payload: [
                    "type": 4,
                    "data": [
                        "flags": 64,
                        "content": message
                    ]
                ]
            )
        } catch {
            logs.append("❌ Failed music component error response: \(error.localizedDescription)")
        }
    }

    private func updateMusicComponent(
        event: GatewayInteractionCreateEvent,
        content: String,
        embed: [String: Any]? = nil,
        components: [[String: Any]]
    ) async {
        do {
            var data: [String: Any] = [
                "content": String(content.prefix(1900)),
                "components": components
            ]
            if let embed {
                data["embeds"] = [embed]
            } else {
                data["embeds"] = []
            }
            let payloadData = try JSONSerialization.data(withJSONObject: [
                "type": 7,
                "data": data
            ])
            try await service.respondToInteraction(
                interactionID: event.interactionID,
                interactionToken: event.interactionToken,
                payloadData: payloadData
            )
        } catch {
            logs.append("❌ Failed music component update: \(error.localizedDescription)")
        }
    }

    private func musicPickerComponents(sessionID: String, results: [MusicSearchResult]) -> [[String: Any]] {
        let options: [[String: Any]] = results.enumerated().map { index, track in
            [
                "label": String("\(index + 1). \(track.title)".prefix(100)),
                "description": String(track.artist.prefix(100)),
                "value": "\(index)"
            ]
        }

        return [[
            "type": 1,
            "components": [[
                "type": 3,
                "custom_id": "music:pick:\(sessionID)",
                "placeholder": "Pick a song match",
                "min_values": 1,
                "max_values": 1,
                "options": options
            ]]
        ]]
    }

    private func musicPostComponents(sessionID: String, selectedIndex: Int, results: [MusicSearchResult]) -> [[String: Any]] {
        let picker = musicPickerComponents(sessionID: sessionID, results: results)
        let postButtonRow: [String: Any] = [
            "type": 1,
            "components": [[
                "type": 2,
                "style": 1,
                "custom_id": "music:post:\(sessionID):\(selectedIndex)",
                "label": "Post To Channel"
            ]]
        ]
        return musicTrackLinkComponents(for: results[selectedIndex]) + [postButtonRow] + picker
    }

    private func musicSearchSummaryEmbed(query: String, results: [MusicSearchResult]) -> [String: Any] {
        let lines = results.enumerated().map { index, track in
            "\(index + 1). **\(track.title)** — \(track.artist)"
        }.joined(separator: "\n")
        return [
            "title": "Music Search",
            "description": "Query: `\(query)`\n\n\(lines)",
            "color": 5_793_266
        ]
    }

    private func handlePlaylistImportSlash(event: GatewayInteractionCreateEvent, context: SlashContext) async {
        guard settings.commandsEnabled, settings.slashCommandsEnabled else {
            await respondEphemeralText(
                interactionID: event.interactionID,
                interactionToken: event.interactionToken,
                text: "Slash commands are disabled in settings."
            )
            return
        }

        let urlText = slashOptionString(named: "url", in: event.data)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let threadName = slashOptionString(named: "name", in: event.data)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = max(1, min(100, slashOptionInt(named: "limit", in: event.data) ?? 25))

        guard let playlistURL = URL(string: urlText), !urlText.isEmpty else {
            await respondEphemeralText(
                interactionID: event.interactionID,
                interactionToken: event.interactionToken,
                text: "Usage: `/playlist url:<playlist-url> [name:<thread-name>] [limit:<n>]`"
            )
            return
        }

        let host = playlistURL.host?.lowercased() ?? ""
        let path = playlistURL.path.lowercased()
        if host.contains("open.spotify.com"), !path.contains("/playlist/") {
            await respondEphemeralText(
                interactionID: event.interactionID,
                interactionToken: event.interactionToken,
                text: "That looks like a Spotify search/browse URL, not a playlist URL.\nUse a link like `https://open.spotify.com/playlist/<id>`."
            )
            return
        }

        do {
            try await service.respondToInteraction(
                interactionID: event.interactionID,
                interactionToken: event.interactionToken,
                payload: [
                    "type": 5,
                    "data": ["flags": 64]
                ]
            )
        } catch {
            logs.append("❌ Failed ACK for /playlist: \(error.localizedDescription)")
            return
        }

        let importResult: PlaylistImportResult
        if settings.clusterMode == .leader, settings.clusterWorkerOffloadEnabled {
            if let remoteResult = await cluster.importPlaylist(from: playlistURL, limit: limit) {
                importResult = remoteResult
            } else {
                importResult = await playlistImportService.importPlaylist(from: playlistURL, limit: limit)
            }
        } else {
            importResult = await playlistImportService.importPlaylist(from: playlistURL, limit: limit)
        }
        let tracks = importResult.tracks
        guard let applicationID = botUserId, !applicationID.isEmpty else { return }

        if tracks.isEmpty {
            do {
                try await service.editOriginalInteractionResponse(
                    applicationID: applicationID,
                    interactionToken: event.interactionToken,
                    payload: [
                        "content": "❌ I couldn't parse track entries from that playlist URL.\nSupported best-effort sources: Spotify, Apple Music, YouTube playlists.",
                        "embeds": [],
                        "components": []
                    ]
                )
            } catch {
                logs.append("❌ Failed /playlist empty response: \(error.localizedDescription)")
            }
            return
        }

        let sourceHost = playlistURL.host ?? "playlist"
        let anchorMessage = """
        🎶 Playlist import requested by @\(context.username)
        Source: <\(playlistURL.absoluteString)>
        Tracks detected: \(tracks.count)
        """

        guard let anchorMessageID = await sendMessageReturningID(channelId: context.channelId, content: anchorMessage) else {
            do {
                try await service.editOriginalInteractionResponse(
                    applicationID: applicationID,
                    interactionToken: event.interactionToken,
                    payload: [
                        "content": "❌ Failed to post the playlist anchor message in this channel."
                    ]
                )
            } catch {
                logs.append("❌ Failed /playlist anchor error response: \(error.localizedDescription)")
            }
            return
        }

        let desiredThreadName = {
            let parsedTitle = importResult.playlistTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let fallback = parsedTitle.isEmpty ? "Playlist • \(sourceHost)" : "Playlist • \(parsedTitle)"
            let proposed = (threadName?.isEmpty == false ? threadName! : fallback)
            return String(proposed.prefix(90))
        }()

        guard let threadID = await createThreadFromMessageReturningID(
            channelId: context.channelId,
            messageId: anchorMessageID,
            name: desiredThreadName
        ) else {
            do {
                try await service.editOriginalInteractionResponse(
                    applicationID: applicationID,
                    interactionToken: event.interactionToken,
                    payload: [
                        "content": "❌ Failed creating playlist thread. Check bot permissions for thread creation."
                    ]
                )
            } catch {
                logs.append("❌ Failed /playlist thread error response: \(error.localizedDescription)")
            }
            return
        }

        var posted = 0
        let isYouTubeSource = sourceHost.lowercased().contains("youtube")
        for seed in tracks {
            let query = [seed.title, seed.artist].compactMap { $0 }.joined(separator: " ")
            var candidates = await musicLookupService.searchTracks(query: query, limit: 5)
            if candidates.isEmpty {
                candidates = [
                    MusicSearchResult(
                        title: seed.title,
                        artist: seed.artist ?? "Unknown Artist",
                        album: nil,
                        artworkURL: nil,
                        appleMusicURL: nil,
                        spotifyURL: nil,
                        youtubeMusicURL: nil,
                        youtubeURL: nil
                    )
                ]
            }
            candidates = rankPlaylistCandidates(candidates, sourceTitle: seed.title, sourceArtist: seed.artist)

            let lowConfidenceMatch = {
                guard let best = candidates.first else { return true }
                let score = playlistMatchScore(
                    sourceTitle: seed.title,
                    sourceArtist: seed.artist,
                    candidate: best
                )
                return score < 0.55
            }()

            if lowConfidenceMatch {
                let sourceArtist = seed.artist?.trimmingCharacters(in: .whitespacesAndNewlines)
                let sourceFallback = MusicSearchResult(
                    title: seed.title,
                    artist: (sourceArtist?.isEmpty == false ? sourceArtist! : "Unknown Artist"),
                    album: nil,
                    artworkURL: nil,
                    appleMusicURL: nil,
                    spotifyURL: nil,
                    youtubeMusicURL: nil,
                    youtubeURL: nil
                )
                let duplicateExists = candidates.contains(where: {
                    normalizeForMusicMatch($0.title) == normalizeForMusicMatch(sourceFallback.title) &&
                    normalizeForMusicMatch($0.artist) == normalizeForMusicMatch(sourceFallback.artist)
                })
                if !duplicateExists {
                    candidates.insert(sourceFallback, at: 0)
                }
            }

            let key = UUID().uuidString
            let tempState = PlaylistTrackCardState(
                key: key,
                threadID: threadID,
                messageID: "",
                sourceTitle: seed.title,
                sourceArtist: seed.artist,
                candidates: candidates,
                selectedIndex: 0,
                useSourceQueryForApple: false,
                useSourceQueryForSpotify: false,
                useSourceQueryForYouTubeMusic: isYouTubeSource && lowConfidenceMatch
            )
            let payload = playlistTrackMessagePayload(state: tempState)
            if let messageID = await sendPayloadReturningMessageID(
                channelId: threadID,
                payload: payload,
                action: "sendMessage"
            ) {
                var finalized = tempState
                finalized.messageID = messageID
                playlistTrackCardsByKey[key] = finalized
                posted += 1
            }
        }

        do {
            try await service.editOriginalInteractionResponse(
                applicationID: applicationID,
                interactionToken: event.interactionToken,
                payload: [
                    "content": "✅ Imported \(posted)/\(tracks.count) tracks into thread <#\(threadID)>."
                ]
            )
        } catch {
            logs.append("❌ Failed /playlist success response: \(error.localizedDescription)")
        }
    }

    private func handlePlaylistComponentInteraction(event: GatewayInteractionCreateEvent, context: SlashContext) async {
        let customID = slashCustomID(in: event.data)
        let parts = customID.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3 else { return }
        let action = parts[1]

        func ackDeferredUpdate() async {
            do {
                try await service.respondToInteraction(
                    interactionID: event.interactionID,
                    interactionToken: event.interactionToken,
                    payload: ["type": 6]
                )
            } catch {
                logs.append("❌ Failed playlist component ACK: \(error.localizedDescription)")
            }
        }

        if action == "next", parts.count >= 3 {
            let key = parts[2]
            guard var state = playlistTrackCardsByKey[key], !state.candidates.isEmpty else { return }
            state.selectedIndex = (state.selectedIndex + 1) % state.candidates.count
            playlistTrackCardsByKey[key] = state
            await ackDeferredUpdate()
            _ = await editMessagePayload(
                channelId: state.threadID,
                messageId: state.messageID,
                payload: playlistTrackMessagePayload(state: state)
            )
            return
        }

        if action == "toggle", parts.count >= 4 {
            let service = parts[2]
            let key = parts[3]
            guard var state = playlistTrackCardsByKey[key] else { return }
            switch service {
            case "apple":
                state.useSourceQueryForApple.toggle()
            case "spotify":
                state.useSourceQueryForSpotify.toggle()
            case "ytm":
                state.useSourceQueryForYouTubeMusic.toggle()
            default:
                return
            }
            playlistTrackCardsByKey[key] = state
            await ackDeferredUpdate()
            _ = await editMessagePayload(
                channelId: state.threadID,
                messageId: state.messageID,
                payload: playlistTrackMessagePayload(state: state)
            )
            return
        }

        _ = context
    }

    private func playlistTrackMessagePayload(state: PlaylistTrackCardState) -> [String: Any] {
        let selected = state.candidates[min(max(0, state.selectedIndex), max(0, state.candidates.count - 1))]
        let sourceQuery = [state.sourceTitle, state.sourceArtist].compactMap { $0 }.joined(separator: " ")
        let selectedQuery = "\(selected.title) \(selected.artist)"

        let apple = state.useSourceQueryForApple
            ? buildITunesSearchURL(query: sourceQuery)
            : (selected.appleMusicURL?.absoluteString ?? buildITunesSearchURL(query: selectedQuery))
        let spotify = state.useSourceQueryForSpotify
            ? buildSpotifySearchURL(query: sourceQuery)
            : (selected.spotifyURL?.absoluteString ?? buildSpotifySearchURL(query: selectedQuery))
        let ytm = state.useSourceQueryForYouTubeMusic
            ? buildYouTubeMusicSearchURL(query: sourceQuery)
            : (selected.youtubeMusicURL?.absoluteString ?? buildYouTubeMusicSearchURL(query: selectedQuery))
        let yt = selected.youtubeURL?.absoluteString ?? buildYouTubeSearchURL(query: selectedQuery)

        var embed: [String: Any] = [
            "title": "\(selected.title) — \(selected.artist)",
            "description": """
            [Apple Music](\(apple))
            [Spotify](\(spotify))
            [YouTube Music](\(ytm))
            [YouTube](\(yt))
            """,
            "color": 5_793_266,
            "footer": ["text": "Match \(state.selectedIndex + 1)/\(max(1, state.candidates.count)) • Source: \(sourceQuery)"]
        ]
        if let art = selected.artworkURL?.absoluteString, !art.isEmpty {
            embed["thumbnail"] = ["url": art]
        }

        let components: [[String: Any]] = [
            [
                "type": 1,
                "components": [[
                    "type": 2,
                    "style": 1,
                    "custom_id": "playlist:next:\(state.key)",
                    "label": "Next Match"
                ]]
            ],
            [
                "type": 1,
                "components": [
                    [
                        "type": 2,
                        "style": state.useSourceQueryForApple ? 3 : 2,
                        "custom_id": "playlist:toggle:apple:\(state.key)",
                        "label": state.useSourceQueryForApple ? "Apple: Source Query" : "Apple: Matched"
                    ],
                    [
                        "type": 2,
                        "style": state.useSourceQueryForSpotify ? 3 : 2,
                        "custom_id": "playlist:toggle:spotify:\(state.key)",
                        "label": state.useSourceQueryForSpotify ? "Spotify: Source Query" : "Spotify: Matched"
                    ],
                    [
                        "type": 2,
                        "style": state.useSourceQueryForYouTubeMusic ? 3 : 2,
                        "custom_id": "playlist:toggle:ytm:\(state.key)",
                        "label": state.useSourceQueryForYouTubeMusic ? "YTM: Source Query" : "YTM: Matched"
                    ]
                ]
            ]
        ]
        return [
            "content": "🎵 Playlist Track",
            "embeds": [embed],
            "components": components
        ]
    }

    private func rankPlaylistCandidates(
        _ candidates: [MusicSearchResult],
        sourceTitle: String,
        sourceArtist: String?
    ) -> [MusicSearchResult] {
        candidates.sorted { lhs, rhs in
            let left = playlistMatchScore(sourceTitle: sourceTitle, sourceArtist: sourceArtist, candidate: lhs)
            let right = playlistMatchScore(sourceTitle: sourceTitle, sourceArtist: sourceArtist, candidate: rhs)
            if left == right {
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            return left > right
        }
    }

    private func playlistMatchScore(
        sourceTitle: String,
        sourceArtist: String?,
        candidate: MusicSearchResult
    ) -> Double {
        let sourceTitleNorm = normalizeForMusicMatch(sourceTitle)
        let candidateTitleNorm = normalizeForMusicMatch(candidate.title)
        let sourceArtistNorm = normalizeForMusicMatch(sourceArtist ?? "")
        let candidateArtistNorm = normalizeForMusicMatch(candidate.artist)

        let titleSimilarity = tokenOverlapScore(sourceTitleNorm, candidateTitleNorm)
        let artistSimilarity = sourceArtistNorm.isEmpty ? 0.0 : tokenOverlapScore(sourceArtistNorm, candidateArtistNorm)
        let exactTitleBoost = sourceTitleNorm == candidateTitleNorm ? 0.35 : 0.0
        let containsBoost = (sourceTitleNorm.contains(candidateTitleNorm) || candidateTitleNorm.contains(sourceTitleNorm)) ? 0.15 : 0.0

        return (titleSimilarity * 0.75) + (artistSimilarity * 0.25) + exactTitleBoost + containsBoost
    }

    private func normalizeForMusicMatch(_ text: String) -> String {
        let lowered = text.lowercased()
        let cleaned = lowered.replacingOccurrences(
            of: #"[^a-z0-9\s]"#,
            with: " ",
            options: .regularExpression
        )
        return cleaned
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func tokenOverlapScore(_ a: String, _ b: String) -> Double {
        let left = Set(a.split(separator: " ").map(String.init).filter { !$0.isEmpty })
        let right = Set(b.split(separator: " ").map(String.init).filter { !$0.isEmpty })
        guard !left.isEmpty, !right.isEmpty else { return 0.0 }

        let intersection = left.intersection(right).count
        let denom = max(left.count, right.count)
        guard denom > 0 else { return 0.0 }
        return Double(intersection) / Double(denom)
    }

    private func respondEphemeralText(interactionID: String, interactionToken: String, text: String) async {
        do {
            try await service.respondToInteraction(
                interactionID: interactionID,
                interactionToken: interactionToken,
                payload: [
                    "type": 4,
                    "data": [
                        "flags": 64,
                        "content": text
                    ]
                ]
            )
        } catch {
            logs.append("❌ Failed ephemeral response: \(error.localizedDescription)")
        }
    }

    func formatSlashCommandForLog(name: String, data: [String: DiscordJSON]) -> String {
        guard case let .array(options)? = data["options"], !options.isEmpty else {
            return "/\(name)"
        }
        let rendered: [String] = options.compactMap { option in
            guard case let .object(map) = option,
                  case let .string(optionName)? = map["name"] else { return nil }
            switch map["value"] {
            case let .string(value)?:
                return "\(optionName):\(value)"
            case let .int(value)?:
                return "\(optionName):\(value)"
            case let .double(value)?:
                return "\(optionName):\(value)"
            case let .bool(value)?:
                return "\(optionName):\(value)"
            default:
                return optionName
            }
        }
        if rendered.isEmpty { return "/\(name)" }
        return "/\(name) " + rendered.joined(separator: " ")
    }

    func slashOptionString(named name: String, in data: [String: DiscordJSON]) -> String? {
        guard case let .array(options)? = data["options"] else { return nil }
        for option in options {
            guard case let .object(map) = option,
                  case let .string(optionName)? = map["name"],
                  optionName == name else { continue }
            if case let .string(value)? = map["value"] {
                return value
            }
        }
        return nil
    }

    private func slashOptionInt(named name: String, in data: [String: DiscordJSON]) -> Int? {
        guard case let .array(options)? = data["options"] else { return nil }
        for option in options {
            guard case let .object(map) = option,
                  case let .string(optionName)? = map["name"],
                  optionName == name else { continue }
            if case let .int(value)? = map["value"] {
                return value
            }
            if case let .string(value)? = map["value"], let parsed = Int(value) {
                return parsed
            }
        }
        return nil
    }

    private func slashOptionBool(named name: String, in data: [String: DiscordJSON]) -> Bool? {
        guard case let .array(options)? = data["options"] else { return nil }
        for option in options {
            guard case let .object(map) = option,
                  case let .string(optionName)? = map["name"],
                  optionName == name else { continue }
            if case let .bool(value)? = map["value"] {
                return value
            }
            if case let .string(value)? = map["value"] {
                return ["true", "1", "yes", "y", "on"].contains(value.lowercased())
            }
        }
        return nil
    }

    func slashCustomID(in data: [String: DiscordJSON]) -> String {
        if case let .string(value)? = data["custom_id"] {
            return value
        }
        return ""
    }

    func slashComponentValues(in data: [String: DiscordJSON]) -> [String] {
        guard case let .array(values)? = data["values"] else { return [] }
        return values.compactMap { item in
            if case let .string(value) = item {
                return value
            }
            return nil
        }
    }

    func registerSlashCommandsIfNeeded() async {
        guard let appID = botUserId, !appID.isEmpty else { return }
        let token = settings.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        guard ActionDispatcher.canSend(clusterMode: runtimeClusterMode, action: "registerSlashCommands", log: { logs.append($0) }) else { return }

        let slashEnabled = settings.commandsEnabled && settings.slashCommandsEnabled
        if lastSlashCommandsEnabledState != slashEnabled {
            lastSlashRegistrationAt = nil
            lastSlashGuildRegistrationAt.removeAll()
            clearedGlobalSlashCommands = false
            lastSlashCommandsEnabledState = slashEnabled
        }
        let allCommands = buildSlashCommandDefinitions()
        registeredAutomationSlashCommandNames = automationSlashCommandNames()
        let wikiSources = orderedEnabledWikiSources()
        Task { await wikiLookupService.warmUp(sources: wikiSources) }
        // Commands that should also work in user DMs with the bot. Registered globally with
        // `contexts: [0, 1]` (GUILD + BOT_DM) instead of per-guild.
        let dmEnabledCommandNames: Set<String> = ["miner"]
        nonisolated(unsafe) let dmEnabledCommands: [[String: Any]] = allCommands
            .filter { ($0["name"] as? String).map { dmEnabledCommandNames.contains($0) } ?? false }
            .map { cmd in
                var enriched = cmd
                enriched["contexts"] = [0, 1] // GUILD, BOT_DM
                return enriched
            }
        nonisolated(unsafe) let guildOnlyCommands = allCommands
            .filter { !(($0["name"] as? String).map { dmEnabledCommandNames.contains($0) } ?? false) }

        let now = Date()
        let guildIds = connectedServers.keys.sorted()

        // Push DM-enabled commands globally (also propagates to every guild the bot is in,
        // so we exclude them from guild registration to avoid duplicates).
        if lastSlashRegistrationAt == nil || now.timeIntervalSince(lastSlashRegistrationAt!) >= 300 {
            do {
                try await service.registerGlobalApplicationCommands(
                    applicationID: appID,
                    commands: dmEnabledCommands,
                    token: token
                )
                clearedGlobalSlashCommands = true
                lastSlashRegistrationAt = now
                if slashEnabled, !dmEnabledCommands.isEmpty {
                    logs.append("✅ Registered \(dmEnabledCommands.count) DM-enabled slash command(s) globally")
                } else if !slashEnabled {
                    logs.append("✅ Cleared global slash commands")
                }
            } catch {
                logs.append("⚠️ Global slash command registration failed: \(error.localizedDescription)")
            }
        }

        var guildRegisteredCount = 0
        for guildId in guildIds {
            if let last = lastSlashGuildRegistrationAt[guildId], now.timeIntervalSince(last) < 300 {
                continue
            }
            do {
                nonisolated(unsafe) let guildCommands = guildOnlyCommands
                    + highlighter.settings.command(for: guildId, commandsEnabled: slashEnabled)
                try await service.registerGuildApplicationCommands(
                    applicationID: appID,
                    guildID: guildId,
                    commands: guildCommands,
                    token: token
                )
                lastSlashGuildRegistrationAt[guildId] = now
                guildRegisteredCount += 1
            } catch {
                logs.append("⚠️ Guild slash command registration failed (\(guildId)): \(error.localizedDescription)")
            }
        }
        if guildRegisteredCount > 0 {
            if slashEnabled {
                logs.append("✅ Slash commands registered for \(guildRegisteredCount) guild(s)")
            } else {
                logs.append("✅ Slash commands disabled and cleared for \(guildRegisteredCount) guild(s)")
            }
        }
    }

    typealias SlashContext = CommandProcessor.SlashContext
    typealias SlashResponsePayload = CommandProcessor.SlashResponsePayload

    /// Returns `true` if the interaction's user is allowed to use this bot.
    /// Guild interactions are trusted (Discord enforces guild membership). DM interactions
    /// must come from a user who is a member of at least one connected guild — verified
    /// against the cache, with a REST fallback that populates the cache on hit.
    private func isInteractionAllowed(event: GatewayInteractionCreateEvent, context: SlashContext) async -> Bool {
        // Guild-context interactions: Discord guarantees the user is a guild member.
        if guildId(from: event.rawMap) != nil {
            return true
        }

        // Pull the invoking user ID from the DM-style payload.
        var userId: String?
        if case let .object(user)? = event.rawMap["user"], case let .string(id)? = user["id"] {
            userId = id
        }
        guard let userId, !userId.isEmpty else { return false }

        // Fast path: cache says they're a known guild member.
        if await discordCache.isGuildMember(id: userId) {
            return true
        }

        // Cache miss: verify against each connected guild via REST. Cache the result on hit.
        let token = settings.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return false }
        let guildIds = connectedServers.keys
        for guildId in guildIds {
            if await guildRESTClient.fetchGuildMemberRoleIDs(guildID: guildId, userID: userId, token: token) != nil {
                await discordCache.markGuildMember(id: userId)
                return true
            }
        }
        return false
    }

    func interactionContext(from map: [String: DiscordJSON]) -> SlashContext {
        let channelId: String = {
            if case let .string(id)? = map["channel_id"] { return id }
            return ""
        }()

        var username = "User"
        var userId = "unknown-user"
        if case let .object(member)? = map["member"],
           case let .object(user)? = member["user"] {
            if case let .string(id)? = user["id"] { userId = id }
            if case let .string(name)? = user["username"] { username = name }
        } else if case let .object(user)? = map["user"] {
            if case let .string(id)? = user["id"] { userId = id }
            if case let .string(name)? = user["username"] { username = name }
        }

        var rawLike: [String: DiscordJSON] = [
            "channel_id": .string(channelId),
            "author": .object(["id": .string(userId), "username": .string(username)])
        ]
        if let guildId = guildId(from: map) {
            rawLike["guild_id"] = .string(guildId)
        }
        if case let .object(member)? = map["member"] {
            rawLike["member"] = .object(member)
        }

        return .init(channelId: channelId, username: username, rawLikeMessage: rawLike)
    }

    func executeSlashCommand(
        command: String,
        data: [String: DiscordJSON],
        context: SlashContext
    ) async -> SlashResponsePayload {
        await commandProcessor.executeSlashCommand(command: command, data: data, context: context)
    }

    func handleVoiceStateUpdate(_ event: GatewayVoiceStateUpdateEvent) async {
        // Voice playback pipeline: capture our own session_id so we can build
        // a VoiceServerInfo once VOICE_SERVER_UPDATE also arrives.
        await observeSelfVoiceStateUpdate(event)

        let allowPrimarySideEffects = shouldProcessPrimaryGatewayActions
        let map = event.rawMap
        let userId = event.userID
        let guildId = event.guildID

        let now = Date()
        if let avatarHash = avatarHashFromVoicePayload(map), !avatarHash.isEmpty {
            userAvatarHashById[userId] = avatarHash
        }
        let memberKey = "\(guildId)-\(userId)"
        if let guildAvatarHash = guildAvatarHashFromVoicePayload(map), !guildAvatarHash.isEmpty {
            guildAvatarHashByMemberKey[memberKey] = guildAvatarHash
        }
        let displayName = await voiceDisplayName(from: map, userId: userId)

        lastVoiceStateAt = now

        let channelId = event.channelID
        let channelName = channelId.map { channelDisplayName(guildId: guildId, channelId: $0) } ?? ""
        let transition = await voicePresenceStore.applyVoiceStateUpdate(
            guildID: guildId,
            userID: userId,
            displayName: displayName,
            channelID: channelId,
            channelName: channelName,
            now: now
        )
        activeVoice = await voicePresenceStore.snapshot()

        // Go Live detection runs independently of the channel transition: a
        // member starting/stopping a stream keeps the same channel, so the
        // transition is usually `.unchanged`.
        if allowPrimarySideEffects {
            await detectStreamTransition(map: map, guildId: guildId, userId: userId, channelId: channelId)
        }

        switch transition {
        case .ignored:
            break
        case .unchanged:
            return
        case .joined(let next):
            stats.voiceJoins += 1
            lastVoiceStateSummary = "JOIN \(displayName) -> \(next.channelName)"
            addEvent(ActivityEvent(timestamp: now, kind: .voiceJoin, message: "🟢 @\(displayName) joined \(next.channelName)"))
            addVoiceLogEntry(VoiceEventLogEntry(time: now, description: "JOIN \(displayName) \(next.channelName)"))
            await voiceSessionStore.recordJoin(userId: userId, username: displayName, guildId: guildId, channelId: next.channelId, channelName: next.channelName, at: now)

            if allowPrimarySideEffects,
               shouldNotifyVoiceEvent(guildId: guildId, channelId: next.channelId, userId: userId) {
                let message = renderNotificationTemplate(
                    settings.guildSettings[guildId]?.joinNotificationTemplate ?? GuildSettings().joinNotificationTemplate,
                    username: displayName,
                    guildId: guildId,
                    channelId: next.channelId,
                    fromChannelId: nil,
                    toChannelId: next.channelId
                )
                _ = await sendVoiceNotification(guildId: guildId, message: message, event: .join,
                    displayName: displayName, channelName: next.channelName)
            }
            if allowPrimarySideEffects {
                await eventBus.publish(VoiceJoined(guildId: guildId, userId: userId, username: displayName, channelId: next.channelId))
                await handleAnnouncerPresenceChange(channelId: next.channelId, guildId: guildId)
                await announceMemberVoiceJoin(
                    userID: userId,
                    displayName: displayName,
                    channelID: next.channelId,
                    guildID: guildId
                )
                await handleAutoJoin(
                    channelId: next.channelId,
                    guildId: guildId,
                    triggeringUserId: userId,
                    triggeringDisplayName: displayName
                )
            }
        case .moved(let previous, let next, let startedAt):
            let elapsed = formatDuration(from: startedAt, to: now)
            stats.voiceLeaves += 1
            lastVoiceStateSummary = "MOVE \(displayName): \(previous.channelName) -> \(next.channelName)"
            addEvent(ActivityEvent(timestamp: now, kind: .voiceMove, message: "🔀 @\(displayName) moved from \(previous.channelName) — Time in chat: \(elapsed) → \(next.channelName)"))
            addVoiceLogEntry(VoiceEventLogEntry(time: now, description: "MOVE \(displayName) \(previous.channelName) -> \(next.channelName)"))
            await voiceSessionStore.recordChannelSwitch(userId: userId, username: displayName, guildId: guildId, newChannelId: next.channelId, newChannelName: next.channelName, at: now)

            if allowPrimarySideEffects,
               shouldNotifyVoiceEvent(guildId: guildId, channelId: previous.channelId, userId: userId) || shouldNotifyVoiceEvent(guildId: guildId, channelId: next.channelId, userId: userId) {
                let message = renderNotificationTemplate(
                    settings.guildSettings[guildId]?.moveNotificationTemplate ?? GuildSettings().moveNotificationTemplate,
                    username: displayName,
                    guildId: guildId,
                    channelId: next.channelId,
                    fromChannelId: previous.channelId,
                    toChannelId: next.channelId
                )
                _ = await sendVoiceNotification(guildId: guildId, message: message, event: .move,
                    displayName: displayName, channelName: next.channelName,
                    fromChannelName: previous.channelName)
            }
            if allowPrimarySideEffects {
                // A move empties the old channel just as a disconnect does.
                // Without this, the last member hopping to another channel left
                // the bot parked in an empty one indefinitely.
                await announceMemberVoiceDeparture(
                    userID: userId,
                    displayName: previous.username,
                    channelID: previous.channelId,
                    guildID: guildId
                )
                await announceMemberVoiceJoin(
                    userID: userId,
                    displayName: next.username,
                    channelID: next.channelId,
                    guildID: guildId
                )
                await handleUntilEmptyCheck(leftChannelId: previous.channelId, guildId: guildId)
                await handleAnnouncerPresenceChange(channelId: next.channelId, guildId: guildId)
            }
        case .left(let previous, let startedAt):
            let elapsed = formatDuration(from: startedAt, to: now)
            stats.voiceLeaves += 1
            lastVoiceStateSummary = "LEAVE \(previous.username) <- \(previous.channelName)"
            addEvent(ActivityEvent(timestamp: now, kind: .voiceLeave, message: "🔴 @\(previous.username) left \(previous.channelName) — Time in chat: \(elapsed)"))
            addVoiceLogEntry(VoiceEventLogEntry(time: now, description: "LEAVE \(previous.username) \(previous.channelName) duration=\(elapsed)"))
            await voiceSessionStore.recordLeave(userId: userId, guildId: guildId, at: now)

            if allowPrimarySideEffects,
               shouldNotifyVoiceEvent(guildId: guildId, channelId: previous.channelId, userId: userId) {
                let message = renderNotificationTemplate(
                    settings.guildSettings[guildId]?.leaveNotificationTemplate ?? GuildSettings().leaveNotificationTemplate,
                    username: displayName,
                    guildId: guildId,
                    channelId: previous.channelId,
                    fromChannelId: previous.channelId,
                    toChannelId: nil
                )
                _ = await sendVoiceNotification(guildId: guildId, message: message, event: .leave,
                    displayName: previous.username, channelName: previous.channelName, duration: elapsed)
            }
            let elapsedSec = Int(now.timeIntervalSince(startedAt))
            if allowPrimarySideEffects {
                await eventBus.publish(VoiceLeft(guildId: guildId, userId: userId, username: displayName, channelId: previous.channelId, durationSeconds: elapsedSec))
                await announceMemberVoiceDeparture(
                    userID: userId,
                    displayName: previous.username,
                    channelID: previous.channelId,
                    guildID: guildId
                )
                await handleUntilEmptyCheck(leftChannelId: previous.channelId, guildId: guildId)
            }
        }
    }

    enum VoiceNotifyEvent {
        case join
        case leave
        case move
    }

    func voiceDisplayName(from map: [String: DiscordJSON], userId: String) async -> String {
        if case let .object(member)? = map["member"] {
            if case let .object(memberUser)? = member["user"], memberUser["bot"] == .bool(true) {
                await discordCache.markBot(id: userId)
            }
            if case let .string(nick)? = member["nick"], !nick.isEmpty {
                let username: String?
                if case let .object(user)? = member["user"],
                   case let .string(value)? = user["username"] {
                    username = value
                } else {
                    username = nil
                }
                await discordCache.upsertUser(id: userId, preferredName: nick, username: username)
                return nick
            }

            if case let .object(user)? = member["user"] {
                let username: String?
                if case let .string(value)? = user["username"] {
                    username = value
                } else {
                    username = nil
                }
                if case let .string(globalName)? = user["global_name"], !globalName.isEmpty {
                    await discordCache.upsertUser(id: userId, preferredName: globalName, username: username)
                    return globalName
                }
                if let username, !username.isEmpty {
                    await discordCache.upsertUser(id: userId, preferredName: username, username: username)
                    return username
                }
            }
        }

        if case let .object(user)? = map["user"] {
            if user["bot"] == .bool(true) {
                await discordCache.markBot(id: userId)
            }
            let username: String?
            if case let .string(value)? = user["username"] {
                username = value
            } else {
                username = nil
            }
            if case let .string(globalName)? = user["global_name"], !globalName.isEmpty {
                await discordCache.upsertUser(id: userId, preferredName: globalName, username: username)
                return globalName
            }
            if let username, !username.isEmpty {
                await discordCache.upsertUser(id: userId, preferredName: username, username: username)
                return username
            }
        }

        if let cached = await discordCache.userName(for: userId), !cached.isEmpty {
            return cached
        }

        return "User \(userId.suffix(4))"
    }

    private func avatarHashFromVoicePayload(_ map: [String: DiscordJSON]) -> String? {
        if case let .object(member)? = map["member"],
           case let .object(user)? = member["user"],
           case let .string(avatarHash)? = user["avatar"] {
            return avatarHash
        }
        if case let .object(user)? = map["user"],
           case let .string(avatarHash)? = user["avatar"] {
            return avatarHash
        }
        return nil
    }

    private func guildAvatarHashFromVoicePayload(_ map: [String: DiscordJSON]) -> String? {
        if case let .object(member)? = map["member"],
           case let .string(avatarHash)? = member["avatar"] {
            return avatarHash
        }
        return nil
    }

    func channelDisplayName(guildId: String, channelId: String) -> String {
        if let channel = availableVoiceChannelsByServer[guildId]?.first(where: { $0.id == channelId }) {
            return channel.name
        }
        return "#\(channelId.suffix(5))"
    }

    /// SwiftBot's own joins (music, the Announcer, recording) are never announced.
    func shouldNotifyVoiceEvent(guildId: String, channelId: String, userId: String) -> Bool {
        guard userId != botUserId,
              let guildSettings = settings.guildSettings[guildId],
              guildSettings.notificationChannelId != nil
        else { return false }

        if guildSettings.ignoredVoiceChannelIds.contains(channelId) {
            return false
        }

        if !guildSettings.monitoredVoiceChannelIds.isEmpty,
           !guildSettings.monitoredVoiceChannelIds.contains(channelId) {
            return false
        }

        return true
    }

    /// Sends a voice activity notification. When using the global voice log channel (no per-guild channel
    /// configured), a privacy-safe display-name-only message is used instead of the per-guild template
    /// (which may contain Discord ID mentions). `displayName`, `channelName`, `fromChannelName`, and
    /// `duration` are used only for the global path.
    func sendVoiceNotification(
        guildId: String,
        message: String,
        event: VoiceNotifyEvent,
        displayName: String = "",
        channelName: String = "",
        fromChannelName: String = "",
        duration: String = ""
    ) async -> Bool {
        let perGuildChannelId = settings.guildSettings[guildId]?.notificationChannelId
        let globalChannelId: String? = (settings.behavior.voiceActivityLogEnabled
            && !settings.behavior.voiceActivityLogChannelId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ? settings.behavior.voiceActivityLogChannelId.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil

        if let gs = settings.guildSettings[guildId] {
            switch event {
            case .join where !gs.notifyOnJoin: return false
            case .leave where !gs.notifyOnLeave: return false
            case .move where !gs.notifyOnMove: return false
            default: break
            }
        }

        var sent = false
        // Per-guild channel: use the caller-rendered message (may contain Discord mention syntax).
        if let channelId = perGuildChannelId {
            sent = await send(channelId, message)
        }
        // Global voice log channel: use display-name-only message (no raw IDs).
        if let channelId = globalChannelId, channelId != perGuildChannelId {
            let privacyMessage: String
            switch event {
            case .join:
                privacyMessage = "🔊 \(displayName) joined \(channelName)"
            case .leave:
                let dur = duration.isEmpty ? "" : " (duration: \(duration))"
                privacyMessage = "🔌 \(displayName) left \(channelName)\(dur)"
            case .move:
                privacyMessage = "🔁 \(displayName) moved: \(fromChannelName) → \(channelName)"
            }
            sent = await send(channelId, privacyMessage) || sent
        }
        return sent
    }

    func renderNotificationTemplate(
        _ template: String,
        username: String,
        guildId: String,
        channelId: String,
        fromChannelId: String?,
        toChannelId: String?
    ) -> String {
        let guildName = connectedServers[guildId] ?? "Server \(guildId.suffix(4))"
        let resolvedFromChannelId = fromChannelId ?? channelId
        let resolvedToChannelId = toChannelId ?? channelId

        // Only display-name tokens are substituted — raw IDs ({userId}, {guildId}, {channelId},
        // {fromChannelId}, {toChannelId}) are intentionally NOT substituted so they can never
        // leak Discord snowflake IDs into sent voice-notification messages.
        return template
            .replacingOccurrences(of: "{username}", with: username)
            .replacingOccurrences(of: "{guildName}", with: guildName)
            .replacingOccurrences(of: "{channelName}", with: channelDisplayName(guildId: guildId, channelId: channelId))
            .replacingOccurrences(of: "{fromChannelName}", with: channelDisplayName(guildId: guildId, channelId: resolvedFromChannelId))
            .replacingOccurrences(of: "{toChannelName}", with: channelDisplayName(guildId: guildId, channelId: resolvedToChannelId))
    }

    func handleReady(_ event: GatewayReadyEvent) async {
        for guild in event.guilds {
            await discordCache.upsertGuild(id: guild.id, name: guild.name)
        }
        await syncPublishedDiscordCacheFromService()
        scheduleDiscordCacheSave()
        // GUILD_MEMBER_ADD is now handled via handleMemberJoin (P0.5).
        armVoiceAutoConnect()
        await automationService.resumePendingExecutions(token: settings.token, rules: automationStore.rules)
    }

}
