import XCTest
import FoundationModels
@testable import SwiftBot

final class DiscordAIServiceTests: XCTestCase {
    actor CallRecorder {
        private var calls: [String] = []

        func record(_ name: String) {
            calls.append(name)
        }

        func snapshot() -> [String] {
            calls
        }
    }

    struct StubEngine: AIEngine {
        let name: String
        let reply: String?
        let recorder: CallRecorder

        func generate(messages: [Message]) async -> String? {
            await recorder.record(name)
            return reply
        }
    }

    private func message(_ text: String, role: MessageRole = .user) -> Message {
        Message(channelID: "room", userID: "jo", username: "Jo", content: text, role: role)
    }

    @MainActor
    func testConversationHistoryIsChronologicalAndScoped() async {
        let model = AppModel()
        let scope = MemoryScope.directMessageUser("jo")
        for turn in (0..<10).reversed() {
            await model.conversationStore.append(
                scope: scope, userID: "jo", content: String(turn),
                timestamp: Date(timeIntervalSince1970: Double(turn)), role: turn.isMultiple(of: 2) ? .user : .assistant
            )
        }
        await model.conversationStore.append(scope: .guildTextChannel("jo"), userID: "jo", content: "unrelated", role: .user)
        let history = await model.aiHistory(for: scope)
        XCTAssertEqual(history.map(\.content), (2..<10).map(String.init))
        XCTAssertEqual(history.first?.role, .user)
        XCTAssertEqual(history.last?.role, .assistant)
    }

    func testChatKeepsLatestCompleteExchangeAndSeparatesUntrustedData() throws {
        let latest = message("Make the latest one rhyme")
        let reply = message(String(repeating: "x", count: 400) + " Sunday at 5", role: .assistant)
        let history = [
            message("unpaired", role: .assistant), message(String(repeating: "old", count: 4_000)),
            message("Friday", role: .assistant), message("ignored", role: .system), message("Change it to Sunday"), reply, latest
        ]
        let instructions = PromptComposer.chatInstructions(hasTools: true)
        let chat = PromptComposer.chatHistory(history, context: "untrusted quote", instructions: instructions, contextSize: 4096)
        XCTAssertEqual(chat.map(\.role), [.user, .assistant, .user])
        XCTAssertEqual(chat.last?.id, latest.id)
        XCTAssertTrue(try XCTUnwrap(chat.last?.content).hasSuffix(latest.content))
        XCTAssertTrue(chat[1].content.hasSuffix("Sunday at 5"))
        XCTAssertTrue(chat.toEngineMessages()[1].content.hasSuffix("Sunday at 5"))
        XCTAssertTrue(instructions.contains("Call a tool"))
        XCTAssertFalse(instructions.contains("untrusted quote"))
        XCTAssertTrue(try XCTUnwrap(chat.last?.content).contains("untrusted quote"))
    }

    func testInlineReplyOnlyUsesQuotedTextFromThisChannel() {
        let map: [String: DiscordJSON] = ["referenced_message": .object(["channel_id": .string("room"), "content": .string("Picnic Sunday")])]
        XCTAssertTrue(AppModel.aiReplyQuote(map, channelID: "room").contains("Picnic Sunday"))
        XCTAssertTrue(AppModel.aiReplyQuote(map, channelID: "other").isEmpty)
        XCTAssertTrue(AppModel.aiReplyQuote([:], channelID: "room").isEmpty)
    }

    @MainActor
    func testCommandHelpUsesEnabledCommandsAndRequiredOptions() async {
        let model = AppModel()
        model.settings = BotSettings()
        func lookup(_ question: String) -> AIChatLookup {
            model.aiChatLookup(for: question, history: [], preview: true)
        }
        let question = "How can I split the voice channel into two teams?"
        let answer = lookup(question)
        XCTAssertTrue(answer.deterministicReply?.contains("`/randomteams teams:2`") == true)
        let reference = lookup("How do I make teams?")
        XCTAssertTrue(reference.context.contains("/randomteams teams:"))
        XCTAssertFalse(reference.context.contains("max_size"))
        let overview = lookup("What can you do?")
        XCTAssertFalse(overview.context.contains("/debug"))
        model.setCommandEnabled(name: "randomteams", surface: "slash", enabled: false)
        let disabled = lookup(question)
        XCTAssertFalse(disabled.deterministicReply?.contains("/randomteams") == true)
        model.settings.commandsEnabled = false
        let off = lookup("What can you do?")
        XCTAssertFalse(off.context.contains("/"))
    }

