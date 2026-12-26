import Foundation

/// Persisted per-guild usage statistics for custom Discord emojis and soundboard sounds.
/// Populated passively from Gateway events (`MESSAGE_CREATE`, `MESSAGE_REACTION_ADD`,
/// and `VOICE_CHANNEL_EFFECT_SEND` while connected to voice).
actor ExpressionUsageStore {
    struct EmojiStats: Codable, Equatable, Sendable {
        var messageUses: Int = 0
        var reactionUses: Int = 0
        var lastUsedAt: Date?
        /// YYYY-MM-DD (UTC) -> total uses that day, pruned to last 90 days.
        var dailyCounts: [String: Int] = [:]
        /// YYYY-MM (UTC) -> reactions that month, kept for good so a yearly
        /// Replay can count them.
        var reactionsByMonth: [String: Int]?

        /// Reactions counted before months were kept all came within weeks of
        /// each other, so they go to the month the emoji was last used.
        var datedReactions: [String: Int] {
            if let reactionsByMonth { return reactionsByMonth }
            guard reactionUses > 0, let lastUsedAt else { return [:] }
            return [String(ExpressionUsageStore.dayKey(for: lastUsedAt).prefix(7)): reactionUses]
        }

        func reactions(inMonths months: Set<String>) -> Int {
            datedReactions.reduce(0) { months.contains($1.key) ? $0 + $1.value : $0 }
        }

        var totalUses: Int { messageUses + reactionUses }

        func uses(inLastDays days: Int, now: Date = Date()) -> Int {
            guard days > 0, !dailyCounts.isEmpty else { return 0 }
            let cutoff = ExpressionUsageStore.dayKey(for: now.addingTimeInterval(-Double(days - 1) * 86_400))
            return dailyCounts.reduce(0) { sum, entry in
                entry.key >= cutoff ? sum + entry.value : sum
            }
        }
    }

    struct SoundStats: Codable, Equatable, Sendable {
        var playCount: Int = 0
        var lastUsedAt: Date?
        var lastUserID: String?
        /// YYYY-MM-DD (UTC) -> plays that day, pruned to last 90 days.
        var dailyCounts: [String: Int] = [:]

        func plays(inLastDays days: Int, now: Date = Date()) -> Int {
            guard days > 0, !dailyCounts.isEmpty else { return 0 }
            let cutoff = ExpressionUsageStore.dayKey(for: now.addingTimeInterval(-Double(days - 1) * 86_400))
            return dailyCounts.reduce(0) { sum, entry in
                entry.key >= cutoff ? sum + entry.value : sum
            }
        }
    }

    struct GuildUsage: Codable, Equatable, Sendable {
        var emojis: [String: EmojiStats] = [:]
        var sounds: [String: SoundStats] = [:]
        /// Maps a previous Discord ID -> canonical/current ID (or vice versa) so
        /// historical usage carries across restore/swap without fragmenting.
        var emojiAliases: [String: String]?
        var soundAliases: [String: String]?

        func linkedEmojiIDs(_ ids: [String]) -> Set<String> {
            var unique: Set<String> = []
            for id in ids where !id.isEmpty {
                unique.insert(id)
                if let mapped = emojiAliases?[id] { unique.insert(mapped) }
            }
            if let aliases = emojiAliases {
                for (oldID, newID) in aliases where unique.contains(oldID) || unique.contains(newID) {
                    unique.insert(oldID)
                    unique.insert(newID)
                }
            }
            return unique
        }

        func mergedEmojiStats(forIDs ids: [String]) -> EmojiStats {
            var combined = EmojiStats()
            for id in linkedEmojiIDs(ids) {
                guard let s = emojis[id] else { continue }
                combined.messageUses += s.messageUses
                combined.reactionUses += s.reactionUses
                for (month, count) in s.datedReactions {
                    combined.reactionsByMonth = (combined.reactionsByMonth ?? [:]).merging([month: count], uniquingKeysWith: +)
                }
                if let dt = s.lastUsedAt {
                    combined.lastUsedAt = max(combined.lastUsedAt ?? .distantPast, dt)
                }
                for (day, count) in s.dailyCounts {
                    combined.dailyCounts[day, default: 0] += count
                }
            }
            return combined
        }

        // Old saves can contain chains in either direction. Follow the entire
        // component regardless of dictionary order, counting each ID once.
        func linkedSoundIDs(_ ids: [String]) -> Set<String> {
            var seen = Set(ids.filter { !$0.isEmpty })
            guard let aliases = soundAliases, !aliases.isEmpty else { return seen }
            var neighbours: [String: [String]] = [:]
            for (old, new) in aliases {
                neighbours[old, default: []].append(new)
                neighbours[new, default: []].append(old)
            }
            var pending = Array(seen)
            while let id = pending.popLast() {
                for next in neighbours[id] ?? [] where seen.insert(next).inserted {
                    pending.append(next)
                }
            }
            return seen
        }

        func mergedSoundStats(forIDs ids: [String]) -> SoundStats {
            let unique = linkedSoundIDs(ids)
            var combined = SoundStats()
            for id in unique {
                guard let s = sounds[id] else { continue }
                combined.playCount += s.playCount
                if let dt = s.lastUsedAt, dt >= (combined.lastUsedAt ?? .distantPast) {
                    combined.lastUsedAt = dt
                    if let user = s.lastUserID { combined.lastUserID = user }
                }
                for (day, count) in s.dailyCounts {
                    combined.dailyCounts[day, default: 0] += count
                }
            }
            return combined
        }
    }

    private struct StorageDocument: Codable {
        var version: Int = 1
        var guilds: [String: GuildUsage] = [:]
    }

    private let fileURL: URL
    private var document: StorageDocument
    private var saveTask: Task<Void, Never>?
    private var dirty = false

    init(fileURL: URL? = nil) {
        let resolvedURL = fileURL ?? SwiftBotStorage.folderURL().appendingPathComponent("expression-usage.json")
        self.fileURL = resolvedURL
        if let data = try? Data(contentsOf: resolvedURL),
           let decoded = try? JSONDecoder().decode(StorageDocument.self, from: data) {
            self.document = decoded
        } else {
            self.document = StorageDocument()
        }
    }

    func usage(forGuild guildID: String) -> GuildUsage {
        document.guilds[guildID] ?? GuildUsage()
    }

    func linkEmojiID(guildID: String, previousID: String, newID: String) {
        guard !guildID.isEmpty, !previousID.isEmpty, !newID.isEmpty, previousID != newID else { return }
        var guild = document.guilds[guildID] ?? GuildUsage()
        var aliases = guild.emojiAliases ?? [:]
        aliases[previousID] = newID
        guild.emojiAliases = aliases
        document.guilds[guildID] = guild
        scheduleSave()
    }

    func linkSoundID(guildID: String, previousID: String, newID: String) {
        guard !guildID.isEmpty, !previousID.isEmpty, !newID.isEmpty, previousID != newID else { return }
        var guild = document.guilds[guildID] ?? GuildUsage()
        // Replacing original -> last restore would orphan that restore on
        // the next publish, especially after the Vault cleared currentDiscordID.
        var aliases = guild.soundAliases ?? [:]
        for id in guild.linkedSoundIDs([previousID, newID]) where id != newID {
            aliases[id] = newID
        }
        aliases[newID] = nil
        guild.soundAliases = aliases
        document.guilds[guildID] = guild
        scheduleSave()
    }

    func recordEmojiMessageUses(guildID: String, emojiIDs: [String], at date: Date = Date()) {
        guard !guildID.isEmpty, !emojiIDs.isEmpty else { return }
        let day = Self.dayKey(for: date)
        var guild = document.guilds[guildID] ?? GuildUsage()
        for emojiID in emojiIDs where !emojiID.isEmpty {
            var stats = guild.emojis[emojiID] ?? EmojiStats()
            stats.messageUses += 1
            stats.lastUsedAt = max(stats.lastUsedAt ?? .distantPast, date)
            stats.dailyCounts[day, default: 0] += 1
            Self.pruneDailyCounts(&stats.dailyCounts, now: date)
            guild.emojis[emojiID] = stats
        }
        document.guilds[guildID] = guild
        scheduleSave()
    }

    func recordEmojiReaction(guildID: String, emojiID: String, at date: Date = Date()) {
        guard !guildID.isEmpty, !emojiID.isEmpty else { return }
        let day = Self.dayKey(for: date)
        var guild = document.guilds[guildID] ?? GuildUsage()
        var stats = guild.emojis[emojiID] ?? EmojiStats()
        stats.reactionsByMonth = stats.datedReactions.merging([String(day.prefix(7)): 1], uniquingKeysWith: +)
        stats.reactionUses += 1
        stats.lastUsedAt = max(stats.lastUsedAt ?? .distantPast, date)
        stats.dailyCounts[day, default: 0] += 1
        Self.pruneDailyCounts(&stats.dailyCounts, now: date)
        guild.emojis[emojiID] = stats
        document.guilds[guildID] = guild
        scheduleSave()
    }

    func recordSoundboardPlay(guildID: String, soundID: String, userID: String? = nil, at date: Date = Date()) {
        guard !guildID.isEmpty, !soundID.isEmpty else { return }
        let day = Self.dayKey(for: date)
        var guild = document.guilds[guildID] ?? GuildUsage()
        var stats = guild.sounds[soundID] ?? SoundStats()
        stats.playCount += 1
        stats.lastUsedAt = max(stats.lastUsedAt ?? .distantPast, date)
        if let userID, !userID.isEmpty { stats.lastUserID = userID }
        stats.dailyCounts[day, default: 0] += 1
        Self.pruneDailyCounts(&stats.dailyCounts, now: date)
        guild.sounds[soundID] = stats
        document.guilds[guildID] = guild
        scheduleSave()
    }

    /// Passive Gateway observer for `MESSAGE_CREATE`, `MESSAGE_REACTION_ADD`, and
    /// `VOICE_CHANNEL_EFFECT_SEND`.
    func recordGatewayEvent(name: String, payload rawPayload: DiscordJSON?, at date: Date = Date()) {
        guard case .object(let payload) = rawPayload,
              case .string(let guildID) = payload["guild_id"], !guildID.isEmpty else { return }
        switch name {
        case "MESSAGE_CREATE":
            if case .object(let author) = payload["author"],
               case .bool(true) = author["bot"] {
                return
            }
            guard case .string(let content) = payload["content"], content.contains(":") else { return }
            let ids = Self.extractCustomEmojiIDs(from: content)
            if !ids.isEmpty {
                recordEmojiMessageUses(guildID: guildID, emojiIDs: ids, at: date)
            }
        case "MESSAGE_REACTION_ADD":
            guard case .object(let emoji) = payload["emoji"],
                  case .string(let emojiID) = emoji["id"], !emojiID.isEmpty else { return }
            recordEmojiReaction(guildID: guildID, emojiID: emojiID, at: date)
        case "VOICE_CHANNEL_EFFECT_SEND":
            let soundID: String?
            switch payload["sound_id"] {
            case .string(let value) where !value.isEmpty: soundID = value
            case .int(let value): soundID = String(value)
            default: soundID = nil
            }
            guard let soundID else { return }
            let userID: String?
            if case .string(let value) = payload["user_id"], !value.isEmpty { userID = value } else { userID = nil }
            recordSoundboardPlay(guildID: guildID, soundID: soundID, userID: userID, at: date)
        default:
            break
        }
    }

    func flush() {
        saveTask?.cancel()
        saveTask = nil
        guard dirty else { return }
        dirty = false
        guard let data = try? JSONEncoder().encode(document) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    private func scheduleSave() {
        dirty = true
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    nonisolated static func extractCustomEmojiIDs(from content: String) -> [String] {
        guard content.contains("<"), content.contains(":") else { return [] }
        let pattern = /<a?:[A-Za-z0-9_]{1,64}:([0-9]{15,22})>/
        var ids: [String] = []
        for match in content.matches(of: pattern) {
            ids.append(String(match.1))
        }
        return ids
    }

    nonisolated static func dayKey(for date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    private static func pruneDailyCounts(_ counts: inout [String: Int], now: Date) {
        guard counts.count > 95 else { return }
        let cutoff = dayKey(for: now.addingTimeInterval(-90 * 86_400))
        counts = counts.filter { $0.key >= cutoff }
    }
}
