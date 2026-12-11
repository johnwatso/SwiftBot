import XCTest
import ImageIO
@testable import SwiftBot

final class GameAnnouncementRendererTests: XCTestCase {

    // MARK: - Rank tiers

    func testFinalsRankIndexResolvesToNamedDivision() {
        let ladder: [(Int, String)] = [(1, "Bronze 4"), (4, "Bronze 1"), (5, "Silver 4"), (12, "Gold 1"), (13, "Platinum 4"), (20, "Diamond 1"), (21, "Ruby")]
        for (index, name) in ladder {
            XCTAssertEqual(GameID.theFinals.rankTier(index: index, score: nil, league: nil)?.name, name, "index \(index)")
        }
    }

    func testTierAcceptsStoredFullNameAsLeague() {
        // Baselines now store "Gold 1"; reading it back must still match the league.
        XCTAssertEqual(GameID.theFinals.rankTier(index: 12, score: 28_160, league: "Gold 1")?.name, "Gold 1")
    }

    func testIndexThatContradictsLeagueFallsBackToScore() {
        XCTAssertEqual(GameID.theFinals.rankTier(index: 2, score: 28_160, league: "Gold")?.name, "Gold 1")
    }

    func testLeagueAloneIsShownUndivided() {
        XCTAssertEqual(GameID.theFinals.rankTier(index: nil, score: nil, league: "Platinum")?.name, "Platinum")
    }

    func testProgressTowardsNextDivision() throws {
        let tier = try XCTUnwrap(GameID.theFinals.rankTier(index: 12, score: 28_160, league: "Gold"))
        XCTAssertEqual(tier.nextName, "Platinum 4")
        XCTAssertEqual(try XCTUnwrap(tier.progress(score: 28_160)), 0.264, accuracy: 0.001)
        XCTAssertNil(tier.progress(score: 31_000), "A score outside the band shows no bar")
    }

    func testZeroScoreWithoutRankDataHasNoTier() {
        let change = GameRankChange(
            targetID: UUID(), game: .theFinals, provider: .finalsID, destinationChannelID: "c",
            playerID: "p", displayName: "Tyr", season: "", rankName: nil, previousScore: 0, currentScore: 0
        )
        XCTAssertNil(change.currentTier, "A metrics-only profile is not Bronze 4")
    }

    func testRankTierMetricFormatsAsDivisionName() {
        XCTAssertEqual(GameID.theFinals.formattedMetric(.rankTier, 12), "Gold 1")
        XCTAssertEqual(GameID.theFinals.formattedMetric(.wins, 12), "12")
    }

    // MARK: - Rendering

    private func promotion() -> GameRankChange {
        GameRankChange(
            targetID: UUID(), game: .theFinals, provider: .finalsID, destinationChannelID: "c",
            playerID: "tyr#1234", displayName: "Tyr", season: "s11", rankName: "Gold 1",
            previousScore: 27_300, currentScore: 28_160,
            metricChanges: [
                GameMetricChange(metric: .rankedScore, previous: 27_300, current: 28_160),
                GameMetricChange(metric: .rankTier, previous: 11, current: 12)
            ],
            previousRankName: "Gold 2",
            previousMetrics: GameMetricSet([.rankTier: 11, .leaderboardPosition: 58_070]),
            currentMetrics: GameMetricSet([.rankTier: 12, .leaderboardPosition: 56_866]),
            discordUserID: "412378964087275541"
        )
    }

    func testAllDivisionsShareSixLeagueEmojiNamesWithoutChangingRankText() throws {
        var names: Set<String> = []
        for index in 1...21 {
            let tier = try XCTUnwrap(GameID.theFinals.rankTier(index: index, score: nil, league: nil))
            names.insert(tier.finalsEmojiName)
            XCTAssertEqual(tier.finalsEmojiName, "swiftbot_tf_" + tier.league.lowercased())
            if let division = tier.division { XCTAssertTrue(tier.name.hasSuffix(" \(division)")) }
        }
        XCTAssertEqual(names, Set(TheFinalsRankLadder.emojiAssetNames.map(TheFinalsRankLadder.emojiName)))
        XCTAssertEqual(names.count, 6)
    }

