import Foundation

struct PatchySwiftMinerCampaignAnnouncement: Codable, Hashable {
    struct DropArtwork: Codable, Hashable {
        let dropId: String
        let name: String
        let imageURL: String
    }

    let eventId: String
    let campaignId: String
    let campaignName: String
    let gameId: String
    let gameName: String
    let status: String
    let startsAt: String?
    let endsAt: String?
    let dropCount: Int
    let gameArtworkURL: String?
    let dropArtwork: [DropArtwork]
    let occurredAt: String?
}

enum PatchySwiftMinerCampaignRouter {
    private struct Envelope: Codable {
        let eventId: String
        let data: Payload
    }

    private struct Payload: Codable {
        let campaignId: String
        let campaignName: String
        let gameId: String
        let gameName: String
        let status: String
        let startsAt: String?
        let endsAt: String?
        let dropCount: Int?
        let gameArtworkURL: String?
        let dropArtwork: [PatchySwiftMinerCampaignAnnouncement.DropArtwork]?
        let occurredAt: String?
    }

    static func decodeAnnouncement(from body: Data) throws -> PatchySwiftMinerCampaignAnnouncement {
        let envelope = try JSONDecoder().decode(Envelope.self, from: body)
        return PatchySwiftMinerCampaignAnnouncement(
            eventId: envelope.eventId,
            campaignId: envelope.data.campaignId,
            campaignName: envelope.data.campaignName,
            gameId: envelope.data.gameId,
            gameName: envelope.data.gameName,
            status: envelope.data.status,
            startsAt: envelope.data.startsAt,
            endsAt: envelope.data.endsAt,
            dropCount: envelope.data.dropCount ?? envelope.data.dropArtwork?.count ?? 0,
            gameArtworkURL: envelope.data.gameArtworkURL,
            dropArtwork: Array((envelope.data.dropArtwork ?? []).prefix(3)),
            occurredAt: envelope.data.occurredAt
        )
    }

    static func target(_ target: PatchySourceTarget, matches announcement: PatchySwiftMinerCampaignAnnouncement) -> Bool {
        guard target.source == .swiftMiner else { return false }
        let configured = normalizedGame(target.swiftMinerGameName)
        guard !configured.isEmpty else { return false }

        // Exact names only (ignoring case and accents): partial matching let
        // "the" follow every game with "the" in its name.
        return configured == normalizedGame(announcement.gameId)
            || configured == normalizedGame(announcement.gameName)
    }

    /// The "Set up a miner" button under a Drops post.
    static let setupMinerCustomID = "swiftminer:setup:start"

    /// How many announced campaigns SwiftBot keeps for the game picker.
    static let rememberedCampaignLimit = 60

    /// How many posted campaign IDs SwiftBot keeps per target.
    static let postedCampaignLimit = 60

    /// Records `announcement` at the front of `campaigns`. Returns `false`
    /// when that campaign was already remembered. Whether a target still
    /// needs to post it is decided per target with `hasPosted`.
    @discardableResult
    static func remember(
        _ announcement: PatchySwiftMinerCampaignAnnouncement,
        in campaigns: inout [PatchySwiftMinerCampaignAnnouncement]
    ) -> Bool {
        let isNew = !campaigns.contains { $0.campaignId == announcement.campaignId }
        campaigns.removeAll { $0.campaignId == announcement.campaignId }
        campaigns.insert(announcement, at: 0)
        if campaigns.count > rememberedCampaignLimit {
            campaigns.removeLast(campaigns.count - rememberedCampaignLimit)
        }
        return isNew
    }

    /// One entry per game, newest campaign first, for the game picker.
    static func knownGames(
        from campaigns: [PatchySwiftMinerCampaignAnnouncement]
    ) -> [PatchySwiftMinerCampaignAnnouncement] {
        var seen = Set<String>()
        return campaigns.filter { seen.insert(normalizedGame($0.gameName)).inserted }
    }

    /// The newest remembered campaign `target` would have posted.
    static func latestCampaign(
        for target: PatchySourceTarget,
        in campaigns: [PatchySwiftMinerCampaignAnnouncement]
    ) -> PatchySwiftMinerCampaignAnnouncement? {
        campaigns.first { self.target(target, matches: $0) }
    }

    /// A campaign is active until its end date. One without an end date is
    /// never backfilled, since there's no telling whether it is still running.
    static func isActive(_ announcement: PatchySwiftMinerCampaignAnnouncement, now: Date) -> Bool {
        guard let endsAt = parseDate(announcement.endsAt) else { return false }
        return endsAt > now
    }

    /// Whether `target` has already posted `campaignId`.
    static func hasPosted(
        _ campaignId: String,
        target: PatchySourceTarget,
        in record: [String: [String]]
    ) -> Bool {
        record[target.id.uuidString]?.contains(campaignId) ?? false
    }

    /// Notes that `target` posted `campaignId`, newest first.
    static func recordPosted(
        _ campaignId: String,
        target: PatchySourceTarget,
        in record: inout [String: [String]]
    ) {
        var posted = record[target.id.uuidString] ?? []
        posted.removeAll { $0 == campaignId }
        posted.insert(campaignId, at: 0)
        if posted.count > postedCampaignLimit {
            posted.removeLast(posted.count - postedCampaignLimit)
        }
        record[target.id.uuidString] = posted
    }

