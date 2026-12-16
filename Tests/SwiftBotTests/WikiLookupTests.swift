import XCTest
@testable import SwiftBot

final class WikiLookupTests: XCTestCase {

    // MARK: - Infobox parsing (markup trimmed from the real pages)

    func testPortableInfoboxRowsAndSmartGroups() {
        // Elden Ring (Fandom): plain rows plus a smart group joined by data-source.
        let html = """
        <aside class="portable-infobox">
          <div class="pi-item pi-data"><h3 class="pi-data-label">Type</h3><div class="pi-data-value">Katana</div></div>
          <div class="pi-item pi-data"><h3 class="pi-data-label">Weight</h3><div class="pi-data-value">6.5</div></div>
          <section class="pi-item pi-smart-group">
            <section class="pi-smart-group-head">
              <h3 class="pi-smart-data-label" data-source="phys">Phys</h3>
              <h3 class="pi-smart-data-label" data-source="magic">Magic</h3>
            </section>
            <section class="pi-smart-group-body">
              <div class="pi-smart-data-value" data-source="phys">73</div>
              <div class="pi-smart-data-value" data-source="magic">87</div>
            </section>
          </section>
        </aside>
        """
        let fields = WikiInfoboxParser.fields(html: html)
        XCTAssertEqual(fields.map(\.name), ["Type", "Weight", "Phys", "Magic"])
        XCTAssertEqual(fields.map(\.value), ["Katana", "6.5", "73", "87"])
    }

    func testTableInfoboxSkipsHeaderRows() {
        // Minecraft/Terraria style: th + td rows; a th + th row is a section title.
        let html = """
        <div class="infobox notaninfobox"><table class="infobox-rows">
          <tr><th>Attack Power</th><th>Guard Negation</th></tr>
          <tr><th>Attack damage</th><td>7 HP</td></tr>
          <tr><th>Durability</th><td>1561</td></tr>
          <tr><th>Rarity</th><td></td></tr>
        </table></div>
        """
        let fields = WikiInfoboxParser.fields(html: html)
        XCTAssertEqual(fields.map(\.name), ["Attack damage", "Durability"])
    }

    func testDivRowInfoboxAndIconLabels() {
        // WARFRAME: .row > .label/.value, with damage types labelled by icon alt text.
        let html = """
        <div class="infobox">
          <div class="row"><div class="label">Magazine Size</div><div class="value">45</div></div>
          <div class="row"><div class="label">&lt;impact&gt;</div><div class="value">7.92</div></div>
          <div class="row"><div class="label">Reload Time [1]</div><div class="value">2.00 s</div></div>
        </div>
        """
        let fields = WikiInfoboxParser.fields(html: html)
        XCTAssertEqual(fields.map(\.name), ["Magazine Size", "Impact", "Reload Time"])
    }

    func testWikitableIsOnlyAFallback() {
        let infoboxPlusTable = """
        <div class="infobox"><table>
          <tr><th>A</th><td>1</td></tr><tr><th>B</th><td>2</td></tr><tr><th>C</th><td>3</td></tr>
        </table></div>
        <table class="wikitable"><tr><td>Recipe</td><td>Wood</td></tr></table>
        """
        XCTAssertFalse(WikiInfoboxParser.fields(html: infoboxPlusTable).map(\.name).contains("Recipe"))

        let tableOnly = #"<table class="wikitable"><tr><td>Recipe</td><td>Wood</td></tr></table>"#
        XCTAssertEqual(WikiInfoboxParser.fields(html: tableOnly).map(\.name), ["Recipe"])
    }

    // MARK: - Compare

    func testNumbersAndDirections() {
        XCTAssertEqual(WikiStatComparison.number(in: "2.00 s"), 2)
        XCTAssertEqual(WikiStatComparison.number(in: "JE : 1,561 BE : 1562"), 1561)
        XCTAssertNil(WikiStatComparison.number(in: "Assault Rifle"))
        XCTAssertEqual(WikiStatComparison.higherIsBetter("Body Damage"), true)
        XCTAssertEqual(WikiStatComparison.higherIsBetter("Short Reload"), false)
        XCTAssertEqual(WikiStatComparison.higherIsBetter("Use time"), false)
        XCTAssertNil(WikiStatComparison.higherIsBetter("Released"))
    }

