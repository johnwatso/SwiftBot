import Foundation
import Network
import XCTest
@testable import SwiftBot

final class DiscordGatewayConnectionTests: XCTestCase {
    func testProfileIsSharedAndLegacySettingsUseSavedLines() throws {
        var settings = BotSettings()
        let profile = BotProfile(tone: .custom, customTone: "Dry Kiwi wit", dynamicStatusEnabled: true)
        settings.botProfile = profile
        let data = try JSONEncoder().encode(settings)
        let shared = try MeshBotConfiguration.sharedData(from: data)
        let merged = try MeshBotConfiguration.mergingSharedData(shared, into: JSONEncoder().encode(BotSettings()))
        for saved in [data, merged] {
            XCTAssertEqual(try JSONDecoder().decode(BotSettings.self, from: saved).botProfile, profile)
        }
        for json in ["{}", #"{"botProfile":{"tone":"future"}}"#] {
            XCTAssertEqual(try JSONDecoder().decode(BotSettings.self, from: Data(json.utf8)).botProfile, BotProfile())
        }
        var patch = AdminWebConfigPatch()
        patch.botProfile = profile
        let decoded = try JSONDecoder().decode(AdminWebConfigPatch.self, from: JSONEncoder().encode(patch))
        XCTAssertEqual(decoded.botProfile, profile)
        XCTAssertNil(decoded.discordStatus)
    }

    @MainActor
    func testInvalidPersonalityRejectsEntirePatch() {
        let model = AppModel()
        let before = model.settings
        var patch = AdminWebConfigPatch()
        patch.commandsEnabled = !before.commandsEnabled
        for bad in [" ", "two\nlines", String(repeating: "😀", count: 101)] {
            patch.botProfile = BotProfile(tone: .custom, customTone: bad)
            XCTAssertFalse(model.applyAdminWebConfigPatch(patch))
        }
        XCTAssertEqual(model.settings, before)
        XCTAssertEqual(model.adminWebConfigSnapshot().botProfile, before.botProfile)
    }

    func testStatusGenerationValidatesPublicTextAndSceneTokens() {
        let prompt = StatusPrompt(profile: .init(), scene: "voice")
        let lines = prompt.validated([
            " ", "1. Hi", "Hi @everyone", "https://example.com", "try example.com", "Hello\nWorld",
            "{messages} flying", "{name} speaking", String(repeating: "a", count: 97),
            "{voice} on air", "  On air  ", "ON AIR", "Hello there"
        ])
        XCTAssertEqual(lines, ["{voice} in voice · On air", "Hello there"])
    }

    @MainActor
    func testDynamicRotationNeverWaitsAndDropsStaleBatches() async {
        var presence = DiscordBotPresence()
        var profile = BotProfile(tone: .playful, dynamicStatusEnabled: true)
        let cache = DynamicStatuses { prompt in
            [prompt.profile.tone.rawValue, "Another", "Next"]
        }
        let start = ContinuousClock.now
        let date = Date()
        func tick(_ seconds: Int) -> String {
            let now = start + .seconds(seconds)
            let saved = presence.text(voice: [], botID: nil, knownBots: [], settings: [:], now: now)
            return cache.text(for: presence, profile: profile, fallback: saved, now: now, date: date)
        }
        XCTAssertEqual(tick(0), DiscordBotPresence.idle)
        let stale = cache.task
        profile.tone = .professional
        XCTAssertEqual(tick(15), DiscordBotPresence.idle)
        XCTAssertTrue(stale?.isCancelled == true)
        await stale?.value
        await cache.task?.value
        XCTAssertEqual(tick(30), "professional")
        XCTAssertEqual(tick(45), "professional")
        XCTAssertEqual(tick(60), "Another")
        await cache.task?.value
        XCTAssertEqual(tick(120), "Next")
        XCTAssertEqual(tick(180), DiscordBotPresence.idle)
        profile.dynamicStatusEnabled = false
        XCTAssertEqual(tick(195), DiscordBotPresence.idle)
        XCTAssertNil(cache.task)
        profile.dynamicStatusEnabled = true
        XCTAssertEqual(tick(210), DiscordBotPresence.idle)
        await cache.task?.value
        XCTAssertEqual(tick(225), "professional")
    }

    @MainActor
    func testDynamicLinesFollowSceneAndRefreshCountsWithoutRegenerating() async {
        let cache = DynamicStatuses { prompt in
            prompt.scene == "voice" ? ["{voice} on air", "Next", "Later"] : ["Quiet now", "Next", "Later"]
        }
        let profile = BotProfile(dynamicStatusEnabled: true)
        let voice = ["a", "b"].map { id in
            VoiceMemberPresence(id: id, userId: id, username: id, guildId: "g", channelId: "v", channelName: "private", joinedAt: Date())
        }
        var presence = DiscordBotPresence()
        presence.receivedSnapshot(guildID: "g")
        let date = Date()
        func tick(_ count: Int) -> String {
            let saved = presence.text(voice: Array(voice.prefix(count)), botID: nil, knownBots: [], settings: [:])
            return cache.text(for: presence, profile: profile, fallback: saved, date: date)
        }
        XCTAssertEqual(tick(1), "1 person in voice")
        await cache.task?.value
        XCTAssertEqual(tick(1), "1 on air")
        XCTAssertEqual(tick(2), "2 on air")
        XCTAssertNil(cache.task)
        XCTAssertEqual(tick(0), DiscordBotPresence.idle)
        await cache.task?.value
        XCTAssertEqual(tick(0), "Quiet now")
        XCTAssertEqual(tick(2), "Next")
        cache.reset()
    }

    @MainActor
    func testUnavailableAndHungGenerationBackOffWhileSavedLinesRotate() async {
        let cache = DynamicStatuses { _ in [] }
        let profile = BotProfile(dynamicStatusEnabled: true)
        var presence = DiscordBotPresence()
        var config = DiscordStatusSettings()
        config.lines["idle"] = ["First", "Second"]
        let start = ContinuousClock.now
        let date = Date()
        func tick(_ seconds: Int) -> String {
            let now = start + .seconds(seconds)
            let saved = presence.text(voice: [], botID: nil, knownBots: [], settings: [:], config: config, now: now)
            return cache.text(for: presence, profile: profile, fallback: saved, now: now, date: date)
        }
        XCTAssertEqual(tick(0), "First")
        await cache.task?.value
        XCTAssertEqual(tick(60), "Second")
        XCTAssertNil(cache.task)
        XCTAssertEqual(tick(300), "First")
        let pending = cache.task
        XCTAssertEqual(tick(330), "First")
        XCTAssertTrue(pending?.isCancelled == true)
        XCTAssertEqual(tick(360), "Second")
        XCTAssertNil(cache.task)
    }

