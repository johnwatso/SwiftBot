import XCTest
@testable import SwiftBot

final class ReplayTests: XCTestCase {

    // MARK: Periods

    func testPeriodKeysParseAndRoundTrip() {
        XCTAssertEqual(ReplayPeriod(key: "2026"), .year(2026))
        XCTAssertEqual(ReplayPeriod(key: "2026-09"), .month(year: 2026, month: 9))
        XCTAssertEqual(ReplayPeriod(key: "2026-09")?.key, "2026-09")
        XCTAssertNil(ReplayPeriod(key: "2026-13"))
        XCTAssertNil(ReplayPeriod(key: "nonsense"))
        XCTAssertNil(ReplayPeriod(key: "1999"))
    }

    func testBucketsAreMonthsOfAYearAndDaysOfAMonth() {
        XCTAssertEqual(ReplayPeriod.year(2026).buckets().count, 12)
        XCTAssertEqual(ReplayPeriod.month(year: 2026, month: 2).buckets().count, 28)
        XCTAssertEqual(ReplayPeriod.month(year: 2028, month: 2).buckets().count, 29)
    }

    func testIntervalStopsAtNowWhileThePeriodIsRunning() {
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 2, hour: 12))!
        let year = ReplayPeriod.year(2026).interval(now: now)
        XCTAssertEqual(year.end, now)
        let september = ReplayPeriod.month(year: 2026, month: 9).interval(now: now)
        XCTAssertEqual(september.end, calendar.date(from: DateComponents(year: 2026, month: 10, day: 1)))
        XCTAssertEqual(ReplayPeriod.previousMonth(before: now), .month(year: 2026, month: 9))
        let january = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 10))!
        XCTAssertEqual(ReplayPeriod.previousMonth(before: january), .month(year: 2026, month: 12))
    }

    func testPreviousPeriodWrapsAcrossYears() {
        XCTAssertEqual(ReplayPeriod.month(year: 2027, month: 1).previous, .month(year: 2026, month: 12))
        XCTAssertEqual(ReplayPeriod.month(year: 2026, month: 9).previous, .month(year: 2026, month: 8))
        XCTAssertEqual(ReplayPeriod.year(2026).previous, .year(2025))
    }

    // MARK: Settings

    /// Rewind settings weren't part of BotSettings' coding keys, so turning
    /// Rewind on never survived a relaunch.
    func testRewindSettingsSurviveASaveAndLoad() throws {
        var settings = BotSettings()
        settings.rewind.isEnabled = true
        settings.rewind.retentionDays = 90
        settings.rewind.replayDMOptOutUserIDs = ["123"]
        var drop = RewindRecapDrop()
        drop.channelID = "c1"
        drop.monthly = true
        drop.lastMonthlyKey = "2026-09"
        settings.rewind.recapDrops["g1"] = drop

        let data = try JSONEncoder().encode(settings)
        let loaded = try JSONDecoder().decode(BotSettings.self, from: data)
        XCTAssertTrue(loaded.rewind.isEnabled)
        XCTAssertEqual(loaded.rewind.retentionDays, 90)
        XCTAssertEqual(loaded.rewind.replayDMOptOutUserIDs, ["123"])
        XCTAssertEqual(loaded.rewind.recapDrops["g1"]?.channelID, "c1")
        XCTAssertEqual(loaded.rewind.recapDrops["g1"]?.lastMonthlyKey, "2026-09")
    }

    func testPartialRewindSettingsFallBackToDefaults() throws {
        let loaded = try JSONDecoder().decode(RewindSettings.self, from: Data(#"{"isEnabled":true}"#.utf8))
        XCTAssertTrue(loaded.isEnabled)
        XCTAssertTrue(loaded.retainMessageContent)
        XCTAssertTrue(loaded.recapDrops.isEmpty)
    }

    func testPersonalDMSettingsSurviveASaveAndLoad() throws {
        var settings = RewindSettings()
        settings.replayDMOptOutUserIDs = ["42"]
        settings.lastCatchUpAt = Date(timeIntervalSince1970: 1_790_000_000)
        var drop = RewindRecapDrop()
        drop.monthly = true
        drop.personalDMs = true
        drop.onlyDMActiveMembers = false
        drop.lastPersonalMonthlyKey = "2026-09"
        settings.recapDrops["g1"] = drop

        let loaded = try JSONDecoder().decode(RewindSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(loaded.replayDMOptOutUserIDs, ["42"])
        XCTAssertEqual(loaded.lastCatchUpAt, settings.lastCatchUpAt)
        XCTAssertEqual(loaded.recapDrops["g1"]?.personalDMs, true)
        XCTAssertEqual(loaded.recapDrops["g1"]?.onlyDMActiveMembers, false)
        XCTAssertEqual(loaded.recapDrops["g1"]?.lastPersonalMonthlyKey, "2026-09")
    }

    func testDropIsScheduledWithDMsAndNoChannel() throws {
        let old = try JSONDecoder().decode(RewindRecapDrop.self, from: Data(#"{"channelID":"c1","monthly":true}"#.utf8))
        XCTAssertFalse(old.personalDMs, "Drops saved before DMs existed stay channel-only")
        XCTAssertTrue(old.onlyDMActiveMembers, "Existing settings default to filtering occasional members")
        XCTAssertTrue(old.isScheduled)

        var dmsOnly = RewindRecapDrop()
        dmsOnly.yearly = true
        XCTAssertFalse(dmsOnly.isScheduled, "Nowhere to deliver yet")
        dmsOnly.personalDMs = true
        XCTAssertTrue(dmsOnly.isScheduled)
    }

    // MARK: Archive summaries

    func testReplayDMActivityRequiresRegularRecentChatInTheSameGuild() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rewind-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RewindStore(rootURL: root)
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 12))!
        var sequence = 0
        func post(_ user: String, count: Int, daysAgo: Int, guild: String = "g") async {
            let date = calendar.date(byAdding: .day, value: -daysAgo, to: now)!
            for _ in 0..<count {
                sequence += 1
                await store.record(RewindMessage(
                    id: String(sequence), guildID: guild, channelID: "general",
                    authorID: user, authorName: user, isBot: false,
                    content: "hello", createdAt: date
                ), retainContent: false)
            }
        }
        // Exactly ten messages on three days, including the oldest included
        // day and today. The window crosses the aggregate-file year boundary.
        await post("regular", count: 4, daysAgo: 29)
        await post("regular", count: 3, daysAgo: 2)
        await post("regular", count: 3, daysAgo: 0)
        await post("burst", count: 100, daysAgo: 0)
        for day in 0..<3 { await post("sparse", count: 3, daysAgo: day) }
        await post("old", count: 4, daysAgo: 30)
        await post("old", count: 3, daysAgo: 31)
        await post("old", count: 3, daysAgo: 32)
        await post("boundary", count: 4, daysAgo: 30)
        await post("boundary", count: 3, daysAgo: 1)
        await post("boundary", count: 3, daysAgo: 0)
        for day in 0..<3 { await post("other-guild", count: 4, daysAgo: day, guild: "elsewhere") }
        for day in 1...3 { await post("future", count: 4, daysAgo: -day) }

        let recipients = await store.replayDMActiveUserIDs(guildID: "g", now: now)
        XCTAssertEqual(recipients, ["regular"])
        // The query flushes buffered counts and needs no retained message text.
        let reloaded = RewindStore(rootURL: root)
        let persistedRecipients = await reloaded.replayDMActiveUserIDs(guildID: "g", now: now)
        XCTAssertEqual(persistedRecipients, recipients)
    }

    func testRangeSummaryLeavesOutOptedOutMembers() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rewind-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RewindStore(rootURL: root)
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 21))!
        func message(_ id: String, author: String, text: String) -> RewindMessage {
            RewindMessage(id: id, guildID: "g", channelID: "general", authorID: author, authorName: author,
                          isBot: false, content: text, createdAt: day)
        }
        _ = await store.importMessages([
            message("1", author: "alice", text: "gg guys"),
            message("2", author: "alice", text: "gg again"),
            message("3", author: "bob", text: "hello"),
            message("4", author: "hidden", text: "secret")
        ], retainContent: true)

        let period = ReplayPeriod.year(2026)
        let interval = period.interval(now: Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31))!)
        let summary = await store.rangeSummary(
            guildID: "g", start: interval.start, end: interval.end, buckets: period.buckets(),
            excludingUsers: ["hidden"], filterStopWords: false
        )
        XCTAssertEqual(summary.totalMessages, 3)
        XCTAssertEqual(summary.topUsers.map(\.userID), ["alice", "bob"])
        XCTAssertEqual(summary.bucketCounts[2], 3, "March holds every message")
        XCTAssertEqual(summary.peakHour, 21)

        let alice = await store.userRangeSummary(guildID: "g", userID: "alice", start: interval.start, end: interval.end, excludingUsers: ["hidden"])
        XCTAssertEqual(alice.messages, 2)
        XCTAssertEqual(alice.rank, 1)
        XCTAssertEqual(alice.rankedMembers, 2)
    }

    // MARK: Personal recap

    /// Counts typing and reactions, follows an emoji to the ID it was restored
    /// under, and leaves out emoji the server no longer has.
    @MainActor
    func testReplayServerEmojiCountsMessagesAndThePeriodsReactions() {
        var usage = ExpressionUsageStore.GuildUsage()
        usage.emojiAliases = ["old": "new"]
        usage.emojis["old"] = .init(reactionUses: 3, reactionsByMonth: ["2026-12": 3])
        usage.emojis["new"] = .init(reactionUses: 5, reactionsByMonth: ["2026-12": 1, "2027-01": 4])
        let ranked = AppModel.replayRankEmoji(
            ["new": "<:pepe:new>", "cat": "<a:cat:cat>", "unused": "<:unused:unused>"],
            typed: ["old": 2, "cat": 4, "deleted": 50], usage: usage, reactionMonths: ["2026-12"]
        )
        XCTAssertEqual(ranked.map(\.title), ["<:pepe:new>", "<a:cat:cat>"])
        XCTAssertEqual(ranked.map(\.count), [6, 4])

        var server = ServerReplay(guildID: "g", guildName: "Server", periodKey: "2026", periodTitle: "2026", isYear: true, isComplete: true)
        server.serverEmoji = ranked
        server.topEmoji = [.init(title: ":pepe:", count: 9), .init(title: "😂", count: 7)]
        let fields = AppModel().replayEmbeds(server).flatMap { $0["fields"] as? [[String: Any]] ?? [] }
        func value(_ name: String) -> String? { fields.first { $0["name"] as? String == name }?["value"] as? String }
        XCTAssertEqual(value("Server emoji of the year"), "<:pepe:new> 6  <a:cat:cat> 4")
        XCTAssertEqual(value("Favourite emoji"), "😂 7")

        var mine = PersonalReplay(guildID: "g", guildName: "Server", userID: "max", name: "Max", periodKey: "2026", periodTitle: "2026")
        mine.messages = 20
        func text() -> String { AppModel().personalReplayEmbed(mine)["description"] as? String ?? "" }
        XCTAssertFalse(text().contains("Your emoji"))
        mine.favouriteEmoji = .init(title: "😂", count: 117)
        mine.favouriteServerEmoji = ranked[0]
        XCTAssertTrue(text().contains("😄 Your emoji: 😂 in 117 messages, <:pepe:new> in 6 messages"))
    }

    @MainActor
    func testReplayAlsoYouSkipsFormsOfWordsAlreadyShown() {
        var replay = PersonalReplay(guildID: "g", guildName: "Server", userID: "sam", name: "Sam", periodKey: "2026", periodTitle: "2026")
        replay.signatureWords = ["jump", "jumping", "dinner", "na", "nap"].map { .init(title: $0, count: 9) }
        XCTAssertEqual(AppModel.replayAlsoYou(replay), ["dinner", "na"])
    }

    /// The web page lists every term, so the same rule is applied to the data.
    @MainActor
    func testReplayTermsDoNotRepeatWords() {
        func ranked(_ titles: [String]) -> [ServerReplay.Ranked] { titles.map { .init(title: $0, count: 9) } }
        var used: Set<String> = []
        XCTAssertEqual(AppModel.replayWithoutRepeats(ranked(["damn", "worship", "holy", "god"]), used: &used).map(\.title), ["damn", "worship", "holy", "god"])
        XCTAssertEqual(AppModel.replayWithoutRepeats(ranked(["god damn", "holy shit", "apple music"]), used: &used).map(\.title), ["apple music"])
    }

    /// Console play rarely reaches Discord, so the game's own rank stands in,
    /// but only for someone whose score moved.
    @MainActor
    func testReplayRankOnlyShowsForMembersWhoPlayedRanked() {
        let start = Date(timeIntervalSince1970: 1_795_000_000)
        func series(_ readings: [(Int, String?)]) -> CommunityRankSeries {
            CommunityRankSeries(displayName: "Sam", game: "THE FINALS", points: readings.enumerated().map {
                CommunityRankPoint(date: start.addingTimeInterval(Double($0.offset) * 86_400), score: $0.element.0, rankName: $0.element.1)
            })
        }
        let end = start.addingTimeInterval(10 * 86_400)
        XCTAssertNil(AppModel.replayRankClimb(series([(13_408, "Silver 3"), (13_408, "Silver 3")]), before: end))
        let climbed = AppModel.replayRankClimb(series([(19_777, "Silver 1"), (23_500, "Gold 3"), (23_013, "Gold 4")]), before: end)
        XCTAssertEqual(climbed, .init(game: "THE FINALS", from: "Silver 1", best: "Gold 3"))
        let dropped = AppModel.replayRankClimb(series([(23_013, "Gold 3"), (19_777, "Silver 1")]), before: end)
        XCTAssertEqual(dropped, .init(game: "THE FINALS", from: nil, best: "Gold 3"))
        // A climb after the period ended belongs to the next Replay.
        XCTAssertNil(AppModel.replayRankClimb(series([(19_777, "Silver 1"), (23_500, "Gold 3")]), before: start.addingTimeInterval(3_600)))

        var replay = PersonalReplay(guildID: "g", guildName: "Server", userID: "sam", name: "Sam", periodKey: "2026", periodTitle: "2026")
        replay.messages = 20
        func text() -> String { AppModel().personalReplayEmbed(replay)["description"] as? String ?? "" }
        XCTAssertFalse(text().contains("🏆"))
        replay.rankClimb = climbed
        replay.rankClimb?.trackedFrom = "November"
        XCTAssertTrue(text().contains("🏆 Climbed from **Silver 1** to **Gold 3** in THE FINALS since November"))
    }

    /// On 1 January `/replay` would otherwise show an empty new year to
    /// everyone who came for the one just finished.
    func testReplayDefaultsToTheYearJustFinishedThroughJanuary() {
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 9))!
        }
        XCTAssertEqual(ReplayPeriod.defaultYear(now: date(2027, 1, 1)), .year(2026))
        XCTAssertEqual(ReplayPeriod.defaultYear(now: date(2027, 1, 31)), .year(2026))
        XCTAssertEqual(ReplayPeriod.defaultYear(now: date(2027, 2, 1)), .year(2027))
        XCTAssertEqual(ReplayPeriod.defaultYear(now: date(2026, 12, 31)), .year(2026))
    }

    @MainActor
    func testReplayGrowthOnlyMentionsRealIncreases() {
        XCTAssertNil(AppModel.replayGrowth(3_920, from: 5_898, period: "2025"))
        XCTAssertNil(AppModel.replayGrowth(103, from: 100, period: "2025"))
        XCTAssertNil(AppModel.replayGrowth(100, from: 0, period: "2025"))
        XCTAssertEqual(AppModel.replayGrowth(112, from: 100, period: "2025"), "up 12% on 2025")
        XCTAssertEqual(AppModel.replayGrowth(772, from: 174, period: "2025"), "4× your 2025")
    }

    @MainActor
    func testPersonalReplayLeadsWithCompanyAndLeavesOutPoorShowings() {
        var replay = PersonalReplay(guildID: "g", guildName: "Lounge", userID: "u", name: "Gabe", periodKey: "2026", periodTitle: "2026")
        replay.messages = 387
        replay.activeDays = 1
        replay.busiestDay = "2026-12-11"
        replay.busiestDayMessages = 387
        replay.rank = 7
        replay.rankedMembers = 9
        replay.previousPeriodTitle = "2025"
        replay.previousMessages = 5_898
        replay.commands = 1
        replay.voiceSeconds = 420 * 3_600
        replay.voiceTrackedFrom = "March"
        replay.voiceCompanion = .init(title: "Max", count: 166 * 3_600)
        replay.longestSessionSeconds = 9 * 3_600 + 29 * 60
        replay.longestSessionDay = "2026-10-03"
        replay.signatureWords = [
            .init(title: "sorry", count: 92, note: "2.4× everyone else"),
            .init(title: "damn", count: 48), .init(title: "worship", count: 17), .init(title: "holy", count: 23)
        ]
        replay.signaturePhrases = [.init(title: "god damn", count: 11), .init(title: "apple music", count: 6)]

        let text = AppModel().personalReplayEmbed(replay, asDM: true)["description"] as? String ?? ""
        XCTAssertTrue(text.contains("in voice since March"))
        XCTAssertTrue(text.contains("Mostly with **Max** — 6d 22h together"))
        XCTAssertTrue(text.contains("Longest session: **9h 29m** on"))
        XCTAssertTrue(text.contains("over 1 day"))
        XCTAssertTrue(text.contains("“sorry”** — 92 times, 2.4× everyone else"))
        XCTAssertTrue(text.contains("also very you: `damn` `worship` `apple music`"))
        for junk in ["2025", "#7", "commands", "Biggest day", "🎮"] { XCTAssertFalse(text.contains(junk), junk) }

        replay.topGame = .init(title: "THE FINALS", count: 48 * 3_600)
        replay.gamesTrackedFrom = "November"
        let gamer = AppModel().personalReplayEmbed(replay)["description"] as? String ?? ""
        XCTAssertTrue(gamer.contains("Mostly playing **THE FINALS** — 2d since November"))
    }

    // MARK: Most liked message

    private func snowflake(_ date: Date, _ low: UInt64 = 0) -> String {
        String((UInt64(date.timeIntervalSince1970 * 1_000) - 1_420_070_400_000) << 22 | low)
    }

    func testLikedMessagesWaitForTheWholeRangeToBeReadBack() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rewind-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RewindStore(rootURL: root)
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let june = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        let end = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1))!
        func liked(_ low: UInt64, _ author: String, _ people: Int, at date: Date? = nil, replies: Int = 0) -> RewindLikedMessage {
            RewindLikedMessage(id: snowflake(date ?? june, low), channelID: "c", authorID: author, people: people, replies: replies)
        }
        func ranked(_ store: RewindStore, _ author: String? = nil, from: Date? = nil) async -> [RewindLikedMessage]? {
            await store.likedMessages(guildID: "g", authorID: author, start: from ?? start, end: end)
        }

        let fresh = await store.beginLikesReadBack(guildID: "g", to: start)
        XCTAssertEqual(fresh, [])
        await store.finishLikesReadBack(guildID: "g", channelID: "c")
        await store.setLikes(liked(1, "max", 5), guildID: "g")
        await store.setLikes(liked(2, "gabe", 5, replies: 2), guildID: "g")
        await store.setLikes(liked(3, "gabe", 4), guildID: "g")
        await store.setLikes(liked(4, "gabe", 2), guildID: "g")
        await store.setLikes(liked(5, "sam", 9, at: start.addingTimeInterval(-60)), guildID: "g")
        let early = await ranked(store)
        XCTAssertNil(early, "A winner from part of the year could be the wrong one")

        // An interrupted read-back carries on after a relaunch.
        await store.flush()
        let relaunched = RewindStore(rootURL: root)
        let done = await relaunched.beginLikesReadBack(guildID: "g", to: start)
        XCTAssertEqual(done, ["c"])
        await relaunched.finishLikesReadBack(guildID: "g")
        let finished = await relaunched.beginLikesReadBack(guildID: "g", to: june)
        XCTAssertNil(finished)

        let all = await ranked(relaunched)
        XCTAssertEqual(all?.map(\.people), [5, 5, 4], "Two people isn't enough, and last year doesn't count")
        XCTAssertEqual(all?.first?.authorID, "gabe", "Replies break a tie")
        let older = await ranked(relaunched, from: start.addingTimeInterval(-86_400))
        XCTAssertNil(older)

        // Losing its reactions, being deleted, or its author being forgotten all take a message out.
        await relaunched.setLikes(liked(2, "gabe", 1), guildID: "g")
        await relaunched.forgetLikes(messageIDs: [liked(3, "gabe", 0).id], guildID: "g")
        let gabe = await ranked(relaunched, "gabe")
        XCTAssertEqual(gabe, [])
        await relaunched.purge(userID: "max", guildID: "g")
        let reloaded = RewindStore(rootURL: root)
        let left = await ranked(reloaded)
        XCTAssertEqual(left, [])
    }

    func testOnlyThingsPeopleWroteCanBeLiked() {
        func message(_ content: String, isBot: Bool = false, type: Int? = nil) -> RewindMessage {
            let raw: [String: DiscordJSON] = type.map { ["type": .int($0)] } ?? [:]
            return RewindMessage(id: "1", guildID: "g", channelID: "c", authorID: "u", authorName: "Max", isBot: isBot,
                                 content: content, createdAt: Date(), meta: RewindMessageMeta(raw: raw))
        }
        XCTAssertTrue(message("lads").canBeLiked)
        XCTAssertTrue(message("").canBeLiked, "A picture has no text")
        XCTAssertTrue(message("same", type: 19).canBeLiked)
        XCTAssertFalse(message("", type: 7).canBeLiked, "Someone joining")
        XCTAssertFalse(message("Update 2.3", isBot: true).canBeLiked)
        XCTAssertFalse(message("Wordle 1,234 3/6\n\n⬛🟨⬛⬛⬛\n🟩🟩🟩🟩🟩").canBeLiked)
        XCTAssertTrue(message("Wordle 1,234 3/6\n\n⬛🟨⬛⬛⬛\n🟩🟩🟩🟩🟩\nget in").canBeLiked)
    }

    /// One person can stack several emoji on a message; that's one like.
    func testReactionsAreReadPerEmoji() {
        let raw: [String: DiscordJSON] = ["reactions": .array([
            .object(["count": .int(3), "emoji": .object(["name": .string("😂"), "id": .null])]),
            .object(["count": .int(2), "count_details": .object(["burst": .int(1), "normal": .int(1)]),
                     "emoji": .object(["name": .string("__"), "id": .string("142")])])
        ])]
        XCTAssertEqual(DiscordService.rewindReactions(in: raw), [
            RewindReaction(emoji: "😂", count: 3),
            RewindReaction(emoji: "__:142", count: 1),
            RewindReaction(emoji: "__:142", count: 1, isSuper: true)
        ])
        XCTAssertEqual(DiscordService.rewindReactions(in: [:]), [])
    }

    func testRecapsOnlyQuoteChannelsEveryMemberCanRead() {
        let read = "66560" // View Channel and Read Message History
        func channel(_ id: String, _ rules: [(id: String, allow: String, deny: String)] = [], nsfw: Bool = false) -> [String: DiscordJSON] {
            ["id": .string(id), "nsfw": .bool(nsfw), "permission_overwrites": .array(rules.map {
                .object(["id": .string($0.id), "allow": .string($0.allow), "deny": .string($0.deny)])
            })]
        }
        func member(_ id: String, _ roles: [String] = [], bot: Bool = false) -> [String: DiscordJSON] {
            ["user": .object(["id": .string(id), "bot": .bool(bot)]), "roles": .array(roles.map { .string($0) })]
        }
        func guild(everyone: String) -> [String: DiscordJSON] {
            ["id": .string("g"), "owner_id": .string("john"), "roles": .array([
                .object(["id": .string("g"), "permissions": .string(everyone)]),
                .object(["id": .string("mates"), "permissions": .string(read)]),
                .object(["id": .string("admin"), "permissions": .string("8")])
            ])]
        }
        let channels = [
            channel("general"),
            channel("admins", [("g", "0", read), ("admin", read, "0")]),
            channel("no-max", [("max", "0", read)]),
            channel("mates-only", [("g", "0", read), ("mates", read, "0")]),
            channel("nsfw", nsfw: true)
        ]
        let members = [member("john"), member("max", ["mates"]), member("gabe", ["mates"]), member("swiftbot", bot: true)]
        XCTAssertEqual(DiscordService.channelsEveryoneCanRead(guild: guild(everyone: read), channels: channels, members: members), ["general", "mates-only"])
        // A server that shows nothing until you have a role still has shared channels.
        XCTAssertEqual(DiscordService.channelsEveryoneCanRead(guild: guild(everyone: "0"), channels: channels, members: members), ["general", "mates-only"])
        XCTAssertEqual(DiscordService.channelsEveryoneCanRead(guild: guild(everyone: "0"), channels: channels, members: members + [member("new")]), [])
        // Too many members to list: only what's open to all, with nobody shut out.
        XCTAssertEqual(DiscordService.channelsEveryoneCanRead(guild: guild(everyone: read), channels: channels, members: nil), ["general"])
        XCTAssertEqual(DiscordService.channelsEveryoneCanRead(guild: [:], channels: channels, members: members), [])
    }

    @MainActor
    func testQuotesAreTidyAndNeverRevealASpoiler() {
        func quote(_ text: String) -> String? {
            AppModel.replayQuote(text, mentionNames: ["42": "Gabe"], channelNames: ["7": "general"])
        }
        XCTAssertEqual(quote("**who**  parked\nthe `van` <@42>?"), "who parked the van @Gabe?")
        XCTAssertEqual(quote("> # said in <#7>"), "# said in #general")
        XCTAssertEqual(quote("he dies ||at the\nend||"), "he dies [spoiler]")
        XCTAssertEqual(quote("look https://example.com/a?b=c"), "look")
        XCTAssertEqual(quote("classic <:__:1420517034789179413>"), "classic <:__:1420517034789179413>")
        XCTAssertEqual(quote("😂"), "😂")
        XCTAssertNil(quote("https://tenor.com/view/cat-1"))
        XCTAssertNil(quote(""))
        XCTAssertNil(quote("..."))

        let long = quote(String(repeating: "word ", count: 80)) ?? ""
        XCTAssertTrue(long.hasSuffix("word…"))
        XCTAssertLessThanOrEqual(long.count, 181)
        let emoji = quote(String(repeating: "<:__:1420517034789179413>", count: 40)) ?? ""
        XCTAssertEqual(emoji, String(repeating: "<:__:1420517034789179413>", count: 9) + "…", "Cut between emoji, never through one")
    }

    @MainActor
    func testMostLikedMessageSaysWhatItCannotQuote() {
        func message(_ content: String, _ raw: [String: DiscordJSON] = [:]) -> RewindMessage {
            RewindMessage(id: "3", guildID: "1", channelID: "2", authorID: "u", authorName: "Max", isBot: false,
                          content: content, createdAt: Date(), meta: RewindMessageMeta(raw: raw))
        }
        func file(_ type: String) -> [String: DiscordJSON] {
            ["attachments": .array([.object(["filename": .string("f"), "content_type": .string(type)])])]
        }
        XCTAssertEqual(AppModel.replayKind(message("", file("image/png"))), "a picture")
        XCTAssertEqual(AppModel.replayKind(message("", file("video/mp4"))), "a video")
        XCTAssertEqual(AppModel.replayKind(message("https://tenor.com/view/cat-1")), "a GIF")
        XCTAssertEqual(AppModel.replayKind(message("https://example.com")), "a link")

        let hidden = AppModel.replayTopMessage(message("secret plans"), people: 4, isHidden: true)
        XCTAssertNil(hidden.text)
        XCTAssertNil(hidden.url)
        // Posted to the server it isn't repeated; in the author's own Replay it is.
        XCTAssertNil(AppModel.replayTopMessage(message("what a cock up"), people: 4, author: "Max").text)
        XCTAssertEqual(AppModel.replayTopMessage(message("what a cock up"), people: 4).text, "what a cock up")

        var server = ServerReplay(guildID: "1", guildName: "Server", periodKey: "2026", periodTitle: "2026", isYear: true, isComplete: true)
        server.topMessage = AppModel.replayTopMessage(message("", file("image/png")), people: 6, author: "Max")
        let embed = AppModel().replayEmbeds(server).first { $0["title"] as? String == "❤️ Most liked message" }
        XCTAssertEqual(embed?["description"] as? String, "A picture\n**Max** · 6 people reacted · [See it](https://discord.com/channels/1/2/3)")

        var mine = PersonalReplay(guildID: "1", guildName: "Server", userID: "u", name: "Max", periodKey: "2026", periodTitle: "2026")
        mine.messages = 20
        func text() -> String { AppModel().personalReplayEmbed(mine)["description"] as? String ?? "" }
        XCTAssertFalse(text().contains("Most liked"))
        mine.topMessage = AppModel.replayTopMessage(message("lads lads lads"), people: 5)
        XCTAssertTrue(text().contains("❤️ Most liked: “lads lads lads” — 5 people reacted · [see it](https://discord.com/channels/1/2/3)"))
    }

    // MARK: Discord recap

    @MainActor
    func testRecapEmbedsStayWithinDiscordLimits() {
        var replay = ServerReplay(guildID: "g", guildName: "Swift Lounge", periodKey: "2026", periodTitle: "2026", isYear: true, isComplete: true)
        replay.messages = 182_441
        replay.chattingMembers = 64
        replay.voiceSeconds = 1_840_000
        replay.voiceSessions = 2_900
        replay.busiestDay = "2026-03-14"
        replay.peakHour = 21
        replay.topMembers = (1...10).map { .init(title: "member-with-a-long-name-\($0)", count: 1_000 * $0) }
        replay.topVoiceMembers = replay.topMembers
        replay.topChannels = (1...5).map { .init(title: "#channel-\($0)", count: $0) }
        replay.topWords = (1...12).map { .init(title: "word\($0)", count: $0) }
        replay.topEmoji = ["😂", "🔥"].map { .init(title: $0, count: 1) }
        replay.topMessage = .init(text: String(repeating: "a", count: 180), kind: "a message", author: "member-with-a-long-name", people: 14,
                                  url: "https://discord.com/channels/848363270782844928/848363270782844928/1420517034789179413")

        let embeds = AppModel().replayEmbeds(replay)
        XCTAssertLessThanOrEqual(embeds.count, 10)
        let text = try! JSONSerialization.data(withJSONObject: embeds)
        XCTAssertLessThan(text.count, 6_000, "Discord caps a message's embeds at 6,000 characters")
        XCTAssertNotNil(embeds.last?["footer"])
    }
}