    /// Starts the posted record for a target that has none. Before targets
    /// kept one, a campaign was posted to every matching target as it
    /// arrived; a target that has posted before (`lastRunAt`) is assumed to
    /// be caught up on everything remembered, so backfill doesn't repeat
    /// those posts. A target that never posted starts empty and gets the
    /// game's active campaign.
    static func seedPostedRecordIfNeeded(
        for target: PatchySourceTarget,
        campaigns: [PatchySwiftMinerCampaignAnnouncement],
        in record: inout [String: [String]]
    ) {
        guard record[target.id.uuidString] == nil else { return }
        guard target.lastRunAt != nil else {
            record[target.id.uuidString] = []
            return
        }
        record[target.id.uuidString] = Array(
            campaigns
                .filter { self.target(target, matches: $0) }
                .map(\.campaignId)
                .prefix(postedCampaignLimit)
        )
    }

    /// The campaign `target` should post now that it didn't get from a
    /// webhook: its game's newest active campaign, when the target hasn't
    /// posted it. SwiftMiner announces each campaign once, so a target added
    /// (or enabled, or switched to the game) after the announcement would
    /// otherwise never post it. Only the newest is considered, so an older
    /// campaign is never posted after a newer one.
    static func backfillCampaign(
        for target: PatchySourceTarget,
        in campaigns: [PatchySwiftMinerCampaignAnnouncement],
        posted record: [String: [String]],
        now: Date
    ) -> PatchySwiftMinerCampaignAnnouncement? {
        guard target.isEnabled,
              !target.channelId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let newest = campaigns.first(where: { self.target(target, matches: $0) && isActive($0, now: now) }),
              !hasPosted(newest.campaignId, target: target, in: record) else {
            return nil
        }
        return newest
    }

    /// Drops posted records for targets that no longer exist.
    static func pruneRecord(_ record: inout [String: [String]], keeping targets: [PatchySourceTarget]) {
        let ids = Set(targets.map(\.id.uuidString))
        record = record.filter { ids.contains($0.key) }
    }

    static func fallbackMessage(for announcement: PatchySwiftMinerCampaignAnnouncement) -> String {
        "New SwiftMiner campaign: \(announcement.gameName) - \(announcement.campaignName)"
    }

    static func embedJSON(
        for announcement: PatchySwiftMinerCampaignAnnouncement,
        target: PatchySourceTarget
    ) -> String {
        let color = PatchyEmbedAccent.discordColorInt(hex: target.embedColorHex, source: target.source)
        var campaignEmbed: [String: Any] = [
            "title": "New Drops campaign",
            "description": "**\(announcement.gameName)**\n\(announcement.campaignName)",
            "color": color,
            "fields": campaignFields(for: announcement),
            "footer": ["text": "SwiftMiner via Patchy"]
        ]
        if let url = validURLString(announcement.gameArtworkURL) {
            campaignEmbed["image"] = ["url": url]
        }

        var embeds = [campaignEmbed]
        for drop in announcement.dropArtwork.prefix(3) {
            guard let url = validURLString(drop.imageURL) else { continue }
            embeds.append([
                "title": drop.name,
                "color": color,
                "image": ["url": url]
            ])
        }

        let setupButton: [String: Any] = [
            "type": 2,
            "style": 2,
            "label": "Set up a miner",
            "emoji": ["name": "⛏️"],
            "custom_id": setupMinerCustomID
        ]
        let payload: [String: Any] = [
            "embeds": embeds,
            "components": [["type": 1, "components": [setupButton]]]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes]),
              let json = String(data: data, encoding: .utf8) else {
            return ""
        }
        return json
    }

    static func sampleAnnouncement(gameName: String) -> PatchySwiftMinerCampaignAnnouncement {
        let game = gameName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedGame = game.isEmpty ? "The Finals" : game
        return PatchySwiftMinerCampaignAnnouncement(
            eventId: "evt_patchy_swiftminer_test",
            campaignId: "campaign_patchy_test",
            campaignName: "\(resolvedGame) Twitch Drops",
            gameId: resolvedGame.lowercased().replacingOccurrences(of: " ", with: "-"),
            gameName: resolvedGame,
            status: "active",
            startsAt: nil,
            endsAt: nil,
            dropCount: 3,
            gameArtworkURL: nil,
            dropArtwork: [],
            occurredAt: nil
        )
    }

    private static func campaignFields(for announcement: PatchySwiftMinerCampaignAnnouncement) -> [[String: Any]] {
        var fields: [[String: Any]] = [
            ["name": "Status", "value": announcement.status.capitalized, "inline": true],
            ["name": "Drops", "value": "\(announcement.dropCount)", "inline": true]
        ]
        if let endsAt = discordTimestamp(from: announcement.endsAt) {
            fields.append(["name": "Ends", "value": endsAt, "inline": true])
        }
        return fields
    }

    private static func discordTimestamp(from isoString: String?) -> String? {
        guard let date = parseDate(isoString) else { return nil }
        return "<t:\(Int(date.timeIntervalSince1970)):R>"
    }

    private static func parseDate(_ isoString: String?) -> Date? {
        guard let isoString = isoString?.trimmingCharacters(in: .whitespacesAndNewlines), !isoString.isEmpty else {
            return nil
        }
        if let date = ISO8601DateFormatter().date(from: isoString) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: isoString)
    }

    private static func validURLString(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: value),
              ["http", "https"].contains(url.scheme?.lowercased()) else {
            return nil
        }
        return url.absoluteString
    }

    private static func normalizedGame(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
    }
}