    func testStatusConfigAndRotationSurviveSettingsAndMeshRoundTrips() throws {
        var settings = BotSettings()
        settings.discordStatus.lines["idle"] = ["🧑‍🚀 Back soon", "Second line"]
        settings.discordStatus.rotationSeconds = 30
        settings.discordStatus.voiceEnabled = false
        XCTAssertTrue(settings.discordStatus.isValid)
        let data = try JSONEncoder().encode(settings)
        let shared = try MeshBotConfiguration.sharedData(from: data)
        let merged = try MeshBotConfiguration.mergingSharedData(shared, into: JSONEncoder().encode(BotSettings()))
        for saved in [data, merged] {
            XCTAssertEqual(try JSONDecoder().decode(BotSettings.self, from: saved).discordStatus, settings.discordStatus)
        }
        let legacy = try JSONDecoder().decode(BotSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(legacy.discordStatus, DiscordStatusSettings())
        var patch = AdminWebConfigPatch()
        patch.discordStatus = settings.discordStatus
        XCTAssertEqual(try JSONDecoder().decode(AdminWebConfigPatch.self, from: JSONEncoder().encode(patch)).discordStatus, settings.discordStatus)
    }

    @MainActor
    func testInvalidStatusRejectsEntireWebPatch() {
        let model = AppModel()
        let previous = model.settings
        var patch = AdminWebConfigPatch()
        patch.commandsEnabled = !previous.commandsEnabled
        for invalid in [[], ["  "], ["line\nbreak"], [String(repeating: "😀", count: 65)], Array(repeating: "line", count: 11)] {
            var config = DiscordStatusSettings()
            config.lines["idle"] = invalid
            patch.discordStatus = config
            XCTAssertFalse(model.applyAdminWebConfigPatch(patch))
        }
        var config = DiscordStatusSettings()
        config.rotationSeconds = 0
        patch.discordStatus = config
        XCTAssertFalse(model.applyAdminWebConfigPatch(patch))
        XCTAssertEqual(model.settings, previous)
        XCTAssertEqual(model.adminWebConfigSnapshot().discordStatus, previous.discordStatus)
    }

    func testStatusTriggersThresholdsPriorityAndLineRotation() {
        let start = ContinuousClock.now
        var presence = DiscordBotPresence()
        presence.receivedSnapshot(guildID: "g")
        var config = DiscordStatusSettings()
        config.minimumVoice = 2
        config.messagesPerMinute = 2
        config.welcomeSeconds = 30
        config.rotationSeconds = 30
        config.lines = ["idle": ["Quiet", "Still quiet"], "welcome": ["Hi!"], "chat": ["{messages} messages"],
                        "voice": ["Party of {voice}"], "both": ["{voice} on air · {messages} messages", "Still live"]]
        let voice = ["a", "b"].map { id in
            VoiceMemberPresence(id: "g-" + id, userId: id, username: id, guildId: "g", channelId: "v", channelName: "v", joinedAt: Date())
        }
        func line(_ second: Int, _ count: Int) -> String {
            presence.text(voice: Array(voice.prefix(count)), botID: nil, knownBots: [], settings: [:],
                          config: config, now: start + .seconds(second))
        }
        XCTAssertEqual(line(0, 1), "Quiet")
        XCTAssertEqual(line(30, 1), "Still quiet")
        XCTAssertEqual(line(60, 1), "Quiet")
        XCTAssertEqual(line(61, 2), "Party of 2")
        let message = GatewayMessageCreateEvent(rawMap: [:], content: "secret", author: [:], username: "u", displayName: "u",
                                                channelID: "c", userID: "u", guildID: "g", messageID: "m", isBot: false, avatarHash: nil)
        presence.recordMessage(message, now: start + .seconds(62))
        XCTAssertEqual(line(62, 2), "Party of 2")
        presence.recordMessage(message, now: start + .seconds(63))
        XCTAssertEqual(line(63, 2), "2 on air · 2 messages")
        XCTAssertEqual(line(93, 2), "Still live")
        presence.recordJoin(.init(guildID: "g", userID: "new", rawUsername: "new", joinedAt: nil), now: start + .seconds(94))
        XCTAssertEqual(line(94, 2), "Hi!")
        config.welcomeEnabled = false
        XCTAssertEqual(line(95, 2), "2 on air · 2 messages")
        config.voiceEnabled = false
        XCTAssertEqual(line(96, 2), "2 messages")
        config.chatEnabled = false
        XCTAssertEqual(line(97, 2), "Quiet")
        config.welcomeEnabled = true
        XCTAssertEqual(line(123, 2), "Hi!")
        XCTAssertEqual(line(124, 2), "Quiet")
    }

    func testShortWelcomesCycleAcrossSeparateJoins() {
        var presence = DiscordBotPresence()
        presence.receivedSnapshot(guildID: "g")
        var config = DiscordStatusSettings()
        config.lines["welcome"] = ["First", "Second"]
        let start = ContinuousClock.now
        for (offset, expected) in [(0, "First"), (90, "Second"), (180, "First")] {
            let now = start + .seconds(offset)
            presence.recordJoin(.init(guildID: "g", userID: "new", rawUsername: "new", joinedAt: nil), now: now)
            XCTAssertEqual(presence.text(voice: [], botID: nil, knownBots: [], settings: [:], config: config, now: now), expected)
            XCTAssertEqual(presence.text(voice: [], botID: nil, knownBots: [], settings: [:], config: config, now: now + .seconds(60)),
                           DiscordBotPresence.idle)
        }
    }

    func testIdentifyUsesSavedQuietLine() async throws {
        let socket = FakeGatewaySocket(scriptedResults: [.success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#)])
        let connection = makeConnection(factory: SocketFactoryQueue(sockets: [socket]))
        await connection.connect(token: "fake") { "Waiting for the squad" }
        let identified = await waitUntil { await socket.sentTexts().first?.contains("Waiting for the squad") == true }
        await connection.disconnect()
        XCTAssertTrue(identified)
    }

    func testPresenceUsesCustomStatusAndOnlyCachesSuccessfulWrites() async throws {
        let socket = FakeGatewaySocket(scriptedResults: [
            .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
            .success(#"{"op":0,"t":"READY","s":1,"d":{"session_id":"example"}}"#)
        ])
        let connection = makeConnection(factory: SocketFactoryQueue(sockets: [socket]))
        let recorder = EventRecorder()
        await connection.setOnConnectionState { await recorder.record(state: $0) }
        await connection.connect(token: "fake")
        let ready = await waitUntil { await recorder.states().last == .running }
        XCTAssertTrue(ready)

        await connection.sendPresence(text: DiscordBotPresence.idle) { true }
        await connection.sendPresence(text: "2 people in voice") { false }
        let before = await socket.sentTexts()
        XCTAssertEqual(before.count, 1)
        await connection.sendPresence(text: "2 people in voice") { true }
        await connection.sendPresence(text: "2 people in voice") { true }
        await connection.sendPresence(text: DiscordBotPresence.idle) { true }
        await connection.disconnect()

        let sent = await socket.sentTexts()
        let payloads = try sent.map { try JSONDecoder().decode(GatewayPayload.self, from: Data($0.utf8)) }
        XCTAssertEqual(payloads.map(\.op), [2, 3, 3])
        guard payloads.count == 3, case let .object(identify)? = payloads[0].d else { return XCTFail() }
        XCTAssertEqual(identify["presence"], payloads[2].d)
        XCTAssertEqual(payloads[1].d, .object([
            "since": .null, "afk": .bool(false), "status": .string("online"),
            "activities": .array([.object([
                "name": .string("Custom Status"), "type": .int(4), "state": .string("2 people in voice")
            ])])
        ]))
    }

    func testPresenceSurvivesResumeAndResetsOnNewSession() async throws {
        let hello = #"{"op":10,"d":{"heartbeat_interval":60000}}"#
        let ready = #"{"op":0,"s":1,"t":"READY","d":{"session_id":"example"}}"#
        let first = FakeGatewaySocket(scriptedResults: [
            .success(hello), .success(ready), .failure(SocketFailure.disconnected)
        ])
        let resumed = FakeGatewaySocket(scriptedResults: [
            .success(hello), .success(#"{"op":0,"s":2,"t":"RESUMED","d":{}}"#)
        ])
        let fresh = FakeGatewaySocket(scriptedResults: [.success(hello), .success(ready)])
        let factory = SocketFactoryQueue(sockets: [first, resumed, fresh])
        let connection = makeConnection(factory: factory, sleep: { _ in })
        let recorder = EventRecorder()
        await connection.setOnConnectionState { [weak connection] state in
            if state == .running {
                await connection?.sendPresence(text: "2 people in voice") { true }
            } else if state == .reconnecting {
                await connection?.sendPresence(text: "stale") { true }
            }
            await recorder.record(state: state)
        }
        await connection.connect(token: "fake")
        let didResume = await waitUntil { await recorder.states().filter { $0 == .running }.count == 2 }
        XCTAssertTrue(didResume)
        await connection.disconnect()
        await connection.connect(token: "fake")
        let didRestart = await waitUntil { await recorder.states().last == .running }
        XCTAssertTrue(didRestart)
        await connection.disconnect()

        for (socket, expected) in [(first, [2, 3]), (resumed, [6]), (fresh, [2, 3])] {
            let sent = await socket.sentTexts()
            XCTAssertEqual(try sent.map { try JSONDecoder().decode(GatewayPayload.self, from: Data($0.utf8)).op }, expected)
        }
    }

    func testPresenceCountsDistinctPeopleInMonitoredVoiceChannelsOnly() {
        var presence = DiscordBotPresence()
        func member(_ id: String, _ channel: String, _ guild: String = "g") -> VoiceMemberPresence {
            .init(id: "\(guild)-\(id)", userId: id, username: "private", guildId: guild,
                  channelId: channel, channelName: "private", joinedAt: Date())
        }
        let members = [
            member("bot", "one"), member("other-bot", "one"), member("a", "one"),
            member("b", "ignored"), member("c", "unmonitored"),
            member("a", "two", "h"), member("d", "two", "h")
        ]
        let settings = GuildSettings(ignoredVoiceChannelIds: ["ignored"], monitoredVoiceChannelIds: ["one", "ignored"])
        func text() -> String {
            presence.text(voice: members, botID: "bot", knownBots: ["other-bot"], settings: ["g": settings])
        }
        XCTAssertEqual(text(), DiscordBotPresence.idle)
        presence.receivedSnapshot(guildID: "g")
        XCTAssertEqual(text(), "1 person in voice")
        presence.receivedSnapshot(guildID: "h")
        XCTAssertEqual(text(), "2 people in voice")
        presence.removeGuild("h")
        XCTAssertEqual(text(), "1 person in voice")
        presence.removeGuild("g")
        XCTAssertEqual(text(), DiscordBotPresence.idle)
    }

    func testPresenceFiltersChatAndExpiresWithoutMoreEvents() {
        var presence = DiscordBotPresence()
        let start = ContinuousClock.now
        presence.receivedSnapshot(guildID: "g")
        presence.receivedSnapshot(guildID: "h")
        func message(_ guild: String?, bot: Bool = false, map: [String: DiscordJSON] = [:]) -> GatewayMessageCreateEvent {
            .init(rawMap: map, content: "private", author: [:], username: "private", displayName: "private",
                  channelID: "private", userID: "u", guildID: guild, messageID: "m", isBot: bot, avatarHash: nil)
        }
        func text(after seconds: Int) -> String {
            presence.text(voice: [], botID: nil, knownBots: [], settings: [:], now: start + .seconds(seconds))
        }
        let join = GatewayMemberJoinEvent(guildID: "g", userID: "u", rawUsername: "private", joinedAt: nil)
        var botJoin = join
        botJoin.isBot = true
        presence.recordJoin(botJoin, now: start)
        for _ in 0..<4 { presence.recordMessage(message("g"), now: start) }
        for event in [message(nil), message("h"), message("g", bot: true),
                      message("g", map: ["webhook_id": .string("w")]), message("g", map: ["type": .int(7)])] {
            presence.recordMessage(event, now: start)
        }
        XCTAssertEqual(text(after: 0), DiscordBotPresence.idle)
        presence.recordJoin(join, now: start)
        for _ in 0..<5 {
            presence.recordMessage(message("g", map: ["type": .int(19)]), now: start + .seconds(30))
        }
        XCTAssertEqual(text(after: 59), "Welcome to the server!")
        XCTAssertEqual(text(after: 60), "Chat is buzzing!")
        let member = VoiceMemberPresence(id: "g-u", userId: "u", username: "private", guildId: "g",
                                         channelId: "channel", channelName: "private", joinedAt: Date())
        XCTAssertEqual(
            presence.text(voice: [member], botID: nil, knownBots: [], settings: [:], now: start + .seconds(60)),
            "1 person in voice · Busy chat"
        )
        XCTAssertEqual(text(after: 90), DiscordBotPresence.idle)
    }

    func testConnectWithEmptyTokenStopsWithoutOpeningSocket() async {
        let factory = SocketFactoryQueue(sockets: [FakeGatewaySocket()])
        let recorder = EventRecorder()
        let connection = makeConnection(factory: factory)

        await connection.setOnConnectionState { state in
            await recorder.record(state: state)
        }

        await connection.connect(token: "   ")

        let states = await recorder.states()
        let createdCount = await factory.createdCount()
        XCTAssertEqual(states, [.stopped])
        XCTAssertEqual(createdCount, 0)
    }

    func testHelloSendsIdentifyAndRemainsConnectingUntilReady() async {
        let socket = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#)
            ]
        )
        let factory = SocketFactoryQueue(sockets: [socket])
        let recorder = EventRecorder()
        let connection = makeConnection(factory: factory)

        await connection.setOnConnectionState { state in
            await recorder.record(state: state)
        }

        await connection.connect(token: "bot-token")

        let ready = await waitUntil {
            let sent = await socket.sentTexts()
            return sent.contains(where: { $0.contains("\"op\":2") })
        }

        XCTAssertTrue(ready)
        let states = await recorder.states()
        XCTAssertEqual(states, [.connecting])
        let sent = await socket.sentTexts()
        XCTAssertTrue(sent.contains(where: { $0.contains("\"op\":2") && $0.contains("bot-token") }))

        await connection.disconnect()
    }

    func testHeartbeatAckReportsLatencyAfterHeartbeatRequest() async {
        let dateProvider = FixedDateProvider(
            dates: [
                Date(timeIntervalSince1970: 10),
                Date(timeIntervalSince1970: 10.25)
            ]
        )
        let socket = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .success(#"{"op":1,"d":null}"#),
                .success(#"{"op":11,"d":null}"#)
            ]
        )
        let factory = SocketFactoryQueue(sockets: [socket])
        let recorder = EventRecorder()
        let connection = makeConnection(factory: factory, dateProvider: { dateProvider.next() })

        await connection.setOnHeartbeatLatency { latencyMs in
            await recorder.record(latency: latencyMs)
        }

        await connection.connect(token: "bot-token")

        let reported = await waitUntil {
            await recorder.latencies().count == 1
        }

        XCTAssertTrue(reported)
        let latencies = await recorder.latencies()
        XCTAssertEqual(latencies, [250])
        let sent = await socket.sentTexts()
        XCTAssertTrue(sent.contains(where: { $0.contains("\"op\":2") }))
        XCTAssertTrue(sent.contains(where: { $0.contains("\"op\":1") }))

        await connection.disconnect()
    }

    func testReceiveFailureReportsCloseCodeAndReconnects() async {
        let failingSocket = FakeGatewaySocket(
            scriptedResults: [.failure(SocketFailure.disconnected)],
            closeCodeOnFailure: .protocolError
        )
        let replacementSocket = FakeGatewaySocket()
        let factory = SocketFactoryQueue(sockets: [failingSocket, replacementSocket])
        let recorder = EventRecorder()
        let connection = makeConnection(
            factory: factory,
            sleep: { _ in }
        )

        await connection.setOnConnectionState { state in
            await recorder.record(state: state)
        }
        await connection.setOnGatewayClose { code in
            await recorder.record(closeCode: code)
        }

        await connection.connect(token: "bot-token")

        let reconnected = await waitUntil {
            await factory.createdCount() == 2
        }

        XCTAssertTrue(reconnected)
        let states = await recorder.states()
        let closeCodes = await recorder.closeCodes()
        XCTAssertTrue(states.contains(.reconnecting))
        XCTAssertEqual(closeCodes, [URLSessionWebSocketTask.CloseCode.protocolError.rawValue])

        await connection.disconnect()
    }

    func testGoingAwayCloseReconnectsWithoutFlaggingAnAbnormalClose() async {
        let failingSocket = FakeGatewaySocket(
            scriptedResults: [.failure(SocketFailure.disconnected)],
            closeCodeOnFailure: .goingAway
        )
        let replacementSocket = FakeGatewaySocket()
        let factory = SocketFactoryQueue(sockets: [failingSocket, replacementSocket])
        let recorder = EventRecorder()
        let connection = makeConnection(
            factory: factory,
            sleep: { _ in }
        )

        await connection.setOnGatewayClose { code in
            await recorder.record(closeCode: code)
        }

        await connection.connect(token: "bot-token")

        let reconnected = await waitUntil {
            await factory.createdCount() == 2
        }

        XCTAssertTrue(reconnected)
        let closeCodes = await recorder.closeCodes()
        XCTAssertTrue(closeCodes.isEmpty, "1001 is Discord cycling a host, not a fault to report")

        await connection.disconnect()
    }

    func testUnrecoverableCloseStopsInsteadOfReconnecting() async {
        for code in ConnectionDiagnostics.unrecoverableGatewayCloseCodes.sorted() {
            let rejected = FakeGatewaySocket(
                scriptedResults: [
                    .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                    .failure(SocketFailure.disconnected)
                ],
                closeCodeOnFailure: URLSessionWebSocketTask.CloseCode(rawValue: code)!
            )
            let factory = SocketFactoryQueue(sockets: [rejected, FakeGatewaySocket()])
            let recorder = EventRecorder()
            let reconnects = ReconnectDiagnosticRecorder()
            let connection = makeConnection(factory: factory, sleep: { _ in })
            await connection.setOnConnectionState { state in
                await recorder.record(state: state)
            }
            await connection.setOnGatewayClose { code in
                await recorder.record(closeCode: code)
            }
            await connection.setOnReconnectDiagnostic { diagnostic in
                await reconnects.record(diagnostic)
            }

            await connection.connect(token: "bot-token")

            let stopped = await waitUntil {
                await recorder.states().last == .stopped
            }
            XCTAssertTrue(stopped, "Close \(code)")
            let closeCodes = await recorder.closeCodes()
            XCTAssertEqual(closeCodes, [code])
            let scheduled = await reconnects.diagnostics()
            XCTAssertTrue(scheduled.isEmpty, "Close \(code) must not schedule a reconnect")
            let created = await factory.createdCount()
            XCTAssertEqual(created, 1, "Close \(code) must not open another socket")
        }
    }

    func testUnrecoverableCloseCancelsAPendingReconnect() async {
        let rejected = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":7,"d":null}"#),
                .failure(SocketFailure.disconnected)
            ],
            closeCodeOnFailure: URLSessionWebSocketTask.CloseCode(rawValue: 4004)!
        )
        let factory = SocketFactoryQueue(sockets: [rejected, FakeGatewaySocket()])
        let recorder = EventRecorder()
        let connection = makeConnection(
            factory: factory,
            sleep: { _ in try? await Task.sleep(nanoseconds: 50_000_000) }
        )
        await connection.setOnConnectionState { state in
            await recorder.record(state: state)
        }

        await connection.connect(token: "bot-token")

        let stopped = await waitUntil {
            await recorder.states().last == .stopped
        }
        XCTAssertTrue(stopped)
        try? await Task.sleep(nanoseconds: 200_000_000)
        let created = await factory.createdCount()
        XCTAssertEqual(created, 1, "The reconnect scheduled by op 7 must not fire after a rejection")
    }

    func testConnectAfterRejectionIdentifiesAgain() async {
        let rejected = FakeGatewaySocket(
            scriptedResults: [.failure(SocketFailure.disconnected)],
            closeCodeOnFailure: URLSessionWebSocketTask.CloseCode(rawValue: 4014)!
        )
        let replacement = FakeGatewaySocket(
            scriptedResults: [.success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#)]
        )
        let factory = SocketFactoryQueue(sockets: [rejected, replacement])
        let recorder = EventRecorder()
        let connection = makeConnection(factory: factory, sleep: { _ in })
        await connection.setOnConnectionState { state in
            await recorder.record(state: state)
        }

        await connection.connect(token: "bot-token")
        let stopped = await waitUntil {
            await recorder.states().last == .stopped
        }
        XCTAssertTrue(stopped)

        await connection.connect(token: "fixed-token")
        let identified = await waitUntil {
            await replacement.sentTexts().contains(where: { $0.contains("\"op\":2") && $0.contains("fixed-token") })
        }
        XCTAssertTrue(identified)
        await connection.disconnect()
    }

    func testReconnectResumesGatewaySessionWithoutASecondIdentify() async {
        let initialSocket = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .success(#"{"op":0,"s":42,"t":"READY","d":{"session_id":"session-1"}}"#),
                .failure(SocketFailure.disconnected)
            ]
        )
        let resumedSocket = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .success(#"{"op":0,"s":43,"t":"RESUMED","d":{}}"#)
            ]
        )
        let factory = SocketFactoryQueue(sockets: [initialSocket, resumedSocket])
        let recorder = EventRecorder()
        let connection = makeConnection(factory: factory, sleep: { _ in }, reconnectJitter: { _ in 0 })

        await connection.setOnConnectionState { state in
            await recorder.record(state: state)
        }
        await connection.connect(token: "bot-token")

        let resumed = await waitUntil {
            let sent = await resumedSocket.sentTexts()
            let states = await recorder.states()
            return sent.contains(where: { $0.contains("\"op\":6") })
                && states.last == .running
        }

        XCTAssertTrue(resumed)
        let sent = await resumedSocket.sentTexts()
        XCTAssertTrue(sent.contains(where: { $0.contains("\"op\":6") && $0.contains("session-1") }))
        XCTAssertFalse(sent.contains(where: { $0.contains("\"op\":2") }), "a resumable reconnect must not re-identify")

        await connection.disconnect()
    }

