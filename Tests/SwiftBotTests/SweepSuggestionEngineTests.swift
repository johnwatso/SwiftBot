import XCTest
@testable import SwiftBot

final class SweepSuggestionEngineTests: XCTestCase {
    private func message(_ index: Int, content: String, bot: Bool = false, author: String = "Sam") -> SweepFetchedMessage {
        SweepFetchedMessage(
            id: "\(index)",
            authorID: bot ? "bot-\(author)" : "user-\(author)",
            authorName: author,
            isBot: bot,
            content: content,
            createdAt: Date(timeIntervalSince1970: TimeInterval(1_800_000_000 - index * 60)),
            isPinned: false,
            hasReactions: false
        )
    }

    private func analyse(_ messages: [SweepFetchedMessage]) -> [SweepSuggestion] {
        SweepSuggestionEngine.analyse(guildID: "g", guildName: "Server", channelID: "c", channelName: "general", messages: messages)
    }

    func testShortRepeatedChatIsNotADuplicateProblem() {
        let chat = (0..<60).map { message($0, content: ["lol", "gg", "nice", "same"][$0 % 4]) }
        XCTAssertTrue(analyse(chat).isEmpty)
    }

    func testRepeatedLongMessagesSuggestDeduplicate() {
        var messages = (0..<40).map { message($0, content: "Unique conversation message number \($0)") }
        messages += (40..<52).map { message($0, content: "Join our giveaway at example.com today!") }
        let suggestions = analyse(messages)
        XCTAssertEqual(suggestions.map(\.strategyKind), [.deduplicate])
    }

    func testBotHeavyChannelGetsOneSuggestionOnly() {
        // Matches reduce-noise, dedupe and keep-latest at once.
        let messages = (0..<40).map { message($0, content: "Build finished for SwiftBot main", bot: true, author: "CI") }
        XCTAssertEqual(analyse(messages).count, 1)
    }

    func testGroupsCountEveryActionWithFewExamples() {
        let actions = (0..<25).map { index in
            SweepAction(kind: .delete, messageID: "\(index)", preview: "Old post \(index)", reason: "Older than 48h",
                        authorName: index < 20 ? "Patchy" : "GitHub", isBot: true)
        } + [SweepAction(kind: .skip, messageID: "p", preview: "Rules", reason: "Pinned — protected", authorName: "Mod", isBot: false)]

        let groups = SweepActionGroup.summarise(actions)

        XCTAssertEqual(groups.map(\.count), [25, 1])
        XCTAssertEqual(groups[0].botCount, 25)
        XCTAssertEqual(groups[0].authors.map(\.name), ["Patchy", "GitHub"])
        XCTAssertEqual(groups[0].examples.count, SweepActionGroup.maxExamples)
        XCTAssertEqual(groups[1].kind, .skip)
    }

    func testMergeAddsLaterPasses() {
        let pass = (0..<5).map { SweepAction(kind: .delete, messageID: "\($0)", preview: "x", reason: "Channel cleared", authorName: "Sam") }
        let merged = SweepActionGroup.merge(SweepActionGroup.summarise(pass), with: pass)
        XCTAssertEqual(merged.first?.count, 10)
        XCTAssertEqual(merged.first?.authors.first?.count, 10)
    }
}

private actor SweepFixture: SweepDispatcher {
    var messages: [SweepFetchedMessage]
    var term: UInt64 = 1
    var denied = false
    var deleted: [String] = []
    var limits: [Int] = []
    var loseAfterFirst = false

    init(_ messages: [SweepFetchedMessage]) { self.messages = messages }
    func canExecute() -> Bool { true }
    func generation() -> UInt64? { term }
    func deny() { denied = true }
    func demoteAfterDelete() { loseAfterFirst = true }
    func changeSample() { messages.removeLast() }
    func verifyChannel(_ channelID: String, guildID: String) throws {
        if denied || channelID != "c" || guildID != "g" { throw NSError(domain: "DiscordService", code: 403) }
    }
    func fetchRecentMessages(channelID: String, limit: Int) -> [SweepFetchedMessage] {
        limits.append(limit)
        return Array(messages.prefix(limit))
    }
    func deleteMessage(channelID: String, messageID: String) {
        deleted.append(messageID)
        if loseAfterFirst { term += 1 }
    }
}

@MainActor
final class SweepPlanningTests: XCTestCase {
    private let now = Date()
    private func post(_ i: Int, _ content: String, author: String = "10", bot: Bool = true,
                      pinned: Bool = false, reacted: Bool = false) -> SweepFetchedMessage {
        SweepFetchedMessage(id: String(i), authorID: author, authorName: "ShipHook", isBot: bot, content: content,
                            createdAt: now.addingTimeInterval(-3600 * Double(i + 2)), isPinned: pinned, hasReactions: reacted)
    }

