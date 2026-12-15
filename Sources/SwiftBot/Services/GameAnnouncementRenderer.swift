import Foundation

/// Turns Game Tracker events into Discord message payloads according to the
/// operator's `GameAnnouncementStyle`. The WebUI preview is built by these same
/// functions, so what the editor shows is exactly what the channel receives.
///
/// Title templates understand these placeholders:
/// - rank updates: `{player}` `{rank}` `{previousRank}` `{score}` `{delta}`
///   `{unit}` `{game}` `{leaderboard}`
/// - sessions: `{player}` `{game}` `{duration}` `{matches}` `{wins}` `{kd}` `{sr}` `{rank}`
/// - footer: `{game}` `{provider}` `{season}`
enum GameAnnouncementRenderer {
    /// Discord's per-message embed limit.
    static let maxEmbedsPerMessage = 10
    private static let maxContentLength = 2_000
    private static let fallbackColor = 0x5865F2
    private static let upColor = 0x3BA55D
    private static let downColor = 0xED4245
    private static let mixedColor = 0xD21F3C

    /// One Discord message and the players whose changes it carries, so the
    /// caller only advances baselines for messages that were delivered.
    struct Message {
        let payload: [String: Any]
        let targetIDs: [UUID]
    }

    // MARK: - Rank updates

