import Foundation

/// Admin WebUI backend for the Expressions library (Emojis, Soundboard, Vault, Collections,
/// resilient bidirectional Swap, audio import, download, and optional on-device AI naming).
extension AppModel {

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
                let ids = [emoji.id, vaulted?.originalID ?? "", vaulted?.currentDiscordID ?? ""]
                let stats = usage.mergedEmojiStats(forIDs: ids)
                let animated = emoji.animated ?? false
                let ext = animated ? "gif" : "webp"
                let name = emoji.name ?? emoji.id
                let isBotManaged = name.lowercased().hasPrefix("swiftbot_")
                    || (botUserId != nil && emoji.user?.id == botUserId)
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
                let ids = [sound.soundID, vaulted?.originalID ?? "", vaulted?.currentDiscordID ?? ""]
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
                    audioURL: "https://cdn.discordapp.com/soundboard-sounds/\(sound.soundID)",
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
                soundboardCapacity: .init(used: sounds.count, limit: inventory.soundboardLimit),
                emojis: emojis,
                sounds: sounds,
                vault: vaultPayload,
                collections: collectionsPayload,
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
        let ids = [item.originalID, item.currentDiscordID ?? ""]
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
            return await importSoundToVault(request)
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
                    await expressionVaultStore.updateCurrentDiscordID(vaultID: vaulted.id, newDiscordID: nil)
                }
            case "backupEmoji", "archiveEmoji":
                let animated = request.animated ?? false
                let name = (request.name ?? request.id).trimmingCharacters(in: .whitespacesAndNewlines)
                let saved = try await backupEmojiToVault(guildID: request.guildID, emojiID: request.id, name: name, animated: animated)
                if request.action == "archiveEmoji" {
                    try await service.deleteGuildEmoji(guildID: request.guildID, emojiID: request.id, token: token)
                    await expressionVaultStore.updateCurrentDiscordID(vaultID: saved.id, newDiscordID: nil)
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
                    await expressionVaultStore.updateCurrentDiscordID(vaultID: vaulted.id, newDiscordID: nil)
                }
            case "backupSound", "archiveSound":
                let name = (request.name ?? request.id).trimmingCharacters(in: .whitespacesAndNewlines)
                let saved = try await backupSoundToVault(
                    guildID: request.guildID, soundID: request.id, name: name,
                    volume: request.volume ?? 1.0, emojiID: request.emojiID, emojiName: request.emojiName
                )
                if request.action == "archiveSound" {
                    try await service.deleteGuildSoundboardSound(guildID: request.guildID, soundID: request.id, token: token)
                    await expressionVaultStore.updateCurrentDiscordID(vaultID: saved.id, newDiscordID: nil)
                }
            case "syncVault":
                await syncExpressionVaultIfNeeded(guildID: request.guildID, force: true)
            case "restoreVaultItem":
                guard let uuid = UUID(uuidString: request.id),
                      let item = await expressionVaultStore.item(id: uuid),
                      let media = await expressionVaultStore.mediaData(for: uuid) else {
                    return "That backed-up expression could not be read from the Vault."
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

        let maxBytes = kind == .emoji ? 256 * 1024 : 512 * 1024
        guard incomingMedia.data.count <= maxBytes else {
            return "The selected Vault asset exceeds Discord's \(maxBytes / 1024) KB upload limit."
        }

        do {
            // 1. Verify outgoing asset exists on server and back it up BEFORE removing.
            let inventory = try await service.fetchGuildExpressionsInventory(guildID: request.guildID, token: token)
            let outgoingBackup: ExpressionVaultStore.Item
            if kind == .emoji {
                guard let liveEmoji = inventory.emojis.first(where: { $0.id == outgoingID }) else {
                    return "The selected active emoji is no longer on this server."
                }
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

            // 2. Remove outgoing expression from Discord.
            if kind == .emoji {
                try await service.deleteGuildEmoji(guildID: request.guildID, emojiID: outgoingID, token: token)
            } else {
                try await service.deleteGuildSoundboardSound(guildID: request.guildID, soundID: outgoingID, token: token)
            }
            await expressionVaultStore.updateCurrentDiscordID(vaultID: outgoingBackup.id, newDiscordID: nil)

            // 3. Publish incoming expression from Vault; roll back if Discord rejects it.
            do {
                let targetName = ExpressionIntelligence.sanitizeDiscordName(request.name ?? incomingItem.name, kind: kind) ?? incomingItem.name
                try await publishVaultItemToDiscord(item: incomingItem, media: incomingMedia, guildID: request.guildID, name: targetName, token: token)
                logs.append("Expressions: swapped \(outgoingBackup.name) → \(targetName) on \(connectedServers[request.guildID] ?? request.guildID).")
                return nil
            } catch {
                // Attempt automatic recovery of the outgoing expression so nothing is lost.
                if let backupMedia = await expressionVaultStore.mediaData(for: outgoingBackup.id) {
                    do {
                        try await publishVaultItemToDiscord(item: outgoingBackup, media: backupMedia, guildID: request.guildID, name: outgoingBackup.name, token: token)
                        return "Could not add \(incomingItem.name) (\(error.localizedDescription)). Restored \(outgoingBackup.name) back to the server automatically."
                    } catch {
                        return "Could not add \(incomingItem.name) and automatic restore of \(outgoingBackup.name) also failed. \(outgoingBackup.name) is safely stored in your Vault — restore it manually once Discord is ready."
                    }
                }
                return "Could not add \(incomingItem.name) (\(error.localizedDescription)). \(outgoingBackup.name) is safely stored in your Vault."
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
            await expressionVaultStore.updateCurrentDiscordID(vaultID: item.id, newDiscordID: newID, newName: name)
            if let newID {
                await expressionUsageStore.linkEmojiID(guildID: guildID, previousID: item.originalID, newID: newID)
                if let prev = item.currentDiscordID {
                    await expressionUsageStore.linkEmojiID(guildID: guildID, previousID: prev, newID: newID)
                }
            }
        } else {
            let newID = try await service.createGuildSoundboardSound(
                guildID: guildID, name: name, soundData: media.data,
                mimeType: media.mimeType, volume: item.volume ?? 1.0,
                emojiID: item.emojiID, emojiName: item.emojiName, token: token
            )
            await expressionVaultStore.updateCurrentDiscordID(vaultID: item.id, newDiscordID: newID, newName: name)
            if let newID {
                await expressionUsageStore.linkSoundID(guildID: guildID, previousID: item.originalID, newID: newID)
                if let prev = item.currentDiscordID {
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
                let existing = await expressionVaultStore.flags(kind: kind, discordID: itemID).collectionIDs
                let merged = Array(Set(existing + uuids))
                await expressionVaultStore.setCollections(kind: kind, targetID: itemID, collectionIDs: merged)
            }
            return nil
        }
        if op == "deleteVault" {
            for rawID in ids {
                if let uuid = UUID(uuidString: rawID) {
                    _ = await expressionVaultStore.delete(id: uuid)
                }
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
                        await expressionVaultStore.updateCurrentDiscordID(vaultID: saved.id, newDiscordID: nil)
                    }
                } else {
                    guard let sound = inventory.sounds.first(where: { $0.soundID == itemID }) else { continue }
                    let saved = try await backupSoundToVault(
                        guildID: request.guildID, soundID: sound.soundID, name: sound.name,
                        volume: sound.volume, emojiID: sound.emojiID, emojiName: sound.emojiName
                    )
                    if op == "archive" {
                        try await service.deleteGuildSoundboardSound(guildID: request.guildID, soundID: sound.soundID, token: token)
                        await expressionVaultStore.updateCurrentDiscordID(vaultID: saved.id, newDiscordID: nil)
                    }
                }
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func importSoundToVault(_ request: AdminWebExpressionsAction) async -> String? {
        guard let cleanName = ExpressionIntelligence.sanitizeDiscordName(request.name ?? "", kind: .sound) else {
            return "Sound name must be 2–32 characters."
        }
        guard let b64 = request.audioBase64, !b64.isEmpty, let data = Data(base64Encoded: b64) else {
            return "Invalid audio file data."
        }
        guard data.count <= 512 * 1024 else {
            return "Audio file exceeds Discord's 512 KB soundboard limit."
        }
        let mime = (request.mimeType ?? "audio/ogg").lowercased()
        guard mime.contains("ogg") || mime.contains("mpeg") || mime.contains("mp3") || mime.contains("opus") else {
            return "Soundboard clips must be MP3 or OGG audio files."
        }
        do {
            _ = try await expressionVaultStore.save(
                kind: .sound,
                guildID: request.guildID,
                originalID: "import-\(UUID().uuidString)",
                currentDiscordID: nil,
                name: cleanName,
                volume: min(max(request.volume ?? 1.0, 0), 1),
                emojiName: request.emojiName,
                mimeType: mime,
                mediaData: data
            )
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
