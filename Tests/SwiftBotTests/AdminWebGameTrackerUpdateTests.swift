import XCTest
@testable import SwiftBot

final class AdminWebGameTrackerUpdateTests: XCTestCase {
    private func player(
        game: String = GameID.theFinals.rawValue,
        provider: String = GameProviderID.finalsID.rawValue,
        playerID: String = "name#1234",
        channel: String = "123"
    ) -> AdminWebGameTrackerUpdate.PlayerInput {
        .init(
            id: nil, game: game, provider: provider, playerID: playerID, displayName: "",
            destinationChannelID: channel, isEnabled: true, discordUserID: ""
        )
    }

    func testSessionRequiresOneMatchingEnabledGameProfile() {
        var settings = GameTrackingSettings()
        let profile = GameTrackedPlayer(playerID: "one", destinationChannelID: "first", discordUserID: "member")
        var other = GameTrackedPlayer(playerID: "two", destinationChannelID: "second", discordUserID: "member")
        settings.players = [profile]
        XCTAssertNil(settings.sessionPlayer(userID: "member", gameName: "Other game"))
        XCTAssertNil(settings.sessionPlayer(userID: "other", gameName: "THE FINALS"))
        XCTAssertEqual(settings.sessionPlayer(userID: "member", gameName: "  The Finals ")?.destinationChannelID, "first")
        for order in [[profile, other], [other, profile]] {
            settings.players = order
            XCTAssertNil(settings.sessionPlayer(userID: "member", gameName: "THE FINALS"))
        }
        other.isEnabled = false
        settings.players = [other, profile]
        XCTAssertEqual(settings.sessionPlayer(userID: "member", gameName: "THE FINALS"), profile)
    }

    func testRankPollingKeepsReadyProfilesDespiteOtherWarnings() {
        var settings = GameTrackingSettings()
        settings.dailyCheckEnabled = true
        settings.sessionTrackingEnabled = true
        let ready = GameTrackedPlayer(playerID: "one", destinationChannelID: "first")
        settings.players = [GameTrackedPlayer(), ready]
        var connections = GameProviderConnections()
        XCTAssertFalse(settings.canPollRanks(connections: connections))
        connections.setToken("fixture", for: .finalsID)
        XCTAssertNotNil(settings.configurationIssue(connections: connections))
        XCTAssertTrue(settings.isReady(connections: connections))
        XCTAssertNil(settings.rankPollingIssue(connections: connections))
        XCTAssertEqual(settings.rankTargets(connections: connections), [ready])
    }

    func testStyleScopeValidationAndMigration() throws {
        let legacy = Data(#"{"announcementStyle":{"layout":"minimal","mentionPlayer":true}}"#.utf8)
        var tracking = try JSONDecoder().decode(GameTrackingSettings.self, from: legacy)
        let key = GameTrackingSettings.styleKey(game: .theFinals, provider: .finalsID)
        XCTAssertEqual(tracking.style(game: .theFinals, provider: .finalsID).layout, .minimal)
        var style = GameAnnouncementStyle()
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .updateStyle, style: style, styleGame: .theFinals).validate())
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .updateStyle, resetStyle: true).validate())
        XCTAssertNoThrow(try AdminWebGameTrackerUpdate(action: .updateStyle, styleGame: .theFinals, styleProvider: .finalsID, resetStyle: true).validate())
        XCTAssertNoThrow(try AdminWebGameTrackerUpdate(action: .updateStyle, style: style, styleGame: .theFinals, styleProvider: .finalsID).validate())
        tracking.postStyles[key] = style
        tracking.normalize()
        var loaded = try JSONDecoder().decode(GameTrackingSettings.self, from: JSONEncoder().encode(tracking))
        XCTAssertEqual(loaded.style(game: .theFinals, provider: .finalsID), style)
        loaded.postStyles[key] = nil
        XCTAssertTrue(loaded.style(game: .theFinals, provider: .finalsID).mentionPlayer)
        style.sharedStats.insert(.accuracy)
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .updateStyle, style: style, styleGame: .theFinals, styleProvider: .finalsID).validate())
    }

    func testRankEmojiInstallationRequiresServerID() {
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .installRankEmojis).validate())
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .installRankEmojis, emojiGuildID: "../server").validate())
        XCTAssertNoThrow(try AdminWebGameTrackerUpdate(action: .installRankEmojis, emojiGuildID: "123456789012345678").validate())
    }

    func testValidPlayerPasses() {
        let update = AdminWebGameTrackerUpdate(action: .upsertPlayer, player: player())
        XCTAssertNoThrow(try update.validate())
    }

    func testPlayerNeedsIDChannelAndKnownProvider() {
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .upsertPlayer, player: player(playerID: "  ")).validate())
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .upsertPlayer, player: player(channel: "")).validate())
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .upsertPlayer, player: player(provider: "nope")).validate())
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .upsertPlayer, player: nil).validate())
    }

    func testPlayerActionsNeedAValidUUID() {
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .deletePlayer, playerID: "not-a-uuid").validate())
        XCTAssertNoThrow(try AdminWebGameTrackerUpdate(action: .setPlayerEnabled, playerID: UUID().uuidString, enabled: false).validate())
    }

    func testCheckHourMustBeAnHourOfTheDay() {
        XCTAssertNoThrow(try AdminWebGameTrackerUpdate(action: .updateSettings, checkHour: 23).validate())
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .updateSettings, checkHour: 24).validate())
    }
    func testDeliveryResolutionRequiresKnownActionAndNonce() throws {
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .resolveRankDelivery).validate())
        XCTAssertThrowsError(try AdminWebGameTrackerUpdate(action: .resolveRankDelivery, deliveryNonce: "pending", deliveryResolution: "guess").validate())
        XCTAssertNoThrow(try AdminWebGameTrackerUpdate(action: .resolveRankDelivery, deliveryNonce: "pending", deliveryResolution: "delivered").validate())
    }

}
