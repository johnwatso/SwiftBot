import XCTest
@testable import SwiftBot

final class AIActivityFactsTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let members = [
        AIActivityFacts.Member(id: "1", name: "Sam Carter", username: "samc"),
        AIActivityFacts.Member(id: "2", name: "jonwatso", username: nil),
        AIActivityFacts.Member(id: "3", name: "Max", username: "maxpower"),
        AIActivityFacts.Member(id: "4", name: "Max Two", username: "m2")
    ]

    private func date(day: Int, hour: Int, minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour, minute: minute))!
    }

    func testFindsMembersByMentionNameUsernameAndUniqueFirstName() {
        XCTAssertEqual(AIActivityFacts.mentionedMembers(in: "what time does sam usually jump on", members: members, botUserID: nil).map(\.id), ["1"])
        XCTAssertEqual(AIActivityFacts.mentionedMembers(in: "is <@2> on tonight?", members: members, botUserID: nil).map(\.id), ["2"])
        XCTAssertEqual(AIActivityFacts.mentionedMembers(in: "when is @maxpower on", members: members, botUserID: nil).map(\.id), ["3"])
        // Two members are called Max, so "max" alone names nobody in particular…
        XCTAssertEqual(AIActivityFacts.mentionedMembers(in: "max damage when", members: members, botUserID: nil).map(\.id), ["3"],
                       "…but it still matches the member whose whole name is Max")
        XCTAssertTrue(AIActivityFacts.mentionedMembers(in: "<@9> when", members: members, botUserID: "9").isEmpty)
    }

    func testOnlyActivityQuestionsGetFacts() {
        XCTAssertTrue(AIActivityFacts.isActivityQuestion("what time does sam usually jump on"))
        XCTAssertTrue(AIActivityFacts.isActivityQuestion("how often am I in vc?"))
        XCTAssertFalse(AIActivityFacts.isActivityQuestion("tell sam a joke"))
        XCTAssertTrue(AIActivityFacts.asksAboutSelf("when am I usually online"))
        XCTAssertTrue(AIActivityFacts.asksAboutServer("when is the server busiest"))
        XCTAssertTrue(AIActivityFacts.asksAboutGames("What is Max's most played game?"))
    }

    func testOnlyMemberActivitySignalsRequireAnUnmatchedMemberPrompt() {
        XCTAssertTrue(AIActivityFacts.needsMemberResolution("when does Sam usually get on"))
        XCTAssertTrue(AIActivityFacts.needsMemberResolution("what games does Max play"))
        XCTAssertFalse(AIActivityFacts.needsMemberResolution("what time is it?"))
    }

    func testAdviceIsNotMemberActivity() {
        for question in ["How do I play chess?", "What game should we play?", "How can I split a voice channel into teams?",
                         "Can you play music?", "What's on TV tonight?", "Tell me a joke"] {
            XCTAssertFalse(AIActivityFacts.needsMemberResolution(question), question)
        }
        XCTAssertFalse(AIActivityFacts.asksForUsualPattern("When did Sam last join voice?"))
        XCTAssertTrue(AIActivityFacts.asksForUsualPattern("When is Sam usually on?"))
    }

    func testCurrentGamesAndPossessiveNames() {
        let query = "What’s Max’s most played game?"
        XCTAssertTrue(AIActivityFacts.isActivityQuestion(query))
        XCTAssertEqual(AIActivityFacts.mentionedMembers(in: query, members: members, botUserID: nil).map(\.id), ["3"])
        XCTAssertFalse(AIActivityFacts.asksAboutCurrentGame(query))
        XCTAssertTrue(AIActivityFacts.asksAboutCurrentGame("What is Sam playing right now?"))
    }

    func testActivityFollowUpKeepsTopicOnlyForSameAsker() {
        let previous = Message(channelID: "room", userID: "jo", username: "Jo", content: "What games does Sam play?", role: .user)
        XCTAssertEqual(AIActivityFacts.topic(for: "What about Max?", history: [previous], askerID: "jo"), previous.content)
        XCTAssertNil(AIActivityFacts.topic(for: "What about Max?", history: [previous], askerID: "someoneElse"))
        XCTAssertNil(AIActivityFacts.topic(for: "Tell me a joke", history: [previous], askerID: "jo"))
    }

    func testVoiceRosterAndRankingDistinguishLiveAndCompletedSessions() {
        let now = date(day: 4, hour: 20)
        var past = VoiceSession(userId: "1", username: "Sam", guildId: "g", channelId: "c", channelName: "General", joinedAt: date(day: 3, hour: 16))
        past.leftAt = date(day: 3, hour: 20)
        let live = VoiceSession(userId: "2", username: "Jo", guildId: "g", channelId: "c", channelName: "General", joinedAt: date(day: 4, hour: 19))
        let roster = AIActivityFacts.serverVoiceFacts(question: "Who's in VC?", sessions: [past, live], now: now)
        XCTAssertEqual(roster, "Currently in voice (1): Jo")
        let totals = AIActivityFacts.serverVoiceFacts(question: "Who spends the most time in voice?", sessions: [past, live], now: now)
        XCTAssertTrue(totals?.hasSuffix("Sam (4.0 h), Jo (1.0 h)") == true)
        XCTAssertNil(AIActivityFacts.serverVoiceFacts(question: "Who was in voice yesterday?", sessions: [past, live], now: now))
    }

    func testUsableSessionsExcludeBriefDisconnectedEvents() {
        var brief = VoiceSession(userId: "1", username: "Sam", guildId: "g", channelId: "c", channelName: "General", joinedAt: date(day: 1, hour: 20))
        brief.leftAt = date(day: 1, hour: 20, minute: 1)
        var useful = VoiceSession(userId: "1", username: "Sam", guildId: "g", channelId: "c", channelName: "General", joinedAt: date(day: 2, hour: 20))
        useful.leftAt = date(day: 2, hour: 20, minute: 3)

        XCTAssertEqual(AIActivityFacts.usableSessions([brief, useful], now: date(day: 3, hour: 12)).count, 1)
    }

    func testOverlapUsesSimultaneousSessionsWithinOneServerOnly() {
        let now = date(day: 5, hour: 23)
        func visits(_ user: String, guild: String, hour: Int) -> [VoiceSession] {
            (1...3).map { day in
                var visit = VoiceSession(userId: user, username: user, guildId: guild,
                    channelId: user, channelName: user, joinedAt: date(day: day, hour: hour))
                visit.leftAt = date(day: day, hour: 22)
                return visit
            }
        }
        let a = visits("a", guild: "1", hour: 18)
        let b = visits("b", guild: "1", hour: 20)
        let line = AIActivityFacts.overlap(a, b, now: now, timeZone: utc)
        XCTAssertTrue(line.contains("6.0 h across 3 overlaps"))
        XCTAssertTrue(line.contains("8:00 PM"))
        let other = visits("b", guild: "2", hour: 20)
        XCTAssertTrue(AIActivityFacts.overlap(a, other, now: now, timeZone: utc).contains("No recorded"))
    }

    func testUsualStartFindsTheEveningCluster() throws {
        let starts = [date(day: 1, hour: 19, minute: 50), date(day: 2, hour: 20, minute: 10), date(day: 4, hour: 20, minute: 5),
                      date(day: 5, hour: 19, minute: 55), date(day: 7, hour: 13)]
        let usual = try XCTUnwrap(AIActivityFacts.usualStart(of: starts, timeZone: utc))
        XCTAssertEqual(usual.minutes, 20 * 60)
        XCTAssertEqual(usual.share, 0.8, accuracy: 0.001)
    }

    func testUsualStartWrapsPastMidnight() throws {
        let starts = [date(day: 1, hour: 23, minute: 30), date(day: 2, hour: 0, minute: 30), date(day: 3, hour: 23, minute: 45), date(day: 4, hour: 0, minute: 15)]
        let usual = try XCTUnwrap(AIActivityFacts.usualStart(of: starts, timeZone: utc))
        XCTAssertEqual(usual.minutes, 0, "Centred on midnight, not on noon")
        XCTAssertNil(AIActivityFacts.usualStart(of: Array(starts.prefix(2)), timeZone: utc), "Two sessions aren't a pattern")
    }

    func testDescribeSaysWhenSamIsUsuallyOn() {
        var record = AIActivityFacts.MemberRecord(member: members[0])
        record.sessions = (1...6).map { day in
            var session = VoiceSession(userId: "1", username: "Sam", guildId: "g", channelId: "c", channelName: "General", joinedAt: date(day: day, hour: 20))
            session.leftAt = date(day: day, hour: 22)
            return session
        }
        let line = AIActivityFacts.describe(record, now: date(day: 10, hour: 12), timeZone: utc, isAsker: false)
        XCTAssertTrue(line.contains("usually joins around 8:00 PM"), line)
        XCTAssertTrue(line.contains("12 h total"), line)
        XCTAssertTrue(line.contains("favourite voice channel General"), line)
    }

    func testDescribeIncludesTheMostPlayedGameWhenItWasObservedInThisServer() {
        var record = AIActivityFacts.MemberRecord(member: members[2])
        record.gameHistory = [
            RewindGameSummary(game: "THE FINALS", sessions: 18, seconds: 42 * 3_600),
            RewindGameSummary(game: "Valorant", sessions: 5, seconds: 11 * 3_600)
        ]
        let line = AIActivityFacts.describe(record, now: date(day: 10, hour: 12), timeZone: utc, isAsker: false)
        XCTAssertTrue(line.contains("most-played recorded game in this server while in voice over the last 30 days is THE FINALS, 42 h across 18 sessions"), line)
    }

    func testSettingSurvivesASaveAndLoad() throws {
        var settings = BotSettings()
        XCTAssertTrue(settings.aiActivityAnswersEnabled, "On by default")
        settings.aiActivityAnswersEnabled = false
        let loaded = try JSONDecoder().decode(BotSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertFalse(loaded.aiActivityAnswersEnabled)
    }
}
