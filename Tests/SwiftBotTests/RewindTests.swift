import XCTest
@testable import SwiftBot

private extension RewindStore {
    func backupFlagsAfterSequentialToggles() -> [Bool] {
        [true, false, true, false].map { flag in
            setBackupExclusion(flag)
            return isExcludedFromBackup()
        }
    }
}

final class RewindTests: XCTestCase {
    // MARK: - Tokenizer

    func testTokenizerStripsDiscordNoiseAndLowercases() {
        let content = "GG guys! Check https://example.com/x?a=1 <@123456> <#98765> <:pog:42> nice"
        let words = RewindTokenizer.words(in: content)

        XCTAssertEqual(words, ["gg", "guys", "check", "nice"])
    }

    func testTokenizerKeepsIntraWordApostrophes() {
        XCTAssertEqual(RewindTokenizer.words(in: "don't 'quoted' it's"), ["don't", "quoted", "it's"])
    }

    func testPhraseMatchingRespectsWordBoundaries() {
        // The whole point of matching on tokens: "is" must not hit "island".
        let haystack = RewindTokenizer.words(in: "The island is lovely")
        XCTAssertEqual(RewindTokenizer.occurrences(of: ["is"], in: haystack), 1)
    }

    func testPhraseMatchingIsCaseAndPunctuationInsensitive() {
        let haystack = RewindTokenizer.words(in: "How often IS this asked? how often is it!")
        let needle = RewindTokenizer.phraseTokens("how often is")

        XCTAssertEqual(RewindTokenizer.occurrences(of: needle, in: haystack), 2)
    }

    func testRepeatedPhrasesInOneMessageEachCount() {
        let haystack = RewindTokenizer.words(in: "gg gg gg")
        XCTAssertEqual(RewindTokenizer.occurrences(of: ["gg"], in: haystack), 3)
    }

    func testOverlappingMatchesAreNotDoubleCounted() {
        // "a a a" against "a a" is one match plus a leftover, not two.
        let haystack = RewindTokenizer.words(in: "a a a")
        XCTAssertEqual(RewindTokenizer.occurrences(of: ["a", "a"], in: haystack), 1)
    }

    func testBigramsPairAdjacentWords() {
        XCTAssertEqual(RewindTokenizer.bigrams(from: ["gg", "guys", "nice"]), ["gg guys", "guys nice"])
        XCTAssertEqual(RewindTokenizer.bigrams(from: ["solo"]), [])
    }

    func testEmojiExtractionCoversUnicodeAndCustom() {
        let found = RewindTokenizer.emoji(in: "nice 🎉 work <:pepe:12345>")
        XCTAssertTrue(found.contains("🎉"))
        XCTAssertTrue(found.contains(":pepe:"))
    }

    // MARK: - Store round trip

    func testPhraseReportCountsAcrossUsersAndMessages() async {
        let store = makeStore()
        let day = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01

        await store.record(message(id: "1", author: "john", text: "gg guys", at: day), retainContent: true)
        await store.record(message(id: "2", author: "john", text: "GG GUYS!! gg guys", at: day), retainContent: true)
        await store.record(message(id: "3", author: "max", text: "gg guys", at: day), retainContent: true)
        await store.record(message(id: "4", author: "max", text: "unrelated chatter", at: day), retainContent: true)
        await store.flush()

        let report = await store.phraseReport(
            guildID: "guild-1",
            phrase: "gg guys",
            start: day.addingTimeInterval(-3_600),
            end: day.addingTimeInterval(3_600)
        )

        XCTAssertEqual(report.totalOccurrences, 4)
        XCTAssertEqual(report.messageCount, 3)
        XCTAssertEqual(report.scannedMessages, 4)
        XCTAssertEqual(report.byUser.first?.userID, "john")
        XCTAssertEqual(report.byUser.first?.count, 3)
    }

    func testPhraseReportHonoursDateRange() async {
        let store = makeStore()
        let inRange = Date(timeIntervalSince1970: 1_767_225_600)  // 2026-01-01
        let outOfRange = Date(timeIntervalSince1970: 1_735_689_600) // 2025-01-01

        await store.record(message(id: "1", author: "john", text: "gg guys", at: inRange), retainContent: true)
        await store.record(message(id: "2", author: "john", text: "gg guys", at: outOfRange), retainContent: true)
        await store.flush()

        let report = await store.phraseReport(
            guildID: "guild-1",
            phrase: "gg guys",
            start: inRange.addingTimeInterval(-3_600),
            end: inRange.addingTimeInterval(3_600)
        )

        XCTAssertEqual(report.totalOccurrences, 1)
    }

