import Synchronization
import XCTest
@testable import SwiftBot

@MainActor
final class HighlighterTests: XCTestCase {
    private let settings = HighlighterSettings(guildID: "10", channelID: "20", notify: true, quotes: true)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testIntegrationDiagnosticsPreserveLastSuccessDuringFailure() async {
        let app = AppModel()
        var sync = settings
        sync.syncReplies = true
        app.highlighter.configure(sync)
        app.highlighterLastReplySync = now
        app.highlighterReplyIssue = "Check the Discord channel."
        app.swiftMinerLastContact = now
        app.settings.swiftMiner.apiKey = "fixture"
        app.settings.swiftMiner.webhookSecret = "fixture"
        let data = await app.adminWebIntegrations()
        XCTAssertEqual(data.lastReplySync, now)
        XCTAssertEqual(data.lastMinerContact, now)
        XCTAssertTrue(data.issues.contains("Check the Discord channel."))
        app.settings.swiftMiner.apiKey = ""
        let unpaired = await app.adminWebIntegrations()
        XCTAssertNil(unpaired.lastMinerContact)
    }

    func testStatusIsConnectedOnceHighlighterAnswers() async {
        let app = AppModel()
        var config = settings
        config.notify = false
        config.syncReplies = true
        app.highlighter.configure(config)
        XCTAssertEqual(app.highlighterStatus, .notConnected)
        app.status = .running
        app.lastPublishedRole = .standalone
        app.settings.commandsEnabled = true
        app.settings.slashCommandsEnabled = true
        XCTAssertEqual(app.highlighterStatus, .setupRequired)
        app.availableTextChannelsByServer = ["10": [.init(id: "20", name: "clips")]]
        XCTAssertEqual(app.highlighterStatus, .enabled)
        var web = await app.adminWebIntegrations()
        XCTAssertNil(web.connected)

        // Reply sync alone is enough. Announcements can stay off.
        app.highlighterLastContact = now
        XCTAssertEqual(app.highlighterStatus, .connected)
        web = await app.adminWebIntegrations()
        XCTAssertEqual(web.connected, true)

        // A current problem outranks an earlier success.
        app.highlighterReplyIssue = "Check the Discord channel."
        XCTAssertEqual(app.highlighterStatus, .setupRequired)
        app.highlighterLastContact = nil
        XCTAssertEqual(app.highlighterStatus, .connectionFailed)
    }

    func testQuoteExportConfirmsHighlighterOnceADay() async {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [HighlighterFixture.self]
        let online = URLSession(configuration: sessionConfig)
        sessionConfig.protocolClasses = [HighlighterOfflineFixture.self]
        let offline = URLSession(configuration: sessionConfig)
        defer { online.invalidateAndCancel(); offline.invalidateAndCancel() }
        let app = AppModel()
        var config = settings
        config.notify = false
        app.highlighter.configure(config)
        app.lastPublishedRole = .standalone
        app.settings.commandsEnabled = true
        app.settings.slashCommandsEnabled = true
        app.availableTextChannelsByServer = ["10": [.init(id: "20", name: "clips")]]
        await app.confirmHighlighterDaily(now: now, using: online)
        XCTAssertNil(app.highlighterLastContact)
        app.status = .running
        await app.confirmHighlighterDaily(now: now, using: online)
        XCTAssertEqual(app.highlighterLastContact, now)
        XCTAssertEqual(app.highlighterStatus, .connected)

        // No second request within a day, so an offline server goes unnoticed.
        await app.confirmHighlighterDaily(now: now.addingTimeInterval(86_399), using: offline)
        XCTAssertEqual(app.highlighterLastContact, now)
        // Quotes still work offline, so the next failed check returns to Enabled.
        await app.confirmHighlighterDaily(now: now.addingTimeInterval(86_400), using: offline)
        XCTAssertNil(app.highlighterLastContact)
        XCTAssertEqual(app.highlighterStatus, .enabled)

        // Failed checks wait an hour instead of repeating every minute.
        await app.confirmHighlighterDaily(now: now.addingTimeInterval(89_999), using: online)
        XCTAssertNil(app.highlighterLastContact)
        await app.confirmHighlighterDaily(now: now.addingTimeInterval(90_000), using: online)
        XCTAssertEqual(app.highlighterLastContact, now.addingTimeInterval(90_000))

        // Reply sync has its own check every minute.
        config.syncReplies = true
        app.highlighter.configure(config)
        app.highlighterLastContact = nil
        await app.confirmHighlighterDaily(now: now.addingTimeInterval(200_000), using: online)
        XCTAssertNil(app.highlighterLastContact)
    }

    private func runningApp(_ config: HighlighterSettings) -> AppModel {
        let app = AppModel()
        app.highlighter.configure(config, now: now)
        app.lastPublishedRole = .standalone
        app.settings.commandsEnabled = true
        app.settings.slashCommandsEnabled = true
        app.availableTextChannelsByServer = ["10": [.init(id: "20", name: "clips")]]
        app.status = .running
        return app
    }