    func testSixLeagueRankAssetsAreBundledAndResizeForDiscord() throws {
        XCTAssertEqual(TheFinalsRankLadder.emojiAssetNames.count, 6)
        for asset in TheFinalsRankLadder.emojiAssetNames {
            let url = try XCTUnwrap(Bundle.main.url(forResource: asset, withExtension: "png", subdirectory: "admin/assets/ranks/the-finals"))
            let resized = try XCTUnwrap(TheFinalsRankLadder.emojiPNG(Data(contentsOf: url)))
            XCTAssertLessThan(resized.count, 256 * 1024)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(resized as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, 128)
            XCTAssertEqual(image.height, 128)
        }
        XCTAssertNil(TheFinalsRankLadder.emojiPNG(Data([1, 2, 3])))
    }

    func testInstalledRankEmojiIsUsedWithSafeFallback() throws {
        let name = "swiftbot_tf_gold"
        let token = "<:\(name):987654321012345678>"
        for layout in [GameAnnouncementStyle.Layout.card, .compact, .minimal] {
            var style = GameAnnouncementStyle()
            style.layout = layout
            let messages = GameAnnouncementRenderer.rankUpdateMessages(changes: [promotion(), promotion()], checkedAt: Date(), style: style, rankEmojis: [name: token])
            let json = String(decoding: try JSONSerialization.data(withJSONObject: messages[0].payload), as: UTF8.self)
            XCTAssertTrue(json.contains(token), json)
            let fallback = GameAnnouncementRenderer.rankUpdateMessages(changes: [promotion()], checkedAt: Date(), style: style, rankEmojis: [name: "<:wrong:987654321012345678>"])
            XCTAssertFalse(String(describing: fallback[0].payload).contains("<:wrong:"))
            style.sharedStats.remove(.rankTier)
            let hidden = GameAnnouncementRenderer.rankUpdateMessages(changes: [promotion()], checkedAt: Date(), style: style, rankEmojis: [name: token])
            XCTAssertFalse(String(describing: hidden[0].payload).contains(token))
        }
    }

    func testCardAnnouncesPromotionWithTierColourAndProgress() throws {
        let messages = GameAnnouncementRenderer.rankUpdateMessages(
            changes: [promotion()], checkedAt: Date(), style: GameAnnouncementStyle()
        )
        let embed = try XCTUnwrap((messages.first?.payload["embeds"] as? [[String: Any]])?.first)
        XCTAssertEqual(embed["title"] as? String, "THE FINALS · Ranked update")
        XCTAssertEqual(embed["color"] as? Int, 0xF1C40F)
        let description = try XCTUnwrap(embed["description"] as? String)
        XCTAssertTrue(description.contains("Gold 1"), description)
        XCTAssertTrue(description.contains("1,840 SR to Platinum 4"), description)
        XCTAssertTrue(description.contains("▲ Rank up: Gold 2 → Gold 1"), description)
        XCTAssertTrue(description.contains("Leaderboard #56,866 (▲ up 1,204)"), description)

    }