    static func rankUpdateMessages(
        changes: [GameRankChange],
        checkedAt: Date,
        style: GameAnnouncementStyle,
        isTest: Bool = false,
        rankEmojis: [String: String] = [:]
    ) -> [Message] {
        // A renderer must never join destinations even if a caller forgets to group.
        let groups = Dictionary(grouping: changes) { "\($0.destinationChannelID)|\($0.game.rawValue)|\($0.provider.rawValue)" }
        return groups.keys.sorted().flatMap { key -> [Message] in
            let sorted = groups[key]!.sorted {
                if $0.displayName == $1.displayName { return $0.targetID.uuidString < $1.targetID.uuidString }
                return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
            if style.layout == .minimal {
                let sections = sorted.map { rankSection($0, style: style, progress: false, rankEmojis: rankEmojis) }
                let first = sorted[0]
                let title = "**\(first.game.displayName) · Ranked \(sorted.count == 1 ? "update" : "updates")**"
                let credit = footer(style: style, game: first.game, providerName: first.provider.displayName, season: first.season, isTest: false)
                return chunk(lines: sections, prefix: (isTest ? "*Test post*\n" : "") + title, suffix: credit).map { range, text in
                    let batch = Array(sorted[range])
                    var payload: [String: Any] = ["content": text]
                    // Mentions are already in player sections, so don't overwrite the content.
                    payload["allowed_mentions"] = ["parse": [], "users": style.mentionPlayer ? validMentionIDs(batch.map(\.discordUserID)) : []]
                    return Message(payload: payload, targetIDs: batch.map(\.targetID))
                }
            }
            // Add as many complete player sections as fit in one Discord message.
            // Card uses descriptions; Compact uses wide fields. Both pack further
            // embeds into the same message before starting another post.
            var result: [Message] = []
            var batch: [GameRankChange] = []
            for change in sorted {
                if !batch.isEmpty && rankEmbeds(batch + [change], checkedAt: checkedAt, style: style, isTest: isTest, rankEmojis: rankEmojis) == nil {
                    result.append(rankMessage(batch, checkedAt: checkedAt, style: style, isTest: isTest, rankEmojis: rankEmojis))
                    batch = []
                }
                batch.append(change)
            }
            if !batch.isEmpty { result.append(rankMessage(batch, checkedAt: checkedAt, style: style, isTest: isTest, rankEmojis: rankEmojis)) }
            return result
        }
    }

    private static func rankMessage(_ changes: [GameRankChange], checkedAt: Date, style: GameAnnouncementStyle, isTest: Bool, rankEmojis: [String: String]) -> Message {
        var payload: [String: Any] = ["embeds": rankEmbeds(changes, checkedAt: checkedAt, style: style, isTest: isTest, rankEmojis: rankEmojis) ?? []]
        applyMentions(changes.map(\.discordUserID), style: style, to: &payload)
        return Message(payload: payload, targetIDs: changes.map(\.targetID))
    }

    private static func rankEmbeds(_ changes: [GameRankChange], checkedAt: Date, style: GameAnnouncementStyle, isTest: Bool, rankEmojis: [String: String]) -> [[String: Any]]? {
        guard let first = changes.first else { return [] }
        var embeds: [[String: Any]] = []
        for change in changes {
            let text = rankSection(change, style: style, progress: style.layout == .card, rankEmojis: rankEmojis)
            if style.layout == .compact {
                let section = field(playerLabel(change, style: style, rankEmojis: rankEmojis), rankDetails(change, style: style, progress: false), inline: false)
                if embeds.isEmpty || ((embeds.last?["fields"] as? [[String: Any]])?.count ?? 0) == 25 { embeds.append(["fields": [[String: Any]]()]) }
                var fields = embeds[embeds.count - 1]["fields"] as? [[String: Any]] ?? []
                fields.append(section)
                embeds[embeds.count - 1]["fields"] = fields
            } else {
                let index = embeds.count - 1
                let before = index >= 0 ? (embeds[index]["description"] as? String ?? "") : ""
                let candidate = before.isEmpty ? text : before + "\n\n" + text
                if index < 0 || candidate.utf16.count > 4096 { embeds.append(["description": text]) } else { embeds[index]["description"] = candidate }
            }
        }
        let seasons = Array(Set(changes.map(\.season))).sorted()
        let footerText = footer(style: style, game: first.game, providerName: first.provider.displayName,
                                season: seasons.count == 1 ? seasons[0] : "", isTest: isTest)
        let title = changes.count == 1 && !style.rankTitleTemplate.isEmpty
            ? rankTitle(first, style: style)
            : "\(first.game.displayName) · Ranked \(changes.count == 1 ? "update" : "updates")"
        embeds[0]["title"] = truncate(title, 256)
        embeds[embeds.count - 1]["footer"] = ["text": footerText]
        embeds[embeds.count - 1]["timestamp"] = ISO8601DateFormatter().string(from: checkedAt)
        let directions = Set(changes.map(direction))
        let tiers = changes.compactMap { style.shares(.rankTier) ? $0.currentTier : nil }
        let commonTier = Set(tiers.map(\.league)).count == 1 ? tiers.first : nil
        let color = accentColor(style: style, tier: commonTier, direction: directions.count == 1 ? directions.first : 0) ?? fallbackColor
        for i in embeds.indices { embeds[i]["color"] = color }
        let mentions = style.mentionPlayer ? validMentionIDs(changes.map(\.discordUserID)) : []
        guard embeds.count <= maxEmbedsPerMessage, embedTextLength(embeds) <= 6000,
              mentions.count <= 100, mentions.map({ "<@\($0)>" }).joined(separator: " ").utf16.count <= 2000 else { return nil }
        return embeds
    }

    /// Discord counts UTF-16 units. Include all embed text in the shared 6000 budget.
    static func embedTextLength(_ embeds: [[String: Any]]) -> Int {
        embeds.reduce(0) { total, embed in
            let main = ["title", "description"].reduce(0) { $0 + (embed[$1] as? String ?? "").utf16.count }
            let footer = (embed["footer"] as? [String: Any])?["text"] as? String ?? ""
            let author = (embed["author"] as? [String: Any])?["name"] as? String ?? ""
            let fields = (embed["fields"] as? [[String: Any]] ?? []).reduce(0) {
                $0 + ($1["name"] as? String ?? "").utf16.count + ($1["value"] as? String ?? "").utf16.count
            }
            return total + main + footer.utf16.count + author.utf16.count + fields
        }
    }

    private static func playerLabel(_ change: GameRankChange, style: GameAnnouncementStyle, rankEmojis: [String: String]) -> String {
        let name = escapeMarkdown(truncate(change.displayName, 100))
        let icon = style.shares(.rankTier) ? change.currentTier.map { rankSymbol($0, aliases: rankEmojis) } : nil
        let identity = isValidMentionID(change.discordUserID) ? "\(name) | <@\(change.discordUserID)>" : name
        return [icon, identity].compactMap { $0 }.joined(separator: " ")
    }

    private static func rankSection(_ change: GameRankChange, style: GameAnnouncementStyle, progress: Bool, rankEmojis: [String: String]) -> String {
        return "**\(playerLabel(change, style: style, rankEmojis: rankEmojis))**\n" + rankDetails(change, style: style, progress: progress)
    }

    private static func rankDetails(_ change: GameRankChange, style: GameAnnouncementStyle, progress: Bool) -> String {
        var lines: [String] = []
        let tier = style.shares(.rankTier) ? change.currentTier : nil
        if let tier, change.tierMovement != 0 {
            let previous = change.previousTier.map { "\($0.name) → " } ?? ""
            lines.append("**\(change.tierMovement > 0 ? "▲ Rank up" : "▼ Rank down"): \(previous)\(tier.name)**")
        }
        var standing: [String] = []
        if let tier, change.tierMovement == 0 {
            standing.append(tier.name)
        } else if tier == nil, style.shares(.rankTier), let rank = change.rankName {
            standing.append(escapeMarkdown(truncate(rank, 80)))
        }
        let hasScore = style.shares(.rankedScore) && (change.currentScore != 0 || change.previousScore != 0 || change.currentMetrics[.rankedScore] != nil)
        if hasScore {
            standing.append("\(change.currentScore.formatted()) \(change.game.scoreUnit)")
            if change.delta != 0 { standing.append("\(change.delta > 0 ? "▲" : "▼") \(signed(change.delta)) \(change.game.scoreUnit)") }
        }
        if !standing.isEmpty { lines.append(standing.joined(separator: " · ")) }
        if style.showProgress, hasScore, let tier, let fraction = tier.progress(score: change.currentScore), let next = tier.nextScore, let nextName = tier.nextName {
            let bar = progress ? "`\(progressBar(fraction, width: 8))` " : ""
            lines.append("\(bar)\((next - change.currentScore).formatted()) \(change.game.scoreUnit) to \(nextName)")
        }
        if style.shares(.leaderboardPosition), let position = change.currentMetrics[.leaderboardPosition], position > 0 {
            var value = "Leaderboard #\(Int(position).formatted())"
            if let previous = change.previousMetrics[.leaderboardPosition], previous > 0, previous != position {
                let movement = Int(previous - position)
                value += " (\(movement > 0 ? "▲ up" : "▼ down") \(abs(movement).formatted()))"
            }
            lines.append(value)
        }
        let special: Set<GameMetricID> = [.rankedScore, .rankTier, .leaderboardPosition]
        for metric in GameMetricID.allCases where !special.contains(metric) && style.shares(metric) {
            if let movement = change.metricChanges.first(where: { $0.metric == metric }) {
                lines.append("\(metric.displayName): \(movement.formattedCurrent) (\(movement.formattedDelta))")
            } else if let value = change.currentMetrics[metric] ?? change.contextMetrics[metric] {
                lines.append("\(metric.displayName): \(change.game.formattedMetric(metric, value))")
            }
        }
        return lines.isEmpty ? "Stats updated." : lines.joined(separator: "\n")
    }

    /// Explicitly fictional companions for the combined preview/test. No live
    /// player's unselected channel or mention is ever used for these samples.
    static func combinedSamples(first: GameRankChange) -> [GameRankChange] {
        let extras: [(String, (Int, Int), (Double, Double))] = [
            ("Max (sample)", (31_747, 31_089), (19_605, 20_382)),
            ("Sam (sample)", (19_574, 19_375), (34_355, 34_041))
        ]
        return [first] + extras.map { name, scores, positions in
            let (score, before) = scores
            let (position, previousPosition) = positions
            return GameRankChange(
                targetID: UUID(), game: first.game, provider: first.provider,
                destinationChannelID: first.destinationChannelID, playerID: name, displayName: name,
                season: first.season, rankName: nil, previousScore: before, currentScore: score,
                metricChanges: [GameMetricChange(metric: .rankedScore, previous: Double(before), current: Double(score))],
                previousMetrics: GameMetricSet([.rankedScore: Double(before), .leaderboardPosition: previousPosition]),
                currentMetrics: GameMetricSet([.rankedScore: Double(score), .leaderboardPosition: position]))
        }
    }

    static func rankCard(_ change: GameRankChange, checkedAt: Date, style: GameAnnouncementStyle, isTest: Bool = false, rankEmojis: [String: String] = [:]) -> [String: Any] {
        rankEmbeds([change], checkedAt: checkedAt, style: style, isTest: isTest, rankEmojis: rankEmojis)?.first ?? [:]
    }

    static func rankSymbol(_ tier: GameRankTier, aliases: [String: String]) -> String {
        let prefix = "<:\(tier.finalsEmojiName):"
        guard let token = aliases[tier.finalsEmojiName], token.hasPrefix(prefix), token.hasSuffix(">"),
              isValidMentionID(String(token.dropFirst(prefix.count).dropLast())) else { return tier.emoji }
        return token
    }

    private static func escapeMarkdown(_ text: String) -> String {
        text.reduce("") { result, character in result + ("\\`*_~|<>".contains(character) ? "\\" : "") + String(character) }
    }

    static func rankTitle(_ change: GameRankChange, style: GameAnnouncementStyle) -> String {
        let unit = change.game.scoreUnit
        let template = style.rankTitleTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        if !template.isEmpty {
            let leaderboard = change.currentMetrics[.leaderboardPosition]
                .map { GameMetricID.leaderboardPosition.formatted($0) } ?? ""
            return fill(template, [
                "player": change.displayName,
                "rank": style.shares(.rankTier) ? (change.currentTier?.name ?? change.rankName ?? "") : "",
                "previousRank": style.shares(.rankTier) ? (change.previousTier?.name ?? change.previousRankName ?? "") : "",
                "score": style.shares(.rankedScore) ? change.currentScore.formatted() : "",
                "delta": style.shares(.rankedScore) ? signed(change.delta) : "",
                "unit": unit,
                "game": change.game.displayName,
                "leaderboard": style.shares(.leaderboardPosition) ? leaderboard : ""
            ])
        }
        if style.shares(.rankTier), change.tierMovement != 0, let tier = change.currentTier {
            return change.tierMovement > 0 ? "▲ Ranked up to \(tier.name)" : "▼ Dropped to \(tier.name)"
        }
        if style.shares(.rankedScore) {
            if change.delta > 0 { return "▲ \(signed(change.delta)) \(unit)" }
            if change.delta < 0 { return "▼ \(abs(change.delta).formatted()) \(unit) lost" }
        }
        if let movement = change.metricChanges.first(where: { style.shares($0.metric) && $0.metric != .rankTier && $0.metric != .rankedScore }) {
            return "\(movement.metric.displayName) \(movement.formattedCurrent) (\(movement.formattedDelta))"
        }
        return "Stats updated"
    }

    // MARK: - Sessions

    /// Everything a session post can mention. Rank fields come from the
    /// player's last ranked baseline, when there is one.
    struct SessionContext {
        var session: GameSession
        var displayName: String
        var game: GameID?
        var providerName: String?
        var totals: GameSessionSummaryBuilder.Totals?
        var rankName: String?
        var score: Int?
        var rankIndex: Int?
        var discordUserID: String = ""
        var season: String? = nil

        var gameName: String { game?.displayName ?? session.gameName }

        var tier: GameRankTier? {
            game?.rankTier(index: rankIndex, score: score.flatMap { $0 > 0 ? $0 : nil }, league: rankName)
        }
    }

    static func sessionMessage(
        _ context: SessionContext,
        style: GameAnnouncementStyle,
        isTest: Bool = false,
        rankEmojis: [String: String] = [:]
    ) -> [String: Any] {
        let duration = GameSessionSummaryBuilder.durationText(context.session.duration)
        let changeLabel = "Session \(context.game?.scoreUnit ?? "score") change"
        let totals = context.totals.flatMap { $0.matches > 0 ? $0 : nil }
        var fields: [[String: Any]] = []
        if style.shares(.rankTier), let tier = context.tier { fields.append(field("Rank", "\(rankSymbol(tier, aliases: rankEmojis)) \(tier.name)")) }
        if style.shares(.rankedScore), let score = context.score, score > 0 { fields.append(field("Ranked score", "\(score.formatted()) \(context.game?.scoreUnit ?? "")")) }
        if let totals {
            if style.shares(.matchesPlayed) { fields.append(field("Matches", "\(totals.matches)" + (totals.rankedMatches > 0 ? " (\(totals.rankedMatches) ranked)" : ""))) }
            if style.shares(.wins) { fields.append(field("Wins", "\(totals.wins)")) }
            if style.shares(.kills) { fields.append(field("Kills", "\(totals.kills)")) }
            if style.shares(.deaths) { fields.append(field("Deaths", "\(totals.deaths)")) }
            if style.shares(.killDeathRatio), let kd = totals.killDeathRatio { fields.append(field("K/D", String(format: "%.2f", kd))) }
            if style.shares(.damage), totals.damage > 0 { fields.append(field("Damage", Int(totals.damage.rounded()).formatted())) }
            if style.shares(.rankedScore), let delta = totals.rankedScoreDelta { fields.append(field(changeLabel, GameSessionSummaryBuilder.signedDelta(delta))) }
            if style.shares(.kills), let weapon = GameSessionSummaryBuilder.topWeaponText(totals) { fields.append(field("Top weapon", weapon)) }
        }
        let title = style.sessionTitleTemplate.isEmpty ? "\(context.displayName) · Session" : sessionTitle(context, style: style)
        let templateFields = ["{matches}": "Matches", "{wins}": "Wins", "{kd}": "K/D", "{sr}": changeLabel, "{rank}": "Rank"]
        let alreadyInTitle = Set(templateFields.filter { style.sessionTitleTemplate.contains($0.key) }.map(\.value))
        fields.removeAll { alreadyInTitle.contains($0["name"] as? String ?? "") }
        var descriptions: [String] = []
        if !style.sessionTitleTemplate.contains("{duration}") { descriptions.append("Duration: \(duration)") }
        if totals == nil { descriptions.append(context.providerName == nil ? "Detected from Discord presence." : "No completed matches found.") }
        let description = descriptions.joined(separator: "\n")
        if style.layout == .minimal {
            let details = fields.map { "\($0["name"] as? String ?? ""): \($0["value"] as? String ?? "")" }.joined(separator: " · ")
            let mention = style.mentionPlayer && isValidMentionID(context.discordUserID) ? "<@\(context.discordUserID)> " : ""
            let text = (isTest ? "*Test post*\n" : "") + mention + "**\(escapeMarkdown(truncate(title, 256)))**\n" + description
                + (details.isEmpty ? "" : "\n" + details) + "\n" + sessionFooter(context, style: style, isTest: false)
            return ["content": truncate(text, maxContentLength), "allowed_mentions": ["parse": [], "users": style.mentionPlayer ? validMentionIDs([context.discordUserID]) : []]]
        }
        if style.layout == .compact { for i in fields.indices { fields[i]["inline"] = false } }
        let tier = style.shares(.rankTier) ? context.tier : nil
        let embed: [String: Any] = [
            "title": truncate(title, 256), "description": description, "fields": fields,
            "color": accentColor(style: style, tier: tier, direction: nil) ?? fallbackColor,
            "footer": ["text": sessionFooter(context, style: style, isTest: isTest)]
        ]
        var payload: [String: Any] = ["embeds": [embed]]
        applyMentions([context.discordUserID], style: style, to: &payload)
        return payload
    }

    static func sessionTitle(_ context: SessionContext, style: GameAnnouncementStyle) -> String {
        let duration = GameSessionSummaryBuilder.durationText(context.session.duration)
        let template = style.sessionTitleTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !template.isEmpty else {
            return "\(context.displayName) played for \(duration)"
        }
        let totals = context.totals
        return fill(template, [
            "player": context.displayName,
            "game": context.gameName,
            "duration": duration,
            "matches": style.shares(.matchesPlayed) ? (totals.map { "\($0.matches)" } ?? "") : "",
            "wins": style.shares(.wins) ? (totals.map { "\($0.wins)" } ?? "") : "",
            "kd": style.shares(.killDeathRatio) ? (totals?.killDeathRatio.map { String(format: "%.2f", $0) } ?? "") : "",
            "sr": style.shares(.rankedScore) ? (totals?.rankedScoreDelta.map(GameSessionSummaryBuilder.signedDelta) ?? "") : "",
            "rank": style.shares(.rankTier) ? (context.tier?.name ?? context.rankName ?? "") : ""
        ])
    }

    private static func sessionFooter(_ context: SessionContext, style: GameAnnouncementStyle, isTest: Bool) -> String {
        if style.footerText.isEmpty {
            let parts = [style.showSeason ? context.season.map(seasonLabel) : nil, context.providerName ?? "Detected from Discord presence"]
            let base = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return isTest ? "Test post · \(base)" : base
        }
        let text = fill(style.footerText, [
            "game": context.gameName,
            "provider": context.providerName ?? "Discord presence",
            "season": style.showSeason ? context.season.map(seasonLabel) ?? "" : ""
        ])
        return truncate(isTest ? "Test post · \(text)" : text, 2048)
    }

    // MARK: - Shared pieces

    /// +1 climb, -1 drop, 0 mixed or flat. Promotions win over the score so a
    /// rank-up with a small SR wobble still reads as good news.
    static func direction(_ change: GameRankChange) -> Int {
        if change.tierMovement != 0 { return change.tierMovement }
        if change.delta != 0 { return change.delta > 0 ? 1 : -1 }
        let deltas = change.metricChanges.map { $0.metric.lowerIsBetter ? -$0.delta : $0.delta }.filter { $0 != 0 }
        guard !deltas.isEmpty else { return 0 }
        if deltas.allSatisfy({ $0 > 0 }) { return 1 }
        if deltas.allSatisfy({ $0 < 0 }) { return -1 }
        return 0
    }

    /// Nil leaves the caller's own default colour in place.
    static func accentColor(style: GameAnnouncementStyle, tier: GameRankTier?, direction: Int?) -> Int? {
        switch style.accent {
        case .custom:
            return style.customColorValue
        case .rank:
            return tier?.color
        case .direction:
            switch direction {
            case .some(1): return upColor
            case .some(-1): return downColor
            case .some: return mixedColor
            case .none: return nil
            }
        }
    }

    private static func footer(
        style: GameAnnouncementStyle,
        game: GameID,
        providerName: String,
        season: String,
        isTest: Bool
    ) -> String {
        let seasonText = style.showSeason ? seasonLabel(season) : ""
        let text: String
        if style.footerText.isEmpty {
            text = [seasonText, providerName].filter { !$0.isEmpty }.joined(separator: " · ")
        } else {
            text = fill(style.footerText, [
                "game": game.displayName,
                "provider": providerName,
                "season": seasonText
            ])
        }
        return truncate(isTest ? "Test post · \(text)" : text, 2048)
    }

    /// "s11" → "Season 11"; anything else is shown as the provider wrote it.
    static func seasonLabel(_ season: String) -> String {
        let trimmed = season.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("s"), let number = Int(lower.dropFirst()) {
            return "Season \(number)"
        }
        return trimmed.uppercased()
    }

    static func progressBar(_ fraction: Double, width: Int = 10) -> String {
        let filled = Int((min(max(fraction, 0), 1) * Double(width)).rounded(.down))
        return String(repeating: "█", count: filled) + String(repeating: "░", count: width - filled)
    }

    private static func field(_ name: String, _ value: String, inline: Bool = true) -> [String: Any] {
        ["name": truncate(name, 256), "value": truncate(value, 1_024), "inline": inline]
    }

    private static func signed(_ value: Int) -> String {
        value > 0 ? "+\(value.formatted())" : (value < 0 ? "-\(abs(value).formatted())" : "±0")
    }

    private static func fill(_ template: String, _ values: [String: String]) -> String {
        var result = template
        for (key, value) in values {
            result = result.replacingOccurrences(of: "{\(key)}", with: value)
        }
        return result
    }

    private static func truncate(_ text: String, _ limit: Int) -> String {
        guard text.utf16.count > limit else { return text }
        var result = ""
        for character in text {
            if (result + String(character)).utf16.count > limit - 1 { break }
            result.append(character)
        }
        return result + "…"
    }

    static func isValidMentionID(_ id: String) -> Bool {
        (15...21).contains(id.count) && id.allSatisfy(\.isASCII) && id.allSatisfy(\.isNumber)
    }

    private static func validMentionIDs(_ ids: [String]) -> [String] {
        var seen: Set<String> = []
        return ids.filter { isValidMentionID($0) && seen.insert($0).inserted }
    }

    /// Mentions only ever ping the linked members; `parse: []` stops a
    /// player name like "@everyone" from pinging the channel.
    private static func applyMentions(_ ids: [String], style: GameAnnouncementStyle, to payload: inout [String: Any]) {
        let valid = style.mentionPlayer ? validMentionIDs(ids) : []
        if !valid.isEmpty {
            payload["content"] = valid.map { "<@\($0)>" }.joined(separator: " ")
        }
        payload["allowed_mentions"] = ["parse": [], "users": valid]
    }

    /// Splits plain-text lines into messages under Discord's content limit.
    private static func chunk(lines: [String], prefix: String?, suffix: String? = nil) -> [(Range<Int>, String)] {
        var result: [(Range<Int>, String)] = []
        var start = 0
        var text = prefix ?? ""
        let ending = suffix.map { "\n" + $0 } ?? ""
        for (index, line) in lines.enumerated() {
            let candidate = text.isEmpty ? line : text + "\n\n" + line
            if (candidate + ending).utf16.count > maxContentLength, index > start {
                result.append((start..<index, text + ending))
                start = index
                text = (prefix.map { $0 + "\n\n" } ?? "") + line
            } else {
                text = candidate
            }
        }
        result.append((start..<lines.count, text + ending))
        return result
    }

}

// MARK: - Weekly club recap

extension GameAnnouncementRenderer {
    /// The weekly finals.id club post: standing, the week's totals, the top
    /// weapons and the club's highest-ranked members.
    static func clubRecapMessage(
        analytics: FinalsIDClubAnalytics,
        roster: FinalsIDClubRoster?,
        previousRank: Int?,
        style: GameAnnouncementStyle,
        isTest: Bool = false
    ) -> [String: Any] {
        let name = analytics.club?.name ?? roster?.name ?? "Club"
        let tag = analytics.club?.tag ?? roster?.tag
        let whole: (Double?) -> Int? = { $0.map { Int($0.rounded()) } }

        var lines: [String] = []
        if let rank = whole(analytics.standing?.rank), rank > 0 {
            var line = "Club rank **#\(rank.formatted())**"
            if let previousRank, previousRank > 0, previousRank != rank {
                // A lower number is a better place.
                let moved = previousRank - rank
                line += moved > 0 ? " · ▲ \(moved.formatted()) since last week" : " · ▼ \(abs(moved).formatted()) since last week"
            }
            lines.append(line)
        }
        if let combined = whole(analytics.standing?.combinedRankedScore), combined > 0 {
            var line = "Combined SR **\(combined.formatted())**"
            if let members = whole(analytics.standing?.rankedMembers), members > 0 {
                line += " across \(members) ranked \(members == 1 ? "member" : "members")"
            }
            lines.append(line)
        }

        var fields: [[String: Any]] = []
        let totals = analytics.totals
        let matches = whole(totals?.matches) ?? 0
        if matches > 0 {
            let ranked = whole(analytics.byQueue?.ranked?.totals?.matches) ?? 0
            fields.append(field("Matches", ranked > 0 ? "\(matches) (\(ranked) ranked)" : "\(matches)"))
            let wins = whole(totals?.wins) ?? 0
            let rate = totals?.winRate.map { " · \(Int(($0 * 100).rounded()))%" } ?? ""
            fields.append(field("Wins", "\(wins)\(rate)"))
            if let kd = totals?.kd { fields.append(field("K/D", String(format: "%.2f", kd))) }
            if let kills = whole(totals?.kills) {
                fields.append(field("Eliminations", "\(kills.formatted()) / \((whole(totals?.deaths) ?? 0).formatted()) deaths"))
            }
            if let damage = whole(totals?.damage), damage > 0 { fields.append(field("Damage", damage.formatted())) }
            if let revives = whole(totals?.revives), revives > 0 { fields.append(field("Revives", revives.formatted())) }
            if let rankedTotals = analytics.byQueue?.ranked?.totals, ranked > 0 {
                let rankedWins = whole(rankedTotals.wins) ?? 0
                let rankedKD = rankedTotals.kd.map { " · \(String(format: "%.2f", $0)) K/D" } ?? ""
                fields.append(field("Ranked", "\(rankedWins) \(rankedWins == 1 ? "win" : "wins") from \(ranked)\(rankedKD)"))
            }
        } else {
            lines.append("No tracked matches in the last 7 days.")
        }

        let weapons = (analytics.topItems?.weapon ?? [])
            .compactMap { item -> (String, Int)? in
                guard let label = item.displayName ?? item.name, let kills = whole(item.kills), kills > 0 else { return nil }
                return (label, kills)
            }
            .sorted { $0.1 > $1.1 }
            .prefix(3)
        if !weapons.isEmpty {
            fields.append(field(
                "Top weapons",
                weapons.map { "\($0.0) · \($0.1.formatted()) \($0.1 == 1 ? "kill" : "kills")" }.joined(separator: "\n"),
                inline: false
            ))
        }

        let leaders = (roster?.members ?? [])
            .compactMap { member -> (String, Int)? in
                guard let score = member.score, score > 0 else { return nil }
                return (member.username ?? member.displayName, score)
            }
            .sorted { $0.1 > $1.1 }
            .prefix(3)
        if !leaders.isEmpty {
            let medals = ["🥇", "🥈", "🥉"]
            fields.append(field(
                "Top ranked",
                leaders.enumerated().map { index, entry in
                    let tier = GameID.theFinals.rankTier(index: nil, score: entry.1, league: nil)?.name
                    return "\(medals[index]) \(entry.0) · \(entry.1.formatted()) SR\(tier.map { " (\($0))" } ?? "")"
                }.joined(separator: "\n"),
                inline: false
            ))
        }

        var footer = "Last 7 days · Data provided by finals.id"
        if isTest { footer = "Test post · " + footer }
        let embed: [String: Any] = [
            "author": ["name": "THE FINALS · Weekly club recap"],
            "title": truncate(tag.map { "\(name) [\($0)]" } ?? name, 256),
            "url": "https://finals.id",
            "description": truncate(lines.joined(separator: "\n"), 4_000),
            "color": (style.accent == .custom ? style.customColorValue : nil) ?? fallbackColor,
            "fields": Array(fields.prefix(25)),
            "footer": ["text": footer],
            "timestamp": ISO8601DateFormatter().string(from: Date())
        ]
        return ["embeds": [embed], "allowed_mentions": ["parse": []]]
    }
}
