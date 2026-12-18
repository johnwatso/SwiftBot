import Foundation

/// Admin WebUI backend for the Expressions library (Emojis, Soundboard, Vault, Collections,
/// resilient bidirectional Swap, audio import, download, and optional on-device AI naming).
extension AppModel {

    // The inventory comes from Discord. Refresh plays independently so an open
    // soundboard never polls Discord or needs to download the Vault again.
    func adminWebSoundUsage(guildID: String, soundIDs: Set<String>) async -> AdminWebSoundUsage? {
        guard connectedServers[guildID] != nil else { return nil }
        let usage = await expressionUsageStore.usage(forGuild: guildID)
        let now = Date()
        var sounds: [String: AdminWebSoundUsage.Counts] = [:]
        for id in soundIDs {
            let vaulted = await expressionVaultStore.item(kind: .sound, discordID: id)
            let stats = usage.mergedSoundStats(forIDs: soundUsageIDs(id, vaulted: vaulted, guildID: guildID))
            sounds[id] = .init(totalUses: stats.playCount, uses30d: stats.plays(inLastDays: 30, now: now),
                               uses60d: stats.plays(inLastDays: 60, now: now), uses90d: stats.plays(inLastDays: 90, now: now),
                               lastUsedAt: stats.lastUsedAt)
        }
        let online = status == .running && shouldProcessPrimaryGatewayActions
        let channel = activeVoice.first { $0.guildId == guildID && $0.userId == botUserId }
        return AdminWebSoundUsage(guildID: guildID, online: online,
                                  channelName: online ? channel?.channelName : nil, sounds: sounds)
    }

    private func soundUsageIDs(_ id: String, vaulted: ExpressionVaultStore.Item?, guildID: String) -> [String] {
        [id, vaulted?.originalID ?? "", vaulted?.links?[guildID] ?? vaulted?.currentDiscordID ?? ""]
    }

    // MARK: - Snapshot