    func testRowsPutSharedStatsFirstAndPickWinners() {
        let akm = [
            WikiResultField(name: "Type", value: "Assault Rifle"),
            WikiResultField(name: "Damage", value: "18"),
            WikiResultField(name: "Short Reload", value: "1.9s"),
            WikiResultField(name: "Notes", value: "Only on AKM")
        ]
        let fcar = [
            WikiResultField(name: "Damage", value: "20"),
            WikiResultField(name: "Short Reload", value: "2.3s"),
            WikiResultField(name: "Type", value: "Assault Rifle")
        ]
        let rows = WikiStatComparison.rows(left: akm, right: fcar)
        XCTAssertEqual(rows.map(\.name), ["Type", "Damage", "Short Reload", "Notes"])
        XCTAssertNil(rows[0].winner)
        XCTAssertEqual(rows[1].winner, .right)
        XCTAssertEqual(rows[2].winner, .left)
        XCTAssertNil(rows[3].right)
    }

    func testSplitVersus() {
        XCTAssertEqual(WikiStatComparison.splitVersus("akm vs fcar")?.0, "akm")
        XCTAssertEqual(WikiStatComparison.splitVersus("Night's Edge VERSUS Excalibur")?.1, "Excalibur")
        XCTAssertEqual(WikiStatComparison.splitVersus("akm vs. fcar")?.1, "fcar")
        XCTAssertNil(WikiStatComparison.splitVersus("vsr-10"))
        XCTAssertNil(WikiStatComparison.splitVersus("akm vs "))
    }

    // MARK: - Aliases and settings

    func testAliasResolution() {
        var source = WikiSource()
        source.aliases = [WikiAlias(from: "AK", to: "AKM"), WikiAlias(from: "nights edge", to: "Night's Edge")]
        XCTAssertEqual(source.resolvingAlias("ak"), "AKM")
        XCTAssertEqual(source.resolvingAlias("Night's Edge"), "Night's Edge")
        XCTAssertEqual(source.resolvingAlias("night's-edge"), "Night's Edge")
        XCTAssertEqual(source.resolvingAlias("fcar"), "fcar")
    }

    func testOlderSettingsDecodeWithNewDefaults() throws {
        let json = #"{"isEnabled":true,"sources":[{"id":"AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA","name":"Wiki","baseURL":"https://minecraft.wiki"}]}"#
        let decoded = try JSONDecoder().decode(WikiBotSettings.self, from: Data(json.utf8))
        XCTAssertTrue(decoded.answersQuestions)
        XCTAssertEqual(decoded.sources.first?.aliases, [])
    }

    func testDefaultFinalsUsesTheWorkingAPIPath() {
        XCTAssertEqual(WikiSource.defaultFinals().apiPath, "/w/api.php")
    }

    @MainActor
    func testAlternativesCustomIDFitsDiscordLimit() {
        let id = AppModel.wikiAlternativesCustomID(sourceID: UUID(), query: String(repeating: "long query ", count: 20))
        XCTAssertLessThanOrEqual(id.count, 100)
        XCTAssertTrue(id.hasPrefix(AppModel.wikiAlternativesCustomIDPrefix))
    }

    // MARK: - Usage