    private func rule(_ task: SweepStrategy) -> SweepPolicy {
        SweepPolicy(name: "CI", guildID: "g", guildName: "Server", channelID: "c", channelName: "ci",
                    strategies: [task], schedule: .manual, safety: SweepSafetyRails())
    }

    private var builds: [SweepFetchedMessage] {
        (0..<42).map { post($0, "ShipHook SwiftBot build #\(100 - $0)") }
    }

    private func analyse(_ messages: [SweepFetchedMessage], covered: Set<String> = []) -> [SweepSuggestion] {
        SweepSuggestionEngine.analyse(guildID: "g", guildName: "Server", channelID: "c", channelName: "ci",
                                      messages: messages, now: now, covered: covered)
    }

    func test42ShipHookBuildsDoNotConsumeOtherSourcesOrProjects() throws {
        var messages = builds
        messages += [post(90, "ShipHook SwiftBot build #99", author: "20"),
                     post(91, "ShipHook Other build #99"), post(92, "ShipHook SwiftBot build #42 failed"),
                     post(93, "ShipHook SwiftBot build #8", bot: false)]
        let suggestion = try XCTUnwrap(analyse(messages).first)
        XCTAssertEqual(suggestion.evidenceCount, 42)
        XCTAssertEqual(suggestion.projection?.matched, 41)
        XCTAssertEqual(suggestion.proposedStrategy.target?.sourceID, "10")
        let saved = try JSONDecoder().decode(SweepStrategy.self, from: JSONEncoder().encode(suggestion.proposedStrategy))
        let plan = SweepPlanner.plan(rule(saved), messages: messages.reversed(), now: now)
        XCTAssertEqual(plan.filter { $0.kind == .delete }.map(\.messageID), (1...41).map(String.init))
        XCTAssertEqual(plan.filter { $0.kind == .outside }.count, 4)
        XCTAssertTrue(analyse(messages, covered: ["1"]).isEmpty)
    }

    func testAnnouncementsAndUnrelatedBotVolumeAreNotClutter() {
        XCTAssertTrue(analyse((0..<50).map { post($0,"New graphics driver release #\($0)") }).isEmpty)
        XCTAssertTrue(analyse((0..<50).map { post($0,"Weekly bot event \($0)") }).isEmpty)
    }

    func testExactDeduplicationAndNoiseProtectConversationAndRichMessages() {
        let text = "See the maintenance window"
        var rows = [post(0,text),post(1,text),post(2,text,author:"20"),post(3,text.uppercased()),
                    post(4,"gg",bot:false),post(5,"gg",bot:false),post(6,""),post(7,""),
                    post(8,text,reacted:true),post(9,text,pinned:true),post(10,text),post(11,text),
                    post(12,text),post(13,text),post(14,text),post(15,text)]
        rows[7].hasEmbeds = true
        rows[10].hasAttachments = true
        rows[11].isReply = true
        rows[11].replyToID = "12"
        rows[13].webhookID = "600"
        rows[14].webhookID = "700"
        rows[15].hasEmbeds = true
        var policy = rule(.init(kind: .deduplicate, target: .init(source: .everyone)))
        let plan = SweepPlanner.plan(policy, messages: rows, now: now)
        XCTAssertEqual(plan.filter { $0.kind == .delete }.map(\.messageID), ["1"])
        XCTAssertEqual(plan.filter { $0.kind == .skip }.count, 8)
        policy.strategies = [.init(kind: .reduceNoise, ageHours: 1, fromBotsOnly: true, target: .init(source:.everyone))]
        let human = [post(16,text,bot:false),post(17,text,bot:false)]
        XCTAssertTrue(SweepPlanner.plan(policy, messages: human, now: now).allSatisfy { $0.kind == .outside })
    }

    func testOverlappingTasksCapAndProtectionsAreDisjoint() {
        let task = SweepStrategy(kind: .keepLatest, target: .init(source:.bots))
        var policy = rule(task)
        policy.strategies.append(.init(kind:.compact,ageHours:1,target:.init(source:.bots)))
        policy.safety.maxMessagesPerRun = 3
        policy.notice = SweepNotice(pinnedMessageID:"3")
        policy.weeklyMVP = SweepWeeklyMVPAnnouncement(pinnedMessageID:"4")
        let plan = SweepPlanner.plan(policy,messages: builds,now: now,announcements:["5"])
        XCTAssertEqual(plan.count,42)
        XCTAssertEqual(plan.filter { $0.kind == .skip }.count,3)
        XCTAssertEqual(plan.filter { $0.kind == .keep }.count,1)
        XCTAssertEqual(plan.filter { $0.kind == .delete }.count,3)
        XCTAssertEqual(plan.filter { $0.kind == .deferred }.count,35)
    }