    func testSavedServerProbeSurvivesCreditEditButDoesNotConfirmAnotherServer() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HighlighterFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var config = settings
        config.notify = false
        let app = runningApp(config)
        let count = try await app.probeHighlighterJobs(config, using: session)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(app.highlighterStatus, .connected)
        let nextCheck = app.highlighterNextCheck
        config.credit.toggle()
        XCTAssertTrue(app.configureHighlighter(config, defaults: defaults))
        XCTAssertEqual(app.highlighterStatus, .connected)
        XCTAssertEqual(app.highlighterNextCheck, nextCheck)
        let draft = config
        config.server = "http://192.168.1.10:8798"
        XCTAssertTrue(app.configureHighlighter(config, defaults: defaults))
        _ = try await app.probeHighlighterJobs(draft, using: session)
        XCTAssertEqual(app.highlighterStatus, .enabled)
        let web = await app.adminWebIntegrations()
        XCTAssertNil(web.connected)
    }

    func testReelCheckRetriesTemporaryFailureAndSurfacesPersistentFailure() async throws {
        let app = runningApp(settings)
        let session = HighlighterMonitorFixture.session([503, 200, 503, 503, 200, 200])
        defer { session.invalidateAndCancel() }
        await app.checkHighlighterAnnouncements(using: session)
        XCTAssertEqual(app.highlighterStatus, .connected)
        await app.checkHighlighterAnnouncements(using: session)
        XCTAssertEqual(app.highlighterStatus, .connectionFailed)
        let web = await app.adminWebIntegrations()
        XCTAssertTrue(web.issues.contains { $0.contains("HTTP 503") })
        _ = try await app.probeHighlighterJobs(settings, using: session)
        XCTAssertEqual(app.highlighterStatus, .connected)
        app.highlighterIssue = .delivery
        _ = try await app.probeHighlighterJobs(settings, using: session)
        XCTAssertEqual(app.highlighterStatus, .setupRequired)
        XCTAssertEqual(app.highlighterIssue, .delivery)
        XCTAssertTrue(HighlighterMonitorFixture.codes.withLock { $0.isEmpty })
    }

    func testMonitorFollowsBotReadinessAndSkipsStandby() async {
        let app = runningApp(settings)
        app.status = .connecting
        app.availableTextChannelsByServer = [:]
        app.startMediaMonitor()
        XCTAssertNil(app.highlighterMonitorTask)
        app.status = .running
        XCTAssertNotNil(app.highlighterMonitorTask)
        let interval = await app.checkHighlighterReels()
        XCTAssertEqual(interval, .seconds(5))
        app.lastPublishedRole = .standby
        app.availableTextChannelsByServer = ["10": [.init(id: "20", name: "clips")]]
        let session = HighlighterMonitorFixture.session([])
        defer { session.invalidateAndCancel() }
        await app.checkHighlighterAnnouncements(using: session)
        XCTAssertNil(app.highlighterLastContact)
        XCTAssertEqual(app.highlighterStatus, .notConnected)
        app.status = .reconnecting
        XCTAssertNil(app.highlighterMonitorTask)
        app.status = .running
        app.stopMediaMonitor()
        XCTAssertNil(app.highlighterMonitorTask)
    }

    func testReplyMonitorDoesNotRetryRejectedKeysOrUploadsAndRecoversOnNextSync() async {
        var config = settings
        config.notify = false
        config.syncReplies = true
        config.replyServer = "https://highlighter.example.test"
        let app = runningApp(config)
        let key = "hl_bot_" + String(repeating: "a", count: 64)
        XCTAssertTrue(HighlighterReplyBridge.save(key, for: config))
        let session = HighlighterMonitorFixture.session([401, 200, 503, 502, 200, 204])
        defer {
            session.invalidateAndCancel()
            KeychainHelper.delete(account: "highlighter-reply-key")
        }
        await app.checkHighlighterReplies(using: session)
        XCTAssertEqual(app.highlighterStatus, .connectionFailed)
        XCTAssertTrue(app.highlighterReplyIssue?.contains("rejected the pairing key") == true)
        XCTAssertEqual(HighlighterMonitorFixture.codes.withLock { $0.count }, 5)
        await app.checkHighlighterReplies(using: session)
        XCTAssertEqual(app.highlighterStatus, .connectionFailed)
        XCTAssertTrue(app.highlighterReplyIssue?.contains("HTTP 503") == true)
        XCTAssertEqual(HighlighterMonitorFixture.codes.withLock { $0.count }, 3)
        await app.checkHighlighterReplies(using: session)
        XCTAssertEqual(app.highlighterStatus, .connected)
        XCTAssertNotNil(app.highlighterLastReplySync)
        let web = await app.adminWebIntegrations()
        XCTAssertEqual(web.connected, true)
        XCTAssertTrue(web.issues.isEmpty)
        XCTAssertTrue(HighlighterMonitorFixture.codes.withLock { $0.isEmpty })
    }

    func testCaptionlessMediaDoesNotReportMissingMessageContent() {
        var reply = message("")
        reply["type"] = .int(19)
        reply["message_reference"] = .object(["message_id": .string("10"), "channel_id": .string("20")])
        reply["attachments"] = .array([.object(["id": .string("42")])])
        let scan = HighlighterReplyBridge.scan([reply], postIDs: ["10"], settings: settings)
        XCTAssertFalse(scan.unreadableReplies)
        XCTAssertTrue(scan.replies.isEmpty)
        reply["attachments"] = .array([])
        XCTAssertTrue(HighlighterReplyBridge.scan([reply], postIDs: ["10"], settings: settings).unreadableReplies)
    }

    func testCoachingKeepsChosenOptionsAndReportsUnsupportedCodex() throws {
        typealias Bridge = HighlighterReplyBridge
        XCTAssertEqual(Bridge.coachingModes(for: .init()).count, 4)
        var selection = Bridge.Selection()
        selection.engine = "codex"
        XCTAssertEqual(Bridge.coachingModes(for: selection).map(\.value), ["codex-video", "codex-review"])
        selection.engine = nil
        selection.renderVideo = false
        XCTAssertEqual(Bridge.coachingModes(for: selection).map(\.value), ["apple-review", "codex-review"])

        let reply = try JSONDecoder().decode(Bridge.TaskReply.self, from: Data("""
        {"message":"1 local coaching reviews requested.",
         "jobs":[{"id":"00000000-0000-0000-0000-000000000003","type":"coachingReview","state":"queued","progress":0}]}
        """.utf8))
        func content(_ engine: String) -> String? {
            var chosen = Bridge.Selection()
            chosen.engine = engine
            return Bridge.payload(message: "Queued", reply: reply, target: nil, selection: chosen)["content"] as? String
        }
        XCTAssertTrue(content("codex")?.contains("started an Apple review") == true)
        XCTAssertFalse(content("apple")?.contains("started an Apple review") == true)
    }

    func testWebSettingsExcludeMacAddressesAndIgnoreInjectedFields() throws {
        var local = settings
        local.replyServer = "https://highlighter.example"
        let encoded = try JSONEncoder().encode(AdminWebHighlighterSettings(local))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["guildID", "channelID", "announcing", "quotes", "credit", "syncReplies", "nearbyReplies", "replyCredit"])
        var changed = json
        changed["server"] = "http://192.168.1.99:8797"
        changed["replyServer"] = "https://another.example"
        changed["replyCredit"] = true
        changed["nearbyReplies"] = true
        changed["announcing"] = false
        let edit = try JSONDecoder().decode(AdminWebHighlighterSettings.self, from: JSONSerialization.data(withJSONObject: changed))
        let result = edit.applying(to: local)
        XCTAssertEqual(result.server, local.server)
        XCTAssertEqual(result.replyServer, local.replyServer)
        XCTAssertEqual(result.replyCredit, true)
        XCTAssertEqual(result.nearbyReplies, true)
        XCTAssertFalse(result.notify)
    }

    func testWebConnectionValidationAndStaleAddressProtection() async throws {
        let app = AppModel()
        app.highlighter.configure(settings)
        app.connectedServers = ["10": "Test"]
        app.availableTextChannelsByServer = ["10": [.init(id: "20", name: "clips")]]
        let snapshot = await app.adminWebIntegrations()
        XCTAssertEqual(snapshot.connection.server, settings.server)
        XCTAssertEqual(snapshot.connection.replyServer, "http://127.0.0.1:8797")
        var request = AdminWebHighlighterRequest(action: .save, current: snapshot.highlighter,
            settings: snapshot.highlighter, currentConnection: snapshot.connection, connection: snapshot.connection)
        var other = settings
        other.server = "http://192.168.1.10:8798"
        other.replyServer = "https://highlighter.example"
        request.currentConnection = .init(other)
        let stale = await app.adminWebHighlighter(request)
        XCTAssertFalse(stale.0)
        request.currentConnection = snapshot.connection
        request.connection = .init(other)
        request.replyKey = "invalid"
        let invalid = await app.adminWebHighlighter(request)
        XCTAssertFalse(invalid.0)
        XCTAssertFalse(invalid.1.contains("invalid"))
        request.replyKey = nil
        for (server, reply) in [("http://8.8.8.8:8797", "https://highlighter.example"),
                                (settings.server, "http://highlighter.example")] {
            let body = try JSONSerialization.data(withJSONObject: ["server": server, "replyServer": reply])
            request.connection = try JSONDecoder().decode(AdminWebHighlighterConnection.self, from: body)
            let refused = await app.adminWebHighlighter(request)
            XCTAssertFalse(refused.0)
        }
        XCTAssertEqual(app.highlighter.settings, settings)
    }

    func testWebEditsRejectStaleSettingsInvalidDestinationsAndMinerWrites() async throws {
        let app = AppModel()
        app.highlighter.configure(settings)
        app.connectedServers = ["10": "Test"]
        app.availableTextChannelsByServer = ["10": [.init(id: "20", name: "clips")]]
        let snapshot = await app.adminWebIntegrations()
        XCTAssertEqual(snapshot.highlighter, AdminWebHighlighterSettings(settings))
        XCTAssertTrue(Set(snapshot.providers.map(\.id)).isSuperset(of: ["emojigg", "myinstants"]))
        var invalid = settings
        invalid.channelID = "another-channel"
        let other = AdminWebHighlighterSettings(invalid)
        let stale = await app.adminWebHighlighter(.init(action: .save, current: other, settings: snapshot.highlighter))
        XCTAssertFalse(stale.0)
        let missing = await app.adminWebHighlighter(.init(action: .save, current: snapshot.highlighter, settings: other))
        XCTAssertFalse(missing.0)
        XCTAssertEqual(app.highlighter.settings, settings)
        let before = app.settings.swiftMiner.enabled
        var patch = AdminWebConfigPatch()
        patch.swiftMinerEnabled = !before
        XCTAssertFalse(app.applyAdminWebConfigPatch(patch))
        XCTAssertEqual(app.settings.swiftMiner.enabled, before)
    }

    private func job(_ type: String = "highlightReel", state: String = "completed",
                     outcome: String? = "exported", removed: Bool = false, offset: Double = 0) -> HighlighterJob {
        .init(id: UUID(), type: type, state: state, completedAt: now.addingTimeInterval(offset),
              reelOutcome: outcome, reelRemovedAt: removed ? now : nil, highlightCounts: nil)
    }

    func testNotificationsSkipBacklogAndOnlyAnnounceExports() {
        var state = HighlighterState()
        let first = job()
        let second = job("dailyMontage", outcome: nil, offset: 2)
        let jobs = [second, job(offset: -10), job("mediaImport"), job(state: "running"),
                    job(outcome: "noEligibleCues"), job(removed: true), job(state: "failed"), first, first]
        XCTAssertTrue(state.pending(jobs).isEmpty)
        state.configure(settings, now: now.addingTimeInterval(-1))
        XCTAssertEqual(state.pending(jobs).map(\.id), [first.id, second.id])
        state.sent(first)
        XCTAssertEqual(state.pending(jobs).map(\.id), [second.id])
        var moved = settings
        moved.channelID = "21"
        state.configure(moved, now: now.addingTimeInterval(3))
        XCTAssertTrue(state.pending(jobs).isEmpty)
    }

    func testChangingServerOrResumingSkipsExistingExports() {
        var config = settings
        var state = HighlighterState()
        state.configure(config, now: now.addingTimeInterval(-1))
        let existing = job()
        config.server = "http://192.168.1.10:8798"
        state.configure(config, now: now.addingTimeInterval(1))
        XCTAssertTrue(state.pending([existing]).isEmpty)
        config.notify = false
        state.configure(config, now: now.addingTimeInterval(2))
        let whileOff = job(offset: 3)
        XCTAssertTrue(state.pending([whileOff]).isEmpty)
        config.notify = true
        state.configure(config, now: now.addingTimeInterval(4))
        let next = job(offset: 5)
        XCTAssertEqual(state.pending([existing, whileOff, next]).map(\.id), [next.id])
    }

    func testSimultaneousExportsAndRetryAcrossRestarts() throws {
        let suite = "HighlighterTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var state = HighlighterState()
        state.configure(settings, now: now.addingTimeInterval(-1))
        let jobs = [job(), job()]
        let ordered = state.pending(jobs)
        state.sent(try XCTUnwrap(ordered.first))
        state.save(to: defaults)
        var restored = HighlighterState.load(from: defaults)
        XCTAssertEqual(restored.pending(jobs).map(\.id), [ordered[1].id])
        restored.sent(ordered[1])
        XCTAssertTrue(restored.pending(jobs).isEmpty)
        var changed = settings
        changed.credit = true
        restored.configure(changed)
        XCTAssertTrue(restored.pending(jobs).isEmpty)
    }

    func testServerIsLimitedToLocalAndTrustedNetworkOrigins() {
        var config = settings
        for host in ["192.168.1.80", "10.0.0.2", "172.31.0.15", "100.64.0.1"] {
            config.server = "http://\(host):8798/"
            XCTAssertEqual(config.jobsURL?.absoluteString, config.server + "api/v1/jobs")
        }
        for invalid in ["http://example.com:8798", "http://169.254.169.254:80", "http://172.32.0.1:8798",
                        "http://192.168.1.1:8798/path", "http://192.168.1.1:8798?key=value",
                        "http://user:pass@10.0.0.1:8798", "http://10.0.0.1:99999", "http://10.0.0.1:0"] {
            config.server = invalid
            XCTAssertNil(config.jobsURL)
        }
    }

    func testReplySyncBindsAuthToLoopbackOrHTTPSAndTheSelectedChannel() throws {
        var config = settings
        config.replyServer = "http://192.168.1.55:8798"
        XCTAssertNil(config.replyURL)
        config.replyServer = "https://highlighter.example.test"
        XCTAssertEqual(config.replyURL?.absoluteString, "https://highlighter.example.test/api/v1/swiftbot/replies")
        let key = "hl_bot_" + String(repeating: "a", count: 64)
        defer { KeychainHelper.delete(account: "highlighter-reply-key") }
        XCTAssertTrue(HighlighterReplyBridge.save(key, for: config))
        XCTAssertEqual(HighlighterReplyBridge.key(for: config), key)
        config.channelID = "22"
        XCTAssertNil(HighlighterReplyBridge.key(for: config))
    }

    func testWebCommandCatalogCoversSlashRegistrationsWithoutMessageActions() async throws {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [QuoteDiscordFixture.self]
        let session = URLSession(configuration: sessionConfig)
        defer {
            session.invalidateAndCancel()
            QuoteDiscordFixture.requests.withLock { $0.removeAll() }
        }
        let app = AppModel(discordRESTSession: session)
        app.settings = BotSettings()
        app.settings.token = "fixture"
        app.botUserId = "55"
        app.connectedServers = ["10": "Paired", "11": "Other"]
        app.lastPublishedRole = .standalone
        await app.service.setOutputAllowed(true)
        func registrations() throws -> [[[String: Any]]] {
            let requests = QuoteDiscordFixture.requests.withLock { bodies in
                defer { bodies.removeAll() }
                return bodies
            }
            return try requests.map { try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? [[String: Any]]) }
        }
        app.automationStore.setRulesForTesting(["highlighter", "daily-quote"].map { name in
            Automations.Rule(id: name, name: name, trigger: .init(kind: .slashCommand, commandName: name), steps: [])
        })
        app.highlighter.configure(settings)
        func control() throws -> AdminWebCommandCatalogItem {
            let items = app.adminWebCommandCatalogSnapshot().items.filter { $0.name == "highlighter" }
            XCTAssertEqual(items.count, 1)
            return try XCTUnwrap(items.first)
        }
        XCTAssertEqual(app.automationSlashCommandNames(), ["daily-quote"])
        XCTAssertFalse(try control().enabled)
        XCTAssertNotNil(try control().unavailableReason)

        var config = settings
        config.syncReplies = true
        app.highlighter.configure(config)
        let items = app.adminWebCommandCatalogSnapshot().items
        await app.registerSlashCommandsIfNeeded()
        let requests = try registrations()
        XCTAssertEqual(requests.count, 3)
        let registered = requests.prefix(2).flatMap { $0 } // Global and paired server
        XCTAssertFalse(requests.last?.contains { $0["name"] as? String == "highlighter" } ?? true)
        let slashNames = registered.filter { $0["type"] as? Int == 1 }.compactMap { $0["name"] as? String }
        XCTAssertEqual(items.map(\.name).sorted(), slashNames.sorted())
        XCTAssertFalse(items.contains { $0.name == HighlighterQuote.command })
        XCTAssertTrue(items.contains { $0.name == "replay" && $0.usage == "/replay [period:<value>] [dms:<value>]" })
        let item = try control()
        XCTAssertTrue(item.enabled)
        XCTAssertNil(item.unavailableReason)
        XCTAssertTrue(item.adminOnly)
        XCTAssertEqual(item.category, "Infrastructure")
        XCTAssertEqual(item.usage, "/highlighter")
        XCTAssertEqual(item.subcommands, HighlighterReplyBridge.Action.slashActions.map(\.rawValue))

        app.setCommandEnabled(name: item.name, surface: item.surface, enabled: false)
        XCTAssertFalse(try control().enabled)
        XCTAssertNil(try control().unavailableReason)
        await app.registerSlashCommandsIfNeeded()
        let updates = try registrations()
        XCTAssertEqual(updates.count, 1, "Only the paired server needs to refresh")
        let remaining = try XCTUnwrap(updates.first).compactMap { $0["name"] as? String }
        XCTAssertTrue(remaining.contains(HighlighterQuote.command))
        XCTAssertFalse(remaining.contains("highlighter"))
        app.setCommandEnabled(name: item.name, surface: item.surface, enabled: true)
        app.settings.slashCommandsEnabled = false
        XCTAssertTrue(try control().enabled, "The master switch preserves individual preferences")
        XCTAssertFalse(app.adminWebCommandCatalogSnapshot().slashCommandsEnabled)
    }

    func testControlsAreGuildScopedAndUseThePairedAddress() throws {
        var config = settings
        config.syncReplies = true
        config.replyServer = "https://highlighter.example.test"
        let command = try XCTUnwrap(config.command(for: "10", commandsEnabled: true).first { $0["name"] as? String == "highlighter" })
        XCTAssertEqual(command["default_member_permissions"] as? String, "8")
        XCTAssertEqual((command["options"] as? [[String: Any]])?.compactMap { $0["name"] as? String }, ["menu", "status", "scan", "targets", "recordings", "coach", "sample", "reel", "job", "post", "delivery", "estimate"])
        XCTAssertTrue(config.command(for: "11", commandsEnabled: true).isEmpty)
        func event(guild: String, channel: String) -> GatewayInteractionCreateEvent {
            .init(interactionID: "fixture", interactionToken: "fixture", interactionType: 2,
                  commandName: "highlighter", data: [:], rawMap: ["guild_id": .string(guild), "channel_id": .string(channel)])
        }
        XCTAssertTrue(config.allowsControl(in: event(guild: "10", channel: "20")))
        XCTAssertTrue(config.allowsControl(in: event(guild: "10", channel: "21")))
        XCTAssertFalse(config.allowsControl(in: event(guild: "11", channel: "20")))
        let key = "hl_bot_" + String(repeating: "a", count: 64)
        let request = try HighlighterReplyBridge.controlRequest(.scan, settings: config, key: key)
        XCTAssertEqual(request.url?.absoluteString, "https://highlighter.example.test/api/v1/swiftbot/control")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + key)
        let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body, ["action": "scan", "guildID": "10", "channelID": "20"])
        config.replyServer = "http://192.168.1.20:8798"
        XCTAssertThrowsError(try HighlighterReplyBridge.controlRequest(.scan, settings: config, key: key))
    }

    func testGatewayHighlighterCommandsAllowAdminsInOtherChannelsOfPairedGuild() async throws {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [QuoteDiscordFixture.self]
        let session = URLSession(configuration: sessionConfig)
        defer {
            session.invalidateAndCancel()
            QuoteDiscordFixture.requests.withLock { $0.removeAll() }
        }
        let app = AppModel(discordRESTSession: session)
        app.settings.token = "fixture"
        app.settings.commandsEnabled = true
        app.settings.slashCommandsEnabled = true
        app.botUserId = "55"
        app.lastPublishedRole = .standalone
        var config = settings
        config.syncReplies = true
        config.replyServer = "https://highlighter-admin-scope-fixture.example.test"
        app.highlighter.configure(config)
        await app.service.setOutputAllowed(true)

        func event(guild: String, channel: String, permissions: String) -> GatewayInteractionCreateEvent {
            .init(interactionID: "50", interactionToken: "fixture", interactionType: 2,
                  commandName: "highlighter", data: ["options": .array([.object(["name": .string("status")])])],
                  rawMap: ["guild_id": .string(guild), "channel_id": .string(channel),
                           "member": .object(["permissions": .string(permissions)])])
        }
        await app.handleInteractionCreate(event(guild: "10", channel: "20", permissions: "8"))
        await app.handleInteractionCreate(event(guild: "10", channel: "21", permissions: "8"))
        await app.handleInteractionCreate(event(guild: "10", channel: "21", permissions: "0"))
        await app.handleInteractionCreate(event(guild: "11", channel: "21", permissions: "8"))
        app.setCommandEnabled(name: "highlighter", surface: "slash", enabled: false)
        await app.handleInteractionCreate(event(guild: "10", channel: "21", permissions: "8"))
        let responses = try QuoteDiscordFixture.requests.withLock { $0 }.map { body in
            try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        }
        XCTAssertEqual(responses.count, 5)
        let messages = try responses.map { response in
            let data = try XCTUnwrap(response["data"] as? [String: Any])
            XCTAssertEqual(data["flags"] as? Int, 64)
            return try XCTUnwrap(data["content"] as? String)
        }
        XCTAssertEqual(messages[0], messages[1])
        XCTAssertTrue(messages[1].contains("Pair Highlighter"))
        XCTAssertTrue(messages[2].contains("Administrator permission"))
        XCTAssertTrue(messages[3].contains("paired Discord server"))
        XCTAssertTrue(messages[4].contains("/highlighter command is disabled"))
    }

    func testInteractiveCoachingSelectionRefreshAndConfirmedPostInPairedChannel() async throws {
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [HighlighterMenuFixture.self]
        let session = URLSession(configuration: sessionConfig)
        defer {
            session.invalidateAndCancel()
            HighlighterMenuFixture.requests.withLock { $0.removeAll() }
            KeychainHelper.delete(account: "highlighter-reply-key")
        }
        let app = AppModel(discordRESTSession: session)
        app.highlighterControlSession = session
        app.settings.token = "fixture"
        app.settings.commandsEnabled = true
        app.settings.slashCommandsEnabled = true
        app.botUserId = "55"
        app.lastPublishedRole = .standalone
        var config = settings
        config.syncReplies = true
        config.replyServer = "https://highlighter-menu.example.test"
        let key = "hl_bot_" + String(repeating: "a", count: 64)
        XCTAssertTrue(HighlighterReplyBridge.save(key, for: config))
        app.highlighter.configure(config)
        await app.service.setOutputAllowed(true)
        func event(_ data: [String: DiscordJSON], type: Int = 3, owner: String = "40") -> GatewayInteractionCreateEvent {
            .init(interactionID: "50", interactionToken: "fixture", interactionType: type,
                  commandName: type == 2 ? "highlighter" : nil, data: data,
                  rawMap: ["guild_id": .string("10"), "channel_id": .string("21"),
                           "member": .object(["permissions": .string("8"), "user": .object(["id": .string(owner)])])])
        }
        func edits() throws -> [[String: Any]] {
            try HighlighterMenuFixture.requests.withLock { $0 }.filter { $0.method == "PATCH" }.map {
                try XCTUnwrap(try JSONSerialization.jsonObject(with: $0.body) as? [String: Any])
            }
        }
        func components(_ payload: [String: Any]) throws -> [[String: Any]] {
            try XCTUnwrap(payload["components"] as? [[String: Any]]).flatMap { $0["components"] as? [[String: Any]] ?? [] }
        }
        func click(_ id: String, value: String? = nil, owner: String = "40") async {
            var fields: [String: DiscordJSON] = ["custom_id": .string(id)]
            if let value { fields["values"] = .array([.string(value)]) }
            await app.handleInteractionCreate(event(fields, owner: owner))
        }
        func latestComponent(_ label: String? = nil) throws -> [String: Any] {
            let payload = try XCTUnwrap(edits().last)
            return try XCTUnwrap(components(payload).first { item in label.map { name in (item["label"] as? String)?.contains(name) == true } ?? (item["type"] as? Int == 3) })
        }
        func id(_ component: [String: Any]) throws -> String { try XCTUnwrap(component["custom_id"] as? String) }

        await app.handleInteractionCreate(event(["options": .array([.object(["name": .string("coach")])])], type: 2))
        let target = try latestComponent()
        let targetOptions = try XCTUnwrap(target["options"] as? [[String: Any]])
        XCTAssertEqual(targetOptions.map { $0["label"] as? String }, ["Parent", "John"])
        await click(try id(target), value: HighlighterMenuFixture.child.uuidString, owner: "41")
        XCTAssertEqual(try edits().count, 1)
        await click(try id(target), value: HighlighterMenuFixture.child.uuidString)
        let modes = try latestComponent()
        let modeOptions = try XCTUnwrap(modes["options"] as? [[String: Any]])
        XCTAssertEqual(modeOptions.compactMap { $0["value"] as? String }, ["apple-video", "codex-video", "apple-review", "codex-review"])
        await click(try id(modes), value: "apple-video")
        let recordings = try latestComponent()
        let recordingOptions = try XCTUnwrap(recordings["options"] as? [[String: Any]])
        XCTAssertEqual(recordingOptions.first?["label"] as? String, "Point Break · 19 Dec")
        XCTAssertTrue((recordingOptions.first?["description"] as? String)?.contains("John") == true)
        XCTAssertFalse((recordingOptions.first?["label"] as? String)?.contains(HighlighterMenuFixture.recording.uuidString) == true)
        await click(try id(recordings), value: HighlighterMenuFixture.recording.uuidString)
        let refresh = try latestComponent("Refresh")
        await click(try id(refresh))
        let preview = try XCTUnwrap(edits().last)
        XCTAssertTrue((preview["embeds"] as? [[String: Any]])?.first?["description"] as? String == "Synthetic practice priority")
        let confirm = try latestComponent("Confirm post report")
        let before = HighlighterMenuFixture.requests.withLock { $0 }
        XCTAssertFalse(before.contains { $0.path == "/api/v10/channels/20/messages" })
        await click(try id(confirm))
        let requests = HighlighterMenuFixture.requests.withLock { $0 }
        let submitted = try requests.filter { $0.host == "highlighter-menu.example.test" }.map {
            try XCTUnwrap(try JSONSerialization.jsonObject(with: $0.body) as? [String: Any])
        }
        XCTAssertEqual(submitted.compactMap { $0["action"] as? String }, ["targets", "recordings", "coach", "job", "shareReview"])
        XCTAssertEqual((submitted[2]["selection"] as? [String: Any])?["recordingIDs"] as? [String], [HighlighterMenuFixture.recording.uuidString])
        XCTAssertEqual((submitted[2]["selection"] as? [String: Any])?["engine"] as? String, "apple")
        XCTAssertEqual((submitted[2]["selection"] as? [String: Any])?["renderVideo"] as? Bool, true)
        XCTAssertEqual((submitted.last?["selection"] as? [String: Any])?["confirm"] as? Bool, true)
        XCTAssertEqual(submitted.last?["channelID"] as? String, "20")
        XCTAssertEqual((submitted.last?["selection"] as? [String: Any])?["targetID"] as? String, HighlighterMenuFixture.child.uuidString)
        let posted = try XCTUnwrap(requests.first { $0.path == "/api/v10/channels/20/messages" })
        let publicBody = try XCTUnwrap(try JSONSerialization.jsonObject(with: posted.body) as? [String: Any])
        XCTAssertEqual((publicBody["embeds"] as? [[String: Any]])?.first?["description"] as? String, "Synthetic practice priority")
        XCTAssertEqual(publicBody["enforce_nonce"] as? Bool, true)
        XCTAssertFalse(requests.contains { $0.path == "/api/v10/channels/21/messages" })
        XCTAssertTrue((try edits().last?["content"] as? String)?.contains("posted in <#20>") == true)

        HighlighterMenuFixture.requests.withLock { $0.removeAll() }
        await app.handleInteractionCreate(event(["options": .array([.object(["name": .string("coach")])])], type: 2))
        await click(try id(latestComponent()), value: HighlighterMenuFixture.child.uuidString)
        await click(try id(latestComponent()), value: "codex-video")
        await click(try id(latestComponent()), value: HighlighterMenuFixture.recording.uuidString)
        let approveUsage = try latestComponent("Approve usage")
        let quoted = try HighlighterMenuFixture.requests.withLock { $0 }.filter { $0.host == "highlighter-menu.example.test" }.map {
            try XCTUnwrap(try JSONSerialization.jsonObject(with: $0.body) as? [String: Any])
        }
        XCTAssertEqual(quoted.compactMap { $0["action"] as? String }, ["targets", "recordings", "coach"])
        XCTAssertEqual((quoted.last?["selection"] as? [String: Any])?["engine"] as? String, "codex")
        XCTAssertEqual((quoted.last?["selection"] as? [String: Any])?["renderVideo"] as? Bool, true)
        await click(try id(approveUsage))
        let approval = try XCTUnwrap(HighlighterMenuFixture.requests.withLock { $0 }.filter { $0.host == "highlighter-menu.example.test" }.last)
        let approvalBody = try XCTUnwrap(JSONSerialization.jsonObject(with: approval.body) as? [String: Any])
        XCTAssertEqual(approvalBody["action"] as? String, "approve")
        XCTAssertEqual((approvalBody["selection"] as? [String: Any])?["confirm"] as? Bool, true)

        HighlighterMenuFixture.requests.withLock { $0.removeAll() }
        await app.handleInteractionCreate(event(["options": .array([.object(["name": .string("post"), "options": .array([
            .object(["name": .string("server"), "value": .string("parent")])
        ])])])], type: 2))
        let finished = try latestComponent()
        let finishedOptions = try XCTUnwrap(finished["options"] as? [[String: Any]])
        XCTAssertEqual(finishedOptions.first?["label"] as? String, "Monaco cashout defence")
        await click(try id(finished), value: HighlighterMenuFixture.reel.uuidString)
        let reelConfirmation = try latestComponent("Confirm post reel")
        let links = try components(XCTUnwrap(edits().last))
        XCTAssertTrue(links.contains { ($0["label"] as? String) == "Open in Highlighter" &&
            ($0["url"] as? String)?.contains("#highlights?recording=") == true })
        let prior = HighlighterMenuFixture.requests.withLock { $0 }.filter { $0.host == "highlighter-menu.example.test" }
        XCTAssertEqual(prior.count, 2)
        await click(try id(reelConfirmation))
        let sent = try HighlighterMenuFixture.requests.withLock { $0 }.filter { $0.host == "highlighter-menu.example.test" }.map {
            try XCTUnwrap(try JSONSerialization.jsonObject(with: $0.body) as? [String: Any])
        }
        XCTAssertEqual(sent.compactMap { $0["action"] as? String }, ["catalog", "job", "post"])
        XCTAssertEqual((sent.last?["selection"] as? [String: Any])?["confirm"] as? Bool, true)
        XCTAssertEqual((sent.last?["selection"] as? [String: Any])?["jobID"] as? String, HighlighterMenuFixture.reel.uuidString)
        _ = try latestComponent("Check delivery")
    }

    func testHighlighterVisualEstimateDisclosesScopeAndSampleRequest() throws {
        var config = settings
        config.syncReplies = true
        config.replyServer = "https://highlighter.example.test"
        let recording = UUID()
        let selection = HighlighterReplyBridge.Selection(recordingIDs: [recording], range: .init(start: 6, end: 18))
        let request = try HighlighterReplyBridge.controlRequest(.sample, settings: config, key: "hl_bot_" + String(repeating: "a", count: 64), selection: selection)
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        let selected = try XCTUnwrap(body["selection"] as? [String: Any])
        XCTAssertEqual(selected["recordingIDs"] as? [String], [recording.uuidString])
        XCTAssertEqual(selected["range"] as? [String: Double], ["start": 6, "end": 18])
        let estimate = HighlighterReplyBridge.TaskReply.Estimate(quoteID: UUID(), estimatedInputTokens: 13000, estimatedOutputTokens: 800, cliAvailable: true, visualFrameCount: 3, recordingID: nil, notesIncluded: nil, renderVideo: nil)
        let reply = HighlighterReplyBridge.TaskReply(message: "Estimate", reason: nil, targets: nil, recordings: nil, jobs: nil, reviewSummary: nil, deliveryID: nil, deliveryState: nil, estimate: estimate, nextPage: nil, reviewPost: nil)
        let payload = HighlighterReplyBridge.payload(message: "Estimate", reply: reply, target: nil, selection: .init())
        XCTAssertTrue((payload["content"] as? String)?.contains("3 gameplay stills") == true)
    }

    func testHighlighterTaskButtonsCarryTargetAndExplicitConfirmation() throws {
        let target = UUID(), quote = UUID()
        let button = HighlighterReplyBridge.taskButton(.approve, target: target, id: quote, label: "Approve")
        let id = try XCTUnwrap(button["custom_id"] as? String)
        XCTAssertLessThanOrEqual(id.count, 100)
        let (action, selection) = try XCTUnwrap(HighlighterReplyBridge.parseTaskButton(id))
        XCTAssertEqual(action, .approve)
        XCTAssertEqual(selection.targetID, target)
        XCTAssertEqual(selection.quoteID, quote)
        XCTAssertEqual(selection.confirm, true)
        XCTAssertNil(HighlighterReplyBridge.parseTaskButton("hl-task:approve:unknown:" + quote.uuidString))
    }

    func testReplyScanIncludesOnlyDirectRepliesToConfirmedPosts() throws {
        var config = settings
        config.replyCredit = false
        var direct = message("Nice save! https://example.test/private")
        direct["id"] = .string("1000")
        direct["type"] = .int(19)
        direct["message_reference"] = .object(["message_id": .string("500"), "channel_id": .string("20"), "guild_id": .string("10")])
        direct["reactions"] = .array([.object(["count": .int(4), "emoji": .object(["name": .string("🔥"), "id": .null])])])
        var unrelated = direct
        unrelated["id"] = .string("1001")
        unrelated["message_reference"] = .object(["message_id": .string("501"), "channel_id": .string("20")])
        var forward = direct
        forward["id"] = .string("1002")
        forward["type"] = .int(0)
        var unreadable = direct
        unreadable["id"] = .string("1003")
        unreadable["content"] = .string("")
        let scan = HighlighterReplyBridge.scan([unrelated, forward, unreadable, direct], postIDs: ["500"], settings: config)
        XCTAssertTrue(scan.unreadableReplies)
        XCTAssertEqual(scan.replies.map(\.id), ["1000"])
        XCTAssertEqual(scan.replies.first?.text, "Nice save!")
        XCTAssertNil(scan.replies.first?.author)
        XCTAssertEqual(scan.replies.first?.reactions.first?.count, 4)
        XCTAssertNil(scan.oldestSeenID)
    }

    func testNearbyMessagesUseThreeMinutesAndIncludeIdentityOnlyWhenEnabled() {
        var config = settings
        config.nearbyReplies = true
        config.replyCredit = true
        let post = UInt64(20_000) << 22
        var nearby = message("Monaco on the roof")
        nearby["id"] = .string(String(post + (15_000 << 22)))
        nearby["type"] = .int(0)
        nearby["author"] = .object(["id": .string("123456789012345678"), "username": .string("sky"),
                                     "avatar": .string(String(repeating: "a", count: 32))])
        var late = nearby
        late["id"] = .string(String(post + (181_000 << 22)))
        let scan = HighlighterReplyBridge.scan([late, nearby], postIDs: [String(post)], settings: config)
        XCTAssertEqual(scan.replies.count, 1)
        XCTAssertEqual(scan.replies.first?.relation, "nearby")
        XCTAssertEqual(scan.replies.first?.username, "sky")
        XCTAssertNotNil(scan.replies.first?.avatarHash)
        config.replyCredit = false
        XCTAssertNil(HighlighterReplyBridge.scan([nearby], postIDs: [String(post)], settings: config).replies.first?.userID)
    }

    func testJobsAPIAndNotificationPrivacy() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HighlighterFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let jobs = try await HighlighterJob.fetch(from: settings, using: session)
        let reel = try XCTUnwrap(jobs.first)
        XCTAssertTrue(reel.exported)
        let payload = reel.notification
        let json = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
        XCTAssertFalse(json.contains("private"))
        XCTAssertTrue(json.contains("Eliminations **7**"))
        XCTAssertTrue(json.contains("allowed_mentions"))
        XCTAssertEqual(payload["enforce_nonce"] as? Bool, true)
        XCTAssertEqual(payload["nonce"] as? String, reel.notification["nonce"] as? String)
    }

    private func message(_ text: String, bot: Bool = false) -> [String: DiscordJSON] {
        ["id": .string("30"), "channel_id": .string("20"), "content": .string(text),
         "author": .object(["id": .string("40"), "username": .string("private"),
                            "global_name": .string("Sky"), "bot": .bool(bot)])]
    }

    private func event(_ message: [String: DiscordJSON], guild: String = "10", channel: String = "20",
                       permissions: String = "8") -> GatewayInteractionCreateEvent {
        .init(interactionID: "50", interactionToken: "fixture", interactionType: 2,
              commandName: HighlighterQuote.command,
              data: ["target_id": .string("30"), "type": .int(3),
                     "resolved": .object(["messages": .object(["30": .object(message)])])],
              rawMap: ["guild_id": .string(guild), "channel_id": .string(channel),
                       "member": .object(["permissions": .string(permissions)])])
    }

    func testGatewayQuoteReviewAndPrivateDiscordReply() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [QuoteDiscordFixture.self]
        let session = URLSession(configuration: config)
        defer {
            session.invalidateAndCancel()
            QuoteDiscordFixture.requests.withLock { $0.removeAll() }
        }
        let app = AppModel(discordRESTSession: session)
        app.settings.token = "fixture"
        app.settings.commandsEnabled = true
        app.settings.slashCommandsEnabled = true
        app.botUserId = "55"
        app.highlighter.configure(settings)
        await app.service.setOutputAllowed(true)
        let selected = event(message("Nice save!"))
        for role in [ClusterMode.worker, .standby] {
            app.lastPublishedRole = role
            await app.handleInteractionCreate(selected)
        }
        XCTAssertTrue(QuoteDiscordFixture.requests.withLock { $0.isEmpty })
        app.lastPublishedRole = .standalone
        await app.handleInteractionCreate(event(message("Nice save!"), permissions: "0"))
        await app.handleInteractionCreate(selected)
        let bodies = QuoteDiscordFixture.requests.withLock { $0 }
        guard bodies.count == 2 else { return XCTFail("Expected a private denial and a review modal") }
        let denial = try XCTUnwrap(try JSONSerialization.jsonObject(with: bodies[0]) as? [String: Any])
        XCTAssertEqual((denial["data"] as? [String: Any])?["flags"] as? Int, 64)
        let modal = try XCTUnwrap(try JSONSerialization.jsonObject(with: bodies[1]) as? [String: Any])
        XCTAssertEqual(modal["type"] as? Int, 9)
        let id = try XCTUnwrap((modal["data"] as? [String: Any])?["custom_id"] as? String)
        let submit = GatewayInteractionCreateEvent(
            interactionID: "51", interactionToken: "fixture", interactionType: 5, commandName: nil,
            data: ["custom_id": .string(id), "components": .array([
                .object(["component": .object(["custom_id": .string("seconds"), "value": .string("5")])])
            ])], rawMap: selected.rawMap
        )
        await app.handleInteractionCreate(submit)
        let replies = QuoteDiscordFixture.requests.withLock { $0 }
        guard replies.count == 5 else { return XCTFail("Expected a defer, one message read and one private edit") }
        let ack = try XCTUnwrap(try JSONSerialization.jsonObject(with: replies[2]) as? [String: Any])
        XCTAssertEqual(ack["type"] as? Int, 5)
        XCTAssertEqual((ack["data"] as? [String: Any])?["flags"] as? Int, 64)
        let edit = try XCTUnwrap(try JSONSerialization.jsonObject(with: replies[4]) as? [String: Any])
        let body = try XCTUnwrap(edit["content"] as? String)
        XCTAssertTrue(body.contains("Nice save!"))
        XCTAssertTrue(body.contains(#""count":9"#))
        XCTAssertFalse(body.contains("fixture"))
    }

    func testCommandIsOptInAndScoped() {
        XCTAssertTrue(HighlighterSettings().command(for: "10", commandsEnabled: true).isEmpty)
        XCTAssertTrue(settings.command(for: "11", commandsEnabled: true).isEmpty)
        XCTAssertTrue(settings.command(for: "10", commandsEnabled: false).isEmpty)
        let command = settings.command(for: "10", commandsEnabled: true).first
        XCTAssertEqual(command?["type"] as? Int, 3)
        XCTAssertEqual(command?["default_member_permissions"] as? String, "8")
        XCTAssertFalse(settings.allowsQuote(in: event(message("yes"), guild: "11")))
        XCTAssertFalse(settings.allowsQuote(in: event(message("yes"), channel: "21")))
        XCTAssertTrue(settings.allowsQuote(in: event(message("yes"))))
    }

    func testQuoteExcludesBotsLinksMentionsAndMismatchedMessages() {
        for value in [message("bot", bot: true), message("<@!4> <@&5> <#6> @everyone https://example.org")] {
            XCTAssertNil(HighlighterQuote.review(event(value), settings: settings))
        }
        XCTAssertNil(HighlighterQuote(message: message("hi"), id: "99", settings: settings, time: 3))
        XCTAssertNil(HighlighterQuote(message: message("hi"), id: "30", settings: settings, time: .nan))
        let long = message(String(repeating: "A", count: 100))
        XCTAssertEqual(HighlighterQuote(message: long, id: "30", settings: settings, time: 3)?.text.count, 66)
    }

    func testReviewAndExportUseLatestReactionCountsAndCatchEdits() throws {
        var source = message("Nice <@21>  save!\n@here https://example.org")
        let modal = try XCTUnwrap(HighlighterQuote.review(event(source), settings: settings))
        XCTAssertTrue(JSONSerialization.isValidJSONObject(modal))
        let data = try XCTUnwrap(modal["data"] as? [String: Any])
        let customID = try XCTUnwrap(data["custom_id"] as? String)
        XCTAssertLessThanOrEqual(customID.count, 100)
        func submit(_ value: String) -> [String: DiscordJSON] {
            ["custom_id": .string(customID), "components": .array([
                .object(["type": .int(18), "component": .object(["custom_id": .string("seconds"), "value": .string(value)])])
            ])]
        }
        for bad in ["nan", "-1", "inf", "one"] { XCTAssertNil(HighlighterQuote.submission(submit(bad))) }
        let input = try XCTUnwrap(HighlighterQuote.submission(submit("42.5")))
        XCTAssertEqual(input.id, "30")
        let edited = try XCTUnwrap(HighlighterQuote(message: message("Changed"), id: "30", settings: settings, time: 0))
        XCTAssertNotEqual(edited.modalID(for: "30"), customID)
        func reaction(_ name: String, _ count: Int, id: DiscordJSON = .null) -> DiscordJSON {
            .object(["count": .int(count), "emoji": .object(["name": .string(name), "id": id])])
        }
        source["reactions"] = .array([reaction("✨", 1), reaction("❤️", 2), reaction("👏", 8),
                                      reaction("🔥", 5), reaction("custom", 9, id: .string("2")), reaction("👋", 0)])
        let quote = try XCTUnwrap(HighlighterQuote(message: source, id: input.id, settings: settings, time: input.time))
        XCTAssertEqual(quote.modalID(for: "30"), customID)
        XCTAssertNil(quote.author)
        XCTAssertEqual(quote.text, "Nice save!")
        XCTAssertEqual(quote.reactions.map(\.count), [8, 5, 2])
        let content = try quote.exportContent(guild: "10", channel: "20", id: input.id)
        XCTAssertTrue(content.contains("https://discord.com/channels/10/20/30"))
        XCTAssertFalse(content.contains("private"))
        XCTAssertTrue(content.contains(#""time":42.5"#))
        XCTAssertTrue(content.contains(#""symbol":"🔥""#))
        var credited = settings
        credited.credit = true
        XCTAssertEqual(HighlighterQuote(message: source, id: "30", settings: credited, time: 0)?.author, "Sky")
    }
}

private final class HighlighterMonitorFixture: URLProtocol {
    static let codes = Mutex<[Int]>([])

    static func session(_ responses: [Int]) -> URLSession {
        codes.withLock { $0 = responses }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Self.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let code = Self.codes.withLock { $0.isEmpty ? 0 : $0.removeFirst() }
        XCTAssertNotEqual(code, 0, "Unexpected extra request")
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if code == 200 {
            XCTAssertEqual(request.httpMethod, "GET")
            let body = request.url?.path == "/api/v1/jobs" ? "[]" : #"{"postIDs":[]}"#
            client?.urlProtocol(self, didLoad: Data(body.utf8))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class HighlighterFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:8797/api/v1/jobs")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let data = Data("""
        [{"id":"00000000-0000-0000-0000-000000000001","type":"highlightReel","state":"completed",
          "completedAt":"2026-12-15T09:04:00Z","reelOutcome":"exported","reelTitle":"private",
          "highlightCounts":{"eliminations":7,"teamWipes":2,"objectives":3,"assists":1}}]
        """.utf8)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class HighlighterOfflineFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)) }
    override func stopLoading() {}
}

private final class QuoteDiscordFixture: URLProtocol {
    static let requests = Mutex<[Data]>([])
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                body.append(buffer, count: count)
            }
        }
        Self.requests.withLock { $0.append(body) }
        let data: Data
        if request.httpMethod == "GET" {
            XCTAssertEqual(request.url?.path, "/api/v10/channels/20/messages/30")
            data = Data("""
            {"id":"30","channel_id":"20","author":{"id":"40","username":"private"},"content":"Nice save!",
             "reactions":[{"emoji":{"id":null,"name":"👏"},"count":9}]}
            """.utf8)
        } else {
            data = Data("{}".utf8)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}


private final class HighlighterMenuFixture: URLProtocol {
    struct Request: Sendable {
        let host: String
        let path: String
        let method: String
        let body: Data
    }
    static let requests = Mutex<[Request]>([])
    static let child = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let recording = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    static let review = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    static let reel = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                body.append(buffer, count: count)
            }
        }
        let host = request.url?.host ?? ""
        let path = request.url?.path ?? ""
        Self.requests.withLock { $0.append(.init(host: host, path: path, method: request.httpMethod ?? "", body: body)) }
        var response: [String: Any] = [:]
        if host == "highlighter-menu.example.test" {
            let command = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
            let queued: [String: Any] = ["id": Self.review.uuidString, "type": "coachingReview", "state": "queued", "progress": 0, "title": "Point Break · 19 Dec", "player": "John"]
            var completed = queued
            completed["state"] = "completed"; completed["progress"] = 1; completed["publishable"] = true
            let reviewPost = ["title": "John · Coaching review", "body": "Synthetic practice priority"]
            let reel: [String: Any] = ["id": Self.reel.uuidString, "type": "highlightReel", "state": "completed", "progress": 1,
                                       "title": "Monaco cashout defence", "publishable": true, "recordingID": Self.recording.uuidString]
            let selection = command["selection"] as? [String: Any]
            switch command["action"] as? String {
            case "targets":
                response = ["message": "Choose a server", "targets": [["name": "Parent"], ["id": Self.child.uuidString, "name": "John"]]]
            case "recordings":
                response = ["message": "1 recording", "recordings": [["id": Self.recording.uuidString, "title": "Point Break · 19 Dec", "player": "John", "recordedAt": "2026-12-19T09:00:00Z"]]]
            case "coach":
                if selection?["engine"] as? String == "codex" {
                    response = ["message": "Approve usage", "estimate": ["quoteID": Self.review.uuidString,
                        "estimatedInputTokens": 14000, "estimatedOutputTokens": 3500, "cliAvailable": true,
                        "recordingID": Self.recording.uuidString, "notesIncluded": 1, "renderVideo": true]]
                } else { response = ["message": "Review queued", "jobs": [queued]] }
            case "approve":
                response = ["message": "Codex review queued", "jobs": [queued]]
            case "catalog":
                response = ["message": "1 item ready to share", "jobs": [reel]]
            case "job":
                if selection?["jobID"] as? String == Self.reel.uuidString {
                    response = ["message": "Highlight ready", "jobs": [reel]]
                } else {
                    response = ["message": "Review completed", "jobs": [completed], "reviewPost": reviewPost]
                }
            case "post":
                response = ["message": "Discord delivery queued", "deliveryState": "queued"]
            case "shareReview":
                response = ["message": "Coaching review ready to post", "reviewPost": reviewPost]
            default: XCTFail("Unexpected Highlighter command")
            }
        } else if path == "/api/v10/channels/20/messages" {
            response = ["id": "123"]
        }
        let data = (try? JSONSerialization.data(withJSONObject: response)) ?? Data()
        let answer = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: answer, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