    func testUsageSummaryCountsTopItemsAndOpenMisses() async {
        let store = WikiLookupUsageStore(filename: nil)
        let source = UUID()
        let now = Date()
        await store.record(sourceID: source, query: "akm", title: "AKM", at: now)
        await store.record(sourceID: source, query: "ak", title: "AKM", at: now)
        await store.record(sourceID: source, query: "AKM", title: "AKM", at: now)
        await store.record(sourceID: source, query: "fcar", title: "FCAR", at: now)
        await store.record(sourceID: source, query: "akm2", title: nil, at: now)
        // Missed once, then found: no longer a miss.
        await store.record(sourceID: source, query: "sledge", title: nil, at: now.addingTimeInterval(-60))
        await store.record(sourceID: source, query: "sledge", title: "Sledgehammer", at: now)
        // Older than a week: counts toward top items, not "this week".
        await store.record(sourceID: source, query: "fcar", title: "FCAR", at: now.addingTimeInterval(-10 * 24 * 60 * 60))

        let summary = await store.summaries(now: now)[source]
        XCTAssertEqual(summary?.lookupsThisWeek, 7)
        XCTAssertEqual(summary?.topItems.first?.title, "AKM")
        XCTAssertEqual(summary?.topItems.first?.count, 3)
        XCTAssertEqual(summary?.recentMisses, ["akm2"])
    }

    // MARK: - Questions in chat

    @MainActor
    func testQuestionSubject() {
        XCTAssertEqual(AppModel.wikiQuestionSubject(in: "what's the AKM damage?"), "akm")
        XCTAssertEqual(AppModel.wikiQuestionSubject(in: "<@123> how much damage does night's edge do in terraria"), "night's edge terraria")
        XCTAssertNil(AppModel.wikiQuestionSubject(in: "good morning everyone"))
        XCTAssertNil(AppModel.wikiQuestionSubject(in: "what do you all think about the new season of the show we watched?"))
    }

    // MARK: - WebUI parity

    func testWebStarterListMatchesNative() throws {
        let adminHTML = try XCTUnwrap(
            Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "admin")
        )
        let html = try String(contentsOf: adminHTML, encoding: .utf8)
        XCTAssertTrue(html.contains(#"src="/js/views/wikibridge.js""#))
        let module = try XCTUnwrap(
            Bundle.main.url(forResource: "wikibridge", withExtension: "js", subdirectory: "admin/js/views")
        )
        let script = try String(contentsOf: module, encoding: .utf8)
        for starter in WikiSource.starters {
            XCTAssertTrue(script.contains("name: '\(starter.name)'"), starter.name)
            XCTAssertTrue(script.contains("baseURL: '\(starter.baseURL)', apiPath: '\(starter.apiPath)'"), starter.name)
        }
    }
}

@MainActor
final class WikiGameRoutingTests: XCTestCase {
    private let minecraft = WikiSource(name: "Minecraft Wiki", baseURL: "https://minecraft.wiki", commands: [WikiCommand(trigger: "/minecraft")])
    private let cod = WikiSource(name: "Call of Duty Wiki", baseURL: "https://callofduty.fandom.com", commands: [WikiCommand(trigger: "/cod")])

    private func update(_ id: String, _ game: String, guild: String = "g", status: String = "online") -> GatewayPresenceUpdateEvent {
        .init(guildID: guild, userID: id, status: status, activities: [
            .init(name: game, type: 0, applicationID: nil, details: nil, state: nil, startedAt: nil)
        ])
    }

    func testAutoLookupFollowsTheRequesterAndRespectsExplicitCommand() async {
        let model = AppModel()
        model.settings = BotSettings()
        model.settings.wikiBot.sources += [minecraft, cod]
        let raw: [String: DiscordJSON] = ["guild_id": .string("g"), "author": .object(["id": .string("me")])]
        func resolved(_ name: String) -> UUID? { model.resolveWikiCommand(named: name, raw: raw)?.source.id }
        XCTAssertEqual(resolved("lookup"), resolved("finals"))
        model.wikiPresence.receive(update("me", "Call of Duty®: Warzone"), settings: model.settings.wikiBot)
        XCTAssertEqual(resolved("lookup"), cod.id)
        XCTAssertEqual(resolved("minecraft"), minecraft.id)
        model.wikiPresence.receive(update("me", "Minecraft: Java Edition"), settings: model.settings.wikiBot)
        XCTAssertEqual(resolved("lookup"), minecraft.id)
        XCTAssertEqual(resolved("cod"), cod.id)
        let tools = model.makeChatTools(question: "How do I find an ancient city?", history: [], askerID: "me", guildID: "g")
        XCTAssertTrue(tools.enabled.contains(.searchWiki))
        model.settings.wikiBot.answersQuestions = false
        XCTAssertFalse(model.makeChatTools(question: "How do I find an ancient city?", history: [], askerID: "me", guildID: "g").enabled.contains(.searchWiki))
        model.wikiPresence.receive(update("me", "Minecraft", status: "offline"), settings: model.settings.wikiBot)
        XCTAssertEqual(resolved("lookup"), resolved("finals"))
    }