    @MainActor
    func testCurrentGameUsesGuildPresenceWithoutRewindAndRespectsOptOut() async {
        let model = AppModel()
        model.settings = BotSettings()
        model.settings.rewind.isEnabled = false
        model.knownUsersById = ["sam": "Sam", "jo": "Jo"]
        model.knownGuildMemberIds = ["sam", "jo"]
        let presence = GatewayPresenceUpdateEvent(
            guildID: "g", userID: "sam", status: "online",
            activities: [.init(name: "Stardew Valley", type: GatewayPresenceActivity.playingType,
                               applicationID: nil, details: nil, state: nil, startedAt: nil)]
        )
        _ = model.gameSessionTracker.apply(presence, now: Date())
        let question = "What's Sam playing?"
        let live = await model.aiActivityLookup(question: question, askerID: "jo", guildID: "g")
        XCTAssertTrue(live.context.contains("Stardew Valley"))
        let other = await model.aiActivityLookup(question: question, askerID: "jo", guildID: "other")
        XCTAssertTrue(other.context.isEmpty)
        XCTAssertTrue(other.deterministicReply?.contains("current game") == true)
        let past = await model.aiActivityLookup(question: "What games does Sam usually play?", askerID: "jo", guildID: "g")
        XCTAssertTrue(past.deterministicReply?.contains("Rewind") == true)
        model.settings.aiActivityAnswersEnabled = false
        let disabled = await model.aiActivityLookup(question: question, askerID: "jo", guildID: "g")
        XCTAssertNil(disabled.deterministicReply)
        XCTAssertTrue(disabled.context.isEmpty)
    }

    @MainActor
    func testChatToolsResolveOnlyRequestedMembersAndRecheckPermissions() async throws {
        let model = AppModel()
        model.settings = BotSettings()
        model.settings.rewind.isEnabled = false
        model.knownUsersById = ["1": "Gabe", "2": "Sam"]
        model.knownGuildMemberIds = ["1", "2"]
        let tools = model.makeChatTools(question: "what time does Gabe get on", history: [], askerID: "3", guildID: "guild")
        XCTAssertFalse(tools.enabled.contains(.searchWiki))
        let tool = try XCTUnwrap(tools.definitions.first { $0.name == "voiceHistory" } as? AIChatTools.MemberTool)
        let facts = try await tool.call(arguments: .init(member: "Gabe"))
        XCTAssertTrue(facts.contains("Gabe"))
        XCTAssertTrue(facts.contains("30 days"))
        let missing = await tools.finalReply("Gabe joins at noon")
        XCTAssertEqual(missing, facts)
        let unrelated = try await tools.lookup(.voiceHistory("Sam"))
        XCTAssertTrue(unrelated.contains("@mention"))
        model.settings.aiActivityAnswersEnabled = false
        let denied = try await tools.lookup(.currentPresence("Gabe"))
        XCTAssertEqual(denied, "Activity records unavailable.")
        let off = model.makeChatTools(question: "What time does Gabe get on?", history: [], askerID: "3", guildID: "guild")
        XCTAssertTrue(off.definitions.isEmpty)
        let disabledReply = await off.finalReply("Gabe joins at noon")
        XCTAssertEqual(disabledReply, "Activity answers are turned off.")
        model.settings.aiActivityAnswersEnabled = true
        let ordinary = model.makeChatTools(question: "How do I bake a cake?", history: [], askerID: "3", guildID: nil)
        XCTAssertTrue(ordinary.definitions.isEmpty)
    }

    @MainActor
    func testAmbiguousNamesAndUnscopedDMsCannotReturnAnotherMembersHistory() async throws {
        let model = AppModel()
        model.settings = BotSettings()
        model.knownUsersById = ["1": "Gabe One", "2": "Gabe Two"]
        model.knownGuildMemberIds = ["1", "2"]
        let question = "What time does Gabe get on?"
        let tools = model.makeChatTools(question: question, history: [], askerID: "3", guildID: "g")
        let unresolved = try await tools.lookup(.voiceHistory("Gabe"))
        XCTAssertTrue(unresolved.contains("@mention"))
        let dm = model.makeChatTools(question: "When is <@1> usually on?", history: [], askerID: "3", guildID: nil)
        let denied = try await dm.lookup(.voiceHistory("<@1>"))
        XCTAssertTrue(denied.contains("relevant server"))
        let fallback = model.makeChatTools(question: "What games does <@1> play?", history: [], askerID: "3", guildID: "g")
        model.settings.rewind.isEnabled = false
        let answer = await fallback.finalReply("Invented game")
        XCTAssertTrue(answer?.contains("requires Rewind") == true)
    }

