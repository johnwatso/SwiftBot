import Foundation
import RecordingsKit
import SwiftUI
import AppKit
import AVFoundation
import Darwin

extension AppModel {
    func makeDashboardHandlers() -> AdminWebServer.DashboardHandlers {
        .init(
            statusProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebStatusPayload(
                        botStatus: "stopped",
                        botUsername: "SwiftBot",
                        botAvatarURL: nil,
                        connectedServerCount: 0,
                        gatewayEventCount: 0,
                        uptimeText: nil,
                        webUIEnabled: false,
                        webUIBaseURL: "",
                        clusterMode: nil,
                        runtimeState: nil,
                        isFailoverManagedNode: false
                    )
                }
                return await MainActor.run { model.adminWebStatusSnapshot() }
            },
            overviewProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebOverviewPayload(
                        metrics: [],
                        cluster: AdminWebClusterPayload(connectedNodes: 0, leader: "Unavailable", mode: "standalone"),
                        clusterNodes: [],
                        activeVoice: [],
                        recentVoice: [],
                        recentCommands: [],
                        botInfo: AdminWebBotInfoPayload(uptime: "--", errors: 0, state: "Stopped", cluster: nil)
                    )
                }
                return await MainActor.run { model.adminWebOverviewSnapshot() }
            },
            analyticsProvider: { [weak self] period, includeMessageText in
                guard let model = self else {
                    return AdminWebAnalyticsPayload.empty
                }
                var payload = await model.adminWebAnalyticsSnapshot()
                payload.period = await model.adminWebAnalyticsPeriod(period, includeMessageText: includeMessageText)
                return payload
            },
            rewindProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebRewindPayload.empty
                }
                return await model.adminWebRewindSnapshot()
            },
            activityProvider: { [weak self] limit in
                guard let model = self else { return AdminWebActivityPayload(entries: [], totalCount: 0) }
                return await MainActor.run { model.adminWebActivitySnapshot(limit: limit) }
            },
            rewindHandler: { [weak self] request in
                guard let model = self else { return .failure("rewind_unavailable") }
                return await model.adminWebRewind(request)
            }
        )
    }

    func makeSettingsHandlers() -> AdminWebServer.SettingsHandlers {
        .init(
            connectedGuildIDsProvider: { [weak self] in
                guard let model = self else { return [] }
                return await MainActor.run { Set(model.connectedServers.keys) }
            },
            currentPrefixProvider: {
                "/"
            },
            updatePrefix: { prefix in
                _ = prefix
                return false
            },
            configProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebConfigPayload(
                        commands: .init(enabled: true, prefixEnabled: false, slashEnabled: true, prefix: "/"),
                        appleIntelligence: .init(localAIDMReplyEnabled: false, useAIInGuildChannels: false, allowDMs: false),
                        wikiBridge: .init(enabled: false, enabledSources: 0, totalSources: 0),
                        patchy: .init(monitoringEnabled: false, enabledTargets: 0, totalTargets: 0),
                        swiftMesh: .init(mode: ClusterMode.standalone.rawValue, nodeName: "SwiftBot", leaderAddress: "", leaderPort: 38787, listenPort: 38787,
                                         workerOffloadEnabled: false, offloadAIReplies: true, offloadWikiLookups: true, autoReclaimAfterHours: 0),
                        general: .init(autoStart: false, webUIEnabled: false, webUIBaseURL: ""),
                        userTimezones: .init(mappings: [:]),
                        swiftMiner: .init(enabled: false, paired: false)
                    )
                }
                return await MainActor.run { model.adminWebConfigSnapshot() }
            },
            integrationsProvider: { [weak self] in await self?.adminWebIntegrations() },
            highlighterHandler: { [weak self] request in
                guard let self else { return (false, "SwiftBot is unavailable.") }
                return await self.adminWebHighlighter(request)
            },
            updateConfig: { [weak self] patch in
                guard let model = self else { return false }
                return await MainActor.run { model.applyAdminWebConfigPatch(patch) }
            },
            accessProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebAccessPayload(restrictToListedUsers: false, allowedUserIDs: [], members: [], localFallbackEnabled: false)
                }
                return await MainActor.run { model.adminWebAccessSnapshot() }
            },
            accessUpdater: { [weak self] update in
                guard let model = self else { return false }
                return await model.applyAdminWebAccessUpdate(update)
            },
            memberAccessUpdater: { [weak self] enabled in
                guard let model = self else { return false }
                return await model.applyAdminWebMemberAccess(enabled)
            }
        )
    }

    func makeAutomationsHandlers() -> AdminWebServer.AutomationsHandlers {
        .init(
            commandCatalogProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebCommandCatalogPayload(
                        commandsEnabled: true,
                        prefixCommandsEnabled: false,
                        slashCommandsEnabled: true,
                        items: [],
                        musicLinkWatch: AdminWebMusicLinkWatchPayload(
                            isEnabled: false,
                            channelIDs: [],
                            servers: [],
                            textChannelsByServer: [:]
                        )
                    )
                }
                return await MainActor.run { model.adminWebCommandCatalogSnapshot() }
            },
            updateCommandEnabled: { [weak self] name, surface, enabled in
                guard let model = self else { return false }
                return await MainActor.run { model.updateAdminWebCommandEnabled(name: name, surface: surface, enabled: enabled) }
            },
            automationsProvider: { [weak self] category in
                guard let model = self else {
                    return AdminWebAutomationsPayload(
                        category: category.rawValue,
                        rules: [],
                        templates: [],
                        serverContext: AdminWebAutomationServerContext(guildName: nil, guildId: nil, textChannels: [], voiceChannels: [], roles: []),
                        metrics: AdminWebAutomationMetrics(total: 0, enabled: 0, triggerKinds: 0)
                    )
                }
                if category == .events { await model.refreshScheduledEvents(force: true) }
                var payload = await MainActor.run { model.adminWebAutomationsSnapshot(category: category) }
                payload.diagnostics = await model.automationService.runDiagnostics(category: category)
                return payload
            },
            upsertAutomation: { [weak self] rule in
                guard let model = self else { return false }
                return await MainActor.run {
                    model.applyAutomationUpsert(rule)
                }
            },
            deleteAutomation: { [weak self] id in
                guard let model = self else { return false }
                return await MainActor.run {
                    model.applyAutomationRemove(id: id)
                    return true
                }
            },
            toggleAutomation: { [weak self] id in
                guard let model = self else { return false }
                return await MainActor.run {
                    model.applyAutomationToggle(id: id)
                    return true
                }
            },
            draftAutomation: { [weak self] prompt, category in
                guard let model = self else {
                    return AdminWebAutomationDraftPayload(
                        rule: nil,
                        error: "Automations drafting is unavailable.",
                        unavailableReason: nil
                    )
                }
                let task = await MainActor.run {
                    Task { @MainActor in
                        do {
                            var rule = try await model.automationDrafter.draft(
                                prompt: prompt,
                                context: model.automationServerContext()
                            )
                            rule.category = category
                            return AdminWebAutomationDraftPayload(rule: rule, error: nil, unavailableReason: nil)
                        } catch {
                            return AdminWebAutomationDraftPayload(
                                rule: nil,
                                error: error.localizedDescription,
                                unavailableReason: model.automationDrafter.unavailabilityReason
                            )
                        }
                    }
                }
                return await task.value
            },
            welcomeFlowProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebWelcomeFlowPayload(
                        settings: WelcomeFlowSettings(),
                        serverContext: AdminWebAutomationServerContext(guildName: nil, guildId: nil, textChannels: [], voiceChannels: [], roles: []),
                        metrics: AdminWebWelcomeFlowMetrics(activeRules: 0, inviteRules: 0, safetyEnabled: false)
                    )
                }
                return await MainActor.run { model.adminWebWelcomeFlowSnapshot() }
            },
            updateWelcomeFlow: { [weak self] flow in
                guard let model = self else { return false }
                return await MainActor.run { model.updateAdminWebWelcomeFlow(flow) }
            }
        )
    }

    func makeAnnouncerHandlers() -> AdminWebServer.AnnouncerHandlers {
        .init(
            announcerLiveProvider: { [weak self] in await self?.adminWebAnnouncerLiveState() },
            announcerProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebAnnouncerPayload(
                        configs: [],
                        servers: [],
                        textChannelsByServer: [:],
                        voiceChannelsByServer: [:],
                        guildID: "",
                        voiceChannelID: "",
                        watchedTextChannelID: "",
                        preferredVoiceIdentifier: "",
                        textChannelSourceEnabled: false,
                        autoConnect: false,
                        installedVoices: [],
                        liveState: AdminWebAnnouncerLiveState(
                            isConnected: false,
                            connectionLabel: "Disconnected",
                            phaseLabel: VoiceAnnouncerPhase.idle.displayLabel,
                            listening: "Not listening",
                            monitoredFeeds: "No feeds configured",
                            queueDepth: 0,
                            queueLabel: "No queued announcements",
                            manualHold: nil,
                            recovery: nil
                        )
                    )
                }
                return await MainActor.run {
                    let serverIDs = model.connectedServers.keys.sorted {
                        (model.connectedServers[$0] ?? $0).localizedCaseInsensitiveCompare(model.connectedServers[$1] ?? $1) == .orderedAscending
                    }
                    let servers = serverIDs.map { AdminWebSimpleOption(id: $0, name: model.connectedServers[$0] ?? $0) }
                    let textChannelsByServer = Dictionary(uniqueKeysWithValues: serverIDs.map { serverID in
                        let channels = (model.availableTextChannelsByServer[serverID] ?? [])
                            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                            .map { AdminWebSimpleOption(id: $0.id, name: $0.name) }
                        return (serverID, channels)
                    })
                    let voiceChannelsByServer = Dictionary(uniqueKeysWithValues: serverIDs.map { serverID in
                        let channels = (model.availableVoiceChannelsByServer[serverID] ?? [])
                            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                            .map { AdminWebSimpleOption(id: $0.id, name: $0.name) }
                        return (serverID, channels)
                    })

                    let installedVoices = (KokoroSpeech.shared.options + VoiceTTSSource.selectableVoiceOptions())
                        .map { AdminWebSimpleOption(id: $0.identifier, name: $0.label) }

                    return AdminWebAnnouncerPayload(
                        configs: model.settings.voice.announcerConfigs,
                        servers: servers,
                        textChannelsByServer: textChannelsByServer,
                        voiceChannelsByServer: voiceChannelsByServer,
                        guildID: model.settings.voice.guildID,
                        voiceChannelID: model.settings.voice.voiceChannelID,
                        watchedTextChannelID: model.settings.voice.watchedTextChannelID,
                        preferredVoiceIdentifier: model.settings.voice.preferredVoiceIdentifier,
                        textChannelSourceEnabled: model.settings.voice.textChannelSourceEnabled,
                        autoConnect: model.settings.voice.autoConnect,
                        installedVoices: installedVoices,
                        liveState: model.adminWebAnnouncerLiveState(),
                        customVoices: model.settings.voice.customVoices,
                        automaticVoiceIdentifier: KokoroSpeech.shared.selection(for: "").map { KokoroVoice.prefix + $0 }
                    )
                }
            },
            editCustomVoice: { [weak self] edit in
                guard let model = self else { throw CancellationError() }
                return try await MainActor.run {
                    try model.settings.voice.editCustomVoice(edit)
                    if edit.action == .update { model.refreshAnnouncerVoice() }
                    // Library and assignment saves can happen within the same second.
                    model.saveSettings(force: true)
                    return model.settings.voice.customVoices
                }
            },
            upsertAnnouncerConfig: { [weak self] incoming in
                guard let model = self else { return false }
                return await MainActor.run {
                    var current = model.settings.voice.announcerConfigs
                    var config = incoming
                    if let index = current.firstIndex(where: { $0.id == config.id }) {
                        // Preserve dormant preferences without accepting new overrides.
                        config.preferredVoiceIdentifier = current[index].preferredVoiceIdentifier
                        config.memberVoices = current[index].memberVoices
                        current[index] = config
                    } else {
                        current.append(config)
                    }
                    model.settings.voice.announcerConfigs = current
                    model.saveSettings(force: true)
                    return true
                }
            },
            deleteAnnouncerConfig: { [weak self] id in
                guard let model = self else { return false }
                return await MainActor.run {
                    var current = model.settings.voice.announcerConfigs
                    current.removeAll { $0.id == id }
                    model.settings.voice.announcerConfigs = current
                    model.saveSettings(force: true)
                    return true
                }
            },
            toggleAnnouncerConfig: { [weak self] id, enabled in
                guard let model = self else { return false }
                return await MainActor.run {
                    var current = model.settings.voice.announcerConfigs
                    if let index = current.firstIndex(where: { $0.id == id }) {
                        current[index].enabled = enabled
                        model.settings.voice.announcerConfigs = current
                        model.saveSettings(force: true)
                        return true
                    }
                    return false
                }
            },
            updateAnnouncerSettings: { [weak self] patch in
                guard let model = self else { return false }
                try await MainActor.run {
                    try model.settings.voice.checkVoiceLinks(patch.voiceLinks)
                    if let guildID = patch.guildID {
                        model.settings.voice.guildID = guildID
                    }
                    if let voiceChannelID = patch.voiceChannelID {
                        model.settings.voice.voiceChannelID = voiceChannelID
                    }
                    if let watchedTextChannelID = patch.watchedTextChannelID {
                        model.settings.voice.watchedTextChannelID = watchedTextChannelID
                    }
                    if let preferredVoiceIdentifier = patch.preferredVoiceIdentifier {
                        model.settings.voice.preferredVoiceIdentifier = preferredVoiceIdentifier
                        model.refreshAnnouncerVoice()
                    }
                    if let textChannelSourceEnabled = patch.textChannelSourceEnabled {
                        model.settings.voice.textChannelSourceEnabled = textChannelSourceEnabled
                    }
                    if let autoConnect = patch.autoConnect {
                        model.settings.voice.autoConnect = autoConnect
                    }
                    model.saveSettings(force: true)
                }

                if patch.watchedTextChannelID != nil || patch.voiceChannelID != nil {
                    let (watcher, ids) = await MainActor.run {
                        (model.textChannelAnnouncer, model.settings.voice.announcerChannelIDs)
                    }
                    await watcher?.setWatchedChannels(ids)
                }
                return true
            },
            disconnectAnnouncer: { [weak self] in
                guard let model = self else { return false }
                return await model.adminWebDisconnectAnnouncer()
            }
        )
    }

    func makePatchyHandlers() -> AdminWebServer.PatchyHandlers {
        .init(
            patchyProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebPatchyPayload(
                        monitoringEnabled: false,
                        isCycleRunning: false,
                        lastCycleAt: nil,
                        sourceKinds: PatchySourceKind.allCases.map(\.rawValue),
                        targets: [],
                        servers: [],
                        textChannelsByServer: [:],
                        rolesByServer: [:],
                        steamAppNames: [:],
                        swiftMinerLinked: false,
                        swiftMinerGames: [],
                        isFailoverManagedNode: false,
                        botStatus: "stopped"
                    )
                }
                return await MainActor.run { model.adminWebPatchySnapshot() }
            },
            updatePatchyState: { [weak self] patch in
                guard let model = self else { return false }
                return await MainActor.run { model.updateAdminWebPatchyState(patch) }
            },
            createPatchyTarget: { [weak self] in
                guard let model = self else { return nil }
                return await MainActor.run { model.createAdminWebPatchyTarget() }
            },
            updatePatchyTarget: { [weak self] target in
                guard let model = self else { return false }
                return await MainActor.run { model.upsertAdminWebPatchyTarget(target) }
            },
            setPatchyTargetEnabled: { [weak self] targetID, enabled in
                guard let model = self else { return false }
                return await MainActor.run { model.setAdminWebPatchyTargetEnabled(targetID, enabled: enabled) }
            },
            deletePatchyTarget: { [weak self] targetID in
                guard let model = self else { return false }
                return await MainActor.run { model.deleteAdminWebPatchyTarget(targetID) }
            },
            sendPatchyTestTarget: { [weak self] targetID in
                guard let model = self else { return PatchyTestOutcome(ok: false, message: "SwiftBot is shutting down.") }
                return await model.sendAdminWebPatchyTest(targetID)
            },
            pullPatchyTarget: { [weak self] targetID in
                guard let model = self else { return false }
                return await MainActor.run { model.pullAdminWebPatchyTarget(targetID) }
            },
            searchSwiftMinerGames: { [weak self] query in
                guard let model = self else { return .success([]) }
                let client = await model.makeSwiftMinerClient()
                do {
                    return .success(try await client.searchGames(query: query))
                } catch {
                    return .failure(error)
                }
            },
            runPatchyCheckNow: { [weak self] in
                guard let model = self else { return false }
                return await MainActor.run { model.runAdminWebPatchyCheckNow() }
            }
        )
    }

    func makeLookupHandlers() -> AdminWebServer.LookupHandlers {
        .init(
            aiBotsProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebAIBotsPayload(
                        online: false,
                        replyScope: "Paused",
                        dmRepliesEnabled: false,
                        guildMentionRepliesEnabled: false,
                        allowDMs: false,
                        isFailoverManagedNode: false,
                        capabilities: [],
                        memory: .init(totalMessages: 0, conversations: [])
                    )
                }
                return await MainActor.run { model.adminWebAIBotsSnapshot() }
            },
            clearAIMemory: { [weak self] patch in
                guard let model = self else { return false }
                return await model.clearAdminWebAIMemory(patch)
            },
            tryAIReply: { [weak self] request in
                guard let model = self else { return nil }
                return await model.tryAdminWebAIReply(request)
            },
            wikiBridgeProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebWikiBridgePayload(enabled: false, sources: [])
                }
                await model.refreshWikiUsageSummaries()
                return await MainActor.run { model.adminWebWikiBridgeSnapshot() }
            },
            updateWikiBridgeState: { [weak self] patch in
                guard let model = self else { return false }
                return await MainActor.run { model.updateAdminWebWikiBridgeState(patch) }
            },
            createWikiSource: { [weak self] in
                guard let model = self else { return nil }
                return await MainActor.run { model.createAdminWebWikiSource() }
            },
            updateWikiSource: { [weak self] source in
                guard let model = self else { return false }
                return await MainActor.run { model.upsertAdminWebWikiSource(source) }
            },
            setWikiSourceEnabled: { [weak self] sourceID, enabled in
                guard let model = self else { return false }
                return await MainActor.run { model.setAdminWebWikiSourceEnabled(sourceID, enabled: enabled) }
            },
            setWikiSourcePrimary: { [weak self] sourceID in
                guard let model = self else { return false }
                return await MainActor.run { model.setAdminWebWikiSourcePrimary(sourceID) }
            },
            testWikiSource: { [weak self] sourceID in
                guard let model = self else { return false }
                return await MainActor.run { model.testAdminWebWikiSource(sourceID) }
            },
            previewWikiSource: { [weak self] request in
                guard let model = self else { return nil }
                return await model.previewAdminWebWikiSource(request)
            },
            detectWikiSite: { [weak self] request in
                guard let model = self else { return nil }
                return await model.wikiLookupService.detectSite(baseURL: request.baseURL, apiPath: request.apiPath ?? "")
            },
            deleteWikiSource: { [weak self] sourceID in
                guard let model = self else { return false }
                return await MainActor.run { model.deleteAdminWebWikiSource(sourceID) }
            }
        )
    }

    func makeRecordingsHandlers() -> AdminWebServer.RecordingsHandlers {
        .init(
            mediaLibraryProvider: { [weak self] query in
                guard let model = self else {
                    return AdminWebMediaLibraryPayload(
                        generatedAt: Date(),
                        sources: [],
                        items: [],
                        games: [],
                        selectedSourceID: nil,
                        selectedDateRange: "all",
                        selectedGame: nil,
                        page: 1,
                        pageSize: 24,
                        totalItems: 0,
                        totalPages: 1
                    )
                }
                return await model.adminWebMediaLibrarySnapshot(query: query)
            },
            mediaStreamProvider: { [weak self] token, rangeHeader, quality in
                guard let model = self else { return nil }
                return await model.adminWebMediaStreamResponse(token: token, rangeHeader: rangeHeader, quality: quality)
            },
            mediaHLSPlaylistProvider: { [weak self] token, accessToken in
                guard let model = self else { return nil }
                return await model.adminWebMediaHLSPlaylistResponse(token: token, accessToken: accessToken)
            },
            mediaHLSSegmentProvider: { [weak self] token, segment, accessToken in
                guard let model = self else { return nil }
                return await model.adminWebMediaHLSSegmentResponse(token: token, segment: segment, accessToken: accessToken)
            },
            mediaThumbnailProvider: { [weak self] token in
                guard let model = self else { return nil }
                return await model.adminWebMediaThumbnailResponse(token: token)
            },
            mediaFrameProvider: { [weak self] token, seconds in
                guard let model = self else { return nil }
                return await model.adminWebMediaFrameResponse(token: token, atSeconds: seconds)
            },
            mediaExportStatusProvider: { [weak self] in
                guard let model = self else { return MediaExportStatus(installed: false, version: nil, path: nil) }
                return await model.adminWebMediaExportStatus()
            },
            mediaExportJobsProvider: { [weak self] in
                guard let model = self else { return MediaExportJobsPayload(jobs: []) }
                return await model.adminWebMediaExportJobs()
            },
            mediaPlaybackRecorder: { [weak self] patch in
                guard let model = self else { return false }
                return await model.adminWebRecordMediaPlayback(patch)
            },
            mediaClipExportStarter: { [weak self] request in
                guard let model = self else { return MediaExportJobResponse(job: nil, error: "Unavailable") }
                return await model.adminWebStartMediaClipExport(request: request)
            },
            mediaMultiViewExportStarter: { [weak self] request in
                guard let model = self else { return MediaExportJobResponse(job: nil, error: "Unavailable") }
                return await model.adminWebStartMediaMultiViewExport(request: request)
            },
            mediaGameArtworkProvider: { gameName in
                await RecordingGameArtworkResponder.response(for: gameName)
            },
            mediaPlaybackChoiceProvider: { [weak self] token in
                guard let model = self else { return nil }
                return await model.mediaPlaybackChoice(token: token)
            },
            recordingCommentsProvider: { [weak self] token in
                guard let model = self else { return nil }
                return try await model.recordingComments(token: token)
            },
            recordingCommentWriter: { [weak self] token, id, authorID, authorName, text in
                guard let model = self else { return nil }
                return try await model.addRecordingComment(token: token, id: id, authorID: authorID, authorName: authorName, text: text)
            },
            setMediaSourceOwner: { [weak self] sourceID, userID in
                guard let model = self else { return false }
                return await MainActor.run { model.setRecordingSourceOwner(sourceKey: sourceID, userID: userID) }
            },
            fixMediaGameMatch: { [weak self] patch in
                guard let model = self else { return false }
                if let fromGame = patch.fromGame {
                    return await model.renameMediaGame(from: fromGame, to: patch.gameName, steamAppID: patch.steamAppID)
                }
                return await model.fixMediaGameMatch(
                    itemKey: patch.itemID ?? "",
                    gameName: patch.gameName,
                    steamAppID: patch.steamAppID,
                    applyToDetected: patch.applyToDetected == true
                )
            }
        )
    }

    func makeGamesHandlers() -> AdminWebServer.GamesHandlers {
        .init(
            gameTrackerProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebGameTrackerPayload(
                        enabled: false, dailyCheckEnabled: false, sessionTrackingEnabled: false,
                        statusText: "Unavailable", statusTone: "gray",
                        configurationIssue: nil, checkInProgress: false, scheduleDescription: "Daily",
                        lastCheckAt: nil, nextCheckAt: nil, enabledPlayerCount: 0, totalPlayerCount: 0,
                        players: [], history: [], isPollingRuntime: false
                    )
                }
                return await model.adminWebGameTrackerSnapshot()
            },
            gameTrackerCheckRunner: { [weak self] in
                guard let model = self else { return false }
                await model.runGameTrackingCheck(trigger: "Web")
                return true
            },
            gameTrackerUpdater: { [weak self] update in
                guard let model = self else { return false }
                return await model.applyAdminWebGameTrackerUpdate(update)
            },
            gameTrackerStylePreviewer: { [weak self] style, playerID in
                guard let model = self else {
                    return AdminWebGameTrackerStylePreview(rankUpdate: "{}", session: "{}")
                }
                let player = await model.gameTrackerSamplePlayer(id: playerID)
                var aliases: [String: String] = [:]
                if let player, !player.destinationChannelID.isEmpty { aliases = await model.gameRankEmojiAliases(for: player) }
                return await model.gameTrackerStylePreview(style: style, playerID: playerID, rankEmojis: aliases)
            }
        )
    }

    func makeSweepHandlers() -> AdminWebServer.SweepHandlers {
        .init(
            sweepProvider: { [weak self] in
                guard let model = self else {
                    return AdminWebSweepPayload(
                        globalPaused: false, state: "Idle", stateTone: "gray", nextRunDescription: "Unknown",
                        enabledPolicyCount: 0, totalPolicyCount: 0, messagesTodayCount: 0, suppressedTodayCount: 0, summariesThisWeekCount: 0,
                        policies: [], recentReports: [], suggestions: [], isScanningSuggestions: false, lastSuggestionScanAt: nil, scanProgressDone: 0, scanProgressTotal: 0,
                        servers: [], textChannelsByServer: [:]
                    )
                }
                return await MainActor.run { model.adminWebSweepSnapshot() }
            },
            setSweepGlobalPaused: { [weak self] paused in
                guard let model = self else { return false }
                await MainActor.run { model.sweepService.globalPaused = paused }
                return true
            },
            updateSweepPolicy: { [weak self] policy in
                guard let model = self else { return false }
                return await model.sweepService.upsert(policy)
            },
            deleteSweepPolicy: { [weak self] policyID in
                guard let model = self else { return false }
                await MainActor.run { model.sweepService.delete(policyID: policyID) }
                return true
            },
            setSweepPolicyEnabled: { [weak self] policyID, enabled in
                guard let model = self else { return false }
                return await model.sweepService.setEnabled(enabled, for: policyID)
            },
            runSweepPolicy: { [weak self] patch in
                guard let model = self, let report = await model.sweepService.run(
                    policyID: patch.policyID, manual: true, simulationID: patch.simulationID,
                    confirmChannelID: patch.confirmChannelID, liveOnce: patch.liveOnce == true
                ) else { return nil }
                return AdminWebSweepRunReportPayload(report: report)
            },
            previewSweepPolicy: { [weak self] policyID in
                guard let model = self, let report = await model.sweepService.preview(policyID: policyID) else { return nil }
                return AdminWebSweepRunReportPayload(report: report)
            },
            previewSweepDraft: { [weak self] policy in
                guard let model = self, let report = await model.sweepService.previewDraft(policy) else { return nil }
                return AdminWebSweepRunReportPayload(report: report)
            },
            scanSweepSuggestions: { [weak self] patch in
                guard let model = self else { return false }
                return await model.handleSweepScan(patch)
            },
            dismissSweepSuggestion: { [weak self] suggestionID in
                guard let model = self else { return false }
                await MainActor.run { model.dismissSweepSuggestion(id: suggestionID) }
                return true
            }
        )
    }

    func makeOperationsHandlers() -> AdminWebServer.OperationsHandlers {
        .init(
            startBot: { [weak self] in
                guard let model = self else { return false }
                await model.startBot()
                return true
            },
            stopBot: { [weak self] in
                guard let model = self else { return false }
                await model.stopBot()
                return true
            },
            refreshSwiftMesh: { [weak self] in
                guard let model = self else { return false }
                _ = await MainActor.run { model.refreshClusterStatus() }
                return true
            },
            swiftMeshProvider: { [weak self] in
                guard let model = self else { return nil }
                return await model.adminWebSwiftMeshSnapshot()
            },
            operatorsProvider: { [weak self] in
                guard let model = self else { return nil }
                return await MainActor.run { model.adminWebOperatorsSnapshot() }
            },
            updateOperators: { [weak self] patch in
                guard let model = self else { return false }
                return await MainActor.run { model.applyAdminWebOperatorsPatch(patch) }
            },
            sendOperatorTest: { [weak self] in
                guard let model = self else { return "unavailable" }
                return await model.sendOperatorTestAlert()
            },
            pairBackup: { [weak self] command, sessionID in
                guard let self else { return .failed("Primary unavailable.") }
                return await self.pairBackup(command, sessionID: sessionID)
            },
            runSwiftMeshAction: { [weak self] action in
                guard let model = self else { return "unavailable" }
                return await model.runAdminWebSwiftMeshAction(action)
            }
        )
    }

    func makeMembersHandlers() -> AdminWebServer.MembersHandlers {
        .init(
            memberReplayProvider: { [weak self] userID, guildIDs, guildID, period in
                guard let model = self else { return nil }
                return await model.memberReplay(userID: userID, allowedGuildIDs: guildIDs, guildID: guildID, periodKey: period)
            },
            musicPreviewProvider: { [weak self] link in
                guard let model = self, let url = URL(string: link), MusicLinkDetector.isSupportedTrackURL(url) else { return nil }
                let service = await model.musicLookupService
                guard let track = await service.searchTrack(forMusicURL: url) else { return nil }
                return await MainActor.run {
                    try? JSONSerialization.data(withJSONObject: model.musicTrackPayload(for: track, sourceURL: url))
                }
            },
            memberClipsProvider: { [weak self] userID, query in
                guard let model = self else { return nil }
                return await model.memberClips(userID: userID, query: query)
            },
            memberMayPlay: { [weak self] userID, token in
                guard let model = self else { return false }
                return await model.memberMayPlay(userID: userID, token: token)
            }
        )
    }

    func makeExpressionsHandlers() -> AdminWebServer.ExpressionsHandlers {
        .init(
            communityProvider: { [weak self] viewer, action in
                guard let self else { throw ExpressionVaultStore.Problem("Unavailable.") }
                return try await self.expressionCommunity(viewer, request: action)
            },
            expressionsProvider: { [weak self] guildID in
                guard let model = self else { return nil }
                return await model.adminWebExpressionsSnapshot(guildID: guildID)
            },
            soundUsageProvider: { [weak self] guildID, ids in
                await self?.adminWebSoundUsage(guildID: guildID, soundIDs: ids)
            },
            runExpressionsAction: { [weak self] action in
                guard let model = self else { return "Unavailable." }
                return await model.runAdminWebExpressionsAction(action)
            },
            expressionVaultMediaProvider: { [weak self] id in
                guard let model = self else { return nil }
                return await model.expressionVaultStore.mediaData(for: id)
            },
            expressionDownloadProvider: { [weak self] kind, id, guildID in
                guard let model = self else { return nil }
                return await model.downloadAdminWebExpressionAsset(kind: kind, id: id, guildID: guildID)
            },
            expressionAnalyzeNamesProvider: { [weak self] request in
                guard let model = self else { return nil }
                return await model.analyzeAdminWebExpressionNames(request)
            }
        )
    }

    func makeCompanionsHandlers() -> AdminWebServer.CompanionsHandlers {
        .init(
            swiftMinerWebhookHandler: { [weak self] headers, body in
                guard let model = self else {
                    return ("503 Service Unavailable", Data("{\"error\":\"app_unavailable\"}".utf8))
                }
                return await model.handleSwiftMinerWebhook(headers: headers, body: body)
            },
            swiftMinerTunnelHostnameHandler: { [weak self] headers, body in
                guard let model = self else {
                    return ("503 Service Unavailable", Data("{\"error\":\"app_unavailable\"}".utf8))
                }
                return await model.handleCompanionTunnelHostnameRequest(headers: headers, body: body)
            },
            swiftMinerTunnelInfoProvider: { [weak self] local in
                guard let model = self else {
                    return ("503 Service Unavailable", Data("{\"error\":\"app_unavailable\"}".utf8))
                }
                return await MainActor.run { model.companionTunnelInfoResponse(local: local) }
            },
            companionSSOConfigProvider: { [weak self] in
                guard let model = self else { return (hostnames: [], secret: "") }
                return await MainActor.run {
                    (
                        hostnames: model.settings.adminWebUI.additionalTunnelHostnames.map(\.hostname),
                        secret: model.settings.swiftMiner.webhookSecret
                    )
                }
            },
            discordUsersProvider: { [weak self] in
                guard let model = self else { return [] }
                return await model.swiftMinerDiscordUsers()
            },
            swiftMinerTestDMSender: { [weak self] request, discordUserId in
                guard let model = self else { return false }
                return await model.sendSwiftMinerDM(request: request, discordUserId: discordUserId)
            },
            swiftMinerContact: { [weak self] in
                await MainActor.run { self?.swiftMinerLastContact = Date() }
            },
            swiftMinerPairedProvider: { [weak self] in
                guard let model = self else { return false }
                return await MainActor.run {
                    let sm = model.settings.swiftMiner
                    return sm.enabled
                        && !sm.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && !sm.webhookSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
            }
        )
    }
}
