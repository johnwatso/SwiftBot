import XCTest
@testable import SwiftBot

final class AdminWebCopyTests: XCTestCase {
    func testSweepWebCreationAndEditingAreAvailable() throws {
        let adminHTML = try XCTUnwrap(
            Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "admin")
        )
        let html = try String(contentsOf: adminHTML, encoding: .utf8)
        let sweepJS = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "sweep", withExtension: "js", subdirectory: "admin/js/views")), encoding: .utf8)

        XCTAssertTrue(sweepJS.contains("showModal('New Sweep Rule'"))
        XCTAssertTrue(sweepJS.contains("showModal('Edit Sweep Rule'"))
        XCTAssertFalse(html.contains("Web parity will follow"))
        XCTAssertFalse(sweepJS.contains("Web parity will follow"))
    }

    func testNativeSidebarViewsAreWiredIntoAdminWebUI() throws {
        let adminHTML = try XCTUnwrap(
            Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "admin")
        )
        let html = try String(contentsOf: adminHTML, encoding: .utf8)
        func hasRoute(_ name: String) -> Bool {
            guard let routes = html.components(separatedBy: "const viewRoutes = {").dropFirst().first?
                .components(separatedBy: "function selectView(").first else { return false }
            return routes.range(of: #"(?m)^\s*\#(name)\s*:\s*\{"#, options: .regularExpression) != nil
        }
        let webViewsBySidebarItem: [SidebarItem: String] = [
            .overview: "overview",
            .activity: "activity",
            .integrations: "integrations",
            .recordings: "recordings",
            .swiftMesh: "swiftmesh"
        ]
        // Feature pages exist only in the WebUI; Apple Intelligence is a
        // Settings group there, so it's covered by its own test below.
        let webOnlyViews = ["patchy", "welcome", "automations", "moderation", "commands", "wikibridge",
                            "announcer", "analytics", "rewind", "sweep", "gametracker"]
        for webView in webOnlyViews {
            XCTAssertTrue(html.contains(#"data-view="\#(webView)""#), "\(webView) is missing from WebUI navigation")
            XCTAssertTrue(html.contains(#"id="\#(webView)View""#), "\(webView) is missing a WebUI view section")
            XCTAssertTrue(hasRoute(webView), "\(webView) is missing a WebUI route")
        }

        // Native-only host pages (this Mac's Discord and Web Interface
        // settings) have no WebUI page by design.
        for item in SidebarItem.allCases where !SidebarItem.nativeOnlyItems.contains(item) {
            let webView = try XCTUnwrap(webViewsBySidebarItem[item], "Missing WebUI mapping for \(item.rawValue)")
            XCTAssertTrue(html.contains(#"data-view="\#(webView)""#), "\(item.rawValue) is missing from WebUI navigation")
            XCTAssertTrue(html.contains(#"id="\#(webView)View""#), "\(item.rawValue) is missing a WebUI view section")
            XCTAssertTrue(hasRoute(webView), "\(item.rawValue) is missing a WebUI route")
        }
    }

    /// Apple Intelligence is a group in Settings: reply switches,
    /// a private test conversation, member activity answers, and memory.
    func testAppleIntelligenceSettingsCoverTheNativeControls() throws {
        let settings = try XCTUnwrap(
            Bundle.main.url(forResource: "settings", withExtension: "js", subdirectory: "admin/js/views")
        )
        let html = try String(contentsOf: settings, encoding: .utf8)

        XCTAssertTrue(html.contains("/api/aibots"), "Settings must read the Apple Intelligence snapshot endpoint")
        XCTAssertTrue(html.contains("/api/aibots/memory/clear"), "Conversation memory must be clearable from the web")
        XCTAssertTrue(html.contains("/api/aibots/try"), "Replies can be tried privately")
        XCTAssertTrue(html.contains("group('Apple Intelligence'"), "Apple Intelligence is a Settings group")
        XCTAssertTrue(html.contains("Test conversation"), "The Try it dialog supports a multi-turn test chat")
        XCTAssertTrue(html.contains("aiTryClear"), "The temporary test conversation can be cleared")
        XCTAssertTrue(html.contains("history"), "Prior test turns are sent as transient context")
        XCTAssertTrue(html.contains("Verified activity context"), "The test chat exposes the facts sent to Apple Intelligence")

        for retired in ["setAIPersonality", "aiPromptInput", "aiPromptSave", "data-preset", "localAISystemPrompt"] {
            XCTAssertFalse(html.contains(retired), "Retired style option still present: \(retired)")
        }
        for row in ["Reply when mentioned", "Reply to DMs", "Accept direct messages", "Answer questions about members", "Test conversation", "Memory"] {
            XCTAssertTrue(html.contains(row), "Apple Intelligence settings are missing '\(row)'")
        }
        XCTAssertFalse(
            html.contains("Guild Mention Replies"),
            "Stale WebUI-only reply rule copy should match the native Reply Rules section"
        )
    }

    func testAnnouncerWebEditorMirrorsNativeAnnouncerSheet() throws {
        let adminHTML = try XCTUnwrap(
            Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "admin")
        )
        let announcerJS = try XCTUnwrap(
            Bundle.main.url(forResource: "announcer", withExtension: "js", subdirectory: "admin/js/views")
        )
        let html = try String(contentsOf: adminHTML, encoding: .utf8) + String(contentsOf: announcerJS, encoding: .utf8)

        // Section parity with AnnouncerConfigSheet.
        for section in ["Voice Channel", "Connection", "Reads From", "Behaviour"] {
            XCTAssertTrue(html.contains("', '\(section)'"),
                          "Announcer editor is missing the \(section) section")
        }

        // Toggle copy is authored natively and must not drift on the web.
        for label in [
            "Auto-join when someone enters",
            "Introduce on /announce join",
            "Auto-join when someone goes live",
            "Announce on stream join",
            "Read voice channel chat",
            "Only read server members",
            "Shorten long messages",
            "Ignore links",
            "Skip bot messages",
            "Ignore emoji spam",
            "Keep announcements short",
            "Skip repeated speaker names"
        ] {
            XCTAssertTrue(html.contains(label), "Announcer editor is missing the '\(label)' control")
        }

        XCTAssertTrue(html.contains("acPreviewText"))
        XCTAssertTrue(html.contains("acPreviewVoice"))
        XCTAssertTrue(html.contains("announcerDefaultVoice"))
        XCTAssertTrue(html.contains("Announcer voice"))
        XCTAssertTrue(html.contains("Update voice"))
        XCTAssertTrue(html.contains("Use voice"))
        XCTAssertFalse(html.contains("acVoiceMember"))
        XCTAssertTrue(html.contains("/api/announcer/settings"))
        XCTAssertTrue(html.contains("Advanced voice settings"))
        XCTAssertTrue(html.contains("/api/announcer/custom-voice"))
        XCTAssertTrue(html.contains("Custom voices"))
        // The channel editor and the single Announcer voice editor share this script.
        for field in [
            "acEnabled", "acName", "acVoiceChannel", "acSymbol", "acTint", "acPreferredVoice",
            "acVoiceAdvanced", "acBlendVoice", "acBlendWeight", "acVoiceSpeed",
            "acAutoJoin", "acIntroduceOnManualJoin", "acAutoJoinOnStream", "acIntroduceOnStreamJoin",
            "acReadVoiceChat", "acIgnoreWebhooks", "acSkipBots", "acIgnoreLinks",
            "acSummariseLong", "acKeepShort", "acSmartShorten", "acIgnoreEmojiSpam",
            "acSuppressRepeatedNames", "acConnectionMode", "acConnectionMinutes", "acEmptyGrace",
            "acChannelPicker"
        ] {
            XCTAssertTrue(html.contains(field), "Announcer editor cannot edit \(field)")
        }

        // A guild can have hundreds of text channels, so the picker filters as
        // you type instead of rendering every channel as a checkbox.
        let pickerJS = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "discord-picker", withExtension: "js", subdirectory: "admin/js/components")), encoding: .utf8)
        XCTAssertTrue(pickerJS.contains("AC_CHANNEL_RESULT_LIMIT"), "Text-channel results must be capped")
        XCTAssertTrue(html.contains(#"id="acTextChannels" multiple data-channel-picker"#), "Text channels must use the shared searchable channel picker")
        XCTAssertTrue(pickerJS.contains(#"role="combobox""#), "The shared channel picker must be a searchable combobox")
        XCTAssertFalse(html.contains("ac-text-channel-cb"), "The unbounded text-channel checkbox list was replaced")

        // `symbol` is rendered natively with Image(systemName:), so the stored
        // value has to stay an SF Symbol name rather than a Lucide icon name.
        XCTAssertTrue(
            html.contains("speaker.wave.2.bubble.fill"),
            "Announcer icon options must store SF Symbol names shared with the native sheet"
        )
        XCTAssertTrue(
            html.contains("announcerSymbolLucide(config.symbol)"),
            "Announcer cards must map the stored SF Symbol to a Lucide icon for display"
        )
    }

    func testAnnouncerWebShowsLiveStateInsteadOfEditableSessionFields() throws {
        let adminHTML = try XCTUnwrap(
            Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "admin")
        )
        let announcerJS = try XCTUnwrap(
            Bundle.main.url(forResource: "announcer", withExtension: "js", subdirectory: "admin/js/views")
        )
        let html = try String(contentsOf: adminHTML, encoding: .utf8) + String(contentsOf: announcerJS, encoding: .utf8)

        // Row parity with the native "Current State" panel.
        for label in ["Listening", "Monitored feeds", "Next announcement", "Manual hold", "Recovery"] {
            XCTAssertTrue(html.contains("'\(label)'"), "Announcer live state is missing the \(label) row")
        }
        XCTAssertTrue(html.contains("announcerData.liveState"), "Announcer view must read the live state payload")
        XCTAssertTrue(html.contains(#"id="announcerLiveState""#), "Announcer view is missing the live state panel")

        // guildID / voiceChannelID / watchedTextChannelID / textChannelSourceEnabled are
        // rewritten by activateAnnouncerConfig on every connect, so the web must not
        // offer them as editable settings again.
        XCTAssertFalse(html.contains("openAnnouncerGlobalSettings"), "The Default Announcer editor edited session state and was removed")
        for staleField in [#"id="agGuild""#, #"id="agVoice""#, #"id="agText""#, #"id="agTextEnabled""#] {
            XCTAssertFalse(html.contains(staleField), "Announcer view must not edit live session state (\(staleField))")
        }

        XCTAssertFalse(
            html.contains(#"id="announcerAutoConnect""#),
            "The auto-connect card was removed from the Announcer view"
        )

        // Disconnecting must go through the endpoint that also arms the manual
        // hold, otherwise auto-join or recovery pulls the bot straight back in.
        XCTAssertTrue(html.contains("/api/announcer/disconnect"), "Announcer view must offer a disconnect action")
        XCTAssertTrue(html.contains(#"id="announcerDisconnect""#), "Announcer live state is missing the disconnect button")
        XCTAssertTrue(
            html.contains("state.isConnected ? '<button id=\"announcerDisconnect\""),
            "Disconnect must only be offered while the announcer is connected"
        )
    }

    func testAdminWebUIHasNoStaleLegacyViewReferences() throws {
        let adminHTML = try XCTUnwrap(
            Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "admin")
        )
        let html = try String(contentsOf: adminHTML, encoding: .utf8)

        XCTAssertFalse(html.contains("logs.classList"), "Use activityView/logsPanels instead of the removed logs view variable")
        XCTAssertFalse(html.contains("actions.classList"), "Use automationsView instead of the removed actions view variable")
    }

    /// The public sign-in page hides an unconfigured Discord button and
    /// says sign-in isn't available, without describing how the instance is
    /// set up to whoever finds the URL.
    func testAuthScreenHandlesMissingDiscordOAuthWithoutSetupDetails() throws {
        let adminHTML = try XCTUnwrap(
            Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "admin")
        )
        let html = try String(contentsOf: adminHTML, encoding: .utf8)

        XCTAssertTrue(html.contains(#"id="discordAuthButton""#))
        let authJS = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "auth", withExtension: "js", subdirectory: "admin/js/views")), encoding: .utf8)
        XCTAssertTrue(authJS.contains("discordButton.classList.toggle('hidden', !discord)"))
        XCTAssertTrue(authJS.contains("Sign-in isn’t available from here."))
        XCTAssertFalse((html + authJS).contains("Discord sign-in is not configured yet."), "Don't tell visitors how the instance is configured")
        XCTAssertFalse((html + authJS).contains("OAuth client ID and secret"), "Don't tell visitors how the instance is configured")
    }

    func testAutomationValidationRejectsIncompleteAndIncompatibleSteps() {
        let emptySend = Automations.Rule(
            id: "r1", name: "Empty send", enabled: true, category: .automation,
            trigger: .init(kind: .messageCreated), filterLogic: .all, filters: [],
            steps: [.init(id: "s1", kind: .sendMessage, sendTarget: .replyToTrigger, content: "   ")]
        )
        XCTAssertThrowsError(try emptySend.validate(), "Empty sendMessage step must fail validation")

        let replyOnVoice = Automations.Rule(
            id: "r2", name: "Reply on voice", enabled: true, category: .automation,
            trigger: .init(kind: .userJoinedVoice), filterLogic: .all, filters: [],
            steps: [.init(id: "s1", kind: .sendMessage, sendTarget: .replyToTrigger, content: "Welcome!")]
        )
        XCTAssertThrowsError(try replyOnVoice.validate(), "replyToTrigger must be rejected for voice triggers")

        let modifyMsgOnVoice = Automations.Rule(
            id: "r3", name: "Delete on voice", enabled: true, category: .moderation,
            trigger: .init(kind: .userJoinedVoice), filterLogic: .all, filters: [],
            steps: [.init(id: "s1", kind: .modifyMessage, messageOp: .delete)]
        )
        XCTAssertThrowsError(try modifyMsgOnVoice.validate(), "modifyMessage must be rejected for voice triggers")

        let missingChannel = Automations.Rule(
            id: "r4", name: "Missing channel", enabled: false, category: .automation,
            trigger: .init(kind: .userJoinedVoice), filterLogic: .all, filters: [],
            steps: [.init(id: "s1", kind: .sendMessage, sendTarget: .specificChannel, channelId: "", content: "Hi")]
        )
        XCTAssertThrowsError(try missingChannel.validate(), "specificChannel without channelId must fail validation")

        let validVoice = Automations.Rule(
            id: "r5", name: "Voice greet", enabled: true, category: .automation,
            trigger: .init(kind: .userJoinedVoice), filterLogic: .all, filters: [],
            steps: [.init(id: "s1", kind: .sendMessage, sendTarget: .sameChannel, content: "Welcome {username}!")]
        )
        XCTAssertNoThrow(try validVoice.validate(), "Valid voice rule with sameChannel and text must pass")

        let aiOnlySend = Automations.Rule(
            id: "r6", name: "AI reply", enabled: true, category: .automation,
            trigger: .init(kind: .messageCreated), filterLogic: .all, filters: [],
            steps: [.init(id: "s1", kind: .sendMessage, sendTarget: .replyToTrigger, content: "", aiPrompt: "Answer politely")]
        )
        XCTAssertNoThrow(try aiOnlySend.validate(), "AI-generated sendMessage step without static content must remain valid")

        let embedOnlySend = Automations.Rule(
            id: "r7", name: "Embed announce", enabled: true, category: .automation,
            trigger: .init(kind: .userJoinedVoice), filterLogic: .all, filters: [],
            steps: [.init(id: "s1", kind: .sendMessage, sendTarget: .sameChannel, content: "", embed: .init(title: "Joined", description: "Someone joined voice"))]
        )
        XCTAssertNoThrow(try embedOnlySend.validate(), "Embed-only sendMessage step must remain valid")

        // Persisted legacy rules decode cleanly without being silently discarded on load.
        let legacyJSON = """
        {"id":"legacy-1","name":"Old Voice Rule","enabled":true,"category":"automation","trigger":{"kind":"userJoinedVoice"},"filterLogic":"all","filters":[],"steps":[{"id":"s1","kind":"sendMessage","sendTarget":"replyToTrigger","content":"Hi"}]}
        """.data(using: .utf8)!
        XCTAssertNoThrow(try JSONDecoder().decode(Automations.Rule.self, from: legacyJSON),
                         "Legacy persisted rules must still decode cleanly")
    }

    func testWebUIProductionPackagingAndModularResources() throws {
        let adminHTML = try XCTUnwrap(
            Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "admin")
        )
        let html = try String(contentsOf: adminHTML, encoding: .utf8)

        // Verify every extracted stylesheet and script referenced by index.html is packaged in Bundle.main.
        let expectedCSS = ["base", "design-system", "components", "refinements", "expressions"]
        for name in expectedCSS {
            XCTAssertTrue(html.contains(#"href="/css/\#(name).css""#), "index.html must link /css/\(name).css")
            XCTAssertNotNil(
                Bundle.main.url(forResource: name, withExtension: "css", subdirectory: "admin/css"),
                "Bundled admin/css/\(name).css is missing from SwiftBot.app resources"
            )
        }

        let expectedJS = [
            ("state", "admin/js", "/js/state.js"),
            ("api", "admin/js", "/js/api.js"),
            ("lifecycle", "admin/js", "/js/lifecycle.js"),
            ("utils", "admin/js", "/js/utils.js"),
            ("status", "admin/js", "/js/status.js"),
            ("dialogs", "admin/js/components", "/js/components/dialogs.js"),
            ("feature-icons", "admin/js/components", "/js/components/feature-icons.js"),
            ("palette", "admin/js/components", "/js/components/palette.js"),
            ("discord-picker", "admin/js/components", "/js/components/discord-picker.js"),
            ("automations-hub", "admin/js/views", "/js/views/automations-hub.js"),
            ("analytics", "admin/js/views", "/js/views/analytics.js"),
            ("rewind", "admin/js/views", "/js/views/rewind.js"),
            ("activity", "admin/js/views", "/js/views/activity.js"),
            ("expressions", "admin/js/views", "/js/views/expressions.js"),
            ("swiftmesh", "admin/js/views", "/js/views/swiftmesh.js"),
            ("preferences", "admin/js/views", "/js/views/preferences.js"),
            ("sweep", "admin/js/views", "/js/views/sweep.js"),
            ("announcer", "admin/js/views", "/js/views/announcer.js"),
            ("patchy", "admin/js/views", "/js/views/patchy.js"),
            ("wikibridge", "admin/js/views", "/js/views/wikibridge.js"),
            ("recordings", "admin/js/views", "/js/views/recordings.js"),
            ("gametracker", "admin/js/views", "/js/views/gametracker.js"),
            ("commands", "admin/js/views", "/js/views/commands.js"),
            ("settings", "admin/js/views", "/js/views/settings.js"),
            ("overview", "admin/js/views", "/js/views/overview.js"),
            ("auth", "admin/js/views", "/js/views/auth.js"),
            ("member", "admin/js/views", "/js/views/member.js"),
            ("welcome", "admin/js/views", "/js/views/welcome.js")
        ]
        // The inspector is imported on demand, outside the cold Overview budget.
        XCTAssertNotNil(Bundle.main.url(forResource: "activity-history", withExtension: "js", subdirectory: "admin/js/components"))
        let linkedScripts = html.matches(of: /<script\s+src="(\/js\/[^"]+\.js)"/).map { String($0.1) }
        XCTAssertEqual(linkedScripts.sorted(), expectedJS.map { $0.2 }.sorted(),
                       "Every linked WebUI script needs exactly one bundled resource check")
        for (name, subdir, ref) in expectedJS {
            XCTAssertTrue(html.contains(#"src="\#(ref)""#), "index.html must load \(ref)")
            XCTAssertNotNil(
                Bundle.main.url(forResource: name, withExtension: "js", subdirectory: subdir),
                "Bundled \(subdir)/\(name).js is missing from SwiftBot.app resources"
            )
        }
    }

    func testWebUIRegressionGuardsAndNavigationStructure() throws {
        let adminHTML = try XCTUnwrap(
            Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "admin")
        )
        let html = try String(contentsOf: adminHTML, encoding: .utf8)
        let utilsJS = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "utils", withExtension: "js", subdirectory: "admin/js")), encoding: .utf8)
        let statusJS = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "status", withExtension: "js", subdirectory: "admin/js")), encoding: .utf8)
        let activityJS = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "activity", withExtension: "js", subdirectory: "admin/js/views")), encoding: .utf8)
        let pickerJS = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "discord-picker", withExtension: "js", subdirectory: "admin/js/components")), encoding: .utf8)
        let standbyHTML = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "standby", withExtension: "html", subdirectory: "admin")), encoding: .utf8)

        // Prevent #modalBody listener leak from Music Link Watcher.
        let commandsJS = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "commands", withExtension: "js", subdirectory: "admin/js/views")), encoding: .utf8)
        XCTAssertFalse((html + commandsJS).contains("getElementById('musicWatchChannels').parentElement.addEventListener"),
                       "Music Link Watcher must not attach persistent listeners to shared #modalBody")

        // Defensive recording playback URL & passkey JSON error handling.
        XCTAssertTrue(utilsJS.contains("if (!base) return ''"), "mediaMP4URL must guard empty streamURL")
        let authJS = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "auth", withExtension: "js", subdirectory: "admin/js/views")), encoding: .utf8)
        XCTAssertTrue(authJS.contains("Passkeys aren’t available on this server."), "passkeyRequest must handle non-JSON 404 responses cleanly")

        // Unified status model, Overview Hide details toggle, save feedback, pagination, Activity disambiguation, and scope pills.
        XCTAssertTrue(statusJS.contains("OPERATIONAL_STATUS"), "Unified operational status taxonomy must be defined in js/status.js")
        let overviewJS = try String(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "overview", withExtension: "js", subdirectory: "admin/js/views")), encoding: .utf8)
        XCTAssertTrue(overviewJS.contains("Hide details"), "Overview diagnostics must flip Show details to Hide details")
        XCTAssertTrue(html.contains("id=\"saveStatusPill\""), "Quiet save-status pill must exist")
        XCTAssertTrue(pickerJS.contains("data-ac-load-more"), "Large channel picker must support loading beyond 50 results")
        XCTAssertTrue(html.contains("Clear log"), "Activity destructive wipe must be clearly labeled Clear log")
        XCTAssertTrue(activityJS.contains("Reset filters"), "Activity filter reset must be clearly labeled Reset filters in js/views/activity.js")
        XCTAssertTrue(html.contains("class=\"scope-pill\""), "Administrative scope pills must be present")
        XCTAssertTrue(html.contains("id=\"connectionLostBanner\""), "Connection lost banner must be present")

        // Standby Primary URL hardening (no credentials, no query tokens, no fragments).
        XCTAssertTrue(standbyHTML.contains("!parsed.username && !parsed.password && !parsed.search && !parsed.hash"), "Standby Primary URL must reject credentials, query tokens, and fragments")

        // Workspace duplicates (e.g. standby 2.html) must be stripped from the built app bundle.
        XCTAssertNil(
            Bundle.main.url(forResource: "standby 2", withExtension: "html", subdirectory: "admin"),
            "Workspace duplicate standby 2.html must not be bundled in SwiftBot.app"
        )

        // Refined 5-group sidebar & Automations hub tabs.
        for heading in ["Monitor", "Discord", "Services", "Media", "System"] {
            XCTAssertTrue(html.contains("<div class=\"nav-heading\">\(heading)</div>"), "Missing sidebar group \(heading)")
        }
        XCTAssertTrue(html.contains("id=\"automationsHubTabs\""), "Automations hub tabs must be present")
        XCTAssertFalse(html.contains("data-lucide=\"arrow-up-right\"></i>\n            </button>"), "Preferences must not use external-link arrow icon")
    }

    func testAdminWebServerServesModularAssetsAndRejectsTraversal() async throws {
        let server = AdminWebServer()

        let allowedPaths: [(String, String)] = [
            ("/assets/Highlighter-Default.png", "image/png"),
            ("/assets/Highlighter-Dark.png", "image/png"),
            ("/assets/SwiftMiner-Default.png", "image/png"),
            ("/assets/SwiftMiner-Dark.png", "image/png"),
            ("/assets/EmojiGGLogo.svg", "image/svg+xml"),
            ("/assets/MyInstantsLogo.png", "image/png"),
            ("/css/base.css", "text/css; charset=utf-8"),
            ("/css/design-system.css", "text/css; charset=utf-8"),
            ("/css/components.css", "text/css; charset=utf-8"),
            ("/css/refinements.css", "text/css; charset=utf-8"),
            ("/css/expressions.css", "text/css; charset=utf-8"),
            ("/js/state.js", "application/javascript; charset=utf-8"),
            ("/js/api.js", "application/javascript; charset=utf-8"),
            ("/js/lifecycle.js", "application/javascript; charset=utf-8"),
            ("/js/utils.js", "application/javascript; charset=utf-8"),
            ("/js/status.js", "application/javascript; charset=utf-8"),
            ("/js/components/dialogs.js", "application/javascript; charset=utf-8"),
            ("/js/components/activity-history.js", "application/javascript; charset=utf-8"),
            ("/js/components/feature-icons.js", "application/javascript; charset=utf-8"),
            ("/js/components/palette.js", "application/javascript; charset=utf-8"),
            ("/js/views/automations-hub.js", "application/javascript; charset=utf-8"),
            ("/js/views/analytics.js", "application/javascript; charset=utf-8"),
            ("/js/views/rewind.js", "application/javascript; charset=utf-8"),
            ("/js/views/activity.js", "application/javascript; charset=utf-8"),
            ("/js/views/expressions.js", "application/javascript; charset=utf-8"),
            ("/js/views/swiftmesh.js", "application/javascript; charset=utf-8"),
            ("/js/views/preferences.js", "application/javascript; charset=utf-8")
        ]
        for (path, expectedMIME) in allowedPaths {
            let raw = Data("GET \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8)
            let response = await server.testProcessRequest(raw)
            let text = String(decoding: response, as: UTF8.self)
            let parts = text.components(separatedBy: "\r\n\r\n")
            let headerBlock = parts.first ?? ""
            let body = parts.dropFirst().joined(separator: "\r\n\r\n")
            XCTAssertTrue(headerBlock.hasPrefix("HTTP/1.1 200 OK"), "Expected 200 OK for \(path), got: \(headerBlock.prefix(80))")
            XCTAssertTrue(headerBlock.contains("Content-Type: \(expectedMIME)"), "Expected \(expectedMIME) for \(path)")
            XCTAssertTrue(headerBlock.contains("Cache-Control: no-cache"), "Expected Cache-Control: no-cache for \(path)")
            XCTAssertFalse(body.isEmpty, "Expected non-empty body for \(path)")
        }

        let blockedPaths = [
            "/components",
            "/css/../standby.html",
            "/css/standby%202.html",
            "/js/%2e%2e/index.html",
            "/standby%202.html",
            "/js/views/nonexistent.js"
        ]
        for path in blockedPaths {
            let raw = Data("GET \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8)
            let response = await server.testProcessRequest(raw)
            let headerBlock = String(decoding: response, as: UTF8.self).components(separatedBy: "\r\n\r\n").first ?? ""
            XCTAssertTrue(headerBlock.hasPrefix("HTTP/1.1 404 Not Found"), "Expected 404 Not Found for blocked path \(path), got: \(headerBlock.prefix(80))")
        }
    }
}