    func testYearSummaryAggregatesWithoutReadingMessageText() async {
        let store = makeStore()
        let day = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01

        // Aggregate-only mode: no text is written, but the counters still land.
        await store.record(message(id: "1", author: "john", text: "hello world hello", at: day), retainContent: false)
        await store.record(message(id: "2", author: "max", text: "hello there", at: day), retainContent: false)
        await store.flush()

        let summary = await store.yearSummary(guildID: "guild-1", year: 2026, filterStopWords: false)

        XCTAssertEqual(summary.totalMessages, 2)
        XCTAssertEqual(summary.totalWords, 5)
        XCTAssertEqual(summary.activeDays, 1)
        XCTAssertEqual(summary.topUsers.first?.userID, "john")
        XCTAssertEqual(summary.topWords.first?.term, "hello")
        XCTAssertEqual(summary.topWords.first?.count, 3)

        // With content retention off there is nothing to scan for a phrase.
        let report = await store.phraseReport(
            guildID: "guild-1",
            phrase: "hello",
            start: day.addingTimeInterval(-3_600),
            end: day.addingTimeInterval(3_600)
        )
        XCTAssertEqual(report.scannedMessages, 0)
    }

    func testStopWordFilteringAppliesToTopWordsOnly() async {
        let store = makeStore()
        let day = Date(timeIntervalSince1970: 1_767_225_600)

        await store.record(message(id: "1", author: "john", text: "the the the gg", at: day), retainContent: true)
        await store.flush()

        let filtered = await store.yearSummary(guildID: "guild-1", year: 2026, filterStopWords: true)
        XCTAssertEqual(filtered.topWords.map(\.term), ["gg"])

        let unfiltered = await store.yearSummary(guildID: "guild-1", year: 2026, filterStopWords: false)
        XCTAssertEqual(unfiltered.topWords.first?.term, "the")
    }

    func testTopListsDropNumbersLaughterAndGrammarPhrases() async {
        let store = makeStore()
        let day = Date(timeIntervalSince1970: 1_767_225_600)

        await store.record(message(id: "1", author: "john", text: "haha i think 6 gg guys finals push", at: day), retainContent: true)
        await store.record(message(id: "2", author: "max", text: "hahaha in the finals push 1 lol", at: day), retainContent: true)
        await store.flush()

        let summary = await store.yearSummary(guildID: "guild-1", year: 2026, filterStopWords: true)
        XCTAssertEqual(summary.topWords.map(\.term), ["finals", "push", "gg", "guys"])
        XCTAssertEqual(summary.topBigrams.map(\.term), ["finals push", "gg guys", "guys finals"])
    }

    func testReplayWordsRankWhatSetThePeriodApartNotWhatIsAlwaysSaid() async {
        let store = makeStore()
        let day: TimeInterval = 86_400
        let lastYear = Date(timeIntervalSince1970: 1_735_732_800) // 2025-01-01 12:00 UTC
        let thisYear = Date(timeIntervalSince1970: 1_767_268_800) // 2026-01-01 12:00 UTC

        // A year of history: "squad" is everyday talk on this server.
        for index in 0..<40 {
            await store.record(message(id: "old-\(index)", author: "john", text: "squad squad squad online", at: lastYear.addingTimeInterval(Double(index) * day)), retainContent: false)
        }
        // This year: still lots of "squad", but "finals" is what's new, and
        // one afternoon of "spam" shouldn't define the year.
        for index in 0..<10 {
            await store.record(message(id: "new-\(index)", author: "max", text: "squad squad squad squad finals finals", at: thisYear.addingTimeInterval(Double(index) * day)), retainContent: false)
        }
        await store.record(message(id: "spam", author: "max", text: Array(repeating: "spam", count: 40).joined(separator: " "), at: thisYear), retainContent: false)
        await store.flush()

        let summary = await store.rangeSummary(
            guildID: "guild-1",
            start: thisYear.addingTimeInterval(-3_600),
            end: thisYear.addingTimeInterval(20 * day),
            buckets: [],
            excludingUsers: [],
            filterStopWords: true
        )

        XCTAssertTrue(summary.termsAreDistinctive)
        XCTAssertEqual(summary.topWords.first?.term, "finals")
        XCTAssertEqual(summary.topWords.first?.baselineCount, 0)
        XCTAssertFalse(summary.topWords.contains { $0.term == "squad" })
        XCTAssertFalse(summary.topWords.contains { $0.term == "spam" })
        XCTAssertFalse(summary.topWords.contains { $0.term == "online" })
    }