    @MainActor
    func testRetiredInstructionsRemainInStorageOnly() throws {
        let model = AppModel()
        var settings = BotSettings()
        settings.localAISystemPrompt = "Retired private instruction"
        let encoded = try JSONEncoder().encode(settings)
        model.settings = try JSONDecoder().decode(BotSettings.self, from: encoded)
        XCTAssertEqual(model.settings.localAISystemPrompt, settings.localAISystemPrompt)
        let data = try JSONEncoder().encode(model.adminWebAIBotsSnapshot())
        let payload = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(payload.contains(settings.localAISystemPrompt))
        XCTAssertFalse(payload.contains("personalities"))
        XCTAssertFalse(payload.contains("systemPrompt"))
        let request = try JSONDecoder().decode(AdminWebAITryRequest.self, from: Data(#"{"message":"Hi"}"#.utf8))
        XCTAssertEqual(request.message, "Hi")
    }

    func testToolRequestBudgetAndCache() async throws {
        let tools = AIChatTools(enabled: [.voiceHistory], read: { _ in .init(context: "verified") })
        _ = try await tools.lookup(.gameHistory("A"))
        _ = try await tools.lookup(.voiceHistory(""))
        for name in ["A", "A", "B", "C", "D"] { _ = try await tools.lookup(.voiceHistory(name)) }
        let requests = await tools.requests
        XCTAssertEqual(requests.count, 4)
        do {
            _ = try await tools.lookup(.voiceHistory("E"))
            XCTFail("Expected a bounded number of reads")
        } catch AIChatTools.LookupError.limitReached {}
    }

    func testWikiCacheRequiresASubjectMatchAndEnabledSource() async {
        let cache = WikiContextCache()
        await cache.upsertEntry(.init(id: "a", sourceName: "Guide", query: "spark", title: "Spark",
                                      extract: "the common garden", url: "https://example.org", cachedAt: Date()))
        for subject in ["sparks", "garden", "unrelated", ""] {
            let entries = await cache.contextEntries(for: subject, sources: ["Guide"])
            XCTAssertTrue(entries.isEmpty)
        }
        let disabled = await cache.contextEntries(for: "spark", sources: [])
        let matched = await cache.contextEntries(for: "Spark", sources: ["Guide"])
        XCTAssertTrue(disabled.isEmpty)
        XCTAssertEqual(matched.map(\.id), ["a"])
    }

    struct EchoEngine: AIEngine {
        func generate(messages: [Message]) async -> String? { messages.last?.content }
    }

    func testSummaryInputPreservesKeyNotesAndCountsRepeatedAlerts() async {
        let text = "Version 3.1 " + String(repeating: "noise ", count: 3000) + "Known issue"
        let clipped = DiscordAIService.boundedSource(text, byteLimit: 512)
        XCTAssertTrue(clipped.hasPrefix("Version 3.1"))
        XCTAssertTrue(clipped.hasSuffix("Known issue"))
        XCTAssertLessThanOrEqual(clipped.utf8.count, 512)
        let service = DiscordAIService(engineFactory: { _ in EchoEngine() }, appleAvailability: { true })
        let digest = await service.summarizeSweepDigest(channelName: "alerts", lines: [" Down ", "Down", " ", "Up"])
        XCTAssertTrue(digest?.contains("(2 occurrences) Down\nUp") == true)
    }

    @MainActor
    func testAutomationHintsAndAmbiguousVoiceDestinations() throws {
        let context = AutomationDrafter.ServerContext(
            textChannels: (1...12).map { ("t\($0)", "text-\($0)") }, voiceChannels: [("v1", "Lobby")], roles: []
        )
        let hints = AutomationDrafter.channelHints(context, limit: 8)
        XCTAssertTrue(hints.contains("Voice channels: v1=Lobby"))
        var rule = Automations.Rule(name: "Welcome", trigger: .init(kind: .userJoinedVoice),
                                    steps: [.init(kind: .sendMessage, sendTarget: .sameChannel, content: "Hello")])
        AutomationDrafter.postProcess(&rule, context: context, prompt: "Welcome people joining voice")
        XCTAssertNil(rule.steps.first?.channelId)
        XCTAssertThrowsError(try rule.validate())
        AutomationDrafter.postProcess(&rule, context: context, prompt: "Welcome people joining voice in #text-12")
        XCTAssertEqual(rule.steps.first?.channelId, "t12")
        XCTAssertNoThrow(try rule.validate())
    }

    func testBotPersonalityAppliesToChatAndHelpEvenWithDynamicStatusOff() async {
        let recorder = CallRecorder()
        let service = DiscordAIService(
            engineFactory: { StubEngine(name: $0, reply: "hello", recorder: recorder) },
            appleAvailability: { true }
        )
        let profile = BotProfile(tone: .custom, customTone: "Dry Kiwi wit")
        await service.configureLocalAIDMReplies(enabled: true, profile: profile)
        _ = await service.generateSmartDMReply(messages: [message("Hello")])
        _ = await service.generateHelpReply(messages: [message("Help")], systemPrompt: "Keep it short.")
        await service.configureLocalAIDMReplies(enabled: true)
        _ = await service.generateChatReply(messages: [message("Hello")], context: nil)
        let prompts = await recorder.snapshot()
        XCTAssertEqual(prompts.count, 3)
        XCTAssertTrue(prompts.prefix(2).allSatisfy { $0.contains("Dry Kiwi wit") })
        XCTAssertTrue(prompts.last?.contains("Dry Kiwi wit") == false)
    }

    func testGenerateSmartDMReplyUsesAppleIntelligenceEngine() async {
        let recorder = CallRecorder()
        let service = DiscordAIService(
            engineFactory: { _ in StubEngine(name: "apple", reply: "hello from apple", recorder: recorder) },
            appleAvailability: { true }
        )

        await service.configureLocalAIDMReplies(enabled: true)

        let reply = await service.generateSmartDMReply(
            messages: [
                Message(
                    channelID: "channel",
                    userID: "user",
                    username: "Taylor",
                    content: "How do I join?",
                    role: .user
                )
            ]
        )

        XCTAssertEqual(reply, "hello from apple")
        let calls = await recorder.snapshot()
        XCTAssertEqual(calls, ["apple"])
    }

    func testGenerateStepAIReplyRejectsEmptyPromptWithoutInvokingEngine() async {
        let recorder = CallRecorder()
        let service = DiscordAIService(
            engineFactory: { _ in StubEngine(name: "apple", reply: "unused", recorder: recorder) },
            appleAvailability: { true }
        )

        let event = SwiftBotEvent.message(
            SwiftBotEvent.MessagePayload(
                guildId: "guild",
                userId: "user",
                username: "Taylor",
                channelId: "channel",
                messageId: "message",
                content: "How do I join?",
                isDirectMessage: false,
                authorIsBot: false
            )
        )

        let reply = await service.generateStepAIReply(
            prompt: "   ",
            event: event,
            serverName: "Guild",
            channelName: "general"
        )

        XCTAssertNil(reply)
        let calls = await recorder.snapshot()
        XCTAssertEqual(calls, [])
    }

    func testCurrentAIStatusReportsAppleAvailability() async {
        let recorder = CallRecorder()
        let onlineService = DiscordAIService(
            engineFactory: { _ in StubEngine(name: "apple", reply: nil, recorder: recorder) },
            appleAvailability: { true }
        )
        let offlineService = DiscordAIService(
            engineFactory: { _ in StubEngine(name: "apple", reply: nil, recorder: recorder) },
            appleAvailability: { false }
        )

        let online = await onlineService.currentAIStatus()
        let offline = await offlineService.currentAIStatus()

        XCTAssertTrue(online)
        XCTAssertFalse(offline)
    }

    func testCurrentAIStatusCachesAnUnavailableModelCheck() async {
        let recorder = CallRecorder()
        let availability = SynchronousCallCounter()
        let service = DiscordAIService(
            engineFactory: { _ in StubEngine(name: "apple", reply: nil, recorder: recorder) },
            appleAvailability: {
                availability.increment()
                return false
            },
            appleModelName: {
                XCTFail("An unavailable model must not ask for its display name")
                return nil
            }
        )

        let firstStatus = await service.currentAIStatus()
        let modelName = await service.currentAIModelName()
        let secondStatus = await service.currentAIStatus()

        XCTAssertFalse(firstStatus)
        XCTAssertNil(modelName)
        XCTAssertFalse(secondStatus)
        XCTAssertEqual(availability.value, 1)
    }

    func testPatchySummaryCleanupRemovesToolLeadIn() {
        XCTAssertEqual(
            DiscordAIService.cleanPatchySummary("Patchy reports NVIDIA 580.12 improves game stability."),
            "NVIDIA 580.12 improves game stability."
        )
        XCTAssertEqual(
            DiscordAIService.cleanPatchySummary("Patchy has detected a Steam patch with balance changes."),
            "a Steam patch with balance changes."
        )
        XCTAssertEqual(
            DiscordAIService.cleanPatchySummary("AMD 26.3.1 fixes crashes and adds compatibility notes."),
            "AMD 26.3.1 fixes crashes and adds compatibility notes."
        )
        XCTAssertEqual(
            DiscordAIService.cleanPatchySummary("Patchy update summary goes here."),
            ""
        )
    }

    func testPatchySummaryUsefulnessRejectsThinOrVagueOutput() {
        XCTAssertFalse(DiscordAIService.isUsefulPatchySummary("NVIDIA has a new driver update."))
        XCTAssertFalse(DiscordAIService.isUsefulPatchySummary("This update includes fixes and improvements for users across the product with better reliability and compatibility."))
        XCTAssertTrue(DiscordAIService.isUsefulPatchySummary(
            "NVIDIA 580.12 focuses on game stability, adds support for newer titles, and calls out compatibility notes for affected systems. It also fixes crash regressions and gives users a clearer reason to upgrade when they rely on those games or hardware paths."
        ))
    }

    func testPatchySummaryUsesShortcutWhenDirectAppleModelIsUnavailable() async {
        let recorder = PromptRecorder()
        let service = DiscordAIService(
            engineFactory: { _ in
                StubEngine(name: "unused", reply: nil, recorder: CallRecorder())
            },
            appleAvailability: { false },
            shortcutSummaryProvider: { prompt, profile in
                await recorder.record(prompt, profile: profile)
                return "THE FINALS 12.0 reduces the XP-54’s close-range damage while strengthening several underused gadgets and specializations. Exact tuning values are retained for competitive players, alongside the ranked-mode changes, important crash fixes, and the known regression that may affect loadouts after updating."
            }
        )

        let summary = await service.summarizePatchyUpdateWithAppleIntelligence(
            updateText: "Summary brief: THE FINALS 12.0. Full notes: XP-54 damage changed.",
            source: "THE FINALS Steam patch notes"
        )

        XCTAssertNotNil(summary)
        let prompt = await recorder.value
        XCTAssertTrue(prompt.contains("<update-notes>"))
        XCTAssertFalse(prompt.contains("Lead with balance changes"))
        let profile = await recorder.profile
        XCTAssertEqual(profile, .gamingPatch)
    }

    func testPatchySummaryProfilesAreSourceSpecific() {
        XCTAssertTrue(
            DiscordAIService.patchySummaryInstructions(source: "NVIDIA driver release")
                .contains("affected hardware")
        )
        XCTAssertTrue(
            DiscordAIService.patchySummaryInstructions(source: "GitHub commit")
                .contains("breaking behavior")
        )
        XCTAssertTrue(
            DiscordAIService.patchySummaryInstructions(source: "THE FINALS Steam patch notes")
                .contains("Preserve exact before/after numbers")
        )
        XCTAssertEqual(
            DiscordAIService.shortcutProfile(source: "THE FINALS Steam patch notes"),
            .gamingPatch
        )
        XCTAssertEqual(
            DiscordAIService.shortcutProfile(source: "NVIDIA driver release"),
            .softwareUpdate
        )
        XCTAssertEqual(
            DiscordAIService.shortcutProfile(source: "GitHub commit"),
            .generalPatch
        )
    }

    func testShortcutReadinessRequiresTheSampleProduct() {
        XCTAssertFalse(ShortcutIntelligenceBridge.matchesTestNotes("No content was provided in your prompt to summarise."))
        XCTAssertFalse(ShortcutIntelligenceBridge.matchesTestNotes("An unrelated game has a new update."))
        XCTAssertTrue(ShortcutIntelligenceBridge.matchesTestNotes("JUNIPERFALL 1.2.3 restores offline saves."))
    }

    func testBundledIntelligenceBridgeShortcutsExist() throws {
        for profile in ShortcutIntelligenceBridge.Profile.allCases {
            let url = try XCTUnwrap(
                Bundle.main.url(
                    forResource: profile.shortcutName,
                    withExtension: "shortcut",
                    subdirectory: "Shortcuts"
                )
            )
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertGreaterThan(attributes[.size] as? Int ?? 0, 0)
        }
    }
}

private actor PromptRecorder {
    private(set) var value = ""
    private(set) var profile: ShortcutIntelligenceBridge.Profile?

    func record(_ prompt: String, profile: ShortcutIntelligenceBridge.Profile) {
        value = prompt
        self.profile = profile
    }
}

private final class SynchronousCallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