    func testUnreadyReconnectsKeepIncreasingBackoffUntilReady() async {
        let initialSocket = FakeGatewaySocket(
            scriptedResults: [.failure(SocketFailure.disconnected)]
        )
        let helloThenFailure = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .failure(SocketFailure.disconnected)
            ]
        )
        let readyThenFailure = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .success(#"{"op":0,"s":1,"t":"READY","d":{"session_id":"session-1"}}"#),
                .failure(SocketFailure.disconnected)
            ]
        )
        let factory = SocketFactoryQueue(sockets: [initialSocket, helloThenFailure, readyThenFailure, FakeGatewaySocket()])
        let recorder = ReconnectDiagnosticRecorder()
        let connection = makeConnection(factory: factory, sleep: { _ in }, reconnectJitter: { _ in 0 })
        await connection.setOnReconnectDiagnostic { diagnostic in
            await recorder.record(diagnostic)
        }

        await connection.connect(token: "bot-token")

        let retried = await waitUntil {
            await factory.createdCount() == 4
        }

        XCTAssertTrue(retried)
        let delays = await recorder.diagnostics().map(\.delaySeconds)
        XCTAssertEqual(delays, [2, 4, 2], "HELLO alone must not reset reconnect backoff, while READY must reset it")
        await connection.disconnect()
    }

    func testInvalidSessionBacksOffInsteadOfIdentifyingImmediately() async {
        let rejected = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .success(#"{"op":9,"d":false}"#)
            ]
        )
        let replacement = FakeGatewaySocket(
            scriptedResults: [.success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#)]
        )
        let factory = SocketFactoryQueue(sockets: [rejected, replacement])
        let recorder = ReconnectDiagnosticRecorder()
        let connection = makeConnection(factory: factory, sleep: { _ in }, reconnectJitter: { _ in 0 })
        await connection.setOnReconnectDiagnostic { diagnostic in
            await recorder.record(diagnostic)
        }

        await connection.connect(token: "bot-token")

        let identified = await waitUntil {
            await replacement.sentTexts().contains(where: { $0.contains("\"op\":2") })
        }

        XCTAssertTrue(identified)
        let rejectedIdentifies = await rejected.sentTexts().filter { $0.contains("\"op\":2") }.count
        XCTAssertEqual(rejectedIdentifies, 1, "Op 9 must not trigger another IDENTIFY on the same socket")
        let delays = await recorder.diagnostics().map(\.delaySeconds)
        XCTAssertEqual(delays, [2])
        await connection.disconnect()
    }

    func testNearlySpentIdentifyBudgetWaitsForReset() async {
        let held = FakeGatewaySocket(
            scriptedResults: [.success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#)]
        )
        let afterReset = FakeGatewaySocket(
            scriptedResults: [.success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#)]
        )
        let factory = SocketFactoryQueue(sockets: [held, afterReset])
        let limits = SessionStartLimitQueue(limits: [
            .init(remaining: 20, resetAfterSeconds: 3600),
            .init(remaining: 1000, resetAfterSeconds: 1)
        ])
        let recorder = ReconnectDiagnosticRecorder()
        let connection = makeConnection(
            factory: factory,
            sleep: { _ in },
            reconnectJitter: { _ in 0 },
            sessionStartLimit: { _, _ in await limits.next() }
        )
        await connection.setOnReconnectDiagnostic { diagnostic in
            await recorder.record(diagnostic)
        }

        await connection.connect(token: "bot-token")

        let identified = await waitUntil {
            await afterReset.sentTexts().contains(where: { $0.contains("\"op\":2") })
        }

        XCTAssertTrue(identified)
        let heldSent = await held.sentTexts()
        XCTAssertFalse(heldSent.contains(where: { $0.contains("\"op\":2") }))
        let delays = await recorder.diagnostics().map(\.delaySeconds)
        XCTAssertEqual(delays, [3600])
        await connection.disconnect()
    }

    func testSessionStartLimitDecodesAndRoundsResetUp() {
        let body = #"{"url":"wss://gateway.discord.gg","shards":1,"session_start_limit":{"total":1000,"remaining":42,"reset_after":1500,"max_concurrency":1}}"#
        XCTAssertEqual(
            DiscordGatewayConnection.SessionStartLimit(gatewayBotResponse: Data(body.utf8)),
            .init(remaining: 42, resetAfterSeconds: 2)
        )
        XCTAssertNil(DiscordGatewayConnection.SessionStartLimit(gatewayBotResponse: Data("{}".utf8)))
    }

    /// A ten-minute delay used to hold the receive loop, which awaits each
    /// payload handler: later messages and heartbeat ACKs went unread.
    func testDelayedAutomationDoesNotHoldTheReceiveLoop() async {
        func message(_ id: String) -> String {
            #"{"op":0,"s":1,"t":"MESSAGE_CREATE","d":{"id":"\#(id)","channel_id":"c","guild_id":"g","content":"hi","author":{"id":"u","username":"tester"}}}"#
        }
        let socket = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .success(message("first")),
                .success(message("second")),
                .success(#"{"op":1,"d":null}"#),
                .success(#"{"op":11,"d":null}"#)
            ]
        )
        let sends = DispatchRecorder()
        let engine = AutomationService(aiService: DiscordAIService(), dependencies: .init(
            sendMessage: { _, _, _ in await sends.record("send") },
            sendPayloadMessage: { _, _, _ in await sends.record("send") },
            sendDM: { _, _ in }, addReaction: { _, _, _, _ in }, deleteMessage: { _, _, _ in },
            addRole: { _, _, _, _ in }, removeRole: { _, _, _, _ in }, timeoutMember: { _, _, _, _ in },
            kickMember: { _, _, _, _ in }, moveMember: { _, _, _, _ in }, sendWebhook: { _, _ in },
            resolveChannelName: { _, _ in "general" }, resolveGuildName: { _ in "guild" }, log: { _ in },
            recordAutomationRun: { _, _, _, _, _, _ in }
        ))
        let rule = Automations.Rule(id: "slow", name: "Slow reply", trigger: .init(kind: .messageCreated), steps: [
            .init(kind: .delay, delaySeconds: 600),
            .init(kind: .sendMessage, sendTarget: .sameChannel, content: "late")
        ])
        let handled = DispatchRecorder()
        let recorder = EventRecorder()
        let connection = makeConnection(factory: SocketFactoryQueue(sockets: [socket]))
        await connection.setOnPayload { payload in
            guard payload.t == "MESSAGE_CREATE", case let .object(map)? = payload.d, case let .string(id)? = map["id"] else { return }
            let event = SwiftBotEvent.message(.init(guildId: "g", userId: "u", username: "tester", channelId: "c",
                messageId: id, content: "hi", isDirectMessage: false, authorIsBot: false))
            await engine.dispatch(event: event, rules: [rule], token: "bot-token")
            await handled.record(id)
        }
        await connection.setOnHeartbeatLatency { await recorder.record(latency: $0) }

        await connection.connect(token: "bot-token")
        let caughtUp = await waitUntil {
            let messages = await handled.values()
            let latencies = await recorder.latencies()
            return messages == ["first", "second"] && !latencies.isEmpty
        }

        XCTAssertTrue(caughtUp, "The second message and the heartbeat ACK must be read while the first run waits")
        let earlySends = await sends.values()
        XCTAssertTrue(earlySends.isEmpty, "The delay itself is still honoured")
        _ = await engine.pauseAndDrain()
        await connection.disconnect()
    }

    func testMissingScheduledAckReconnects() async {
        let socket = FakeGatewaySocket(scriptedResults: [.success(#"{"op":10,"d":{"heartbeat_interval":10}}"#)])
        let factory = SocketFactoryQueue(sockets: [socket, FakeGatewaySocket()])
        let connection = makeConnection(factory: factory, sleep: { delay in
            if delay < 1_000_000_000 { try? await Task.sleep(nanoseconds: delay) }
        })
        await connection.connect(token: "test")
        let replaced = await waitUntil { await factory.createdCount() == 2 }
        XCTAssertTrue(replaced)
        await connection.disconnect()
    }

    func testFailedIdentifyReconnectsWithoutReportingRunning() async {
        let socket = FakeGatewaySocket(scriptedResults: [.success(#"{"op":10,"d":{}}"#)], failWrites: true)
        let factory = SocketFactoryQueue(sockets: [socket, FakeGatewaySocket()])
        let connection = makeConnection(factory: factory, sleep: { _ in })
        let recorder = EventRecorder()
        await connection.setOnConnectionState { await recorder.record(state: $0) }
        await connection.connect(token: "test")
        let replaced = await waitUntil { await factory.createdCount() == 2 }
        XCTAssertTrue(replaced)
        let states = await recorder.states()
        XCTAssertFalse(states.contains(.running))
        await connection.disconnect()
    }

    func testAckIsReadWhileApplicationHandlerIsSuspendedAndEventsStayOrdered() async {
        let socket = FakeGatewaySocket(scriptedResults: [
            .success(#"{"op":0,"s":1,"t":"FIRST","d":{}}"#),
            .success(#"{"op":0,"s":2,"t":"SECOND","d":{}}"#),
            .success(#"{"op":1,"d":null}"#),
            .success(#"{"op":11,"d":null}"#)
        ])
        let connection = makeConnection(factory: SocketFactoryQueue(sockets: [socket]))
        let (gate, release) = AsyncStream<Void>.makeStream()
        let events = DispatchRecorder()
        let recorder = EventRecorder()
        await connection.setOnPayload { event in
            if event.t == "FIRST" { for await _ in gate {} }
            await events.record(event.t ?? "")
        }
        await connection.setOnHeartbeatLatency { await recorder.record(latency: $0) }
        await connection.connect(token: "test")
        let acknowledged = await waitUntil { await recorder.latencies().count == 1 }
        let pending = await events.values()
        release.finish()
        XCTAssertTrue(acknowledged)
        XCTAssertTrue(pending.isEmpty)
        let ordered = await waitUntil { await events.values() == ["FIRST", "SECOND"] }
        XCTAssertTrue(ordered)
        await connection.disconnect()
    }

    func testFullDispatchQueueResumesFromLastQueuedSequence() async throws {
        var frames: [Result<String, Error>] = [.success(#"{"op":0,"s":1,"t":"READY","d":{"session_id":"s"}}"#)]
        for sequence in 2...600 {
            frames.append(.success(#"{"op":0,"s":\#(sequence),"t":"EVENT","d":{}}"#))
        }
        let replacement = FakeGatewaySocket(scriptedResults: [.success(#"{"op":10,"d":{}}"#)])
        let factory = SocketFactoryQueue(sockets: [FakeGatewaySocket(scriptedResults: frames), replacement])
        let connection = makeConnection(factory: factory, sleep: { _ in })
        let (gate, release) = AsyncStream<Void>.makeStream()
        let delivered = DispatchRecorder()
        await connection.setOnPayload { event in
            if event.s == 1 { for await _ in gate {} }
            await delivered.record(String(event.s ?? 0))
        }
        await connection.connect(token: "test")
        let resumed = await waitUntil { await replacement.sentTexts().contains { $0.contains("\"op\":6") } }
        release.finish()
        XCTAssertTrue(resumed)
        let sent = await replacement.sentTexts()
        let resume = try XCTUnwrap(sent.first)
        let payload = try JSONDecoder().decode(GatewayPayload.self, from: Data(resume.utf8))
        guard case .object(let fields) = payload.d, case .int(let cursor) = fields["seq"] else {
            return XCTFail("Missing resume cursor")
        }
        XCTAssertTrue((1..<600).contains(cursor))
        let drained = await waitUntil { await delivered.values().count == cursor }
        XCTAssertTrue(drained)
        let sequences = await delivered.values()
        XCTAssertEqual(sequences, (1...cursor).map(String.init))
        await connection.disconnect()
    }

    func testRetryRetiresTransportBeforeBlockedReceiveAndRejectsLateReady() async {
        for frame in [#"{"op":7,"d":null}"#, #"{"op":9,"d":false}"#] {
            let first = FakeGatewaySocket(scriptedResults: [.success(frame)], ignoreCancellation: true)
            let factory = SocketFactoryQueue(sockets: [first, FakeGatewaySocket()])
            let connection = makeConnection(factory: factory, sleep: { _ in
                try? await Task.sleep(for: .milliseconds(25))
            })
            let states = EventRecorder()
            await connection.setOnConnectionState { await states.record(state: $0) }
            await connection.connect(token: "fixture")
            let replaced = await waitUntil { await factory.createdCount() == 2 }
            XCTAssertTrue(replaced)
            XCTAssertNotEqual(first.closeCode, .invalid)
            let observed = await states.states()
            XCTAssertFalse(observed.contains(.running))
            await connection.disconnect()
        }
    }

    func testProgressTimeoutReplacesMissingHelloAndMissingReady() async {
        let hello = #"{"op":10,"d":{"heartbeat_interval":60000}}"#
        let ready = #"{"op":0,"s":1,"t":"READY","d":{"session_id":"fixture"}}"#
        let factory = SocketFactoryQueue(sockets: [
            FakeGatewaySocket(), FakeGatewaySocket(scriptedResults: [.success(hello)]),
            FakeGatewaySocket(scriptedResults: [.success(hello), .success(ready)])
        ])
        let recorder = ReconnectDiagnosticRecorder()
        let connection = DiscordGatewayConnection(
            session: .shared, gatewayURL: URL(string: "wss://gateway.discord.gg")!,
            dependencies: .init(helloTimeout: .milliseconds(100), readyTimeout: .milliseconds(100),
                                socketFactory: { _, _ in await factory.nextSocket() }, sleep: { _ in },
                                sessionStartLimit: { _, _ in nil })
        )
        await connection.setOnReconnectDiagnostic { await recorder.record($0) }
        await connection.connect(token: "fixture")
        let replaced = await waitUntil { await factory.createdCount() == 3 }
        XCTAssertTrue(replaced)
        try? await Task.sleep(for: .milliseconds(250))
        let reasons = await recorder.diagnostics().map(\.reason)
        XCTAssertEqual(reasons, ["Gateway timed out waiting for HELLO", "Gateway timed out waiting for READY or RESUMED"])
        await connection.disconnect()
    }

    func testRetiredGrantCannotIdentifyAfterDelayedBudgetRead() async throws {
        let permit = DiscordWritePermit()
        permit.update(enabled: true, deadline: nil)
        let grant = try permit.capture()
        let first = FakeGatewaySocket(scriptedResults: [.success(#"{"op":10,"d":{}}"#)])
        let factory = SocketFactoryQueue(sockets: [first])
        let observed = DispatchRecorder()
        let (gate, release) = AsyncStream<Void>.makeStream()
        let connection = makeConnection(factory: factory, sessionStartLimit: { _, _ in
            await observed.record("entered")
            for await _ in gate {}
            await observed.record("returned")
            return nil
        })
        await connection.connect(token: "fixture", canAuthenticate: { (try? permit.capture()) == grant })
        let entered = await waitUntil { await observed.values() == ["entered"] }
        XCTAssertTrue(entered)
        permit.update(enabled: false, deadline: nil)
        permit.update(enabled: true, deadline: nil)
        release.finish()
        let finished = await waitUntil { await observed.values().count == 2 }
        XCTAssertTrue(finished)
        await connection.disconnect()
        let messages = await first.sentTexts()
        XCTAssertTrue(messages.isEmpty)
    }

    func testStopDuringSilentHelloCancelsProgressAndPreventsReplacement() async {
        let socket = FakeGatewaySocket(ignoreCancellation: true)
        let factory = SocketFactoryQueue(sockets: [socket, FakeGatewaySocket()])
        let connection = DiscordGatewayConnection(
            session: .shared, gatewayURL: URL(string: "wss://gateway.discord.gg")!,
            dependencies: .init(helloTimeout: .milliseconds(100),
                                socketFactory: { _, _ in await factory.nextSocket() }, sleep: { _ in },
                                sessionStartLimit: { _, _ in nil })
        )
        await connection.connect(token: "fixture")
        await connection.disconnect()
        try? await Task.sleep(for: .milliseconds(250))
        let count = await factory.createdCount()
        XCTAssertEqual(count, 1)
        XCTAssertNotEqual(socket.closeCode, .invalid)
    }

    func testGrantRevokedDuringResumeSocketCreationNeverWrites() async throws {
        let permit = DiscordWritePermit()
        permit.update(enabled: true, deadline: nil)
        let grant = try permit.capture()
        let hello = #"{"op":10,"d":{}}"#
        let first = FakeGatewaySocket(scriptedResults: [
            .success(hello), .success(#"{"op":0,"s":7,"t":"READY","d":{"session_id":"fixture"}}"#),
            .success(#"{"op":7,"d":null}"#)
        ])
        let second = FakeGatewaySocket(scriptedResults: [.success(hello)])
        let factory = SocketFactoryQueue(sockets: [first, second])
        let connection = DiscordGatewayConnection(
            session: .shared, gatewayURL: URL(string: "wss://gateway.discord.gg")!,
            dependencies: .init(socketFactory: { _, _ in
                let socket = await factory.nextSocket()
                if await factory.createdCount() > 1 {
                    permit.update(enabled: false, deadline: nil)
                    permit.update(enabled: true, deadline: nil)
                }
                return socket
            }, sleep: { _ in }, sessionStartLimit: { _, _ in nil })
        )
        await connection.connect(token: "fixture", canAuthenticate: { (try? permit.capture()) == grant })
        let closed = await waitUntil { second.closeCode != .invalid }
        XCTAssertTrue(closed)
        let writes = await second.sentTexts()
        XCTAssertTrue(writes.isEmpty)
        await connection.disconnect()
    }

    func testResumableInvalidSessionUsesTrustedResumeHostAndSequence() async {
        let hello = #"{"op":10,"d":{}}"#
        let first = FakeGatewaySocket(scriptedResults: [
            .success(hello),
            .success(#"{"op":0,"s":7,"t":"READY","d":{"session_id":"s","resume_gateway_url":"wss://resume.discord.gg"}}"#),
            .success(#"{"op":9,"d":true}"#)
        ])
        let next = FakeGatewaySocket(scriptedResults: [.success(hello)])
        let factory = SocketFactoryQueue(sockets: [first, next])
        let urls = DispatchRecorder()
        let connection = DiscordGatewayConnection(
            session: .shared, gatewayURL: URL(string: "wss://gateway.discord.gg/?v=10&encoding=json")!,
            dependencies: .init(socketFactory: { _, url in
                await urls.record(url.absoluteString)
                return await factory.nextSocket()
            }, sleep: { _ in }, sessionStartLimit: { _, _ in nil })
        )
        await connection.connect(token: "fixture")
        let resumed = await waitUntil { await next.sentTexts().contains { $0.contains("\"op\":6") } }
        XCTAssertTrue(resumed)
        let addresses = await urls.values()
        XCTAssertEqual(addresses.last, "wss://resume.discord.gg?v=10&encoding=json")
        await connection.disconnect()
    }

    func testTimeoutOnResumeHostFallsBackWithCursorThenInvalidSessionIdentifiesOnce() async {
        let hello = #"{"op":10,"d":{"heartbeat_interval":60000}}"#
        let initial = FakeGatewaySocket(scriptedResults: [
            .success(hello),
            .success(#"{"op":0,"s":42,"t":"READY","d":{"session_id":"s","resume_gateway_url":"wss://resume.discord.gg"}}"#),
            .failure(URLError(.timedOut))
        ])
        let unavailable = FakeGatewaySocket(scriptedResults: [.failure(URLError(.timedOut))])
        let rejected = FakeGatewaySocket(scriptedResults: [
            .success(hello), .success(#"{"op":9,"d":false}"#)
        ], ignoreCancellation: true)
        let fresh = FakeGatewaySocket(scriptedResults: [
            .success(hello), .success(#"{"op":0,"s":1,"t":"READY","d":{"session_id":"new"}}"#),
            .success(#"{"op":1,"d":null}"#), .success(#"{"op":11,"d":null}"#)
        ])
        let factory = SocketFactoryQueue(sockets: [initial, unavailable, rejected, fresh])
        let urls = DispatchRecorder()
        let diagnostics = ReconnectDiagnosticRecorder()
        let events = EventRecorder()
        let base = "wss://gateway.discord.gg/?v=10&encoding=json"
        let connection = DiscordGatewayConnection(
            session: .shared, gatewayURL: URL(string: base)!,
            dependencies: .init(socketFactory: { _, url in
                await urls.record(url.absoluteString)
                return await factory.nextSocket()
            }, sleep: { _ in try? await Task.sleep(for: .milliseconds(20)) },
               reconnectJitter: { _ in 0 }, sessionStartLimit: { _, _ in nil })
        )
        await connection.setOnHeartbeatLatency { await events.record(latency: $0) }
        await connection.setOnConnectionState { await events.record(state: $0) }
        await connection.setOnReconnectDiagnostic { await diagnostics.record($0) }
        await connection.connect(token: "fixture")
        let recovered = await waitUntil { await events.latencies().count == 1 }
        XCTAssertTrue(recovered)
        let attempts = await urls.values()
        XCTAssertEqual(attempts, [base, "wss://resume.discord.gg?v=10&encoding=json", base, base])
        let delays = await diagnostics.diagnostics().map(\.delaySeconds)
        XCTAssertEqual(delays, [2, 4, 8])
        let resume = await rejected.sentTexts()
        XCTAssertTrue(resume.contains { $0.contains("\"op\":6") && $0.contains("\"seq\":42") })
        XCTAssertNotEqual(rejected.closeCode, .invalid)
        let sent = await fresh.sentTexts()
        XCTAssertEqual(sent.filter { $0.contains("\"op\":2") }.count, 1)
        XCTAssertFalse(sent.contains { $0.contains("\"op\":6") })
        let states = await events.states()
        XCTAssertEqual(states.filter { $0 == .running }.count, 2)
        await connection.disconnect()
    }

    func testHeartbeatClockStartsAtHelloDuringSlowIdentityBudgetLookup() async {
        let socket = FakeGatewaySocket(scriptedResults: [
            .success(#"{"op":10,"d":{"heartbeat_interval":250}}"#)
        ])
        let factory = SocketFactoryQueue(sockets: [socket])
        let (gate, release) = AsyncStream<Void>.makeStream()
        let connection = makeConnection(factory: factory, sessionStartLimit: { _, _ in
            for await _ in gate {}
            return nil
        })
        await connection.connect(token: "fixture")
        let beat = await waitUntil(timeoutNanoseconds: 400_000_000) {
            await socket.sentTexts().contains { $0.contains("\"op\":1") && $0.contains("\"d\":null") }
        }
        let sent = await socket.sentTexts()
        release.finish()
        XCTAssertTrue(beat)
        XCTAssertFalse(sent.contains { $0.contains("\"op\":2") })
        await connection.disconnect()
    }

    func testInvalidationDuringBackoffDiscardsOldCursorAndStopsOldHeartbeats() async {
        let old = FakeGatewaySocket(scriptedResults: [
            .success(#"{"op":10,"d":{"heartbeat_interval":30}}"#),
            .success(#"{"op":0,"s":12,"t":"READY","d":{"session_id":"s"}}"#),
            .success(#"{"op":7,"d":null}"#),
            .success(#"{"op":9,"d":false}"#)
        ])
        let fresh = FakeGatewaySocket(scriptedResults: [.success(#"{"op":10,"d":{}}"#)])
        let factory = SocketFactoryQueue(sockets: [old, fresh])
        let connection = makeConnection(factory: factory, sleep: { _ in try? await Task.sleep(for: .milliseconds(150)) })
        await connection.connect(token: "fixture")
        let recovered = await waitUntil { await fresh.sentTexts().contains { $0.contains("\"op\":2") } }
        XCTAssertTrue(recovered)
        let oldWrites = await old.sentTexts()
        XCTAssertFalse(oldWrites.contains { $0.contains("\"op\":1,") || $0.contains("\"op\":1}") })
        await connection.disconnect()
    }

    func testStalledHeartbeatSendHasIndependentRecoveryAndRedactedCause() async {
        let socket = FakeGatewaySocket(scriptedResults: [
            .success(#"{"op":10,"d":{"heartbeat_interval":50}}"#),
            .success(#"{"op":0,"s":6,"t":"READY","d":{"session_id":"s"}}"#)
        ], stallHeartbeat: true)
        let timeout = URLError(.timedOut, userInfo: [NSLocalizedDescriptionKey: "sensitive content"])
        let failed = FakeGatewaySocket(scriptedResults: [.failure(timeout)])
        let factory = SocketFactoryQueue(sockets: [socket, failed, FakeGatewaySocket()])
        let diagnostics = ReconnectDiagnosticRecorder()
        let connection = makeConnection(factory: factory, sleep: { _ in })
        await connection.setOnReconnectDiagnostic { await diagnostics.record($0) }
        await connection.connect(token: "fixture")
        let recovered = await waitUntil { await factory.createdCount() == 3 }
        XCTAssertTrue(recovered)
        let reasons = await diagnostics.diagnostics().map(\.reason)
        XCTAssertEqual(reasons, ["Gateway timed out waiting for heartbeat ACK", "Gateway connection timed out"])
        await connection.disconnect()
    }

    @MainActor
    func testGatewayProgressUsesElapsedTimeAndClearsOldAckOnReconnect() async {
        let model = AppModel()
        await model.configureServiceCallbacks()
        model.status = .running
        let ack = await model.service.onHeartbeatLatency
        await ack?(25)
        XCTAssertTrue(model.gatewayProgress.contains("last ACK"))
        model.status = .reconnecting
        model.connectionDiagnostics.recordGatewayReconnect(.init(
            at: .distantPast, generation: 8, delaySeconds: 15, closeCode: nil, reason: "Gateway connection lost"
        ))
        XCTAssertTrue(model.gatewayProgress.contains("Gateway connection lost"))
        XCTAssertTrue(model.gatewayProgress.contains("due in"))
        model.status = .running
        XCTAssertTrue(model.gatewayProgress.contains("first ACK pending"))
        XCTAssertFalse(model.gatewayProgress.contains("Gateway connection lost"))
        model.status = .stopped
    }

    func testNoVoiceWriteWhileReconnectCallbackIsSuspended() async {
        let first = FakeGatewaySocket(scriptedResults: [
            .success(#"{"op":10,"d":{}}"#),
            .success(#"{"op":0,"s":12,"t":"READY","d":{"session_id":"s"}}"#),
            .success(#"{"op":7,"d":null}"#)
        ])
        let connection = makeConnection(factory: SocketFactoryQueue(sockets: [first]))
        let events = EventRecorder()
        let (gate, release) = AsyncStream<Void>.makeStream()
        await connection.setOnConnectionState { state in
            await events.record(state: state)
            if state == .reconnecting { for await _ in gate {} }
        }
        await connection.connect(token: "fixture")
        let started = await waitUntil { await events.states().last == .reconnecting }
        XCTAssertTrue(started)
        let sent = await connection.sendVoiceStateUpdate(guildID: "guild", channelID: "voice", canWrite: { true })
        release.finish()
        await connection.disconnect()
        let writes = await first.sentTexts()
        XCTAssertFalse(sent)
        XCTAssertFalse(writes.contains { $0.contains("\"op\":4") })
    }

    func testRealWebSocketDoesNotWaitFor77SecondPeerAfterInvalidSession() async throws {
        let server = try GatewayPeerHold()
        server.start()
        defer { server.stop() }
        let listening = await waitUntil(timeoutNanoseconds: 5_000_000_000) { server.port != nil }
        XCTAssertTrue(listening)
        let port = try XCTUnwrap(server.port)
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let connection = DiscordGatewayConnection(
            session: session, gatewayURL: URL(string: "ws://127.0.0.1:\(port)/")!,
            dependencies: .init(firstHeartbeatDelay: { $0 / 2 }, reconnectJitter: { _ in 0 },
                                sessionStartLimit: { _, _ in nil })
        )
        let events = EventRecorder()
        let retries = ReconnectDiagnosticRecorder()
        await connection.setOnConnectionState { await events.record(state: $0) }
        await connection.setOnReconnectDiagnostic { await retries.record($0) }
        await connection.connect(token: "loopback-only")
        let recovered = await waitUntil(timeoutNanoseconds: 8_000_000_000) {
            await events.states().last == .running
        }
        await connection.disconnect()
        XCTAssertTrue(recovered, "The second handshake must finish without waiting for the first peer")
        let attempts = await retries.diagnostics()
        XCTAssertEqual(attempts.map(\.delaySeconds), [2])
        XCTAssertEqual(attempts.first?.reason, "Gateway invalidated the session (op 9)")
        XCTAssertEqual(server.handshakes, 2)
    }

    private func makeConnection(
        factory: SocketFactoryQueue,
        dateProvider: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (UInt64) async -> Void = { nanoseconds in
            try? await Task.sleep(nanoseconds: nanoseconds)
        },
        reconnectJitter: @escaping @Sendable (Int) -> Int = { _ in 0 },
        sessionStartLimit: @escaping @Sendable (URLSession, String) async -> DiscordGatewayConnection.SessionStartLimit? = { _, _ in nil }
    ) -> DiscordGatewayConnection {
        DiscordGatewayConnection(
            session: URLSession(configuration: .ephemeral),
            gatewayURL: URL(string: "wss://gateway.discord.gg/?v=10&encoding=json")!,
            dependencies: .init(
                firstHeartbeatDelay: { $0 / 2 },
                socketFactory: { _, _ in
                    await factory.nextSocket()
                },
                dateProvider: dateProvider,
                sleep: sleep,
                reconnectJitter: reconnectJitter,
                sessionStartLimit: sessionStartLimit
            )
        )
    }

    private func waitUntil(
        timeoutNanoseconds: UInt64 = 1_500_000_000,
        intervalNanoseconds: UInt64 = 20_000_000,
        condition: @escaping @Sendable () async -> Bool
    ) async -> Bool {
        let deadline = Date().timeIntervalSince1970 + (Double(timeoutNanoseconds) / 1_000_000_000)
        while Date().timeIntervalSince1970 < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: intervalNanoseconds)
        }
        return await condition()
    }
}

private enum SocketFailure: Error {
    case disconnected
}

private actor DispatchRecorder {
    private var recorded: [String] = []
    func record(_ value: String) { recorded.append(value) }
    func values() -> [String] { recorded }
}

private actor EventRecorder {
    private var recordedStates: [BotStatus] = []
    private var recordedLatencies: [Int] = []
    private var recordedCloseCodes: [Int] = []

    func record(state: BotStatus) {
        recordedStates.append(state)
    }

    func record(latency: Int) {
        recordedLatencies.append(latency)
    }

    func record(closeCode: Int) {
        recordedCloseCodes.append(closeCode)
    }

    func states() -> [BotStatus] {
        recordedStates
    }

    func latencies() -> [Int] {
        recordedLatencies
    }

    func closeCodes() -> [Int] {
        recordedCloseCodes
    }
}

private actor ReconnectDiagnosticRecorder {
    private var recorded: [DiscordGatewayConnection.ReconnectDiagnostic] = []

    func record(_ diagnostic: DiscordGatewayConnection.ReconnectDiagnostic) {
        recorded.append(diagnostic)
    }

    func diagnostics() -> [DiscordGatewayConnection.ReconnectDiagnostic] {
        recorded
    }
}

private actor SessionStartLimitQueue {
    private var limits: [DiscordGatewayConnection.SessionStartLimit]

    init(limits: [DiscordGatewayConnection.SessionStartLimit]) {
        self.limits = limits
    }

    func next() -> DiscordGatewayConnection.SessionStartLimit? {
        limits.isEmpty ? nil : limits.removeFirst()
    }
}

private actor SocketFactoryQueue {
    private var sockets: [FakeGatewaySocket]
    private var created = 0

    init(sockets: [FakeGatewaySocket]) {
        self.sockets = sockets
    }

    func nextSocket() -> FakeGatewaySocket {
        created += 1
        if sockets.isEmpty {
            return FakeGatewaySocket()
        }
        return sockets.removeFirst()
    }

    func createdCount() -> Int {
        created
    }
}

private final class FakeGatewaySocket: DiscordGatewayConnection.Socket, @unchecked Sendable {
    private actor State {
        private var scriptedResults: [Result<String, Error>]
        private var sentTexts: [String] = []

        init(scriptedResults: [Result<String, Error>]) {
            self.scriptedResults = scriptedResults
        }

        func nextResult() async -> Result<String, Error>? {
            guard !scriptedResults.isEmpty else { return nil }
            return scriptedResults.removeFirst()
        }

        func recordSent(_ text: String) {
            sentTexts.append(text)
        }

        func snapshotSentTexts() -> [String] {
            sentTexts
        }
    }

    private let ignoreCancellation: Bool
    private let failWrites: Bool
    private let stallHeartbeat: Bool
    private let state: State
    private let closeCodeOnFailure: URLSessionWebSocketTask.CloseCode
    private let lock = NSLock()
    private var storedCloseCode: URLSessionWebSocketTask.CloseCode = .invalid

    init(
        scriptedResults: [Result<String, Error>] = [],
        closeCodeOnFailure: URLSessionWebSocketTask.CloseCode = .invalid,
        failWrites: Bool = false,
        stallHeartbeat: Bool = false,
        ignoreCancellation: Bool = false
    ) {
        self.stallHeartbeat = stallHeartbeat
        self.ignoreCancellation = ignoreCancellation
        self.failWrites = failWrites
        state = State(scriptedResults: scriptedResults)
        self.closeCodeOnFailure = closeCodeOnFailure
    }

    var closeCode: URLSessionWebSocketTask.CloseCode {
        lock.lock()
        defer { lock.unlock() }
        return storedCloseCode
    }

    func resume() {}

    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        lock.lock()
        storedCloseCode = closeCode
        lock.unlock()
    }

    func receive() async throws -> URLSessionWebSocketTask.Message {
        if let next = await state.nextResult() {
            switch next {
            case .success(let text):
                return .string(text)
            case .failure(let error):
                setStoredCloseCode(closeCodeOnFailure)
                throw error
            }
        }

        if ignoreCancellation {
            // URLSession may return a buffered frame only after transport retirement.
            // Bound the simulated peer hold so a regression fails instead of hanging CI.
            let stop = ContinuousClock.now + .seconds(3)
            while closeCode == .invalid, ContinuousClock.now < stop {
                await Task.detached { try? await Task.sleep(for: .milliseconds(10)) }.value
            }
            return .string(#"{"op":0,"s":1,"t":"READY","d":{"session_id":"obsolete"}}"#)
        }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        throw CancellationError()
    }

    func send(_ message: URLSessionWebSocketTask.Message) async throws {
        if failWrites { throw SocketFailure.disconnected }
        guard case .string(let text) = message else { return }
        await state.recordSent(text)
        if stallHeartbeat, text.contains("\"op\":1") {
            try await Task.sleep(for: .seconds(5))
        }
    }

    func sentTexts() async -> [String] {
        await state.snapshotSentTexts()
    }

    private func setStoredCloseCode(_ closeCode: URLSessionWebSocketTask.CloseCode) {
        lock.lock()
        storedCloseCode = closeCode
        lock.unlock()
    }
}

private final class FixedDateProvider: @unchecked Sendable {
    private let lock = NSLock()
    private var dates: [Date]
    private var fallback: Date

    init(dates: [Date]) {
        self.dates = dates
        fallback = dates.last ?? Date(timeIntervalSince1970: 0)
    }

    func next() -> Date {
        lock.lock()
        defer { lock.unlock() }
        guard !dates.isEmpty else { return fallback }
        let nextDate = dates.removeFirst()
        fallback = nextDate
        return nextDate
    }
}

/// Reproduce the peer hold with the actual URLSession socket. After op 9 the
/// first peer stays silent for up to 77 seconds. End early on successful recovery.
private final class GatewayPeerHold: @unchecked Sendable {
    private let queue = DispatchQueue(label: "swiftbot.gateway.loopback")
    private let listener: NWListener
    private var clients: [NWConnection] = []
    private var identified = 0
    private var listeningPort: UInt16?
    var handshakes: Int { queue.sync { identified } }
    var port: UInt16? { queue.sync { listeningPort } }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        listener = try NWListener(using: parameters)
    }

    func start() {
        listener.stateUpdateHandler = { [weak self] state in
            if case .ready = state { self?.listeningPort = self?.listener.port?.rawValue }
        }
        listener.newConnectionHandler = { [weak self] client in
            guard let self else { client.cancel(); return }
            clients.append(client)
            client.start(queue: queue)
            send(#"{"op":10,"d":{"heartbeat_interval":45000}}"#, to: client)
            client.receiveMessage { [weak self, weak client] data, _, _, _ in
                guard let self, let client, let data,
                      let packet = try? JSONDecoder().decode(GatewayPayload.self, from: data),
                      packet.op == 2 else { return }
                self.identified += 1
                if self.identified == 1 {
                    self.send(#"{"op":9,"d":false}"#, to: client)
                    self.queue.asyncAfter(deadline: .now() + 77) { [weak client] in client?.cancel() }
                } else {
                    self.send(#"{"op":0,"s":1,"t":"READY","d":{"session_id":"fresh"}}"#, to: client)
                }
            }
        }
        listener.start(queue: queue)
    }

    private func send(_ frame: String, to client: NWConnection) {
        let context = NWConnection.ContentContext(
            identifier: "gateway-fixture", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]
        )
        client.send(content: Data(frame.utf8), contentContext: context, isComplete: true,
                    completion: .contentProcessed { _ in })
    }

    func stop() {
        queue.sync {
            listener.cancel()
            for client in clients { client.cancel() }
            clients.removeAll()
        }
    }
}