    func testReplayWordsFallBackToFrequencyWithoutHistory() async {
        let store = makeStore()
        let day = Date(timeIntervalSince1970: 1_767_268_800)
        await store.record(message(id: "1", author: "john", text: "squad squad finals", at: day), retainContent: false)
        await store.flush()

        let summary = await store.rangeSummary(
            guildID: "guild-1", start: day.addingTimeInterval(-3_600), end: day.addingTimeInterval(3_600),
            buckets: [], excludingUsers: [], filterStopWords: true
        )

        XCTAssertFalse(summary.termsAreDistinctive)
        XCTAssertEqual(summary.topWords.map(\.term), ["squad", "finals"])
    }

    func testSignaturesFindWhatEachMemberSaysMoreThanEveryoneElse() async {
        let store = makeStore()
        let start = Date(timeIntervalSince1970: 1_767_268_800) // 2026-01-01 12:00 UTC
        let filler = "squad online tonight ranked patch stream"

        for index in 0..<20 {
            let at = start.addingTimeInterval(Double(index) * 86_400)
            await store.record(message(id: "m\(index)", author: "max", text: "cashout cashout \(filler) \(filler)", at: at), retainContent: true)
            await store.record(message(id: "j\(index)", author: "john", text: "vault \(filler) \(filler) \(filler)", at: at), retainContent: true)
            await store.record(message(id: "s\(index)", author: "sam", text: "\(filler) \(filler) \(filler) \(filler)", at: at), retainContent: true)
        }
        await store.record(message(id: "once", author: "sam", text: "cashout vault", at: start), retainContent: true)
        await store.flush()

        let signatures = await store.signatures(
            guildID: "guild-1", userIDs: ["max", "john", "sam"],
            start: start.addingTimeInterval(-3_600), end: start.addingTimeInterval(30 * 86_400)
        )

        XCTAssertEqual(signatures["max"]?.words.first?.term, "cashout")
        XCTAssertEqual(signatures["max"]?.words.first?.baselineCount, 1)
        XCTAssertEqual(signatures["john"]?.words.first?.term, "vault")
        // Sam only says what everyone says, so has nothing of their own.
        XCTAssertNil(signatures["sam"])
    }

    func testSignaturesLeaveOutTyposNamesPuzzlesAndSensitiveWords() async {
        let store = makeStore()
        let start = Date(timeIntervalSince1970: 1_767_268_800)
        let filler = Array(repeating: "squad online ranked patch stream", count: 6).joined(separator: " ")
        for index in 0..<20 {
            let at = start.addingTimeInterval(Double(index) * 86_400)
            await store.record(message(id: "m\(index)", author: "max", text: "allgood peformance john gay hectic krillion \(filler)", at: at), retainContent: true)
            await store.record(message(id: "s\(index)", author: "max", text: "Krillion #\(index)\n🦐 420\n🐟🫧🦑🏮🐟", at: at), retainContent: true)
            await store.record(message(id: "j\(index)", author: "john", text: "\(filler) \(filler)", at: at), retainContent: true)
        }
        await store.record(message(id: "once", author: "john", text: "john gay hectic krillion", at: start), retainContent: true)
        await store.flush()

        let signatures = await store.signatures(
            guildID: "guild-1", userIDs: ["max"], start: start.addingTimeInterval(-60), end: start.addingTimeInterval(21 * 86_400)
        )
        XCTAssertEqual(signatures["max"]?.words.map(\.term), ["hectic"])
    }

    func testEmojiUseCountsMessagesPerMember() async {
        let store = makeStore()
        let at = Date(timeIntervalSince1970: 1_767_268_800)
        let custom = "<:pepe:123456789012345678>"
        await store.record(message(id: "1", author: "max", text: "😂😂😂 \(custom)\(custom)", at: at), retainContent: true)
        await store.record(message(id: "2", author: "max", text: "👍🏽 😂", at: at), retainContent: true)
        await store.record(message(id: "3", author: "max", text: "Krillion #99\n🦐 420\n🐟🐟🐟🦑🐟", at: at), retainContent: true)
        await store.record(message(id: "4", author: "john", text: "<a:party:223456789012345678>", at: at), retainContent: true)
        await store.flush()
        let use = await store.emojiUse(guildID: "guild-1", start: at.addingTimeInterval(-60), end: at.addingTimeInterval(60))
        XCTAssertEqual(use.standard, ["max": ["😂": 2, "👍": 1]])
        XCTAssertEqual(use.custom, ["max": ["123456789012345678": 1], "john": ["223456789012345678": 1]])
    }

