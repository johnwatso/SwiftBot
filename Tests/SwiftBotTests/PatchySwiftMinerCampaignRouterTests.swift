import XCTest
@testable import SwiftBot

final class PatchySwiftMinerCampaignRouterTests: XCTestCase {
    func testDecodesCampaignAnnouncementAndBuildsLimitedArtworkEmbeds() throws {
        let body = """
        {
          "eventId": "evt_campaign_1",
          "eventType": "swiftminer.campaignAnnounced",
          "data": {
            "campaignId": "campaign-1",
            "campaignName": "Finals Launch Drops",
            "gameId": "game-finals",
            "gameName": "The Finals",
            "status": "active",
            "startsAt": "2026-06-18T01:00:00Z",
            "endsAt": "2026-06-20T01:00:00Z",
            "dropCount": 4,
            "gameArtworkURL": "https://cdn.example.com/finals.png",
            "dropArtwork": [
              { "dropId": "drop-1", "name": "One", "imageURL": "https://cdn.example.com/one.png" },
              { "dropId": "drop-2", "name": "Two", "imageURL": "https://cdn.example.com/two.png" },
              { "dropId": "drop-3", "name": "Three", "imageURL": "https://cdn.example.com/three.png" },
              { "dropId": "drop-4", "name": "Four", "imageURL": "https://cdn.example.com/four.png" }
            ]
          }
        }
        """.data(using: .utf8)!

        let announcement = try PatchySwiftMinerCampaignRouter.decodeAnnouncement(from: body)
        let matchingTarget = PatchySourceTarget(
            source: .swiftMiner,
            swiftMinerGameName: "the finals",
            embedColorHex: "#00A7D8",
            channelId: "channel-1"
        )
        let otherTarget = PatchySourceTarget(
            source: .swiftMiner,
            swiftMinerGameName: "Valorant",
            channelId: "channel-1"
        )

        XCTAssertTrue(PatchySwiftMinerCampaignRouter.target(matchingTarget, matches: announcement))
        XCTAssertFalse(PatchySwiftMinerCampaignRouter.target(otherTarget, matches: announcement))
        for partial in ["the", "finals", "The finlas"] {
            let target = PatchySourceTarget(source: .swiftMiner, swiftMinerGameName: partial, channelId: "channel-1")
            XCTAssertFalse(PatchySwiftMinerCampaignRouter.target(target, matches: announcement), partial)
        }
        XCTAssertEqual(announcement.dropArtwork.count, 3)

        let embedJSON = PatchySwiftMinerCampaignRouter.embedJSON(for: announcement, target: matchingTarget)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(embedJSON.utf8)) as? [String: Any])
        let embeds = try XCTUnwrap(payload["embeds"] as? [[String: Any]])

        XCTAssertEqual(embeds.count, 4)
        XCTAssertEqual(embeds[0]["title"] as? String, "New Drops campaign")
        XCTAssertEqual((embeds[0]["image"] as? [String: Any])?["url"] as? String, "https://cdn.example.com/finals.png")
        XCTAssertEqual(embeds[1]["title"] as? String, "One")
        XCTAssertEqual(embeds[3]["title"] as? String, "Three")

        let rows = try XCTUnwrap(payload["components"] as? [[String: Any]])
        let button = try XCTUnwrap((rows.first?["components"] as? [[String: Any]])?.first)
        XCTAssertEqual(button["custom_id"] as? String, PatchySwiftMinerCampaignRouter.setupMinerCustomID)
        XCTAssertEqual(button["label"] as? String, "Set up a miner")
    }

    func testRememberSkipsRedeliveredCampaignsAndListsEachGameOnce() {
        func campaign(_ id: String, game: String) -> PatchySwiftMinerCampaignAnnouncement {
            PatchySwiftMinerCampaignAnnouncement(
                eventId: "evt_\(id)", campaignId: id, campaignName: "\(game) \(id)",
                gameId: game.lowercased(), gameName: game, status: "active",
                startsAt: nil, endsAt: nil, dropCount: 1, gameArtworkURL: nil,
                dropArtwork: [], occurredAt: nil
            )
        }

        var campaigns: [PatchySwiftMinerCampaignAnnouncement] = []
        XCTAssertTrue(PatchySwiftMinerCampaignRouter.remember(campaign("a", game: "THE FINALS"), in: &campaigns))
        XCTAssertTrue(PatchySwiftMinerCampaignRouter.remember(campaign("b", game: "Rust"), in: &campaigns))
        XCTAssertTrue(PatchySwiftMinerCampaignRouter.remember(campaign("c", game: "THE FINALS"), in: &campaigns))
        XCTAssertFalse(PatchySwiftMinerCampaignRouter.remember(campaign("b", game: "Rust"), in: &campaigns))

        XCTAssertEqual(campaigns.map(\.campaignId), ["b", "c", "a"])
        XCTAssertEqual(PatchySwiftMinerCampaignRouter.knownGames(from: campaigns).map(\.gameName), ["Rust", "THE FINALS"])

        let target = PatchySourceTarget(source: .swiftMiner, swiftMinerGameName: "the finals", channelId: "channel-1")
        XCTAssertEqual(PatchySwiftMinerCampaignRouter.latestCampaign(for: target, in: campaigns)?.campaignId, "c")
    }

    private let now = ISO8601DateFormatter().date(from: "2026-12-11T01:00:00Z")!

    private func campaign(
        _ id: String,
        game: String,
        endsAt: String? = "2026-12-26T10:00:00Z"
    ) -> PatchySwiftMinerCampaignAnnouncement {
        PatchySwiftMinerCampaignAnnouncement(
            eventId: "evt_\(id)", campaignId: id, campaignName: "\(game) \(id)",
            gameId: game.lowercased(), gameName: game, status: "active",
            startsAt: nil, endsAt: endsAt, dropCount: 1, gameArtworkURL: nil,
            dropArtwork: [], occurredAt: nil
        )
    }

    private func finalsTarget(lastRunAt: Date? = nil) -> PatchySourceTarget {
        var target = PatchySourceTarget(source: .swiftMiner, swiftMinerGameName: "THE FINALS", channelId: "channel-1")
        target.lastRunAt = lastRunAt
        return target
    }

    func testTargetAddedAfterAnnouncementBackfillsNewestActiveCampaignOnce() {
        // Newest first, as remembered: an active campaign announced before
        // the target existed, and an older one for the same game.
        let campaigns = [
            campaign("rust-1", game: "Rust"),
            campaign("finals-new", game: "THE FINALS"),
            campaign("finals-old", game: "THE FINALS")
        ]
        let target = finalsTarget()
        var record: [String: [String]] = [:]

        PatchySwiftMinerCampaignRouter.seedPostedRecordIfNeeded(for: target, campaigns: campaigns, in: &record)
        XCTAssertEqual(record[target.id.uuidString], [], "A target that never posted starts with nothing posted.")

        let backfill = PatchySwiftMinerCampaignRouter.backfillCampaign(for: target, in: campaigns, posted: record, now: now)
        XCTAssertEqual(backfill?.campaignId, "finals-new")

        PatchySwiftMinerCampaignRouter.recordPosted("finals-new", target: target, in: &record)
        XCTAssertNil(
            PatchySwiftMinerCampaignRouter.backfillCampaign(for: target, in: campaigns, posted: record, now: now),
            "Once posted, the newest campaign isn't posted again, and an older one never follows it."
        )
    }

    func testBackfillSkipsEndedUndatedDisabledAndUnroutedTargets() {
        let ended = [campaign("finals-ended", game: "THE FINALS", endsAt: "2026-12-10T00:00:00Z")]
        let undated = [campaign("finals-undated", game: "THE FINALS", endsAt: nil)]
        let active = [campaign("finals-active", game: "THE FINALS", endsAt: "2026-12-26T10:00:00.000Z")]
        let target = finalsTarget()

        XCTAssertNil(PatchySwiftMinerCampaignRouter.backfillCampaign(for: target, in: ended, posted: [:], now: now))
        XCTAssertNil(PatchySwiftMinerCampaignRouter.backfillCampaign(for: target, in: undated, posted: [:], now: now))
        XCTAssertEqual(
            PatchySwiftMinerCampaignRouter.backfillCampaign(for: target, in: active, posted: [:], now: now)?.campaignId,
            "finals-active",
            "Fractional-second end dates still count as active."
        )

        var disabled = target
        disabled.isEnabled = false
        XCTAssertNil(PatchySwiftMinerCampaignRouter.backfillCampaign(for: disabled, in: active, posted: [:], now: now))

        var noChannel = target
        noChannel.channelId = "  "
        XCTAssertNil(PatchySwiftMinerCampaignRouter.backfillCampaign(for: noChannel, in: active, posted: [:], now: now))

        var otherGame = target
        otherGame.swiftMinerGameName = "Rust"
        XCTAssertNil(PatchySwiftMinerCampaignRouter.backfillCampaign(for: otherGame, in: active, posted: [:], now: now))

        var steam = target
        steam.source = .steam
        XCTAssertNil(PatchySwiftMinerCampaignRouter.backfillCampaign(for: steam, in: active, posted: [:], now: now))
    }

    func testPostedCampaignsAreDedupedPerTargetNotGlobally() {
        let campaigns = [campaign("finals-1", game: "THE FINALS")]
        let first = finalsTarget()
        let second = finalsTarget()
        var record: [String: [String]] = [:]

        PatchySwiftMinerCampaignRouter.recordPosted("finals-1", target: first, in: &record)

        XCTAssertTrue(PatchySwiftMinerCampaignRouter.hasPosted("finals-1", target: first, in: record))
        XCTAssertFalse(PatchySwiftMinerCampaignRouter.hasPosted("finals-1", target: second, in: record))
        XCTAssertNil(PatchySwiftMinerCampaignRouter.backfillCampaign(for: first, in: campaigns, posted: record, now: now))
        XCTAssertEqual(
            PatchySwiftMinerCampaignRouter.backfillCampaign(for: second, in: campaigns, posted: record, now: now)?.campaignId,
            "finals-1",
            "A redelivery or backfill still reaches the target that hasn't posted it."
        )

        // Recording again keeps one entry, newest first, within the limit.
        PatchySwiftMinerCampaignRouter.recordPosted("finals-2", target: first, in: &record)
        PatchySwiftMinerCampaignRouter.recordPosted("finals-1", target: first, in: &record)
        XCTAssertEqual(record[first.id.uuidString], ["finals-1", "finals-2"])
        for index in 0..<(PatchySwiftMinerCampaignRouter.postedCampaignLimit + 5) {
            PatchySwiftMinerCampaignRouter.recordPosted("bulk-\(index)", target: first, in: &record)
        }
        XCTAssertEqual(record[first.id.uuidString]?.count, PatchySwiftMinerCampaignRouter.postedCampaignLimit)
    }

    func testTargetThatPostedBeforeRecordsExistedIsSeededAsCaughtUp() {
        let campaigns = [
            campaign("finals-new", game: "THE FINALS"),
            campaign("rust-1", game: "Rust"),
            campaign("finals-old", game: "THE FINALS")
        ]
        let target = finalsTarget(lastRunAt: now.addingTimeInterval(-3600))
        var record: [String: [String]] = [:]

        PatchySwiftMinerCampaignRouter.seedPostedRecordIfNeeded(for: target, campaigns: campaigns, in: &record)

        XCTAssertEqual(record[target.id.uuidString], ["finals-new", "finals-old"])
        XCTAssertNil(
            PatchySwiftMinerCampaignRouter.backfillCampaign(for: target, in: campaigns, posted: record, now: now),
            "Upgrading must not repost what the old global dedupe already sent."
        )

        // An existing record is never reseeded.
        PatchySwiftMinerCampaignRouter.seedPostedRecordIfNeeded(
            for: target,
            campaigns: [campaign("finals-newer", game: "THE FINALS")] + campaigns,
            in: &record
        )
        XCTAssertEqual(record[target.id.uuidString], ["finals-new", "finals-old"])
    }

    func testPruneDropsRecordsForDeletedTargets() {
        let kept = finalsTarget()
        let deleted = finalsTarget()
        var record: [String: [String]] = [:]
        PatchySwiftMinerCampaignRouter.recordPosted("finals-1", target: kept, in: &record)
        PatchySwiftMinerCampaignRouter.recordPosted("finals-1", target: deleted, in: &record)

        PatchySwiftMinerCampaignRouter.pruneRecord(&record, keeping: [kept])

        XCTAssertEqual(Array(record.keys), [kept.id.uuidString])
    }

    func testPatchySettingsWithoutPostedRecordStillDecode() throws {
        // Settings saved by 2.0 have no posted record.
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(PatchySettings())) as? [String: Any]
        )
        object.removeValue(forKey: "swiftMinerPostedCampaigns")
        let decoded = try JSONDecoder().decode(
            PatchySettings.self,
            from: JSONSerialization.data(withJSONObject: object)
        )
        XCTAssertNil(decoded.swiftMinerPostedCampaigns)

        var settings = decoded
        settings.swiftMinerPostedCampaigns = ["target": ["finals-1"]]
        let roundTripped = try JSONDecoder().decode(PatchySettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(roundTripped.swiftMinerPostedCampaigns, ["target": ["finals-1"]])
    }
}