    func testVoiceVoteDoesNotCrossGuildOrChannelOrBreakTies() {
        var presence = WikiGamePresence()
        var config = WikiBotSettings()
        config.sources = [minecraft, cod]
        let voice = ["me", "1", "2", "3", "4"].map { id in
            VoiceMemberPresence(id: id, userId: id, username: id, guildId: "g", channelId: id == "4" ? "b" : "a", channelName: "", joinedAt: Date())
        }
        func selected() -> UUID? { presence.game(userID: "me", guildID: "g", voice: voice, sources: config.sources)?.id }
        presence.receive(update("me", "Minecraft", guild: "elsewhere"), settings: config)
        presence.receive(update("4", "Minecraft"), settings: config)
        XCTAssertNil(selected())
        presence.receive(update("1", "Minecraft"), settings: config)
        presence.receive(update("2", "Call of Duty"), settings: config)
        XCTAssertNil(selected())
        presence.receive(update("3", "Call of Duty"), settings: config)
        XCTAssertEqual(selected(), cod.id)
        presence.receive(update("me", "Minecraft"), settings: config)
        XCTAssertEqual(selected(), minecraft.id)
        presence.clear(guildID: "g")
        XCTAssertNil(selected())
        XCTAssertNil(WikiGamePresence.match("code editor", sources: config.sources, inQuestion: true))
        XCTAssertEqual(WikiGamePresence.match("Where is Nuketown in CoD?", sources: config.sources, inQuestion: true)?.id, cod.id)
    }

    func testCatalogAndEmptyLibraryRoundTrip() throws {
        let model = AppModel()
        model.settings = BotSettings()
        model.settings.wikiBot.sources = [minecraft, cod]
        func names() -> [String] { model.buildSlashCommandDefinitions().compactMap { $0["name"] as? String } }
        XCTAssertEqual(names().filter { $0 == "lookup" }.count, 1)
        XCTAssertTrue(names().contains("cod"))
        model.settings.wikiBot.sources[1].enabled = false
        XCTAssertFalse(names().contains("cod"))
        model.settings.wikiBot.sources[0].commands.append(WikiCommand(trigger: "/lookup"))
        XCTAssertEqual(names().filter { $0 == "lookup" }.count, 1)
        XCTAssertEqual(model.resolveWikiCommand(named: "lookup")?.automatic, false)
        model.settings.wikiBot.isEnabled = false
        XCTAssertFalse(names().contains("lookup"))
        XCTAssertFalse(names().contains("minecraft"))
        model.settings.wikiBot.sources = []
        let data = try JSONEncoder().encode(model.settings.wikiBot)
        XCTAssertTrue(try JSONDecoder().decode(WikiBotSettings.self, from: data).sources.isEmpty)
    }
}

extension WikiGameRoutingTests {
    func testConnectSnapshotRoutesAlreadyPlayingMemberAfterAddingGame() {
        let guild: [String: DiscordJSON] = [
            "presences": .array([.object([
                "user": .object(["id": .string("me")]), "status": .string("online"),
                "activities": .array([.object(["type": .int(0), "name": .string("Minecraft")])])
            ])])
        ]
        var config = WikiBotSettings()
        var presence = WikiGamePresence()
        presence.seed(guildID: "g", guild: guild, settings: config, bots: [])
        config.sources.append(minecraft)
        XCTAssertEqual(presence.game(userID: "me", guildID: "g", voice: [], sources: config.sources)?.id, minecraft.id)
        config.sources[1].enabled = false
        XCTAssertNil(presence.game(userID: "me", guildID: "g", voice: [], sources: config.sources))
    }