    func testLegacySnapshotAndIncompleteTargetsCannotExecute() throws {
        let legacy = rule(.init(kind: .keepLatest))
        let snapshot = try JSONDecoder().decode(SweepSnapshot.self, from: JSONEncoder().encode(SweepSnapshot(policies:[legacy])))
        XCTAssertTrue(snapshot.restoredPolicies.first?.needsReview == true)
        XCTAssertTrue(SweepPlanner.plan(legacy, messages:builds,now:now).isEmpty)
        for target in [SweepTarget(source:.author), .init(source:.webhook), .init(source:.everyone,pattern:.prefix,value:" ")] {
            XCTAssertThrowsError(try rule(.init(kind:.keepLatest,target:target)).validate())
        }
        var clear = rule(.init(kind:.clearAll,target:.init(source:.everyone)))
        clear.schedule = .daily(hour:4)
        XCTAssertThrowsError(try clear.validate())
        clear.schedule = .manual
        clear.safety.protectPinned = false
        XCTAssertThrowsError(try clear.validate())
    }

    private func setupRule() async throws -> (SweepService,SweepFixture,SweepPolicy) {
        let service = SweepService(store:SweepStore(filename:UUID().uuidString),start:false)
        let fixture = SweepFixture(builds)
        service.setDispatcher(fixture)
        var policy = rule(try XCTUnwrap(analyse(builds).first).proposedStrategy)
        let sim = await service.previewDraft(policy)
        policy.simulationID = sim?.id
        XCTAssertTrue(service.upsert(policy))
        return (service,fixture,try XCTUnwrap(service.policies.first))
    }

    func testSimulationAndExecutionShareWindowAndReportPartialLossOfOwnership() async throws {
        let (service,fixture,policy) = try await setupRule()
        let preview = await service.preview(policyID:policy.id)
        XCTAssertEqual(preview?.matched,41)
        await fixture.demoteAfterDelete()
        let run = await service.run(policyID:policy.id, manual:true,simulationID:preview?.id)
        XCTAssertEqual(run?.matched,preview?.matched)
        XCTAssertEqual(run?.executed,1)
        XCTAssertEqual(run?.failed,40)
        XCTAssertNotNil(run?.error)
        let limits = await fixture.limits
        XCTAssertEqual(limits,[300,300,300])
        XCTAssertTrue(service.recentReports.first?.groups?.allSatisfy { $0.examples.isEmpty } == true)
        let replica = SweepService(store:SweepStore(filename:UUID().uuidString),start:false)
        replica.importSyncData(try XCTUnwrap(service.exportSyncData()))
        XCTAssertEqual(replica.policies.first?.strategies, policy.strategies)
    }

    func testExpiredRecommendationChangedDraftPauseAndChangedCandidatesFailClosed() async throws {
        let (service,fixture,policy) = try await setupRule()
        var edited = policy
        let preview = await service.preview(policyID:policy.id)
        edited.simulationID = preview?.id
        edited.strategies[0].target = .init(source:.everyone)
        XCTAssertFalse(service.upsert(edited))
        edited.suggestionID = UUID()
        let stale = await service.previewDraft(edited)
        XCTAssertNil(stale)
        let sim = await service.preview(policyID:policy.id)
        service.setScheduledPause(true,for:"g")
        let paused = await service.run(policyID:policy.id,manual:true,simulationID:sim?.id)
        XCTAssertNil(paused)
        service.setScheduledPause(false,for:"g")
        await fixture.changeSample()
        let stopped = await service.run(policyID:policy.id,manual:true,simulationID:sim?.id)
        XCTAssertNotNil(stopped?.error)
        let deleted = await fixture.deleted
        XCTAssertTrue(deleted.isEmpty)
        await fixture.deny()
        let rejected = await service.preview(policyID:policy.id)
        XCTAssertTrue(rejected?.error?.contains("403") == true)
    }