    @MainActor
    func adminWebExpressionsSnapshot(guildID requestedGuildID: String?) async -> AdminWebExpressionsPayload {
        let servers = connectedServers
            .map { AdminWebSimpleOption(id: $0.key, name: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let selectedGuildID: String?
        if let requestedGuildID, !requestedGuildID.isEmpty, servers.contains(where: { $0.id == requestedGuildID }) {
            selectedGuildID = requestedGuildID
        } else {
            selectedGuildID = servers.first?.id
        }

        let emptyEmojiCap = AdminWebExpressionsPayload.EmojiCapacity(staticUsed: 0, staticLimit: 50, animatedUsed: 0, animatedLimit: 50)
        let emptySoundCap = AdminWebExpressionsPayload.SoundboardCapacity(used: 0, limit: 8)
        let rawVault = await expressionVaultStore.allItems()
        let rawCollections = await expressionVaultStore.allCollections()
        let duplicateGroups = await expressionVaultStore.duplicateHashGroups()
        let duplicateHashes = Set(duplicateGroups.compactMap { $0.first?.contentHash })
        let collectionsPayload = rawCollections.map {
            AdminWebExpressionsPayload.CollectionItem(id: $0.id.uuidString, name: $0.name, kind: $0.kind?.rawValue, createdAt: $0.createdAt)
        }
        let aiAvailable = ExpressionIntelligence.isAppleIntelligenceAvailable

        guard let guildID = selectedGuildID else {
            let vaultPayload = rawVault.map { makeVaultPayload(item: $0, usage: nil, activeEmojiIDs: [], activeSoundIDs: [], duplicateHashes: duplicateHashes, now: Date()) }
            return AdminWebExpressionsPayload(
                servers: servers, selectedGuildID: nil,
                emojiCapacity: emptyEmojiCap, soundboardCapacity: emptySoundCap,
                emojis: [], sounds: [], vault: vaultPayload, collections: collectionsPayload,
                aiAvailable: aiAvailable, isFailoverManagedNode: isFailoverManagedNode,
                error: "Connect SwiftBot to a Discord server to manage emojis and soundboard clips."
            )
        }

        let usage = await expressionUsageStore.usage(forGuild: guildID)
        let lastSynced = await expressionVaultStore.lastSynced(forGuild: guildID)
        let token = settings.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            let vaultPayload = rawVault.map { makeVaultPayload(item: $0, usage: usage, activeEmojiIDs: [], activeSoundIDs: [], duplicateHashes: duplicateHashes, now: Date()) }
            return AdminWebExpressionsPayload(
                servers: servers, selectedGuildID: guildID,
                emojiCapacity: emptyEmojiCap, soundboardCapacity: emptySoundCap,
                emojis: [], sounds: [], vault: vaultPayload, collections: collectionsPayload,
                lastSyncedAt: lastSynced, aiAvailable: aiAvailable, isFailoverManagedNode: isFailoverManagedNode,
                error: "Configure a Discord bot token to load server expressions."
            )
        }

        do {
            let inventory = try await service.fetchGuildExpressionsInventory(guildID: guildID, token: token)
            let now = Date()
            let activeEmojiIDs = Set(inventory.emojis.map(\.id))
            let activeSoundIDs = Set(inventory.sounds.map(\.soundID))

            var emojis: [AdminWebExpressionsPayload.EmojiItem] = []
            emojis.reserveCapacity(inventory.emojis.count)
            for emoji in inventory.emojis {
                let vaulted = await expressionVaultStore.item(kind: .emoji, discordID: emoji.id)
                let flags = await expressionVaultStore.flags(kind: .emoji, discordID: emoji.id)
                let ids = [emoji.id, vaulted?.originalID ?? "", vaulted?.links?[guildID] ?? vaulted?.currentDiscordID ?? ""]
                let stats = usage.mergedEmojiStats(forIDs: ids)
                let animated = emoji.animated ?? false
                let ext = animated ? "gif" : "webp"
                let name = emoji.name ?? emoji.id
                let isBotManaged = name.lowercased().hasPrefix("swiftbot_")
                    || (botUserId != nil && emoji.user?.id == botUserId && vaulted?.originalID.hasPrefix("import-") != true)
                let dismissKey = "emoji:\(emoji.id):\(name.lowercased())"
                let dismissed = await expressionVaultStore.isRenameDismissed(key: dismissKey)
                let poorReason = (emoji.managed == true || isBotManaged || dismissed) ? nil : ExpressionIntelligence.poorNameReason(for: name, kind: .emoji)

                emojis.append(AdminWebExpressionsPayload.EmojiItem(
                    id: emoji.id,
                    name: name,
                    animated: animated,
                    available: emoji.available ?? true,
                    managed: emoji.managed ?? false,
                    creatorName: emoji.user?.globalName ?? emoji.user?.username,
                    imageURL: "https://cdn.discordapp.com/emojis/\(emoji.id).\(ext)?size=96",
                    totalUses: stats.totalUses,
                    uses30d: stats.uses(inLastDays: 30, now: now),
                    uses60d: stats.uses(inLastDays: 60, now: now),
                    uses90d: stats.uses(inLastDays: 90, now: now),
                    messageUses: stats.messageUses,
                    reactionUses: stats.reactionUses,
                    lastUsedAt: stats.lastUsedAt,
                    isBackedUp: vaulted != nil,
                    vaultID: vaulted?.id.uuidString,
                    isFavourite: flags.isFavourite,
                    isProtected: flags.isProtected,
                    isBotManaged: isBotManaged,
                    collectionIDs: flags.collectionIDs.map(\.uuidString),
                    poorNameReason: poorReason
                ))
            }

            var sounds: [AdminWebExpressionsPayload.SoundItem] = []
            sounds.reserveCapacity(inventory.sounds.count)
            for sound in inventory.sounds {
                let vaulted = await expressionVaultStore.item(kind: .sound, discordID: sound.soundID)
                let flags = await expressionVaultStore.flags(kind: .sound, discordID: sound.soundID)
                let ids = soundUsageIDs(sound.soundID, vaulted: vaulted, guildID: guildID)
                let stats = usage.mergedSoundStats(forIDs: ids)
                let dismissKey = "sound:\(sound.soundID):\(sound.name.lowercased())"
                let dismissed = await expressionVaultStore.isRenameDismissed(key: dismissKey)
                let poorReason = dismissed ? nil : ExpressionIntelligence.poorNameReason(for: sound.name, kind: .sound)

                sounds.append(AdminWebExpressionsPayload.SoundItem(
                    id: sound.soundID,
                    name: sound.name,
                    volume: sound.volume,
                    emojiID: sound.emojiID,
                    emojiName: sound.emojiName,
                    available: sound.available ?? true,
                    creatorName: sound.user?.globalName ?? sound.user?.username,
                    audioURL: "/api/expressions/download?kind=sound&id=\(sound.soundID)",
                    totalUses: stats.playCount,
                    uses30d: stats.plays(inLastDays: 30, now: now),
                    uses60d: stats.plays(inLastDays: 60, now: now),
                    uses90d: stats.plays(inLastDays: 90, now: now),
                    lastUsedAt: stats.lastUsedAt,
                    durationSeconds: vaulted?.durationSeconds,
                    waveformPeaks: vaulted?.waveformPeaks,
                    isBackedUp: vaulted != nil,
                    vaultID: vaulted?.id.uuidString,
                    isFavourite: flags.isFavourite,
                    isProtected: flags.isProtected,
                    collectionIDs: flags.collectionIDs.map(\.uuidString),
                    poorNameReason: poorReason
                ))
            }

            let vaultPayload = rawVault.map {
                makeVaultPayload(item: $0, usage: usage, activeEmojiIDs: activeEmojiIDs, activeSoundIDs: activeSoundIDs, duplicateHashes: duplicateHashes, now: now)
            }

            let staticUsed = emojis.filter { !$0.animated && !$0.managed }.count
            let animatedUsed = emojis.filter { $0.animated && !$0.managed }.count

            let emojiInsights = ExpressionIntelligence.buildInsights(
                kind: .emoji,
                activeCount: staticUsed + animatedUsed,
                activeLimit: inventory.staticEmojiLimit + inventory.animatedEmojiLimit,
                unusedCount: emojis.filter { !$0.managed && !$0.isProtected && $0.uses30d == 0 }.count,
                unbackedCount: emojis.filter { !$0.managed && !$0.isBackedUp }.count,
                unclearNameCount: emojis.filter { $0.poorNameReason != nil }.count,
                popularArchivedCount: vaultPayload.filter { $0.kind == "emoji" && !$0.isOnServer && $0.totalUses >= 10 }.count,
                duplicateGroupCount: duplicateGroups.filter { $0.first?.kind == .emoji }.count
            )
            let soundInsights = ExpressionIntelligence.buildInsights(
                kind: .sound,
                activeCount: sounds.count,
                activeLimit: inventory.soundboardLimit,
                unusedCount: sounds.filter { !$0.isProtected && $0.uses30d == 0 }.count,
                unbackedCount: sounds.filter { !$0.isBackedUp }.count,
                unclearNameCount: sounds.filter { $0.poorNameReason != nil }.count,
                popularArchivedCount: vaultPayload.filter { $0.kind == "sound" && !$0.isOnServer && $0.totalUses >= 5 }.count,
                duplicateGroupCount: duplicateGroups.filter { $0.first?.kind == .sound }.count
            )

            return AdminWebExpressionsPayload(
                servers: servers,
                selectedGuildID: guildID,
                emojiCapacity: .init(
                    staticUsed: staticUsed,
                    staticLimit: inventory.staticEmojiLimit,
                    animatedUsed: animatedUsed,
                    animatedLimit: inventory.animatedEmojiLimit
                ),
                soundboardCapacity: .init(available: inventory.soundboardAvailable, used: sounds.count, limit: inventory.soundboardLimit),
                emojis: emojis,
                sounds: sounds,
                vault: vaultPayload,
                collections: collectionsPayload,
                community: await communitySnapshot(guildID),
                schedules: await expressionVaultStore.schedules().filter { $0.guildID == guildID },
                revisions: await expressionVaultStore.revisions(),
                emojiInsights: emojiInsights,
                soundInsights: soundInsights,
                lastSyncedAt: lastSynced,
                aiAvailable: aiAvailable,
                isFailoverManagedNode: isFailoverManagedNode,
                error: nil
            )
        } catch {
            let vaultPayload = rawVault.map {
                makeVaultPayload(item: $0, usage: usage, activeEmojiIDs: [], activeSoundIDs: [], duplicateHashes: duplicateHashes, now: Date())
            }
            return AdminWebExpressionsPayload(
                servers: servers, selectedGuildID: guildID,
                emojiCapacity: emptyEmojiCap, soundboardCapacity: emptySoundCap,
                emojis: [], sounds: [], vault: vaultPayload, collections: collectionsPayload,
                lastSyncedAt: lastSynced, aiAvailable: aiAvailable, isFailoverManagedNode: isFailoverManagedNode,
                error: error.localizedDescription
            )
        }
    }

    private func makeVaultPayload(
        item: ExpressionVaultStore.Item,
        usage: ExpressionUsageStore.GuildUsage?,
        activeEmojiIDs: Set<String>,
        activeSoundIDs: Set<String>,
        duplicateHashes: Set<String>,
        now: Date
    ) -> AdminWebExpressionsPayload.VaultItem {
        let ids = [item.originalID, item.currentDiscordID ?? ""] + Array((item.links ?? [:]).values)
        let isOnServer: Bool
        let totalUses: Int
        let uses30d: Int
        let lastUsedAt: Date?

        if item.kind == .emoji {
            isOnServer = ids.contains { activeEmojiIDs.contains($0) }
            let stats = usage?.mergedEmojiStats(forIDs: ids)
            totalUses = stats?.totalUses ?? 0
            uses30d = stats?.uses(inLastDays: 30, now: now) ?? 0
            lastUsedAt = stats?.lastUsedAt
        } else {
            isOnServer = ids.contains { activeSoundIDs.contains($0) }
            let stats = usage?.mergedSoundStats(forIDs: ids)
            totalUses = stats?.playCount ?? 0
            uses30d = stats?.plays(inLastDays: 30, now: now) ?? 0
            lastUsedAt = stats?.lastUsedAt
        }

        return AdminWebExpressionsPayload.VaultItem(
            id: item.id.uuidString,
            kind: item.kind.rawValue,
            guildID: item.guildID,
            originalID: item.originalID,
            currentDiscordID: item.currentDiscordID,
            name: item.name,
            previousNames: item.previousNames,
            animated: item.animated,
            volume: item.volume,
            emojiID: item.emojiID,
            emojiName: item.emojiName,
            mediaURL: "/api/expressions/vault-media?id=\(item.id.uuidString)",
            byteCount: item.byteCount,
            source: item.source,
            contentHash: item.contentHash,
            durationSeconds: item.durationSeconds,
            waveformPeaks: item.waveformPeaks,
            isFavourite: item.isFavourite,
            isProtected: item.isProtected,
            collectionIDs: item.collectionIDs.map(\.uuidString),
            totalUses: totalUses,
            uses30d: uses30d,
            lastUsedAt: lastUsedAt,
            isOnServer: isOnServer,
            isDuplicate: !item.contentHash.isEmpty && duplicateHashes.contains(item.contentHash),
            archivedAt: item.archivedAt
        )
    }

    // MARK: - Mutations & Resilient Swap

    @MainActor
    func runAdminWebExpressionsAction(_ request: AdminWebExpressionsAction) async -> String? {
        guard !isFailoverManagedNode else {
            return "Expressions can only be changed on the active Primary."
        }

        // The Vault is shared across guilds. Keep a swap's rollback copy and incoming
        // record intact while any Discord mutation is in progress.
        if !activeExpressionMutations.isEmpty && ["deleteVaultItem", "consolidate"].contains(request.action) {
            return "Wait for the active expression change before removing backups."
        }

        // Local-only Vault / Collection / Metadata actions do not require Discord output gate.
        switch request.action {
        case "deleteVaultItem":
            guard let uuid = UUID(uuidString: request.id), await expressionVaultStore.delete(id: uuid) else {
                return "That backed-up item was not found in the Vault."
            }
            return nil
        case "renameVaultItem":
            guard let uuid = UUID(uuidString: request.id), let item = await expressionVaultStore.item(id: uuid),
                  let clean = ExpressionIntelligence.sanitizeDiscordName(request.name ?? "", kind: item.kind) else {
                return "Enter a valid expression name (2–32 characters)."
            }
            await expressionVaultStore.renameVaultItem(id: uuid, newName: clean)
            return nil
        case "toggleFavourite":
            let kind = ExpressionVaultStore.Kind(rawValue: request.kind ?? "emoji") ?? .emoji
            await expressionVaultStore.setFavourite(kind: kind, targetID: request.id, value: request.boolValue ?? true)
            return nil
        case "toggleProtected":
            let kind = ExpressionVaultStore.Kind(rawValue: request.kind ?? "emoji") ?? .emoji
            await expressionVaultStore.setProtected(kind: kind, targetID: request.id, value: request.boolValue ?? true)
            return nil
        case "createCollection":
            let trimmed = (request.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 1, trimmed.count <= 40 else { return "Collection name must be 1–40 characters." }
            let kind = request.kind.flatMap { ExpressionVaultStore.Kind(rawValue: $0) }
            _ = try? await expressionVaultStore.createCollection(name: trimmed, kind: kind)
            return nil
        case "deleteCollection":
            guard let uuid = UUID(uuidString: request.id), await expressionVaultStore.deleteCollection(id: uuid) else {
                return "Collection not found."
            }
            return nil
        case "setItemCollections":
            let kind = ExpressionVaultStore.Kind(rawValue: request.kind ?? "emoji") ?? .emoji
            let uuids = (request.collectionIDs ?? []).compactMap { UUID(uuidString: $0) }
            await expressionVaultStore.setCollections(kind: kind, targetID: request.id, collectionIDs: uuids)
            return nil
        case "dismissNameSuggestion":
            let key = request.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { return "Missing suggestion key." }
            await expressionVaultStore.dismissRename(key: key)
            return nil
        case "importSoundToVault":
            do {
                try await expressionVaultStore.importOriginalSound(request)
                return nil
            } catch { return error.localizedDescription }
        case "policy", "reject", "consolidate", "schedule", "unschedule":
            guard connectedServers[request.guildID] != nil else { return "Select a connected server." }
            do {
                if request.action == "policy", let policy = request.policy {
                    try await expressionVaultStore.configure(request.guildID, policy)
                } else if request.action == "reject" {
                    _ = try await expressionVaultStore.review(request)
                } else if let id = UUID(uuidString: request.id) {
                    let ids = (request.itemIDs ?? []).compactMap(UUID.init(uuidString:))
                    guard ids.count == (request.itemIDs ?? []).count else { return "Check the selected items." }
                    switch request.action {
                    case "consolidate": try await expressionVaultStore.consolidate(keep: id, ids: ids)
                    case "schedule":
                        let job = ExpressionVaultStore.Schedule(
                            id: UUID(), guildID: request.guildID, collectionID: id, items: ids, date: request.date ?? 0
                        )
                        try await expressionVaultStore.schedule(job)
                    case "unschedule": try await expressionVaultStore.cancelSchedule(id, guild: request.guildID)
                    default: return "Invalid operation."
                    }
                } else { return "Check the expression settings." }
                return nil
            } catch { return error.localizedDescription }
        default:
            break
        }

        // Discord-connected actions below.
        guard connectedServers[request.guildID] != nil else {
            return "That server isn't connected."
        }
        let isLocalBackupOnly = request.action == "backupEmoji" || request.action == "backupSound" || request.action == "syncVault"
        if !isLocalBackupOnly {
            guard ActionDispatcher.canSend(clusterMode: runtimeClusterMode, action: "expressions.\(request.action)", log: { logs.append($0) }) else {
                return "This Mac does not currently have permission to change Discord."
            }
        }
        let token = settings.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return "Discord bot token is not configured." }

        // Prevent conflicting concurrent mutations on the same server.
        let lockKey = request.guildID
        if request.action == "bulkAction", request.id == "deleteVault", !activeExpressionMutations.isEmpty {
            return "Wait for the active expression change before removing backups."
        }
        guard activeExpressionMutations.insert(lockKey).inserted else {
            return "Another expression change is already in progress for this server. Wait a moment and try again."
        }
        defer { activeExpressionMutations.remove(lockKey) }

        do {
            switch request.action {
            case "renameEmoji":
                guard let clean = ExpressionIntelligence.sanitizeDiscordName(request.name ?? "", kind: .emoji) else {
                    return "Emoji names must be 2–32 letters, numbers, or underscores."
                }
                try await service.renameGuildEmoji(guildID: request.guildID, emojiID: request.id, name: clean, token: token)
                if let vaulted = await expressionVaultStore.item(kind: .emoji, discordID: request.id) {
                    await expressionVaultStore.renameVaultItem(id: vaulted.id, newName: clean)
                }
            case "deleteEmoji":
                try await service.deleteGuildEmoji(guildID: request.guildID, emojiID: request.id, token: token)
                if let vaulted = await expressionVaultStore.item(kind: .emoji, discordID: request.id) {
                    await expressionVaultStore.updateCurrentDiscordID(vaultID: vaulted.id, newDiscordID: nil, guild: request.guildID)
                }
            case "backupEmoji", "archiveEmoji":
                let animated = request.animated ?? false
                let name = (request.name ?? request.id).trimmingCharacters(in: .whitespacesAndNewlines)
                let saved = try await backupEmojiToVault(guildID: request.guildID, emojiID: request.id, name: name, animated: animated)
                if request.action == "archiveEmoji" {
                    try await service.deleteGuildEmoji(guildID: request.guildID, emojiID: request.id, token: token)
                    await expressionVaultStore.updateCurrentDiscordID(vaultID: saved.id, newDiscordID: nil, guild: request.guildID)
                }
            case "updateSound":
                guard let clean = ExpressionIntelligence.sanitizeDiscordName(request.name ?? "", kind: .sound) else {
                    return "Sound names must be 2–32 characters."
                }
                let volume = min(max(request.volume ?? 1.0, 0.0), 1.0)
                try await service.updateGuildSoundboardSound(guildID: request.guildID, soundID: request.id, name: clean, volume: volume, token: token)
                if let vaulted = await expressionVaultStore.item(kind: .sound, discordID: request.id) {
                    await expressionVaultStore.renameVaultItem(id: vaulted.id, newName: clean)
                }
            case "deleteSound":
                try await service.deleteGuildSoundboardSound(guildID: request.guildID, soundID: request.id, token: token)
                if let vaulted = await expressionVaultStore.item(kind: .sound, discordID: request.id) {
                    await expressionVaultStore.updateCurrentDiscordID(vaultID: vaulted.id, newDiscordID: nil, guild: request.guildID)
                }
            case "backupSound", "archiveSound":
                let name = (request.name ?? request.id).trimmingCharacters(in: .whitespacesAndNewlines)
                let saved = try await backupSoundToVault(
                    guildID: request.guildID, soundID: request.id, name: name,
                    volume: request.volume ?? 1.0, emojiID: request.emojiID, emojiName: request.emojiName
                )
                if request.action == "archiveSound" {
                    try await service.deleteGuildSoundboardSound(guildID: request.guildID, soundID: request.id, token: token)
                    await expressionVaultStore.updateCurrentDiscordID(vaultID: saved.id, newDiscordID: nil, guild: request.guildID)
                }
            case "syncVault":
                await syncExpressionVaultIfNeeded(guildID: request.guildID, force: true)
            case "restoreVaultItem":
                guard let uuid = UUID(uuidString: request.id),
                      let item = await expressionVaultStore.item(id: uuid),
                      let media = await expressionVaultStore.mediaData(for: uuid) else {
                    return "That backed-up expression could not be read from the Vault."
                }
                let inventory = try await service.fetchGuildExpressionsInventory(guildID: request.guildID, token: token)
                let ids = [item.originalID, item.currentDiscordID ?? ""] + Array((item.links ?? [:]).values)
                if item.kind == .sound {
                    guard inventory.soundboardAvailable else { return "Cannot verify soundboard capacity. Refresh before publishing." }
                    if inventory.sounds.contains(where: { ids.contains($0.soundID) }) { return "Already on this server." }
                    guard inventory.sounds.count < inventory.soundboardLimit else { return "Soundboard full. Choose Swap in the Vault." }
                } else {
                    if inventory.emojis.contains(where: { ids.contains($0.id) }) { return "Already on this server." }
                    let used = inventory.emojis.filter { $0.managed != true && ($0.animated ?? false) == item.animated }.count
                    guard used < (item.animated ? inventory.animatedEmojiLimit : inventory.staticEmojiLimit) else {
                        return "No matching emoji slots. Choose Swap in the Vault."
                    }
                }
                if item.kind == .sound {
                    if let duration = item.durationSeconds {
                        guard duration <= 5.2 else { return ExpressionVaultStore.soundTooLong }
                    } else { _ = try ExpressionVaultStore.originalSound(media.data) }
                }
                let targetName = ExpressionIntelligence.sanitizeDiscordName(request.name ?? item.name, kind: item.kind) ?? item.name
                try await publishVaultItemToDiscord(item: item, media: media, guildID: request.guildID, name: targetName, token: token)
            case "swapExpressions":
                return await performResilientSwap(request: request, token: token)
            case "bulkAction":
                return await performBulkExpressionAction(request: request, token: token)
            default:
                return "Unknown action."
            }
            return nil
        } catch {
            return error is CancellationError ? "This Mac cannot change Discord right now." : error.localizedDescription
        }
    }

    /// Resilient bidirectional swap:
    /// 1. Verifies incoming Vault asset & size limits before touching Discord.
    /// 2. Safely backs up the outgoing Discord asset to the Vault before deletion.
    /// 3. Deletes outgoing asset, then uploads incoming asset and links its new Discord ID.
    /// 4. If upload fails after deletion, automatically attempts rollback of the outgoing asset.
    private func performResilientSwap(request: AdminWebExpressionsAction, token: String) async -> String? {
        let kind = ExpressionVaultStore.Kind(rawValue: request.kind ?? "emoji") ?? .emoji
        guard let outgoingID = request.outgoingID, !outgoingID.isEmpty,
              let vaultIDString = request.targetVaultID, let vaultUUID = UUID(uuidString: vaultIDString),
              let incomingItem = await expressionVaultStore.item(id: vaultUUID),
              incomingItem.kind == kind,
              let incomingMedia = await expressionVaultStore.mediaData(for: vaultUUID) else {
            return "Select both an active expression to swap out and a Vault expression to add."
        }

        if (incomingItem.durationSeconds ?? 0) > 5.2 { return ExpressionVaultStore.soundTooLong }
        let maxBytes = kind == .emoji ? 256 * 1024 : 512 * 1024
        guard incomingMedia.data.count <= maxBytes else {
            return "The selected Vault asset exceeds Discord's \(maxBytes / 1024) KB upload limit."
        }

        do {
            if kind == .sound && incomingItem.durationSeconds == nil {
                _ = try ExpressionVaultStore.originalSound(incomingMedia.data)
            }
            // 1. Verify outgoing asset exists on server and back it up BEFORE removing.
            let inventory = try await service.fetchGuildExpressionsInventory(guildID: request.guildID, token: token)
            if kind == .sound && !inventory.soundboardAvailable { return "Cannot verify the live soundboard. Refresh before swapping." }
            let incomingIDs = [incomingItem.originalID, incomingItem.currentDiscordID ?? ""] + Array((incomingItem.links ?? [:]).values)
            if inventory.emojis.contains(where: { incomingIDs.contains($0.id) }) ||
                inventory.sounds.contains(where: { incomingIDs.contains($0.soundID) }) {
                return "This expression is already on the server."
            }
            let outgoingBackup: ExpressionVaultStore.Item
            if kind == .emoji {
                guard let liveEmoji = inventory.emojis.first(where: { $0.id == outgoingID }) else {
                    return "The selected active emoji is no longer on this server."
                }
                guard liveEmoji.managed != true else { return "Discord-managed emojis cannot be replaced." }
                let liveAnimated = liveEmoji.animated ?? false
                if liveAnimated != incomingItem.animated {
                    return "Static and animated emojis use separate Discord slot pools and cannot be swapped directly."
                }
                outgoingBackup = try await backupEmojiToVault(
                    guildID: request.guildID, emojiID: liveEmoji.id,
                    name: liveEmoji.name ?? liveEmoji.id, animated: liveAnimated
                )
            } else {
                guard let liveSound = inventory.sounds.first(where: { $0.soundID == outgoingID }) else {
                    return "The selected soundboard clip is no longer on this server."
                }
                outgoingBackup = try await backupSoundToVault(
                    guildID: request.guildID, soundID: liveSound.soundID,
                    name: liveSound.name, volume: liveSound.volume,
                    emojiID: liveSound.emojiID, emojiName: liveSound.emojiName
                )
            }

            // The Vault is shared across guilds. Confirm both files still exist after the
            // inventory and backup awaits, and hold the exact rollback bytes through publish.
            guard let backupMedia = await expressionVaultStore.mediaData(for: outgoingBackup.id),
                  let current = await expressionVaultStore.item(id: vaultUUID),
                  current == incomingItem, !Task.isCancelled, !isFailoverManagedNode else {
                return "The selection or active host changed. Refresh before swapping. Discord is unchanged."
            }

            // 2. Remove outgoing expression from Discord.
            if kind == .emoji {
                try await service.deleteGuildEmoji(guildID: request.guildID, emojiID: outgoingID, token: token)
            } else {
                try await service.deleteGuildSoundboardSound(guildID: request.guildID, soundID: outgoingID, token: token)
            }
            await expressionVaultStore.updateCurrentDiscordID(vaultID: outgoingBackup.id, newDiscordID: nil, guild: request.guildID)

            // 3. Publish incoming expression from Vault; roll back if Discord rejects it.
            do {
                let targetName = ExpressionIntelligence.sanitizeDiscordName(request.name ?? incomingItem.name, kind: kind) ?? incomingItem.name
                try await publishVaultItemToDiscord(item: incomingItem, media: incomingMedia, guildID: request.guildID, name: targetName, token: token)
                logs.append("Expressions: swapped \(outgoingBackup.name) → \(targetName) on \(connectedServers[request.guildID] ?? request.guildID).")
                return nil
            } catch {
                // Attempt automatic recovery of the outgoing expression so nothing is lost.
                do {
                    // Once deletion succeeds, a disconnected browser must not cancel recovery.
                    // The Discord service still enforces runtime output ownership.
                    try await Task {
                        try await self.publishVaultItemToDiscord(item: outgoingBackup, media: backupMedia, guildID: request.guildID, name: outgoingBackup.name, token: token)
                    }.value
                    return "Could not add \(incomingItem.name). Restored \(outgoingBackup.name) automatically."
                } catch {
                    return "Could not add \(incomingItem.name) or automatically restore \(outgoingBackup.name). Check Discord and restore the backup from the Vault."
                }
            }
        } catch {
            return error.localizedDescription
        }
    }

    private func publishVaultItemToDiscord(
        item: ExpressionVaultStore.Item,
        media: (data: Data, mimeType: String),
        guildID: String,
        name: String,
        token: String
    ) async throws {
        if item.kind == .emoji {
            let newID = try await service.createGuildEmoji(guildID: guildID, name: name, imageData: media.data, mimeType: media.mimeType, token: token)
            await expressionVaultStore.updateCurrentDiscordID(vaultID: item.id, newDiscordID: newID, newName: name, guild: guildID)
            if let newID {
                await expressionUsageStore.linkEmojiID(guildID: guildID, previousID: item.originalID, newID: newID)
                if let prev = item.currentDiscordID {
                    await expressionUsageStore.linkEmojiID(guildID: guildID, previousID: prev, newID: newID)
                }
            }
        } else {
            var upload = media.data
            if media.mimeType == "audio/ogg", (item.durationSeconds ?? 5.2) > 5.1935 {
                upload = try ExpressionVaultStore.originalSound(media.data, forDiscord: true).bytes
            }
            let newID = try await service.createGuildSoundboardSound(
                guildID: guildID, name: name, soundData: upload,
                mimeType: media.mimeType, volume: item.volume ?? 1.0,
                emojiID: item.emojiID, emojiName: item.emojiName, token: token
            )
            await expressionVaultStore.updateCurrentDiscordID(vaultID: item.id, newDiscordID: newID, newName: name, guild: guildID)
            if let newID {
                await expressionUsageStore.linkSoundID(guildID: guildID, previousID: item.originalID, newID: newID)
                if let prev = item.links?[guildID] ?? (item.guildID == guildID ? item.currentDiscordID : nil) {
                    await expressionUsageStore.linkSoundID(guildID: guildID, previousID: prev, newID: newID)
                }
            }
        }
    }

    private func performBulkExpressionAction(request: AdminWebExpressionsAction, token: String) async -> String? {
        let ids = request.itemIDs ?? []
        guard !ids.isEmpty else { return "No items selected." }
        let kind = ExpressionVaultStore.Kind(rawValue: request.kind ?? "emoji") ?? .emoji
        let op = request.id // "backup" | "archive" | "addToCollection" | "deleteVault"

        if op == "addToCollection" {
            let uuids = (request.collectionIDs ?? []).compactMap { UUID(uuidString: $0) }
            for itemID in ids {
                await expressionVaultStore.addToCollections(kind: kind, targetID: itemID, collectionIDs: uuids)
            }
            return nil
        }
        if op == "deleteVault" {
            guard await expressionVaultStore.deleteSelection(kind: kind, itemIDs: ids) else {
                return "The Vault selection has changed. Refresh and review the backups before deleting."
            }
            return nil
        }

        do {
            let inventory = try await service.fetchGuildExpressionsInventory(guildID: request.guildID, token: token)
            for itemID in ids {
                if kind == .emoji {
                    guard let emoji = inventory.emojis.first(where: { $0.id == itemID }), emoji.managed != true else { continue }
                    let saved = try await backupEmojiToVault(guildID: request.guildID, emojiID: emoji.id, name: emoji.name ?? emoji.id, animated: emoji.animated ?? false)
                    if op == "archive" {
                        try await service.deleteGuildEmoji(guildID: request.guildID, emojiID: emoji.id, token: token)
                        await expressionVaultStore.updateCurrentDiscordID(vaultID: saved.id, newDiscordID: nil, guild: request.guildID)
                    }
                } else {
                    guard let sound = inventory.sounds.first(where: { $0.soundID == itemID }) else { continue }
                    let saved = try await backupSoundToVault(
                        guildID: request.guildID, soundID: sound.soundID, name: sound.name,
                        volume: sound.volume, emojiID: sound.emojiID, emojiName: sound.emojiName
                    )
                    if op == "archive" {
                        try await service.deleteGuildSoundboardSound(guildID: request.guildID, soundID: sound.soundID, token: token)
                        await expressionVaultStore.updateCurrentDiscordID(vaultID: saved.id, newDiscordID: nil, guild: request.guildID)
                    }
                }
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Download & On-Demand AI Naming

    @MainActor
    func downloadAdminWebExpressionAsset(kind: String, id: String, guildID: String?) async -> (data: Data, mimeType: String, fileName: String)? {
        if let uuid = UUID(uuidString: id), let item = await expressionVaultStore.item(id: uuid),
           let media = await expressionVaultStore.mediaData(for: uuid) {
            let ext = (item.fileName as NSString).pathExtension
            return (media.data, media.mimeType, "\(item.name).\(ext.isEmpty ? "bin" : ext)")
        }
        let exprKind = ExpressionVaultStore.Kind(rawValue: kind) ?? .emoji
        if let vaulted = await expressionVaultStore.item(kind: exprKind, discordID: id),
           let media = await expressionVaultStore.mediaData(for: vaulted.id) {
            let ext = (vaulted.fileName as NSString).pathExtension
            return (media.data, media.mimeType, "\(vaulted.name).\(ext.isEmpty ? "bin" : ext)")
        }
        let urlString = exprKind == .emoji
            ? "https://cdn.discordapp.com/emojis/\(id).png?size=128&quality=lossless"
            : "https://cdn.discordapp.com/soundboard-sounds/\(id)"
        guard let (data, mime) = try? await service.downloadExpressionAsset(from: urlString, maxBytes: exprKind == .emoji ? 256 * 1024 : 512 * 1024) else {
            return nil
        }
        let ext = exprKind == .emoji ? (mime.contains("gif") ? "gif" : "png") : (mime.contains("mpeg") ? "mp3" : "ogg")
        _ = guildID
        return (data, mime, "\(id).\(ext)")
    }

    @MainActor
    func analyzeAdminWebExpressionNames(_ request: AdminWebExpressionsAnalyzeRequest) async -> AdminWebExpressionsAnalyzeResponse {
        let aiAvailable = ExpressionIntelligence.isAppleIntelligenceAvailable
        let kind = ExpressionVaultStore.Kind(rawValue: request.kind) ?? .emoji
        let token = settings.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty,
              let inventory = try? await service.fetchGuildExpressionsInventory(guildID: request.guildID, token: token) else {
            return AdminWebExpressionsAnalyzeResponse(suggestions: [], aiAvailable: aiAvailable, aiProviderLabel: "Apple Intelligence (On-Device)")
        }

        var suggestions: [ExpressionIntelligence.NameSuggestion] = []
        if kind == .emoji {
            let existingNames = Set(inventory.emojis.compactMap(\.name))
            for emoji in inventory.emojis where emoji.managed != true {
                if let target = request.targetID, target != emoji.id { continue }
                let name = emoji.name ?? emoji.id
                let dismissKey = "emoji:\(emoji.id):\(name.lowercased())"
                if await expressionVaultStore.isRenameDismissed(key: dismissKey) { continue }
                guard ExpressionIntelligence.poorNameReason(for: name, kind: .emoji) != nil else { continue }
                var mediaData: Data?
                var hash = ""
                if let vaulted = await expressionVaultStore.item(kind: .emoji, discordID: emoji.id),
                   let media = await expressionVaultStore.mediaData(for: vaulted.id) {
                    mediaData = media.data
                    hash = vaulted.contentHash
                } else {
                    let ext = (emoji.animated ?? false) ? "gif" : "png"
                    let url = "https://cdn.discordapp.com/emojis/\(emoji.id).\(ext)?size=128&quality=lossless"
                    if let (downloaded, _) = try? await service.downloadExpressionAsset(from: url, maxBytes: 256 * 1024) {
                        mediaData = downloaded
                        hash = ExpressionVaultStore.sha256Hex(downloaded)
                    }
                }
                if let suggestion = await expressionIntelligence.suggestNames(
                    targetID: emoji.id, kind: .emoji, currentName: name,
                    mediaData: mediaData, contentHash: hash, existingNames: existingNames
                ) {
                    suggestions.append(suggestion)
                }
                if suggestions.count >= 12 { break }
            }
        } else {
            let existingNames = Set(inventory.sounds.map(\.name))
            for sound in inventory.sounds {
                if let target = request.targetID, target != sound.soundID { continue }
                let dismissKey = "sound:\(sound.soundID):\(sound.name.lowercased())"
                if await expressionVaultStore.isRenameDismissed(key: dismissKey) { continue }
                guard ExpressionIntelligence.poorNameReason(for: sound.name, kind: .sound) != nil else { continue }
                let vaulted = await expressionVaultStore.item(kind: .sound, discordID: sound.soundID)
                if let suggestion = await expressionIntelligence.suggestNames(
                    targetID: sound.soundID, kind: .sound, currentName: sound.name,
                    mediaData: nil, contentHash: vaulted?.contentHash ?? "", existingNames: existingNames
                ) {
                    suggestions.append(suggestion)
                }
                if suggestions.count >= 12 { break }
            }
        }

        return AdminWebExpressionsAnalyzeResponse(
            suggestions: suggestions,
            aiAvailable: aiAvailable,
            aiProviderLabel: "Apple Intelligence (On-Device)"
        )
    }

    // MARK: - Vault Sync Helpers

    private func backupEmojiToVault(guildID: String, emojiID: String, name: String, animated: Bool) async throws -> ExpressionVaultStore.Item {
        let ext = animated ? "gif" : "png"
        let cdnURL = "https://cdn.discordapp.com/emojis/\(emojiID).\(ext)?size=128&quality=lossless"
        let (data, mime) = try await service.downloadExpressionAsset(from: cdnURL, maxBytes: 256 * 1024)
        let resolvedMime = mime.isEmpty ? (animated ? "image/gif" : "image/png") : mime
        return try await expressionVaultStore.save(
            kind: .emoji, guildID: guildID, originalID: emojiID, currentDiscordID: emojiID,
            name: name, animated: animated, mimeType: resolvedMime, mediaData: data
        )
    }

    private func backupSoundToVault(
        guildID: String, soundID: String, name: String,
        volume: Double, emojiID: String?, emojiName: String?
    ) async throws -> ExpressionVaultStore.Item {
        let cdnURL = "https://cdn.discordapp.com/soundboard-sounds/\(soundID)"
        let (data, mime) = try await service.downloadExpressionAsset(from: cdnURL, maxBytes: 512 * 1024)
        let resolvedMime = mime.isEmpty ? "audio/ogg" : mime
        return try await expressionVaultStore.save(
            kind: .sound, guildID: guildID, originalID: soundID, currentDiscordID: soundID,
            name: name, volume: volume, emojiID: emojiID, emojiName: emojiName,
            mimeType: resolvedMime, mediaData: data
        )
    }

    @MainActor
    func syncExpressionVaultIfNeeded(guildID: String, force: Bool = false) async {
        guard !isFailoverManagedNode else { return }
        if !force, expressionVaultSyncedGuildIDs.contains(guildID) { return }
        let token = settings.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        expressionVaultSyncedGuildIDs.insert(guildID)

        guard let inventory = try? await service.fetchGuildExpressionsInventory(guildID: guildID, token: token) else {
            if !force { expressionVaultSyncedGuildIDs.remove(guildID) }
            return
        }

        var backedUpEmojis = 0
        for emoji in inventory.emojis where emoji.managed != true && emoji.available != false {
            if await expressionVaultStore.hasBackup(kind: .emoji, originalID: emoji.id) { continue }
            if !force, await expressionVaultStore.isDismissed(kind: .emoji, originalID: emoji.id) { continue }
            if (try? await backupEmojiToVault(guildID: guildID, emojiID: emoji.id, name: emoji.name ?? emoji.id, animated: emoji.animated ?? false)) != nil {
                backedUpEmojis += 1
            }
        }

        var backedUpSounds = 0
        for sound in inventory.sounds where sound.available != false {
            if await expressionVaultStore.hasBackup(kind: .sound, originalID: sound.soundID) { continue }
            if !force, await expressionVaultStore.isDismissed(kind: .sound, originalID: sound.soundID) { continue }
            if (try? await backupSoundToVault(guildID: guildID, soundID: sound.soundID, name: sound.name, volume: sound.volume, emojiID: sound.emojiID, emojiName: sound.emojiName)) != nil {
                backedUpSounds += 1
            }
        }

        await expressionVaultStore.markSynced(guildID: guildID)
        if backedUpEmojis > 0 || backedUpSounds > 0 {
            let serverName = connectedServers[guildID] ?? guildID
            logs.append("Expressions Vault: backed up \(backedUpEmojis) emojis and \(backedUpSounds) soundboard sounds for \(serverName).")
        }
    }
}

extension AppModel {
    private func communitySnapshot(_ guild: String, user: String? = nil) async -> ExpressionCommunity {
        let config = await expressionVaultStore.policy(guild)
        var result = ExpressionCommunity(guildID: guild, allowed: true, dailyLimit: config.dailyLimit)
        if user == nil {
            result.policy = config
            result.roles = (availableRolesByServer[guild] ?? []).map { AdminWebSimpleOption(id: $0.id, name: $0.name) }
        }
        result.submissions = await expressionVaultStore.queue(guild, user: user).map {
            ExpressionCommunity.Submission(
                id: $0.id, author: $0.author, mine: $0.owner == user,
                kind: $0.kind, name: $0.name, status: $0.status, votes: $0.voters.count,
                voted: $0.voters.contains(user ?? ""), volume: $0.volume, emojiName: $0.emoji
            )
        }
        return result
    }

    func expressionCommunity(_ viewer: ExpressionViewer, request: AdminWebExpressionsAction) async throws -> ExpressionCommunity {
        let unavailable = ExpressionVaultStore.Problem("Expressions are unavailable on this server.")
        guard !isFailoverManagedNode else { throw unavailable }
        let admin = viewer.guildIDs == nil
        if admin && ["approve", "import"].contains(request.action) {
            guard connectedServers[request.guildID] != nil else { throw unavailable }
            if request.action == "approve" {
                let policy = await expressionVaultStore.policy(request.guildID)
                guard policy.publish == (request.boolValue ?? false) else {
                    throw ExpressionVaultStore.Problem("Approval settings changed. Refresh before reviewing.")
                }
                let saved = try await expressionVaultStore.review(request)
                return ExpressionCommunity(savedID: saved?.id, publish: policy.publish)
            }
            let saved = try await expressionVaultStore.importMedia(request, source: viewer.source)
            return ExpressionCommunity(savedID: saved.id)
        }

        var servers: [AdminWebSimpleOption] = []
        for (id, name) in connectedServers.sorted(by: { $0.value < $1.value }) where viewer.guildIDs?.contains(id) ?? true {
            let policy = await expressionVaultStore.policy(id)
            if policy.enabled || admin { servers.append(.init(id: id, name: name)) }
        }
        if servers.isEmpty && request.action == "list" { return ExpressionCommunity() }
        let guild = request.guildID.isEmpty && request.action == "list" ? servers.first?.id ?? "" : request.guildID
        guard servers.contains(where: { $0.id == guild }) else { throw unavailable }
        var roles: [String] = []
        if !admin {
            guard let live = await guildRESTClient.fetchGuildMemberRoleIDs(guildID: guild, userID: viewer.user, token: settings.token)
            else { throw ExpressionVaultStore.Problem("Could not verify your Discord membership. Try again.") }
            roles = live + [guild]
            let policy = await expressionVaultStore.policy(guild)
            guard policy.enabled, policy.roles.isEmpty || !Set(roles).isDisjoint(with: policy.roles) else {
                if request.action == "list" { return ExpressionCommunity(servers: servers, guildID: guild) }
                throw unavailable
            }
        }
        switch request.action {
        case "media":
            guard let id = UUID(uuidString: request.id), let media = await expressionVaultStore.pendingMedia(guild, id: id)
            else { throw unavailable }
            return ExpressionCommunity(media: media)
        case "list":
            var result = await communitySnapshot(guild, user: viewer.user)
            result.servers = servers
            return result
        case "submit", "vote":
            guard !isFailoverManagedNode else { throw unavailable }
            try await expressionVaultStore.participate(request, user: viewer.user, author: viewer.name, roles: roles)
            return ExpressionCommunity()
        default: throw unavailable
        }
    }

    func runExpressionSchedules(now: Date = Date()) async {
        guard status == .running, !isFailoverManagedNode, shouldProcessPrimaryGatewayActions, await service.outputAllowed else { return }
        for job in await expressionVaultStore.schedules() where job.result == nil && job.date <= now.timeIntervalSince1970 {
            guard connectedServers[job.guildID] != nil, !activeExpressionMutations.contains(job.guildID) else { continue }
            do {
                // Claim durably before any Discord request. A restart never replays a partial publish.
                try await expressionVaultStore.markSchedule(job.id, result: "Started. Check the server before publishing again.", claim: true)
                var count = 0
                var result = "Published"
                for id in job.items {
                    guard await expressionVaultStore.schedules().contains(where: { $0.id == job.id }),
                          let item = await expressionVaultStore.item(id: id), item.collectionIDs.contains(job.collectionID)
                    else { result = "Collection changed. Review remaining items."; break }
                    let action = AdminWebExpressionsAction(action: "restoreVaultItem", guildID: job.guildID, id: id.uuidString)
                    if let error = await runAdminWebExpressionsAction(action) { result = error; break }
                    count += 1
                }
                try await expressionVaultStore.markSchedule(job.id, result: "\(count) of \(job.items.count) · \(result)")
            } catch { logs.append("Expressions schedule: \(error.localizedDescription)") }
        }
    }
}