    func testOneGamePerChatQuestionAndNoNetworkInPreview() async throws {
        let model = AppModel()
        model.settings = BotSettings()
        model.settings.wikiBot.sources = [cod, minecraft]
        model.wikiPresence.receive(update("me", "Minecraft"), settings: model.settings.wikiBot)
        for source in [cod, minecraft] {
            await model.wikiContextCache.upsertEntry(.init(id: source.id.uuidString, sourceName: source.name, query: "city",
                title: "City", extract: "From \(source.name)", url: source.baseURL, cachedAt: Date()))
        }
        for (question, expected, other) in [("Where can I find a city?", minecraft, cod), ("Where is the city in CoD?", cod, minecraft)] {
            let tools = model.makeChatTools(question: question, history: [], askerID: "me", guildID: "g", preview: true)
            let reply = try await tools.lookup(.searchWiki("city"))
            XCTAssertTrue(reply.contains(expected.name), reply)
            XCTAssertFalse(reply.contains(other.name), reply)
        }
    }

    func testCompactCardFiltersBeforeLimiting() {
        let model = AppModel()
        var game = minecraft
        game.formatting.includeStatBlocks = true
        game.formatting.compactMode = true
        game.formatting.hiddenEmbedFields = ["field0"]
        let result = FinalsWikiLookupResult(title: "Ancient City", extract: "A structure.", url: game.baseURL,
            fields: (0..<12).map { .init(name: "Field \($0)", value: "Value") })
        let fields = model.wikiEmbed(source: game, result: result)["fields"] as? [[String: Any]]
        XCTAssertEqual(fields?.count, 6)
        XCTAssertEqual(fields?.first?["name"] as? String, "Field 1")
    }
}

extension WikiGameRoutingTests {
    func testInlineLinksAreExplicitAndOptIn() throws {
        XCTAssertEqual(AppModel.inlineWikiQuery("Try [[ Ancient City ]] next"), "Ancient City")
        for text in ["[[ ]]", "[[One]] [[Two]]", "[[[Nested]]]", "[[bad\nlink]]", "\\[[escaped]]",
                     "`[[code]]`", "||[[spoiler]]||", "/lookup [[A]]", "[[https://example.com]]", "[[<@123>]]"] {
            XCTAssertNil(AppModel.inlineWikiQuery(text), text)
        }
        var settings = try JSONDecoder().decode(WikiBotSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(settings.inlineChannelIDs.isEmpty)
        settings.inlineChannelIDs = ["one", "two"]
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(WikiBotSettings.self, from: data).inlineChannelIDs, ["one", "two"])
    }

    func testPageHintsAndPriorities() throws {
        for (label, expected) in [("Supported Gamemode(s)", WikiPageKind.map), ("Role", .character),
                                  ("Crafting station", .craftable), ("Seats", .vehicle)] {
            XCTAssertEqual(WikiPageKind.infer(fields: [.init(name: label, value: "Value")]), expected)
        }
        XCTAssertEqual(WikiPageKind.infer(fields: [.init(name: "Health", value: "12"), .init(name: "Loot", value: "Coin")]), .boss)
        XCTAssertNil(WikiPageKind.infer(fields: [.init(name: "Damage", value: "12")]))
        let model = AppModel()
        var game = cod
        game.formatting.compactMode = true
        let result = FinalsWikiLookupResult(title: "Town", extract: "A map.", url: game.baseURL,
            fields: ["Unrelated", "Terrain", "Game Mode(s)", "Location", "Introduced"].map { .init(name: $0, value: "Value") }
                + [.init(name: "Missing", value: "N/A")])
        let card = model.wikiEmbed(source: game, result: result)
        let fields = try XCTUnwrap(card["fields"] as? [[String: Any]])
        XCTAssertEqual(fields.compactMap { $0["name"] as? String }, ["Location", "Game Mode(s)", "Introduced"])
        XCTAssertFalse(model.wikiCardFields(source: game, result: result).contains { $0.name == "Missing" })
    }