    func testReadOnlyAnalysisDismissalAndPermissionFailure() async throws {
        let fixture = SweepFixture(builds)
        let service = SweepService(store:SweepStore(filename:UUID().uuidString),start:false)
        service.setDispatcher(fixture)
        let target = SweepService.SweepScanTarget(guildID:"g",guildName:"Server",channel:.init(id:"c",name:"ci"))
        func scan() async {
            XCTAssertTrue(service.startScan([target]))
            while service.isScanningSuggestions { await Task.yield() }
        }
        await scan()
        let idea = try XCTUnwrap(service.suggestions.first)
        service.dismissSuggestion(idea)
        await scan()
        XCTAssertTrue(service.suggestions.isEmpty)
        XCTAssertEqual(service.observations["c"]?.scanned,42)
        await fixture.deny()
        await scan()
        XCTAssertNotNil(service.observations["c"]?.error)
        let deleted = await fixture.deleted
        XCTAssertTrue(deleted.isEmpty)
    }

    func testDailyBotRetentionHonoursAgeScopeAndSimulation() async throws {
        let service = SweepService(store: SweepStore(filename: UUID().uuidString), start: false)
        var webhook = post(23, "Webhook")
        webhook.webhookID = "91"
        var rich = post(27, "Embed")
        rich.hasEmbeds = true
        let fixture = SweepFixture([
            post(21, "23 hours"), post(22, "24 hours"), webhook, post(24, "Human", bot: false),
            post(25, "Pinned", pinned: true), post(26, "Reaction", reacted: true), rich
        ])
        service.setDispatcher(fixture)
        var policy = rule(.init(kind: .compact, ageHours: 24, fromBotsOnly: true, target: .init(source: .bots)))
        policy.schedule = .daily(hour: 4)
        policy.safety.dryRunOnly = true
        policy.simulationID = await service.previewDraft(policy)?.id
        XCTAssertTrue(service.upsert(policy))
        let next = try XCTUnwrap(service.policies.first?.nextRunAt)
        XCTAssertEqual(Calendar.current.component(.hour, from: next), 4)
        let simulation = await service.run(policyID: policy.id, manual: false)
        XCTAssertEqual(simulation?.matched, 2)
        XCTAssertEqual(simulation?.executed, 0)
        let before = await fixture.deleted
        XCTAssertTrue(before.isEmpty)

        policy = try XCTUnwrap(service.policies.first)
        policy.safety.dryRunOnly = false
        policy.simulationID = await service.previewDraft(policy)?.id
        XCTAssertTrue(service.upsert(policy))
        let live = await service.run(policyID: policy.id, manual: false)
        XCTAssertNil(live?.error)
        XCTAssertEqual(live?.executed, 2)
        let after = await fixture.deleted
        XCTAssertEqual(after, ["22", "23"])
    }

    func testManualClearSimulationRunsWithoutConfirmationAndNeverDeletes() async throws {
        let service = SweepService(store: SweepStore(filename: UUID().uuidString), start: false)
        let fixture = SweepFixture(builds)
        service.setDispatcher(fixture)
        var policy = rule(.init(kind: .clearAll, target: .init(source: .everyone)))
        policy.safety.dryRunOnly = true
        policy.safety.maxMessagesPerRun = 4
        policy.simulationID = await service.previewDraft(policy)?.id
        XCTAssertTrue(service.upsert(policy))

        let scheduled = await service.run(policyID: policy.id, manual: false)
        XCTAssertNil(scheduled)
        let result = await service.run(policyID: policy.id, manual: true)
        let report = try XCTUnwrap(result)
        XCTAssertTrue(report.dryRun)
        XCTAssertEqual(report.matched, 4)
        XCTAssertEqual(report.executed, 0)
        XCTAssertEqual(service.recentReports.first?.id, report.id)
        let deleted = await fixture.deleted
        XCTAssertTrue(deleted.isEmpty)
    }

    func testLiveOnceRequiresFreshSimulationAndMatchingClearChannel() async throws {
        let service = SweepService(store: SweepStore(filename: UUID().uuidString), start: false)
        let fixture = SweepFixture(builds)
        service.setDispatcher(fixture)
        var policy = rule(.init(kind: .clearAll, target: .init(source: .everyone)))
        policy.safety.dryRunOnly = true
        policy.safety.maxMessagesPerRun = 4
        policy.simulationID = await service.previewDraft(policy)?.id
        XCTAssertTrue(service.upsert(policy))
        let saved = try XCTUnwrap(service.policies.first)

        func live(_ id: UUID?, channel: String? = "c") async -> SweepRunReport? {
            await service.run(policyID: policy.id, manual: true, simulationID: id, confirmChannelID: channel, liveOnce: true)
        }
        let missing = await live(nil)
        XCTAssertNil(missing)
        let simulation = await service.run(policyID: policy.id, manual: true)
        let id = try XCTUnwrap(simulation?.id)
        let wrong = await live(id, channel: "other")
        XCTAssertNil(wrong)
        let unconfirmed = await live(id, channel: nil)
        XCTAssertNil(unconfirmed)
        let result = await live(id)
        XCTAssertEqual(result?.dryRun, false)
        XCTAssertEqual(result?.executed, 4)
        let replay = await live(id)
        XCTAssertNil(replay)
        let next = await service.run(policyID: policy.id, manual: true)
        XCTAssertEqual(next?.dryRun, true)
        XCTAssertEqual(service.policies.first?.configuration, saved.configuration)
        let deleted = await fixture.deleted
        XCTAssertEqual(deleted.count, 4)
    }