    func testCardCombinesTwelvePlayersIntoOnePost() {
        let changes = (0..<12).map { _ in promotion() }
        let messages = GameAnnouncementRenderer.rankUpdateMessages(changes: changes, checkedAt: Date(), style: GameAnnouncementStyle())
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.flatMap(\.targetIDs).count, 12)
    }

    func testMentionsOnlyWhenEnabledAndNeverParseEveryone() throws {
        var style = GameAnnouncementStyle()
        let quiet = try XCTUnwrap(GameAnnouncementRenderer.rankUpdateMessages(changes: [promotion()], checkedAt: Date(), style: style).first)
        XCTAssertNil(quiet.payload["content"])

        style.mentionPlayer = true
        let loud = try XCTUnwrap(GameAnnouncementRenderer.rankUpdateMessages(changes: [promotion()], checkedAt: Date(), style: style).first)
        XCTAssertEqual(loud.payload["content"] as? String, "<@412378964087275541>")
        let allowed = try XCTUnwrap(loud.payload["allowed_mentions"] as? [String: Any])
        XCTAssertEqual((allowed["parse"] as? [String])?.isEmpty, true)
        XCTAssertEqual(allowed["users"] as? [String], ["412378964087275541"])
    }

    func testTitleTemplateFillsPlaceholders() throws {
        var style = GameAnnouncementStyle()
        style.rankTitleTemplate = "{player} hit {rank} ({delta} {unit})"
        XCTAssertEqual(GameAnnouncementRenderer.rankTitle(promotion(), style: style), "Tyr hit Gold 1 (+860 SR)")
    }

    func testMinimalLayoutIsPlainText() throws {
        var style = GameAnnouncementStyle()
        style.layout = .minimal
        let message = try XCTUnwrap(GameAnnouncementRenderer.rankUpdateMessages(changes: [promotion()], checkedAt: Date(), style: style).first)
        XCTAssertNil(message.payload["embeds"])
        let content = try XCTUnwrap(message.payload["content"] as? String)
        XCTAssertTrue(content.contains("▲ Rank up") && content.contains("Gold 1"), content)
    }

    func testCustomAccentColour() throws {
        var style = GameAnnouncementStyle()
        style.accent = .custom
        style.customColor = "#123ABC"
        let embed = GameAnnouncementRenderer.rankCard(promotion(), checkedAt: Date(), style: style)
        XCTAssertEqual(embed["color"] as? Int, 0x123ABC)
    }

    func testStyleDecodesWithMissingFieldsAndNormalizesBadColour() throws {
        var style = try JSONDecoder().decode(GameAnnouncementStyle.self, from: Data(#"{"layout":"minimal","customColor":"nope"}"#.utf8))
        XCTAssertEqual(style.layout, .minimal)
        XCTAssertTrue(style.showProgress)
        style.normalize()
        XCTAssertNotNil(style.customColorValue)
    }
    // MARK: - Sharing

    func testUnsharedStatsStayOffThePost() throws {
        var style = GameAnnouncementStyle()
        style.sharedStats.remove(.leaderboardPosition)
        style.sharedStats.remove(.rankTier)
        let embed = GameAnnouncementRenderer.rankCard(promotion(), checkedAt: Date(), style: style)
        let text = [embed["title"], embed["description"]].compactMap { $0 as? String }.joined()
            + ((embed["fields"] as? [[String: Any]]) ?? []).compactMap { $0["value"] as? String }.joined()
        XCTAssertFalse(text.contains("#56,866"), text)
        XCTAssertFalse(text.contains("Gold"), text)
        XCTAssertEqual(embed["title"] as? String, "THE FINALS · Ranked update")
    }

    func testSessionCardOnlySharesTickedStats() throws {
        var style = GameAnnouncementStyle()
        style.sharedStats = [.wins]
        var totals = GameSessionSummaryBuilder.Totals()
        totals.matches = 6; totals.wins = 2; totals.kills = 38; totals.deaths = 21; totals.damage = 21_430
        let end = Date()
        let payload = GameAnnouncementRenderer.sessionMessage(.init(
            session: GameSession(userID: "u", guildID: "g", gameName: "THE FINALS", startedAt: end.addingTimeInterval(-600), endedAt: end),
            displayName: "Tyr", game: .theFinals, providerName: "finals.id", totals: totals,
            rankName: "Gold 1", score: 28_160, rankIndex: 12
        ), style: style)
        let embed = try XCTUnwrap((payload["embeds"] as? [[String: Any]])?.first)
        let names = ((embed["fields"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
        XCTAssertEqual(names, ["Wins"])
        XCTAssertEqual(embed["description"] as? String, "Duration: 10m")
    }

    func testLegacyShowSwitchesMigrateToSharedStats() throws {
        let style = try JSONDecoder().decode(
            GameAnnouncementStyle.self,
            from: Data(#"{"showLeaderboard":false,"showStats":false}"#.utf8)
        )
        XCTAssertEqual(style.sharedStats, [.rankTier, .rankedScore])
        XCTAssertEqual(style.announceOn, [.rankedScore, .rankTier])
    }

    func testStyleRoundTrips() throws {
        var style = GameAnnouncementStyle()
        style.announceOn = [.killDeathRatio]
        style.sharedStats = [.wins, .damage]
        let decoded = try JSONDecoder().decode(GameAnnouncementStyle.self, from: JSONEncoder().encode(style))
        XCTAssertEqual(decoded, style)
    }

    // MARK: - Recording

    func testStatsFileFromBeforeSessionsStillLoads() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stats-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        // No sessionHistory or backfilledCommandLog keys, as an older build wrote it.
        try Data(#"{"days":{},"rankHistory":{"p":{"displayName":"Tyr","game":"THE FINALS","points":[{"date":"2026-10-01T00:00:00Z","score":28000,"rankName":"Gold"}]}}}"#.utf8).write(to: url)
        let store = CommunityStatsStore(url: url)
        let history = await store.rankHistory(since: .distantPast)
        XCTAssertEqual(history["p"]?.points.count, 1, "An older file must not be discarded")
    }

    func testEveryStatIsRecordedWithTheRankPoint() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stats-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = CommunityStatsStore(url: url)
        await store.recordRank(
            playerID: "p", displayName: "Tyr", game: "THE FINALS", score: 28_160, rankName: "Gold 1",
            metrics: GameMetricSet([.rankedScore: 28_160, .rankTier: 12, .leaderboardPosition: 56_866])
        )
        // Same SR, but the leaderboard moved: still worth a point.
        await store.recordRank(
            playerID: "p", displayName: "Tyr", game: "THE FINALS", score: 28_160, rankName: "Gold 1",
            metrics: GameMetricSet([.rankedScore: 28_160, .rankTier: 12, .leaderboardPosition: 55_000])
        )
        let points = await store.rankHistory(since: .distantPast)["p"]?.points ?? []
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points.last?.metrics?["leaderboardPosition"], 55_000)
    }
    func testAllLayoutsRespectDiscordLimitsAndKeepEveryPlayer() throws {
        let changes = (0..<100).map { index in
            GameRankChange(targetID: UUID(), game: .theFinals, provider: .finalsID, destinationChannelID: "c",
                playerID: "p\(index)", displayName: String(repeating: "😀", count: 50) + "\(index)", season: "s12",
                rankName: "Platinum 4", previousScore: 30_000, currentScore: 30_172,
                previousMetrics: GameMetricSet([.leaderboardPosition: 40_563]),
                currentMetrics: GameMetricSet([.leaderboardPosition: 40_470]))
        }
        for layout in GameAnnouncementStyle.Layout.allCases {
            var style = GameAnnouncementStyle(); style.layout = layout
            let messages = GameAnnouncementRenderer.rankUpdateMessages(changes: changes, checkedAt: Date(), style: style)
            XCTAssertEqual(Set(messages.flatMap(\.targetIDs)), Set(changes.map(\.targetID)))
            XCTAssertEqual(messages.flatMap(\.targetIDs).count, changes.count)
            for message in messages {
                XCTAssertLessThanOrEqual((message.payload["content"] as? String ?? "").utf16.count, 2000)
                let embeds = message.payload["embeds"] as? [[String: Any]] ?? []
                XCTAssertLessThanOrEqual(embeds.count, 10)
                XCTAssertLessThanOrEqual(GameAnnouncementRenderer.embedTextLength(embeds), 6000)
                for embed in embeds {
                    XCTAssertLessThanOrEqual((embed["description"] as? String ?? "").utf16.count, 4096)
                    let fields = embed["fields"] as? [[String: Any]] ?? []
                    XCTAssertLessThanOrEqual(fields.count, 25)
                    for field in fields {
                        XCTAssertLessThanOrEqual((field["value"] as? String ?? "").utf16.count, 1024)
                    }
                }
            }
        }
    }

    func testCombinedPostHasOneTitleFooterAndSectionsWithRankIcons() throws {
        let changes = GameAnnouncementRenderer.combinedSamples(first: promotion())
        for layout in [GameAnnouncementStyle.Layout.card, .compact] {
            var style = GameAnnouncementStyle(); style.layout = layout
            let messages = GameAnnouncementRenderer.rankUpdateMessages(changes: changes, checkedAt: Date(), style: style)
            XCTAssertEqual(messages.count, 1)
            let embeds = try XCTUnwrap(messages[0].payload["embeds"] as? [[String: Any]])
            XCTAssertEqual(embeds.filter { $0["title"] != nil }.count, 1)
            XCTAssertEqual(embeds.filter { $0["footer"] != nil }.count, 1)
            let text = String(data: try JSONSerialization.data(withJSONObject: embeds), encoding: .utf8)!
            for name in ["Tyr", "Max (sample)", "Sam (sample)", "Platinum 4", "Silver 1"] { XCTAssertTrue(text.contains(name), text) }
            XCTAssertTrue(text.contains("💠") && text.contains("🥈"), text)
        }
    }

    func testDifferentDestinationsNeverCombine() {
        let first = promotion()
        let other = GameRankChange(targetID: UUID(), game: first.game, provider: first.provider,
            destinationChannelID: "other", playerID: "other", displayName: "Other", season: first.season,
            rankName: nil, previousScore: 30_000, currentScore: 30_100)
        let messages = GameAnnouncementRenderer.rankUpdateMessages(changes: [first, other], checkedAt: Date(), style: GameAnnouncementStyle())
        XCTAssertEqual(messages.count, 2)
        XCTAssertTrue(messages.allSatisfy { $0.targetIDs.count == 1 })
    }

    func testSharingHidesProgressIconsLeaderboardAndTemplateValues() throws {
        var style = GameAnnouncementStyle()
        style.sharedStats = []
        style.rankTitleTemplate = "{rank} {score} {delta} {leaderboard}"
        let message = try XCTUnwrap(GameAnnouncementRenderer.rankUpdateMessages(changes: [promotion()], checkedAt: Date(), style: style).first)
        let text = String(data: try JSONSerialization.data(withJSONObject: message.payload), encoding: .utf8)!
        for hidden in ["Gold", "28,160", "56,866", "🥇", "█"] { XCTAssertFalse(text.contains(hidden), text) }
    }

    func testLossAndTopRankDoNotInventNextThreshold() throws {
        let loss = GameRankChange(targetID: UUID(), game: .theFinals, provider: .finalsID, destinationChannelID: "c",
            playerID: "loss", displayName: "Loss", season: "s12", rankName: "Gold 1", previousScore: 30_100, currentScore: 29_900,
            previousRankName: "Platinum 4", previousMetrics: GameMetricSet([.rankTier: 13]), currentMetrics: GameMetricSet([.rankTier: 12]))
        let embed = GameAnnouncementRenderer.rankCard(loss, checkedAt: Date(), style: GameAnnouncementStyle())
        let text = try XCTUnwrap(embed["description"] as? String)
        XCTAssertTrue(text.contains("▼ Rank down")); XCTAssertTrue(text.contains("-200 SR"))
        let ruby = GameRankChange(targetID: UUID(), game: .theFinals, provider: .finalsID, destinationChannelID: "c",
            playerID: "ruby", displayName: "Ruby", season: "s12", rankName: "Ruby", previousScore: 60_000, currentScore: 60_100,
            currentMetrics: GameMetricSet([.rankTier: 21]))
        let rubyText = GameAnnouncementRenderer.rankCard(ruby, checkedAt: Date(), style: GameAnnouncementStyle())["description"] as? String ?? ""
        XCTAssertFalse(rubyText.contains(" SR to "))
    }

    func testDeliveryIntentSurvivesRestartAndLimitsNonceRetries() throws {
        var state = GameTrackingRuntimeState()
        let now = Date()
        var post = GameRankPendingPost(channelID: "c", style: GameAnnouncementStyle(), players: [], payload: Data("{}".utf8), baselines: [:])
        XCTAssertTrue(post.canRetry(at: now))
        post.attemptedAt = now
        state.pendingRankPosts = [post]
        let restored = try JSONDecoder().decode(GameTrackingRuntimeState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(restored.pendingRankPosts[0].nonce, post.nonce)
        XCTAssertEqual(restored.pendingRankPosts[0].payload, post.payload)
        XCTAssertTrue(restored.pendingRankPosts[0].canRetry(at: now.addingTimeInterval(60)))
        XCTAssertFalse(restored.pendingRankPosts[0].canRetry(at: now.addingTimeInterval(121)))
        XCTAssertFalse(restored.pendingRankPosts[0].canRetry(at: now.addingTimeInterval(-1)))
        let legacy = try JSONDecoder().decode(GameTrackingRuntimeState.self, from: Data("{}".utf8))
        XCTAssertTrue(legacy.pendingRankPosts.isEmpty)
    }

    func testOnlyAcknowledgedChunkAdvancesBaselinesAndAckIsIdempotent() throws {
        let snapshot = GameRankSnapshot(game: .theFinals, provider: .finalsID, playerID: "p", displayName: "P",
            season: "s12", rankName: "Platinum 4", score: 30_172, updatedAt: nil)
        let baseline = GameRankBaseline(snapshot: snapshot, displayName: "P", recordedAt: Date())
        let first = GameRankPendingPost(channelID: "c", style: GameAnnouncementStyle(), players: [], payload: Data("{}".utf8), baselines: ["first": baseline])
        let second = GameRankPendingPost(channelID: "c", style: GameAnnouncementStyle(), players: [], payload: Data("{}".utf8), baselines: ["second": baseline])
        var state = GameTrackingRuntimeState()
        state.pendingRankPosts = [first, second]
        XCTAssertTrue(state.acknowledgeRankPost(nonce: first.nonce))
        XCTAssertFalse(state.acknowledgeRankPost(nonce: first.nonce))
        XCTAssertNotNil(state.baselinesByTargetID["first"])
        XCTAssertNil(state.baselinesByTargetID["second"])
        XCTAssertEqual(state.pendingRankPosts, [second])
        let sent = try second.discordPayload()
        let retried = try JSONDecoder().decode(GameRankPendingPost.self, from: JSONEncoder().encode(second)).discordPayload()
        XCTAssertEqual(sent["nonce"] as? String, retried["nonce"] as? String)
        XCTAssertEqual(retried["enforce_nonce"] as? Bool, true)
    }

    func testCorruptDeliveryStateCannotBeSilentlyResetBeforeSend() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not JSON".utf8).write(to: url)
        let store = GameTrackingStateStore(url: url)
        do { _ = try await store.loadForDelivery(); XCTFail("Corrupt intent must block sending") }
        catch { /* The original journal stays intact for recovery. */ }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "not JSON")
    }

    func testSessionTitleStatsAreNotRepeatedAsFieldsAndHiddenValuesStayHidden() throws {
        var style = GameAnnouncementStyle()
        style.sessionTitleTemplate = "{player}: {matches} matches, {wins} wins in {duration}"
        style.sharedStats = [.matchesPlayed]
        var totals = GameSessionSummaryBuilder.Totals(); totals.matches = 6; totals.wins = 2
        let now = Date()
        let context = GameAnnouncementRenderer.SessionContext(
            session: GameSession(userID: "u", guildID: "g", gameName: "THE FINALS", startedAt: now.addingTimeInterval(-600), endedAt: now),
            displayName: "P", game: .theFinals, providerName: "finals.id", totals: totals, rankName: nil, score: nil, rankIndex: nil)
        let payload = GameAnnouncementRenderer.sessionMessage(context, style: style)
        let embed = try XCTUnwrap((payload["embeds"] as? [[String: Any]])?.first)
        XCTAssertEqual(embed["title"] as? String, "P: 6 matches,  wins in 10m")
        XCTAssertEqual(embed["description"] as? String, "")
        XCTAssertTrue((embed["fields"] as? [[String: Any]] ?? []).isEmpty)
    }

    func testSessionHistoryAndBaselineClearPreservePreparedRankPosts() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = GameTrackingStateStore(url: url)
        let post = GameRankPendingPost(channelID: "c", style: GameAnnouncementStyle(), players: [], payload: Data("{}".utf8), baselines: [:])
        var state = GameTrackingRuntimeState(); state.pendingRankPosts = [post]
        try await store.save(state)
        _ = try await store.appendHistory(GameTrackingHistoryEntry(timestamp: Date(), kind: .sessionEnded, title: "Session", detail: "P"))
        _ = try await store.clearBaseline(for: "p")
        let restored = try await store.loadForDelivery()
        XCTAssertEqual(restored.pendingRankPosts, [post])
        XCTAssertEqual(restored.history.first?.title, "Session")
    }

    func testPlayerHeadingsShowLinkedAccountWithoutEnablingPings() throws {
        for layout in GameAnnouncementStyle.Layout.allCases {
            var style = GameAnnouncementStyle(); style.layout = layout
            let message = try XCTUnwrap(GameAnnouncementRenderer.rankUpdateMessages(changes: [promotion()], checkedAt: Date(), style: style).first)
            let json = String(data: try JSONSerialization.data(withJSONObject: message.payload), encoding: .utf8)!
            XCTAssertTrue(json.contains("Tyr | <@412378964087275541>"), json)
            let allowed = try XCTUnwrap(message.payload["allowed_mentions"] as? [String: Any])
            XCTAssertEqual(allowed["users"] as? [String], [])
            XCTAssertEqual(allowed["parse"] as? [String], [])
        }
        let unlinked = GameAnnouncementRenderer.combinedSamples(first: promotion())[1]
        let embed = GameAnnouncementRenderer.rankCard(unlinked, checkedAt: Date(), style: GameAnnouncementStyle())
        XCTAssertFalse((embed["description"] as? String ?? "").contains(" | "))
    }

}