    func testSiteNavigationNeverBecomesArticleData() async throws {
        let html = """
        <h1>Example</h1><nav>Patch Notes <p>Log in and change your wiki preferences before you continue.</p></nav>
        <div class="mw-parser-output"><nav><table class="infobox"><tr><th>Notes</th><td>Log in</td></tr></table></nav>
        <table class="infobox"><tr><th>Location</th><td>Town</td></tr></table>
        <p>A long enough introductory paragraph that belongs to the page.</p></div>
        """
        let url = try XCTUnwrap(URL(string: "https://www.thefinals.wiki/wiki/Example"))
        let result = await WikiLookupService().parseWikiHTMLPage(html: html, pageURL: url, fallbackTitle: nil, finals: true)
        XCTAssertEqual(result.fields.map(\.name), ["Location"])
        XCTAssertNil(result.weaponStats?.notes)
        XCTAssertTrue(result.extract.hasPrefix("A long enough"))
    }

    func testDetailsUpdateOnlyOwnedCardsAndNeverPostOtherResults() throws {
        let model = AppModel()
        model.settings = BotSettings()
        model.settings.wikiBot.sources = [minecraft]
        let result = FinalsWikiLookupResult(title: "Ancient City", extract: "A structure.", url: minecraft.baseURL,
            imageURL: "https://minecraft.wiki/city.png", fields: (1...9).map { .init(name: "Fact \($0)", value: "Value") })
        let card = model.wikiCardReply(source: minecraft, result: result, ownerID: "owner", alternatives: ["Ancient City (other)"])
        let buttons = try XCTUnwrap(card.components.first?["components"] as? [[String: Any]])
        XCTAssertEqual(buttons.compactMap { $0["label"] as? String }, ["Details", "Other results", "Open on wiki"])
        let id = try XCTUnwrap(buttons.first?["custom_id"] as? String)
        let owner = model.wikiButtonResponse(customID: id, userID: "owner", message: nil)
        XCTAssertEqual(owner["type"] as? Int, 7)
        let data = try XCTUnwrap(owner["data"] as? [String: Any])
        let expanded = try XCTUnwrap((data["embeds"] as? [[String: Any]])?.first)
        XCTAssertNotNil(expanded["image"])
        XCTAssertEqual((expanded["fields"] as? [[String: Any]])?.count, 9)
        let rows = try XCTUnwrap(data["components"] as? [[String: Any]])
        let back = try XCTUnwrap((rows.first?["components"] as? [[String: Any]])?.first?["custom_id"] as? String)
        let guest = model.wikiButtonResponse(customID: id, userID: "guest", message: nil)
        XCTAssertEqual(guest["type"] as? Int, 4)
        XCTAssertEqual((guest["data"] as? [String: Any])?["flags"] as? Int, 64)
        let privateView = model.wikiButtonResponse(customID: back, userID: "guest", message: .object(["flags": .int(64)]))
        XCTAssertEqual(privateView["type"] as? Int, 7)
        let moreID = try XCTUnwrap(buttons[1]["custom_id"] as? String)
        let menu = model.wikiButtonResponse(customID: moreID, userID: "owner", message: nil)
        XCTAssertEqual((menu["data"] as? [String: Any])?["flags"] as? Int, 64)
        model.wikiCards.removeAll()
        let expired = model.wikiButtonResponse(customID: id, userID: "owner", message: nil)
        XCTAssertEqual((expired["data"] as? [String: Any])?["flags"] as? Int, 64)
    }

    func testSimpleArticleHasOnlyLinkButton() throws {
        let model = AppModel()
        let result = FinalsWikiLookupResult(title: "Example", extract: "Short article.", url: minecraft.baseURL)
        let reply = model.wikiCardReply(source: minecraft, result: result, ownerID: nil)
        let buttons = try XCTUnwrap(reply.components.first?["components"] as? [[String: Any]])
        XCTAssertEqual(buttons.compactMap { $0["label"] as? String }, ["Open on wiki"])
        XCTAssertTrue(model.wikiCards.isEmpty)
    }
}