    func testLiveOncePreservesScheduleAndStopsOnChangedCandidates() async throws {
        let (service, fixture, original) = try await setupRule()
        var policy = original
        policy.safety.dryRunOnly = true
        policy.schedule = .interval(minutes: 60)
        policy.simulationID = await service.previewDraft(policy)?.id
        XCTAssertTrue(service.upsert(policy))
        let next = try XCTUnwrap(service.policies.first?.nextRunAt)
        let sample = await service.run(policyID: policy.id, manual: true)
        let scheduledOverride = await service.run(policyID: policy.id, manual: false, simulationID: sample?.id, liveOnce: true)
        XCTAssertNil(scheduledOverride)
        await fixture.changeSample()
        let changed = await service.run(policyID: policy.id, manual: true, simulationID: sample?.id, liveOnce: true)
        XCTAssertNotNil(changed?.error)
        XCTAssertEqual(changed?.executed, 0)
        XCTAssertEqual(service.policies.first?.nextRunAt, next)
        let scheduled = await service.run(policyID: policy.id, manual: false)
        XCTAssertEqual(scheduled?.dryRun, true)
        let deleted = await fixture.deleted
        XCTAssertTrue(deleted.isEmpty)
    }

    func testManualClearRequiresExplicitChannelAndOneUseSimulation() async throws {
        let service = SweepService(store: SweepStore(filename: UUID().uuidString), start: false)
        let fixture = SweepFixture(builds)
        service.setDispatcher(fixture)
        var policy = rule(.init(kind: .clearAll, target: .init(source: .everyone)))
        policy.safety.maxMessagesPerRun = 4
        policy.simulationID = await service.previewDraft(policy)?.id
        XCTAssertTrue(service.upsert(policy))
        let preview = await service.preview(policyID: policy.id)
        let scheduled = await service.run(policyID: policy.id, manual: false)
        XCTAssertNil(scheduled)
        let missing = await service.run(policyID: policy.id, manual: true, simulationID: preview?.id)
        XCTAssertNil(missing)
        let wrong = await service.run(policyID: policy.id, manual: true, simulationID: preview?.id, confirmChannelID: "other")
        XCTAssertNil(wrong)
        let result = await service.run(policyID: policy.id, manual: true, simulationID: preview?.id, confirmChannelID: "c")
        XCTAssertEqual(result?.executed, 4)
        XCTAssertEqual(result?.scanned, 42)
        XCTAssertEqual(result?.groups?.first(where: { $0.kind == .deferred })?.count, 38)
        let replay = await service.run(policyID: policy.id, manual: true, simulationID: preview?.id, confirmChannelID: "c")
        XCTAssertNil(replay)
    }

    func testObserveOnManagedChannelKeepsScopeAndCannotDelete() async throws {
        let (service, fixture, policy) = try await setupRule()
        var observing = policy
        observing.safety.dryRunOnly = true
        observing.strategies[0].keepCount = 3
        observing.simulationID = await service.previewDraft(observing)?.id
        XCTAssertTrue(service.upsert(observing))
        let outdated = await service.previewDraft(policy)
        XCTAssertNil(outdated)
        let result = await service.run(policyID: policy.id, manual: true)
        XCTAssertEqual(result?.matched, 39)
        XCTAssertEqual(result?.executed, 0)
        let target = SweepService.SweepScanTarget(guildID: "g", guildName: "Server", channel: .init(id: "c", name: "ci"))
        XCTAssertTrue(service.startScan([target]))
        while service.isScanningSuggestions { await Task.yield() }
        XCTAssertEqual(service.observations["c"]?.scanned, 42)
        XCTAssertTrue(service.suggestions.isEmpty)
        let deleted = await fixture.deleted
        XCTAssertTrue(deleted.isEmpty)
    }
}