    func testPastedPuzzleScoresAreNotConversation() {
        let krillion = RewindTokenizer.withoutPastedScore("Krillion #99\n🦐 420\n🐟🐟🐟🦑🐟🦑🦑\nmy worst yet")
        XCTAssertEqual(krillion.text, "my worst yet")
        XCTAssertEqual(krillion.titles, ["krillion"])
        let wordle = RewindTokenizer.withoutPastedScore("Wordle 1,234 4/6*\n\n⬛🟨⬛⬛🟨\n🟩🟩🟩🟩🟩")
        XCTAssertEqual(wordle.text, "")
        XCTAssertEqual(wordle.titles, ["wordle"])
        for chat in ["I hate krillion", "that was unreal\n😂😂😂", "back at 8 😂😂😂", "see you at 8\nbring snacks"] {
            XCTAssertEqual(RewindTokenizer.withoutPastedScore(chat).text, chat)
        }
    }

    /// Days counted before pasted scores were left out are recounted from the
    /// retained text; a day whose text has expired keeps what it had.
    func testOlderHighlightCountsAreRecountedWithoutPastedScores() async throws {
        let directory = makeDirectory()
        let store = RewindStore(rootURL: directory)
        let start = Date(timeIntervalSince1970: 1_767_268_800)
        await store.record(message(id: "1", author: "max", text: "Krillion #99\n🦐 420\n🐟🐟🐟🦑🐟\nfinals 🎉", at: start), retainContent: true)
        await store.flush()
        let url = directory.appendingPathComponent("guild-1/aggregates-2026.json")
        func age() throws {
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: [String: Any]])
            for day in Array(json.keys) {
                json[day]?["conversation"] = ["words": ["krillion": 1, "finals": 1], "bigrams": [String: Int](), "emoji": ["🐟": 4, "🎉": 1]]
            }
            try JSONSerialization.data(withJSONObject: json).write(to: url)
        }
        try age()
        let recounted = await RewindStore(rootURL: directory).yearSummary(guildID: "guild-1", year: 2026, filterStopWords: true)
        XCTAssertEqual(recounted.topWords.map(\.term), ["finals"])
        XCTAssertEqual(recounted.topEmoji.map(\.term), ["🎉"])

        try age()
        try FileManager.default.removeItem(at: directory.appendingPathComponent("guild-1/messages-2026-01.jsonl"))
        let expired = await RewindStore(rootURL: directory).yearSummary(guildID: "guild-1", year: 2026, filterStopWords: true)
        XCTAssertEqual(Set(expired.topWords.map(\.term)), ["finals", "krillion"])
    }

    func testFrequencyFallbackDoesNotRestoreOneDaySpam() async {
        let store = makeStore()
        let old = Date(timeIntervalSince1970: 1_735_732_800)
        let current = Date(timeIntervalSince1970: 1_767_268_800)
        for index in 0..<40 {
            await store.record(message(id: "old-\(index)", author: "john", text: "squad squad", at: old.addingTimeInterval(Double(index) * 86_400)), retainContent: false)
        }
        for index in 0..<10 {
            await store.record(message(id: "new-\(index)", author: "max", text: "squad squad", at: current.addingTimeInterval(Double(index) * 86_400)), retainContent: false)
        }
        await store.record(message(id: "burst", author: "max", text: Array(repeating: "spam", count: 100).joined(separator: " "), at: current), retainContent: false)
        await store.flush()
        let summary = await store.rangeSummary(
            guildID: "guild-1", start: current.addingTimeInterval(-60), end: current.addingTimeInterval(11 * 86_400),
            buckets: [], excludingUsers: [], filterStopWords: true
        )
        XCTAssertFalse(summary.termsAreDistinctive)
        XCTAssertEqual(summary.topWords.map(\.term), ["squad"])
    }

    func testBotAnnouncementsDoNotBecomeConversationHighlights() async {
        let store = makeStore()
        let start = Date(timeIntervalSince1970: 1_767_268_800)
        for index in 0..<40 {
            await store.record(RewindMessage(
                id: "bot-\(index)", guildID: "guild-1", channelID: "general",
                authorID: "shiphook", authorName: "ShipHook", isBot: true,
                content: "shiphook published swiftbot stable channel 🔥", createdAt: start
            ), retainContent: false)
        }
        await store.record(message(id: "human", author: "max", text: "finals cashout 🎉", at: start), retainContent: false)
        await store.flush()
        let summary = await store.rangeSummary(
            guildID: "guild-1", start: start.addingTimeInterval(-60), end: start.addingTimeInterval(60),
            buckets: [], excludingUsers: [], filterStopWords: true
        )
        XCTAssertEqual(summary.totalMessages, 41, "Activity counters still include archived bots")
        XCTAssertEqual(Set(summary.topWords.map(\.term)), ["finals", "cashout"])
        XCTAssertEqual(summary.topBigrams.map(\.term), ["finals cashout"])
        XCTAssertEqual(summary.topEmoji.map(\.term), ["🎉"])
    }

    func testLegacyHighlightsRecoverOnlyFromCompleteRetainedDays() async throws {
        let directory = makeDirectory()
        let store = RewindStore(rootURL: directory)
        let start = Date(timeIntervalSince1970: 1_767_268_800)
        await store.record(message(id: "human", author: "max", text: "finals cashout", at: start), retainContent: true)
        await store.record(RewindMessage(
            id: "bot", guildID: "guild-1", channelID: "general", authorID: "shiphook",
            authorName: "ShipHook", isBot: true, content: "shiphook published", createdAt: start
        ), retainContent: true)
        await store.flush()
        let aggregateURL = directory.appendingPathComponent("guild-1/aggregates-2026.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: aggregateURL)) as? [String: [String: Any]])
        for day in Array(json.keys) { json[day]?.removeValue(forKey: "conversation") }
        try JSONSerialization.data(withJSONObject: json).write(to: aggregateURL)
        let reader = RewindStore(rootURL: directory)
        let recovered = await reader.yearSummary(guildID: "guild-1", year: 2026, filterStopWords: true)
        XCTAssertEqual(Set(recovered.topWords.map(\.term)), ["finals", "cashout"])
        try FileManager.default.removeItem(at: directory.appendingPathComponent("guild-1/messages-2026-01.jsonl"))
        let expiredReader = RewindStore(rootURL: directory)
        let expired = await expiredReader.yearSummary(guildID: "guild-1", year: 2026, filterStopWords: true)
        XCTAssertEqual(expired.totalMessages, 2)
        XCTAssertTrue(expired.topWords.isEmpty, "Mixed legacy counts must not masquerade as human conversation")
    }

    func testSignatureEvidenceCountsDistinctDaysInInterleavedImports() async {
        let store = makeStore()
        let start = Date(timeIntervalSince1970: 1_767_268_800)
        let filler = Array(repeating: "squad online ranked patch stream", count: 8).joined(separator: " ")
        for index in 0..<12 {
            let at = start.addingTimeInterval(Double(index) * 86_400)
            await store.record(message(id: "max-\(index)", author: "max", text: filler, at: at), retainContent: true)
            await store.record(message(id: "john-\(index)", author: "john", text: filler, at: at), retainContent: true)
            // Alternate an old day with today's messages, like backfill pages.
            await store.record(message(id: "burst-\(index)", author: "max", text: "cashout cashout", at: start), retainContent: true)
        }
        await store.flush()
        let signatures = await store.signatures(
            guildID: "guild-1", userIDs: ["max"], start: start.addingTimeInterval(-60), end: start.addingTimeInterval(13 * 86_400)
        )
        XCTAssertFalse(signatures["max"]?.words.contains { $0.term == "cashout" } ?? false)
    }

    func testSignaturesNeedMessageText() async {
        let store = makeStore()
        let start = Date(timeIntervalSince1970: 1_767_268_800)
        for index in 0..<200 {
            await store.record(message(id: "m\(index)", author: "max", text: "cashout squad", at: start), retainContent: false)
        }
        await store.flush()

        let signatures = await store.signatures(guildID: "guild-1", userIDs: ["max"], start: start.addingTimeInterval(-60), end: start.addingTimeInterval(60))
        XCTAssertTrue(signatures.isEmpty)
    }

    func testNotableWordsSkipLaughterButKeepRealWords() {
        for word in ["haha", "hahahaha", "hehe", "lol", "lmao", "xd", "i'm", "im", "6", "2026", "k"] {
            XCTAssertFalse(RewindTokenizer.isNotable(word: word), word)
        }
        for word in ["gg", "gabe", "finals", "hello", "haven", "ohio"] {
            XCTAssertTrue(RewindTokenizer.isNotable(word: word), word)
        }
    }

    @MainActor
    func testReplayDurationRollsUpIntoDaysMonthsAndYears() {
        XCTAssertEqual(AppModel.replayDuration(0), "0m")
        XCTAssertEqual(AppModel.replayDuration(45 * 60), "45m")
        XCTAssertEqual(AppModel.replayDuration(3 * 3_600 + 120), "3h 2m")
        XCTAssertEqual(AppModel.replayDuration(511 * 3_600 + 7 * 60), "21d 7h")
        XCTAssertEqual(AppModel.replayDuration(5_000 * 3_600), "6mo 28d")
        XCTAssertEqual(AppModel.replayDuration(400 * 86_400), "1y 1mo")
        XCTAssertEqual(AppModel.replayDuration(2 * 86_400), "2d")
    }

    func testImportSkipsMessagesAlreadyStored() async {
        let store = makeStore()
        let day = Date(timeIntervalSince1970: 1_767_225_600)
        let batch = [
            message(id: "1", author: "john", text: "gg guys", at: day),
            message(id: "2", author: "max", text: "gg guys", at: day)
        ]

        let first = await store.importMessages(batch, retainContent: true)
        let second = await store.importMessages(batch, retainContent: true)

        XCTAssertEqual(first, 2)
        XCTAssertEqual(second, 0, "Re-running a backfill must top up, not duplicate")

        let report = await store.phraseReport(
            guildID: "guild-1",
            phrase: "gg guys",
            start: day.addingTimeInterval(-3_600),
            end: day.addingTimeInterval(3_600)
        )
        XCTAssertEqual(report.totalOccurrences, 2)
    }

    func testPurgeRemovesUserFromTextAndAggregates() async {
        let store = makeStore()
        let day = Date(timeIntervalSince1970: 1_767_225_600)

        await store.record(message(id: "1", author: "john", text: "gg guys", at: day), retainContent: true)
        await store.record(message(id: "2", author: "max", text: "gg guys", at: day), retainContent: true)
        await store.flush()

        await store.purge(userID: "john", guildID: "guild-1")

        let report = await store.phraseReport(
            guildID: "guild-1",
            phrase: "gg guys",
            start: day.addingTimeInterval(-3_600),
            end: day.addingTimeInterval(3_600)
        )
        XCTAssertEqual(report.totalOccurrences, 1)
        XCTAssertEqual(report.byUser.first?.userID, "max")

        let summary = await store.yearSummary(guildID: "guild-1", year: 2026, filterStopWords: false)
        XCTAssertEqual(summary.totalMessages, 1)
        XCTAssertFalse(summary.topUsers.contains { $0.userID == "john" })
    }

    /// Webhook posts archived as people before they were recognised as bots
    /// are dropped once the webhook is seen, and highlights are rebuilt.
    func testExcludeBotAuthorsRemovesLegacyWebhookPosts() async {
        let store = makeStore()
        let day = Date(timeIntervalSince1970: 1_767_225_600)

        await store.record(message(id: "1", author: "john", text: "gg guys", at: day), retainContent: true)
        await store.record(message(id: "2", author: "webhook-9", text: "new release shipped", at: day), retainContent: true)
        await store.flush()

        await store.excludeBotAuthors(["webhook-9"], guildID: "guild-1")

        let known = await store.botAuthorIDs(guildID: "guild-1")
        XCTAssertEqual(known, ["webhook-9"])
        let summary = await store.yearSummary(guildID: "guild-1", year: 2026, filterStopWords: false)
        XCTAssertEqual(summary.totalMessages, 1)
        XCTAssertEqual(summary.topUsers.map(\.userID), ["john"])
        XCTAssertFalse(summary.topWords.contains { $0.term == "release" })
        XCTAssertTrue(summary.topWords.contains { $0.term == "guys" })

        let report = await store.phraseReport(
            guildID: "guild-1",
            phrase: "release",
            start: day.addingTimeInterval(-3_600),
            end: day.addingTimeInterval(3_600)
        )
        XCTAssertEqual(report.totalOccurrences, 0)
    }

    func testUserSummaryReportsRank() async {
        let store = makeStore()
        let day = Date(timeIntervalSince1970: 1_767_225_600)

        for index in 0..<3 {
            await store.record(message(id: "j\(index)", author: "john", text: "one two", at: day), retainContent: true)
        }
        await store.record(message(id: "m0", author: "max", text: "solo", at: day), retainContent: true)
        await store.flush()

        let john = await store.userSummary(guildID: "guild-1", userID: "john", year: 2026)
        XCTAssertEqual(john?.messageCount, 3)
        XCTAssertEqual(john?.wordCount, 6)
        XCTAssertEqual(john?.rank, 1)
        XCTAssertEqual(john?.totalRankedUsers, 2)

        let max = await store.userSummary(guildID: "guild-1", userID: "max", year: 2026)
        XCTAssertEqual(max?.rank, 2)

        let missing = await store.userSummary(guildID: "guild-1", userID: "nobody", year: 2026)
        XCTAssertNil(missing)
    }

    func testMessagesSurviveAcrossStoreInstances() async {
        let directory = makeDirectory()
        let day = Date(timeIntervalSince1970: 1_767_225_600)

        let writer = RewindStore(rootURL: directory)
        await writer.record(message(id: "1", author: "john", text: "gg guys", at: day), retainContent: true)
        await writer.flush()

        let reader = RewindStore(rootURL: directory)
        let report = await reader.phraseReport(
            guildID: "guild-1",
            phrase: "gg guys",
            start: day.addingTimeInterval(-3_600),
            end: day.addingTimeInterval(3_600)
        )

        XCTAssertEqual(report.totalOccurrences, 1)

        let summary = await reader.yearSummary(guildID: "guild-1", year: 2026, filterStopWords: false)
        XCTAssertEqual(summary.totalMessages, 1)
    }

    func testAppendedBatchesShareOneShard() async {
        // Two flushes must append to the same month file, not clobber it.
        let store = makeStore()
        let day = Date(timeIntervalSince1970: 1_767_225_600)

        await store.record(message(id: "1", author: "john", text: "gg guys", at: day), retainContent: true)
        await store.flush()
        await store.record(message(id: "2", author: "max", text: "gg guys", at: day), retainContent: true)
        await store.flush()

        let report = await store.phraseReport(
            guildID: "guild-1",
            phrase: "gg guys",
            start: day.addingTimeInterval(-3_600),
            end: day.addingTimeInterval(3_600)
        )
        XCTAssertEqual(report.totalOccurrences, 2)
    }

    func testMonthKeysCoverEveryMonthInRange() {
        let start = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01
        let end = Date(timeIntervalSince1970: 1_782_950_400)   // 2026-07-01

        let keys = RewindCalendar.monthKeys(from: start, to: end)

        XCTAssertEqual(keys.first, "2026-01")
        XCTAssertEqual(keys.last, "2026-07")
        XCTAssertEqual(keys.count, 7)
    }

    // MARK: - File permissions

    func testArchiveFilesAreOwnerOnly() async {
        let directory = makeDirectory()
        let store = RewindStore(rootURL: directory)
        let day = Date(timeIntervalSince1970: 1_767_225_600)

        await store.record(message(id: "1", author: "john", text: "gg guys", at: day), retainContent: true)
        await store.flush()

        let manager = FileManager.default
        // `FileManager.enumerator` can't be iterated from an async context, so
        // collect the paths synchronously first.
        let contents = allPaths(under: directory)
        var checked = 0

        for url in contents {
            let attributes = try? manager.attributesOfItem(atPath: url.path)
            let mode = (attributes?[.posixPermissions] as? NSNumber)?.intValue ?? 0
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false

            // Message text must not be readable by other accounts on the box.
            XCTAssertEqual(
                mode,
                isDirectory ? 0o700 : 0o600,
                "\(url.lastPathComponent) is \(String(mode, radix: 8)), expected owner-only"
            )
            checked += 1
        }

        XCTAssertGreaterThan(checked, 0, "Nothing was written, so nothing was actually checked")
    }

    func testTightenPermissionsNarrowsAnExistingArchive() async {
        let directory = makeDirectory()
        let store = RewindStore(rootURL: directory)
        let day = Date(timeIntervalSince1970: 1_767_225_600)

        await store.record(message(id: "1", author: "john", text: "gg guys", at: day), retainContent: true)
        await store.flush()

        // Simulate an archive written before the permissions fix landed.
        let manager = FileManager.default
        let shard = directory
            .appendingPathComponent("guild-1", isDirectory: true)
            .appendingPathComponent("messages-2026-01.jsonl")
        try? manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: shard.path)

        await store.tightenPermissions()

        let mode = (try? manager.attributesOfItem(atPath: shard.path))?[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600, "A pre-existing world-readable shard was not narrowed")
    }

    // MARK: - Backup exclusion

    func testBackupExclusionRoundTrips() async {
        let directory = makeDirectory()
        let store = RewindStore(rootURL: directory)

        await store.setBackupExclusion(true)
        let excluded = await store.isExcludedFromBackup()
        XCTAssertTrue(excluded, "The archive should be kept out of Time Machine")

        await store.setBackupExclusion(false)
        let included = await store.isExcludedFromBackup()
        XCTAssertFalse(included)
    }

    func testBackupExclusionChangesAreVisibleWithinOneActorTurn() async {
        let store = RewindStore(rootURL: makeDirectory())
        let flags = await store.backupFlagsAfterSequentialToggles()
        XCTAssertEqual(flags, [true, false, true, false])
    }

    func testBackupExclusionRapidChangesReachTheDirectory() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RewindStore(rootURL: directory)
        for step in 0..<64 {
            let expected = step.isMultiple(of: 2)
            let applied = await store.setBackupExclusion(expected)
            XCTAssertTrue(applied, "Write failed at step \(step)")
            let fresh = URL(fileURLWithPath: directory.path, isDirectory: true)
            let values = try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey])
            XCTAssertEqual(values.isExcludedFromBackup ?? false, expected, "Step \(step)")
        }
    }

    func testBackupMarkerMatchesFoundationAndSurvivesReopening() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var reference = directory.appendingPathComponent("reference", isDirectory: true)
        try FileManager.default.createDirectory(at: reference, withIntermediateDirectories: false)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try reference.setResourceValues(values)

        // Compare with a system-created exclusion, independent of the store's reader.
        func marker(at url: URL) throws -> Data {
            let key = "com.apple.metadata:com_apple_backup_excludeItem"
            let count = getxattr(url.path, key, nil, 0, 0, 0)
            guard count > 0 else { throw CocoaError(.fileReadUnknown) }
            var data = Data(count: count)
            let read = data.withUnsafeMutableBytes { getxattr(url.path, key, $0.baseAddress, count, 0, 0) }
            XCTAssertEqual(read, count)
            return data
        }

        let archive = directory.appendingPathComponent("archive", isDirectory: true)
        let store = RewindStore(rootURL: archive)
        for flag in [false, true, true, false, false, true] {
            let applied = await store.setBackupExclusion(flag)
            XCTAssertTrue(applied)
            let persisted = await RewindStore(rootURL: archive).isExcludedFromBackup()
            XCTAssertEqual(persisted, flag)
        }
        XCTAssertEqual(try marker(at: archive), try marker(at: reference))
    }

    func testBackupExclusionDoesNotFollowDirectorySymlinks() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let link = directory.appendingPathComponent("archive", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let applied = await RewindStore(rootURL: link).setBackupExclusion(true)
        XCTAssertFalse(applied)
        let values = try target.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, false)
    }

    func testBackupExclusionRejectsAFileInPlaceOfTheArchiveDirectory() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("file")
        try Data().write(to: file)
        let store = RewindStore(rootURL: file)
        let applied = await store.setBackupExclusion(false)
        XCTAssertFalse(applied)
    }

    func testBackupExclusionCreatesTheArchiveFolderIfMissing() async {
        // The toggle can be flipped before a single message is archived.
        let directory = makeDirectory().appendingPathComponent("not-yet-created", isDirectory: true)
        let store = RewindStore(rootURL: directory)

        await store.setBackupExclusion(true)

        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        let excluded = await store.isExcludedFromBackup()
        XCTAssertTrue(excluded)
    }

    // MARK: - Settings gating

    func testSettingsGateBotsAndChannels() {
        var settings = RewindSettings()
        settings.isEnabled = true
        settings.ignoredChannelIDs = ["secret"]

        XCTAssertTrue(settings.collects(channelID: "general"))
        XCTAssertFalse(settings.collects(channelID: "secret"))
        XCTAssertTrue(settings.collects(userID: "john", isBot: false))
        XCTAssertFalse(settings.collects(userID: "someBot", isBot: true))

        settings.includeBotMessages = true
        XCTAssertTrue(settings.collects(userID: "someBot", isBot: true))

        settings.isEnabled = false
        XCTAssertFalse(settings.collects(channelID: "general"))
        XCTAssertFalse(settings.collects(userID: "john", isBot: false))
    }

    func testCollectionDefaultsToOffAndOutOfBackups() {
        // SwiftBot ships to other operators, so nothing may collect by default.
        let defaults = RewindSettings()
        XCTAssertFalse(defaults.isEnabled)
        XCTAssertTrue(defaults.excludeFromBackups)
    }

    // MARK: - Helpers

    /// Every file and directory beneath `root`, gathered eagerly so the result
    /// can be walked from an async test.
    private nonisolated func allPaths(under root: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) else { return [] }
        return walker.compactMap { $0 as? URL }
    }

    private func makeDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RewindTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeStore() -> RewindStore {
        RewindStore(rootURL: makeDirectory())
    }

    private func message(id: String, author: String, text: String, at date: Date) -> RewindMessage {
        RewindMessage(
            id: id,
            guildID: "guild-1",
            channelID: "channel-1",
            authorID: author,
            authorName: author,
            isBot: false,
            content: text,
            createdAt: date
        )
    }
}
