import XCTest
@testable import SwiftBot

final class VoiceSessionStoreTests: XCTestCase {
    func testRollingLeaderboardIncludesActiveSessions() async throws {
        let store = makeStore()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let joinedAt = now.addingTimeInterval(-20 * 60 * 60)

        await store.recordJoin(
            userId: "john-id",
            username: "john",
            guildId: "guild-1",
            channelId: "voice-1",
            channelName: "General",
            at: joinedAt
        )

        let leaders = await store.getTopVoiceUserRollingAveragesLast7Days(
            guildId: "guild-1",
            limit: 5,
            relativeTo: now
        )

        XCTAssertEqual(leaders.first?.userId, "john-id")
        XCTAssertEqual(leaders.first?.totalSeconds, 20 * 60 * 60)
        XCTAssertEqual(leaders.first?.averageSecondsPerDay, Int((Double(20 * 60 * 60) / 7.0).rounded()))
    }

    func testRollingLeaderboardClipsSessionsToSevenDayWindow() async throws {
        let store = makeStore()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let joinedAt = now.addingTimeInterval((-7 * 24 - 3) * 60 * 60)
        let leftAt = now.addingTimeInterval((-7 * 24 + 5) * 60 * 60)

        await store.recordJoin(
            userId: "max-id",
            username: "max",
            guildId: "guild-1",
            channelId: "voice-1",
            channelName: "General",
            at: joinedAt
        )
        await store.recordLeave(userId: "max-id", guildId: "guild-1", at: leftAt)

        let leaders = await store.getTopVoiceUserRollingAveragesLast7Days(
            guildId: "guild-1",
            limit: 5,
            relativeTo: now
        )

        XCTAssertEqual(leaders.first?.userId, "max-id")
        XCTAssertEqual(leaders.first?.totalSeconds, 5 * 60 * 60)
    }

    func testTopVoiceUsersUsesRollingDurationsByUserId() async throws {
        let store = makeStore()
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        await store.recordJoin(
            userId: "john-id",
            username: "john",
            guildId: "guild-1",
            channelId: "voice-1",
            channelName: "General",
            at: now.addingTimeInterval(-20 * 60 * 60)
        )
        await store.recordJoin(
            userId: "gabe-id",
            username: "gabe",
            guildId: "guild-1",
            channelId: "voice-1",
            channelName: "General",
            at: now.addingTimeInterval(-2 * 60 * 60)
        )

        let users = await store.getTopVoiceUsers(limit: 5, relativeTo: now)

        XCTAssertEqual(users.map(\.username), ["john", "gabe"])
        XCTAssertEqual(users.first?.seconds, 20 * 60 * 60)
    }

    /// SwiftBot was offline from 2 to 4 August 2026 and closed four sessions
    /// on reconnecting, giving everyone a "longest session" of a day and a half.
    func testReplayIgnoresSessionsLeftOpenWhileOffline() async {
        let store = makeStore()
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let window = DateInterval(start: start, duration: 30 * 86_400)
        let now = window.end
        func session(_ user: String, _ channel: String, from: TimeInterval, hours: TimeInterval) async {
            let joined = start.addingTimeInterval(from * 3_600)
            await store.recordJoin(userId: user, username: user, guildId: "g", channelId: channel, channelName: channel, at: joined)
            await store.recordLeave(userId: user, guildId: "g", at: joined.addingTimeInterval(hours * 3_600))
        }
        await session("gabe", "lounge", from: 0, hours: 37)
        await session("gabe", "lounge", from: 100, hours: 4)
        await session("gabe", "afk", from: 200, hours: 1)

        let mine = await store.userReport(userId: "gabe", guildId: "g", window: window, now: now)
        XCTAssertEqual(mine.longestSessionSeconds, 4 * 3_600)
        XCTAssertEqual(mine.longestSessionStart, start.addingTimeInterval(100 * 3_600))
        XCTAssertEqual(mine.seconds, 5 * 3_600)
        XCTAssertEqual(mine.sessions, 2)
        let server = await store.report(window: window, buckets: [], previous: nil, guildId: "g", now: now)
        XCTAssertEqual(server.totalSeconds, 5 * 3_600, "The server recap agrees with the member's")
    }

    func testReplayCompanionIsWhoSharedTheChannelLongest() async {
        let store = makeStore()
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        let window = DateInterval(start: start, duration: 86_400)
        func session(_ user: String, _ channel: String, from: TimeInterval, to: TimeInterval) async {
            await store.recordJoin(userId: user, username: user, guildId: "g", channelId: channel, channelName: channel, at: start.addingTimeInterval(from * 3_600))
            await store.recordLeave(userId: user, guildId: "g", at: start.addingTimeInterval(to * 3_600))
        }
        await session("gabe", "lounge", from: 1, to: 6)
        await session("max", "lounge", from: 0, to: 3)
        await session("max", "lounge", from: 5, to: 9)
        await session("john", "lounge", from: 4, to: 5)
        await session("elsewhere", "other", from: 0, to: 9)
        await session("bot", "lounge", from: 0, to: 9)

        let report = await store.userReport(userId: "gabe", guildId: "g", window: window, excludingUsers: ["bot"], now: window.end)
        XCTAssertEqual(report.companion?.userId, "max")
        XCTAssertEqual(report.companion?.seconds, 3 * 3_600)
        let since = await store.trackedSince(guildId: "g")
        XCTAssertEqual(since, start)
        let other = await store.trackedSince(guildId: "none")
        XCTAssertNil(other)
    }

    private func makeStore() -> VoiceSessionStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoiceSessionStoreTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return VoiceSessionStore(
            activeURL: directory.appendingPathComponent("active.json"),
            historyURL: directory.appendingPathComponent("history.json")
        )
    }
}
