import Foundation

// Provider-neutral Game Tracker model layer. Anything specific to one provider
// (finals.id today) lives in that provider's own file; this file must stay free
// of provider-specific types so a second provider is additive.

enum GameID: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case theFinals

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .theFinals: return "THE FINALS"
        }
    }

    var symbolName: String {
        switch self {
        case .theFinals: return "scope"
        }
    }

    /// Unit label for this game's ranked score. Game-specific rather than
    /// provider-specific — THE FINALS reports SR, other titles use RR/MMR — so
    /// announcement copy stays correct when a second game is added.
    var scoreUnit: String {
        switch self {
        case .theFinals: return "SR"
        }
    }
}

enum GameProviderID: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case finalsID

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .finalsID: return "finals.id"
        }
    }

    var supportedGames: Set<GameID> {
        GameProviderCatalog.descriptor(for: self)?.supportedGames ?? []
    }
}

enum GameTrackingCapability: String, Codable, CaseIterable, Hashable, Sendable {
    case rankedScore
    case rankTier
    case latestSession
    case matchHistory
}

/// How a provider expects its credential to be presented. Kept on the provider
/// descriptor rather than in user settings because it is a property of the API,
/// not a choice the operator makes. Adding a case is additive — existing stored
/// connections keep decoding unchanged.
enum GameProviderAuth: Hashable, Sendable {
    /// `Authorization: Bearer <token>` — finals.id.
    case bearer
    /// A custom request header, e.g. tracker.gg's `TRN-Api-Key`.
    case header(name: String)
    /// A query-string parameter, e.g. Steam's `key=`.
    case query(name: String)

    /// Label for the credential field in Integrations.
    var credentialLabel: String {
        switch self {
        case .bearer: return "API Token"
        case .header: return "API Key"
        case .query: return "API Key"
        }
    }

    var summary: String {
        switch self {
        case .bearer: return "Sent as an Authorization: Bearer header."
        case .header(let name): return "Sent as the \(name) request header."
        case .query(let name): return "Sent as the \(name) query parameter."
        }
    }
}

struct GameProviderDescriptor: Hashable, Sendable {
    let id: GameProviderID
    let supportedGames: Set<GameID>
    let capabilities: Set<GameTrackingCapability>
    let auth: GameProviderAuth
    let defaultBaseURL: String
    /// Metrics this provider can report. Drives which options a profile is
    /// offered, so the UI never presents a statistic the API cannot supply.
    var supportedMetrics: Set<GameMetricID> = [.rankedScore]
    /// Probe for a credential check before the first profile has been added.
    var credentialProbeID = "swiftbot"
    var playerIDHint = "Player ID"
    var supportsTeamCredential = false
    /// These tools belong to a specific game even if one provider serves several.
    var clubGame: GameID?
    var badgeGame: GameID?
    /// SF Symbol used wherever this provider is listed. Descriptor-supplied so
    /// Integrations never switches on a provider id to pick an icon.
    var symbolName: String = "point.3.connected.trianglepath.dotted"
    var logoAsset: String?
    /// The provider's documented rank endpoint, used when the operator hasn't
    /// set one. Empty for providers without a published contract.
    var defaultRankEndpointTemplate: String = ""
    /// Templates from before the provider's API shipped. A stored value that
    /// matches one of these is a guess, so the documented default replaces it.
    var legacyRankEndpointTemplates: Set<String> = []

    /// Only providers that can report a ranked score need an endpoint template.
    /// A presence-only game such as Call of Duty has no rank API to point at.
    var requiresRankEndpointTemplate: Bool {
        capabilities.contains(.rankedScore)
    }

    var supportedGamesText: String {
        supportedGames
            .map(\.displayName)
            .sorted()
            .formatted(.list(type: .and))
    }

    /// One-line row subtitle, e.g. "THE FINALS player data".
    var tagline: String {
        "\(supportedGamesText) player data"
    }

    /// Sentence explaining what connecting this provider unlocks. Assembled
    /// from the declared capabilities so a new provider reads correctly with
    /// no copy to write.
    var capabilitySummary: String {
        var parts: [String] = []
        if capabilities.contains(.rankedScore) { parts.append("ranked score") }
        if capabilities.contains(.rankTier) { parts.append("tier") }
        if capabilities.contains(.latestSession) { parts.append("sessions") }
        if capabilities.contains(.matchHistory) { parts.append("match history") }
        let capabilityText = parts.isEmpty ? "profile" : parts.formatted(.list(type: .and))
        return "Provides \(capabilityText) for \(supportedGamesText) profiles in Game Tracker."
    }
}

/// Single source of truth for what each provider can do. The provider clients
/// and every readiness/UI surface read from here so adding a provider is one
/// entry rather than a scattered set of switches.
enum GameProviderCatalog {
    static let descriptors: [GameProviderID: GameProviderDescriptor] = [
        .finalsID: GameProviderDescriptor(
            id: .finalsID,
            supportedGames: [.theFinals],
            capabilities: [.rankedScore, .rankTier, .latestSession, .matchHistory],
            auth: .bearer,
            defaultBaseURL: "https://api.finals.id",
            supportedMetrics: [
                .rankedScore, .rankTier, .leaderboardPosition, .kills, .deaths, .assists,
                .killDeathRatio, .damage, .matchesPlayed, .wins, .winRate
            ],
            credentialProbeID: "swiftbot#0000",
            playerIDHint: "name#1234",
            supportsTeamCredential: true,
            clubGame: .theFinals,
            badgeGame: .theFinals,
            symbolName: "scope",
            logoAsset: "FinalsIDLogo",
            // https://api.finals.id/v1/openapi.json — the profile card carries
            // the current-season standing under `ranked`.
            defaultRankEndpointTemplate: "/v1/profiles/{playerID}",
            legacyRankEndpointTemplates: ["/v1/players/{playerID}/rank"]
        )
    ]

    static func descriptor(for id: GameProviderID) -> GameProviderDescriptor? {
        descriptors[id]
    }

    static func supports(_ capability: GameTrackingCapability, provider: GameProviderID) -> Bool {
        descriptors[provider]?.capabilities.contains(capability) ?? false
    }
}

/// Resolved, ready-to-use connection handed to a provider client at request time.
struct GameProviderConnection: Hashable, Sendable {
    let baseURL: String
    let token: String
    let auth: GameProviderAuth
    let rankEndpointTemplate: String

    /// Applies the provider's credential to a request in whichever way that
    /// provider expects, so client code never re-implements auth per provider.
    func authorize(_ request: inout URLRequest) {
        switch auth {
        case .bearer:
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        case .header(let name):
            request.setValue(token, forHTTPHeaderField: name)
        case .query(let name):
            guard let url = request.url,
                  var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
            var items = components.queryItems ?? []
            items.append(URLQueryItem(name: name, value: token))
            components.queryItems = items
            request.url = components.url ?? url
        }
    }
}

/// Why a provider connection is not usable yet. Typed rather than stringly so
/// Integrations can tell "not configured" apart from "configured but
/// incomplete" and present each without dressing the first up as an error.
enum GameProviderConfigurationIssue: Hashable, Sendable {
    case invalidBaseURL
    case missingCredential
    case missingRankEndpointContract

    /// Standalone sentence for the provider's own configuration sheet, where
    /// naming the provider again would be redundant.
    func message(for descriptor: GameProviderDescriptor) -> String {
        switch self {
        case .invalidBaseURL:
            return "The API base URL is invalid."
        case .missingCredential:
            return "\(descriptor.auth.credentialLabel) is required."
        case .missingRankEndpointContract:
            return "The rank endpoint contract has not been configured yet."
        }
    }

    /// Provider-prefixed phrasing used by logs and Game Tracker status text.
    func prefixedMessage(for descriptor: GameProviderDescriptor) -> String {
        let body: String
        switch self {
        case .invalidBaseURL:
            body = "API base URL is invalid."
        case .missingCredential:
            body = "\(descriptor.auth.credentialLabel) is required."
        case .missingRankEndpointContract:
            body = "the rank endpoint contract has not been configured yet."
        }
        return "\(descriptor.id.displayName): \(body)"
    }
}

/// Operator-supplied connection details for one provider. Stored per provider so
/// adding a provider is a new dictionary entry rather than a new settings field.
struct GameProviderConnectionSettings: Codable, Hashable, Sendable {
    var baseURL: String = ""
    /// Kept in the macOS Keychain by `ConfigStore`; never written to settings.json.
    var token: String = ""
    /// `{playerID}` is replaced with a percent-encoded player identifier at
    /// request time. Unused by providers that do not advertise `.rankedScore`.
    var rankEndpointTemplate: String = ""
    /// When the credential was last set or removed. Not secret, so it travels
    /// in settings.json: a SwiftMesh Standby compares it with what it last
    /// pulled to know when to fetch the credential again.
    var credentialUpdatedAt: Date?
    /// A second, scoped key (finals.id Team/Organization). It reads what
    /// members of that scope consented to share, which the personal key can't;
    /// the personal key still reads the owner's account and club. Keychain
    /// only, like `token`. Optional so older settings files decode unchanged.
    var teamToken: String?
    var teamCredentialUpdatedAt: Date?

    func resolvedBaseURL(for descriptor: GameProviderDescriptor) -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? descriptor.defaultBaseURL : trimmed
    }

    /// The operator's template, or the provider's documented one when it's
    /// blank or still the pre-release guess.
    func resolvedRankEndpointTemplate(for descriptor: GameProviderDescriptor) -> String {
        let trimmed = rankEndpointTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || descriptor.legacyRankEndpointTemplates.contains(trimmed) {
            return descriptor.defaultRankEndpointTemplate
        }
        return trimmed
    }

    /// The personal key's connection, or the team key's when only that is set.
    func connection(for descriptor: GameProviderDescriptor) -> GameProviderConnection {
        GameProviderConnection(
            baseURL: resolvedBaseURL(for: descriptor),
            token: hasPersonalCredential ? token : trimmedTeamToken,
            auth: descriptor.auth,
            rankEndpointTemplate: resolvedRankEndpointTemplate(for: descriptor)
        )
    }

    /// The team key's connection, when one is set.
    func teamConnection(for descriptor: GameProviderDescriptor) -> GameProviderConnection? {
        guard hasTeamCredential else { return nil }
        return GameProviderConnection(
            baseURL: resolvedBaseURL(for: descriptor),
            token: trimmedTeamToken,
            auth: descriptor.auth,
            rankEndpointTemplate: resolvedRankEndpointTemplate(for: descriptor)
        )
    }

    /// Every usable connection, team key first: it can read members' full
    /// profiles, and a refusal there falls through to the personal key.
    func connections(for descriptor: GameProviderDescriptor) -> [GameProviderConnection] {
        var result: [GameProviderConnection] = []
        if let team = teamConnection(for: descriptor) { result.append(team) }
        if hasPersonalCredential { result.append(connection(for: descriptor)) }
        return result
    }

    var hasPersonalCredential: Bool {
        !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var trimmedTeamToken: String {
        (teamToken ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasTeamCredential: Bool { !trimmedTeamToken.isEmpty }

    var teamCredentialHint: String? {
        let trimmed = trimmedTeamToken
        guard trimmed.count >= 12 else { return nil }
        return String(trimmed.suffix(4))
    }

    /// `true` once the operator has supplied either credential. Being
    /// credentialled is not the same as being usable — see `issue(for:)`.
    var hasCredential: Bool {
        hasPersonalCredential || hasTeamCredential
    }

    /// The last four characters, so the WebUI can say which key is in use
    /// without ever sending it. Nil for a credential too short to hint at.
    var credentialHint: String? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12 else { return nil }
        return String(trimmed.suffix(4))
    }

    /// `nil` when this connection is usable for the given provider. Typed so
    /// callers can distinguish "never set up" from "set up but incomplete"
    /// without parsing a message.
    func issue(for descriptor: GameProviderDescriptor) -> GameProviderConfigurationIssue? {
        let resolved = resolvedBaseURL(for: descriptor)
        guard let url = URL(string: resolved),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host != nil else {
            return .invalidBaseURL
        }
        guard hasCredential else { return .missingCredential }
        if descriptor.requiresRankEndpointTemplate,
           !resolvedRankEndpointTemplate(for: descriptor).contains("{playerID}") {
            return .missingRankEndpointContract
        }
        return nil
    }

    /// Provider-prefixed message for logs and cross-cutting status text.
    func configurationIssue(for descriptor: GameProviderDescriptor) -> String? {
        issue(for: descriptor)?.prefixedMessage(for: descriptor)
    }

    mutating func normalize() {
        baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let team = trimmedTeamToken
        teamToken = team.isEmpty ? nil : team
        rankEndpointTemplate = rankEndpointTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// What happened to a credential entered in the WebUI.
enum GameProviderCredentialResult: String, Sendable {
    case storageUnavailable
    case saved
    /// The provider answered 401: the key is wrong or revoked.
    case rejected
    /// No usable answer (offline, rate limited, 5xx). Nothing was saved.
    case unreachable
    /// The base URL or endpoint contract is broken; fix it in the Mac app.
    case misconfigured
    case invalid
    case unsupported
}

/// Provider connections keyed by provider id. Backed by raw-value string keys so
/// the on-disk shape stays a plain JSON object and unknown providers written by a
/// newer build round-trip instead of being dropped.
struct GameProviderConnections: Codable, Hashable, Sendable {
    private var storage: [String: GameProviderConnectionSettings]

    init(_ storage: [String: GameProviderConnectionSettings] = [:]) {
        self.storage = storage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        storage = (try? container.decode([String: GameProviderConnectionSettings].self)) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storage)
    }

    subscript(id: GameProviderID) -> GameProviderConnectionSettings {
        get { storage[id.rawValue] ?? GameProviderConnectionSettings() }
        set { storage[id.rawValue] = newValue }
    }

    var configuredProviderIDs: [GameProviderID] {
        storage.keys.compactMap(GameProviderID.init(rawValue:)).sorted { $0.rawValue < $1.rawValue }
    }

    mutating func normalize() {
        for key in storage.keys {
            storage[key]?.normalize()
        }
    }

    /// Blanks every credential before the settings file is written to disk.
    mutating func clearTokens() {
        for key in storage.keys {
            storage[key]?.token = ""
            storage[key]?.teamToken = nil
        }
    }

    func token(for id: GameProviderID) -> String { self[id].token }

    func teamToken(for id: GameProviderID) -> String { self[id].teamToken ?? "" }

    mutating func setTeamToken(_ token: String, for id: GameProviderID) {
        var entry = self[id]
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.teamToken = trimmed.isEmpty ? nil : trimmed
        self[id] = entry
    }

    mutating func setToken(_ token: String, for id: GameProviderID) {
        var entry = self[id]
        entry.token = token
        self[id] = entry
    }
}

protocol GameRankProvider: Sendable {
    var descriptor: GameProviderDescriptor { get }

    func fetchRankSnapshot(
        for target: GameTrackedPlayer,
        connection: GameProviderConnection
    ) async throws -> GameRankSnapshot
}

struct GameTrackedPlayer: Codable, Hashable, Identifiable, Sendable {
    var id: UUID = UUID()
    var game: GameID = .theFinals
    var provider: GameProviderID = .finalsID
    var playerID: String = ""
    var displayName: String = ""
    var destinationChannelID: String = ""
    var isEnabled: Bool = true
    /// Discord user whose rich presence marks this profile's play sessions.
    /// Optional: a profile can still be polled on a schedule without it.
    var discordUserID: String = ""

    // The game/provider style controls which recorded stats reach Discord.

    var resolvedDisplayName: String {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedName.isEmpty ? playerID.trimmingCharacters(in: .whitespacesAndNewlines) : trimmedName
    }

    /// Preserve unavailable identities. Only an explicit profile edit can change them.
    mutating func normalize() {
        playerID = playerID.trimmingCharacters(in: .whitespacesAndNewlines)
        displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        destinationChannelID = destinationChannelID.trimmingCharacters(in: .whitespacesAndNewlines)
        discordUserID = discordUserID.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct GameTrackingSettings: Codable, Hashable, Sendable {
    /// Poll the provider once a day for ranked-score changes.
    var dailyCheckEnabled = false
    var checkHour = 9
    var checkMinute = 0
    var timeZoneIdentifier = TimeZone.current.identifier
    var players: [GameTrackedPlayer] = []

    /// Announce play sessions detected from Discord rich presence, in addition
    /// to (or instead of) the daily scheduled poll.
    var sessionTrackingEnabled = false
    /// Seconds a game activity must stay absent before the session is closed.
    var sessionAbsenceGraceSeconds = 180
    /// Sessions shorter than this are never announced.
    var sessionMinimumDurationSeconds = 300
    /// Delay after a session ends before querying the provider, giving the game
    /// backend time to publish the final match.
    var sessionSettleDelaySeconds = 120
    /// How rank updates and session summaries look in Discord.
    var announcementStyle = GameAnnouncementStyle()
    /// Optional per-game/provider overrides. Older installs inherit the shared style.
    var postStyles: [String: GameAnnouncementStyle] = [:]

    static func styleKey(game: GameID, provider: GameProviderID) -> String {
        "\(game.rawValue)/\(provider.rawValue)"
    }

    func style(game: GameID, provider: GameProviderID) -> GameAnnouncementStyle {
        postStyles[Self.styleKey(game: game, provider: provider)] ?? announcementStyle
    }

    /// Adds the finals.id key owner's club members as tracked players.
    var clubSync = GameClubSyncSettings()
    /// Weekly finals.id club recap post.
    var clubRecap = GameClubRecapSettings()

    /// The service runs when either behaviour is switched on. There is no
    /// separate master switch: a user turning both off has already expressed
    /// "off", and a third flag only creates states where the UI says enabled
    /// while nothing actually happens.
    var enabled: Bool { dailyCheckEnabled || sessionTrackingEnabled }

    var sessionTrackerConfiguration: GameSessionTrackerConfiguration {
        GameSessionTrackerConfiguration(
            absenceGrace: TimeInterval(max(0, sessionAbsenceGraceSeconds)),
            minimumSessionDuration: TimeInterval(max(0, sessionMinimumDurationSeconds))
        )
    }

    /// Profiles that have a Discord user linked for presence detection.
    var presenceLinkedPlayers: [GameTrackedPlayer] {
        players.filter { $0.isEnabled && !$0.discordUserID.isEmpty }
    }

    /// A Discord member can play many games. Never guess between profiles.
    func sessionPlayer(userID: String, gameName: String) -> GameTrackedPlayer? {
        let name = gameName.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = presenceLinkedPlayers.filter {
            $0.discordUserID == userID && $0.game.displayName.caseInsensitiveCompare(name) == .orderedSame
        }
        guard matches.count == 1, let player = matches.first,
              player.provider.supportedGames.contains(player.game),
              !player.destinationChannelID.isEmpty else { return nil }
        return player
    }

    var enabledPlayers: [GameTrackedPlayer] {
        players.filter {
            $0.isEnabled
                && !$0.playerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.destinationChannelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Providers referenced by at least one enabled profile.
    func activeProviderIDs() -> [GameProviderID] {
        var seen: Set<GameProviderID> = []
        return players.filter(\.isEnabled).compactMap { seen.insert($0.provider).inserted ? $0.provider : nil }
    }

    func configurationIssue(connections: GameProviderConnections) -> String? {
        guard enabled else { return "Game Tracker is off. Turn on a daily check or play sessions." }
        let selectedPlayers = players.filter(\.isEnabled)
        guard !selectedPlayers.isEmpty else { return "Add or enable at least one player profile." }
        guard !selectedPlayers.contains(where: {
            $0.playerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else {
            return "Every enabled profile needs a provider player ID."
        }
        guard !selectedPlayers.contains(where: {
            $0.destinationChannelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else {
            return "Every enabled profile needs a Discord destination channel."
        }
        // A provider connection is only required for the daily ranked poll.
        // Presence-only session announcements need no provider at all.
        if dailyCheckEnabled {
            for providerID in activeProviderIDs() {
                guard let descriptor = GameProviderCatalog.descriptor(for: providerID) else {
                    return "\(providerID.displayName) is not a supported provider in this build."
                }
                guard descriptor.capabilities.contains(.rankedScore) else { continue }
                if let issue = connections[providerID].configurationIssue(for: descriptor) {
                    return issue
                }
            }
        }
        if sessionTrackingEnabled, presenceLinkedPlayers.isEmpty {
            return "Link a Discord member to a profile to announce play sessions."
        }
        return nil
    }

    /// Configuration warnings can affect just one provider. Schedule and poll
    /// the remaining profiles independently of that warning and of session links.
    func rankTargets(connections: GameProviderConnections) -> [GameTrackedPlayer] {
        enabledPlayers.filter { player in
            guard let descriptor = GameProviderCatalog.descriptor(for: player.provider),
                  descriptor.supportedGames.contains(player.game),
                  descriptor.capabilities.contains(.rankedScore) else { return false }
            return connections[player.provider].configurationIssue(for: descriptor) == nil
        }
    }

    func rankPollingIssue(connections: GameProviderConnections) -> String? {
        guard rankTargets(connections: connections).isEmpty else { return nil }
        return configurationIssue(connections: connections) ?? "No ranked profiles are ready to check."
    }

    func canPollRanks(connections: GameProviderConnections) -> Bool {
        rankPollingIssue(connections: connections) == nil
    }

    func isReady(connections: GameProviderConnections) -> Bool {
        (dailyCheckEnabled && canPollRanks(connections: connections))
            || (sessionTrackingEnabled && presenceLinkedPlayers.contains {
                sessionPlayer(userID: $0.discordUserID, gameName: $0.game.displayName) != nil
            })
    }

    private enum CodingKeys: String, CodingKey {
        case dailyCheckEnabled
        case enabled // legacy master flag, decode-only
        case checkHour
        case checkMinute
        case timeZoneIdentifier
        case players
        case sessionTrackingEnabled
        case sessionAbsenceGraceSeconds
        case sessionMinimumDurationSeconds
        case sessionSettleDelaySeconds
        case announcementStyle, postStyles
        case clubSync
        case clubRecap
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Installs written before the daily/session split stored one `enabled`
        // flag that meant "run the daily check".
        dailyCheckEnabled = try container.decodeIfPresent(Bool.self, forKey: .dailyCheckEnabled)
            ?? container.decodeIfPresent(Bool.self, forKey: .enabled)
            ?? false
        checkHour = try container.decodeIfPresent(Int.self, forKey: .checkHour) ?? 9
        checkMinute = try container.decodeIfPresent(Int.self, forKey: .checkMinute) ?? 0
        timeZoneIdentifier = try container.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
            ?? TimeZone.current.identifier
        players = try container.decodeIfPresent([GameTrackedPlayer].self, forKey: .players) ?? []
        sessionTrackingEnabled = try container.decodeIfPresent(Bool.self, forKey: .sessionTrackingEnabled) ?? false
        sessionAbsenceGraceSeconds = try container.decodeIfPresent(Int.self, forKey: .sessionAbsenceGraceSeconds) ?? 180
        sessionMinimumDurationSeconds = try container.decodeIfPresent(Int.self, forKey: .sessionMinimumDurationSeconds) ?? 300
        sessionSettleDelaySeconds = try container.decodeIfPresent(Int.self, forKey: .sessionSettleDelaySeconds) ?? 120
        announcementStyle = (try? container.decodeIfPresent(GameAnnouncementStyle.self, forKey: .announcementStyle))
            ?? GameAnnouncementStyle()
        postStyles = (try? container.decode([String: GameAnnouncementStyle].self, forKey: .postStyles)) ?? [:]
        clubSync = (try? container.decodeIfPresent(GameClubSyncSettings.self, forKey: .clubSync))
            ?? GameClubSyncSettings()
        clubRecap = (try? container.decodeIfPresent(GameClubRecapSettings.self, forKey: .clubRecap))
            ?? GameClubRecapSettings()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(dailyCheckEnabled, forKey: .dailyCheckEnabled)
        try container.encode(checkHour, forKey: .checkHour)
        try container.encode(checkMinute, forKey: .checkMinute)
        try container.encode(timeZoneIdentifier, forKey: .timeZoneIdentifier)
        try container.encode(players, forKey: .players)
        try container.encode(sessionTrackingEnabled, forKey: .sessionTrackingEnabled)
        try container.encode(sessionAbsenceGraceSeconds, forKey: .sessionAbsenceGraceSeconds)
        try container.encode(sessionMinimumDurationSeconds, forKey: .sessionMinimumDurationSeconds)
        try container.encode(sessionSettleDelaySeconds, forKey: .sessionSettleDelaySeconds)
        try container.encode(announcementStyle, forKey: .announcementStyle)
        if !postStyles.isEmpty { try container.encode(postStyles, forKey: .postStyles) }
        try container.encode(clubSync, forKey: .clubSync)
        try container.encode(clubRecap, forKey: .clubRecap)
    }

    mutating func normalize() {
        checkHour = min(max(checkHour, 0), 23)
        checkMinute = min(max(checkMinute, 0), 59)
        if TimeZone(identifier: timeZoneIdentifier) == nil {
            timeZoneIdentifier = TimeZone.current.identifier
        }
        for index in players.indices {
            players[index].normalize()
        }
        announcementStyle.normalize()
        for key in postStyles.keys { postStyles[key]?.normalize() }
        clubSync.destinationChannelID = clubSync.destinationChannelID.trimmingCharacters(in: .whitespacesAndNewlines)
        clubRecap.destinationChannelID = clubRecap.destinationChannelID.trimmingCharacters(in: .whitespacesAndNewlines)
        clubRecap.weekday = min(max(clubRecap.weekday, 1), 7)
    }
}

/// A weekly post summarising the finals.id key owner's club over the last
/// seven days. Posted with the daily check on the chosen weekday.
struct GameClubRecapSettings: Codable, Hashable, Sendable {
    var isEnabled = false
    var destinationChannelID = ""
    /// Calendar weekday, 1 = Sunday … 7 = Saturday. Monday by default.
    var weekday = 2
    var lastPostedAt: Date?
    /// Club standing at the last post, for "▲ 12 since last week".
    var lastClubRank: Int?
    var lastCombinedRankedScore: Int?

    init() {}

    private enum CodingKeys: String, CodingKey {
        case isEnabled, destinationChannelID, weekday, lastPostedAt, lastClubRank, lastCombinedRankedScore
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        destinationChannelID = try container.decodeIfPresent(String.self, forKey: .destinationChannelID) ?? ""
        weekday = try container.decodeIfPresent(Int.self, forKey: .weekday) ?? 2
        lastPostedAt = try container.decodeIfPresent(Date.self, forKey: .lastPostedAt)
        lastClubRank = try container.decodeIfPresent(Int.self, forKey: .lastClubRank)
        lastCombinedRankedScore = try container.decodeIfPresent(Int.self, forKey: .lastCombinedRankedScore)
    }

    /// Due on the chosen weekday (in the tracker's time zone), at most once
    /// a week. `force` posts regardless (the WebUI's "Post now").
    func isDue(now: Date, timeZone: TimeZone) -> Bool {
        guard isEnabled, !destinationChannelID.isEmpty else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard calendar.component(.weekday, from: now) == weekday else { return false }
        guard let lastPostedAt else { return true }
        return now.timeIntervalSince(lastPostedAt) > 5 * 86_400
    }
}

/// Keeps Game Tracker's finals.id players in step with the club of the
/// account that owns the finals.id key.
struct GameClubSyncSettings: Codable, Hashable, Sendable {
    var isEnabled = false
    /// Channel new club members post to.
    var destinationChannelID = ""
    /// Also add roster names that come from finals.id's top-10k leaderboard
    /// mirror rather than a linked profile. Opted-out ("Anonymous") slots are
    /// never added.
    var includeLeaderboardMembers = true
    /// Players this sync added. Only these are ever paused by it.
    var syncedPlayerIDs: [UUID] = []
    /// Synced players paused because they left the club; resumed if they
    /// return. A player the operator paused is never in here.
    var departedPlayerIDs: [UUID] = []
    /// Lowercased finals.id names of synced players the operator deleted, so
    /// the next sync doesn't add them straight back.
    var excludedIdentifiers: [String] = []
    var clubName: String?
    var lastSyncedAt: Date?
    var lastSyncNote: String?

    init() {}

    private enum CodingKeys: String, CodingKey {
        case isEnabled, destinationChannelID, includeLeaderboardMembers
        case syncedPlayerIDs, departedPlayerIDs, excludedIdentifiers, clubName, lastSyncedAt, lastSyncNote
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        destinationChannelID = try container.decodeIfPresent(String.self, forKey: .destinationChannelID) ?? ""
        includeLeaderboardMembers = try container.decodeIfPresent(Bool.self, forKey: .includeLeaderboardMembers) ?? true
        syncedPlayerIDs = try container.decodeIfPresent([UUID].self, forKey: .syncedPlayerIDs) ?? []
        departedPlayerIDs = try container.decodeIfPresent([UUID].self, forKey: .departedPlayerIDs) ?? []
        excludedIdentifiers = try container.decodeIfPresent([String].self, forKey: .excludedIdentifiers) ?? []
        clubName = try container.decodeIfPresent(String.self, forKey: .clubName)
        lastSyncedAt = try container.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        lastSyncNote = try container.decodeIfPresent(String.self, forKey: .lastSyncNote)
    }
}

// MARK: - Ranked score snapshots

struct GameRankSnapshot: Codable, Hashable, Sendable {
    let game: GameID
    let provider: GameProviderID
    let playerID: String
    let displayName: String
    let season: String
    let rankName: String?
    /// Headline ranked score. Zero when the provider has no rating for this
    /// game — check `metrics` for what it did report.
    let score: Int
    let updatedAt: Date?
    /// Everything else the provider returned. Ratios the provider omitted but
    /// which can be derived from counters are filled in here.
    var metrics: GameMetricSet = GameMetricSet()

    private enum CodingKeys: String, CodingKey {
        case game, provider, playerID, displayName, season, rankName, score, updatedAt, metrics
    }

    init(
        game: GameID,
        provider: GameProviderID,
        playerID: String,
        displayName: String,
        season: String,
        rankName: String?,
        score: Int,
        updatedAt: Date?,
        metrics: GameMetricSet = GameMetricSet()
    ) {
        self.game = game
        self.provider = provider
        self.playerID = playerID
        self.displayName = displayName
        self.season = season
        self.rankName = rankName
        self.score = score
        self.updatedAt = updatedAt
        var resolved = metrics
        // Keep the headline score reachable through the metric API too.
        if resolved[.rankedScore] == nil, score != 0 {
            resolved[.rankedScore] = Double(score)
        }
        self.metrics = resolved.derivingRatios()
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        game = try container.decode(GameID.self, forKey: .game)
        provider = try container.decode(GameProviderID.self, forKey: .provider)
        playerID = try container.decode(String.self, forKey: .playerID)
        displayName = try container.decode(String.self, forKey: .displayName)
        season = try container.decode(String.self, forKey: .season)
        rankName = try container.decodeIfPresent(String.self, forKey: .rankName)
        score = try container.decode(Int.self, forKey: .score)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        metrics = try container.decodeIfPresent(GameMetricSet.self, forKey: .metrics) ?? GameMetricSet()
    }
}

struct GameRankChange: Hashable, Sendable {
    let targetID: UUID
    let game: GameID
    let provider: GameProviderID
    let destinationChannelID: String
    let playerID: String
    let displayName: String
    let season: String
    let rankName: String?
    let previousScore: Int
    let currentScore: Int
    /// Every metric that moved, including the headline score when it is one of
    /// them. Empty for providers that only report a rating.
    var metricChanges: [GameMetricChange] = []
    /// Current readings shown alongside the change, whether or not they
    /// moved. The announcement style filters what is actually shared.
    var contextMetrics: GameMetricSet = GameMetricSet()
    /// Full readings either side of the change, so an announcement can show
    /// a promotion or a leaderboard climb that was not itself a trigger.
    var previousRankName: String?
    var previousMetrics: GameMetricSet = GameMetricSet()
    var currentMetrics: GameMetricSet = GameMetricSet()
    /// Linked Discord member, for an optional mention.
    var discordUserID: String = ""

    var delta: Int { currentScore - previousScore }

    // A zero score means "no rating" (a metrics-only profile), not Bronze 4.
    var currentTier: GameRankTier? {
        game.rankTier(
            index: currentMetrics[.rankTier].map { Int($0) },
            score: currentScore > 0 ? currentScore : nil,
            league: rankName
        )
    }

    var previousTier: GameRankTier? {
        game.rankTier(
            index: previousMetrics[.rankTier].map { Int($0) },
            score: previousScore > 0 ? previousScore : nil,
            league: previousRankName
        )
    }

    /// +1 promoted, -1 demoted, 0 same division (or unknown).
    var tierMovement: Int {
        guard let current = currentTier, let previous = previousTier,
              current.ladderPosition != previous.ladderPosition else { return 0 }
        return current.ladderPosition > previous.ladderPosition ? 1 : -1
    }
}

struct GameRankBaseline: Codable, Hashable, Sendable {
    let game: GameID
    let provider: GameProviderID
    let playerID: String
    let displayName: String
    let season: String
    let rankName: String?
    let score: Int
    let recordedAt: Date
    var metrics: GameMetricSet = GameMetricSet()

    private enum CodingKeys: String, CodingKey {
        case game, provider, playerID, displayName, season, rankName, score, recordedAt, metrics
    }

    init(snapshot: GameRankSnapshot, displayName: String, recordedAt: Date) {
        game = snapshot.game
        provider = snapshot.provider
        playerID = snapshot.playerID
        self.displayName = displayName
        season = snapshot.season
        rankName = snapshot.rankName
        score = snapshot.score
        metrics = snapshot.metrics
        self.recordedAt = recordedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        game = try container.decode(GameID.self, forKey: .game)
        provider = try container.decode(GameProviderID.self, forKey: .provider)
        playerID = try container.decode(String.self, forKey: .playerID)
        displayName = try container.decode(String.self, forKey: .displayName)
        season = try container.decode(String.self, forKey: .season)
        rankName = try container.decodeIfPresent(String.self, forKey: .rankName)
        score = try container.decode(Int.self, forKey: .score)
        recordedAt = try container.decode(Date.self, forKey: .recordedAt)
        // Baselines written before metrics existed carry only the score.
        metrics = try container.decodeIfPresent(GameMetricSet.self, forKey: .metrics) ?? GameMetricSet()
    }
}

enum GameTrackingHistoryKind: String, Codable, Hashable, Sendable {
    case check
    case announcement
    case seasonReset
    case sessionStarted
    case sessionEnded
    case error
}

struct GameTrackingHistoryEntry: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    let timestamp: Date
    let kind: GameTrackingHistoryKind
    let title: String
    let detail: String
}

/// A prepared ranked post is persisted before sending. Retries reuse its exact
/// payload and nonce; acknowledged chunks advance only their own baselines.
struct GameRankPendingPost: Codable, Hashable, Sendable {
    var nonce: String = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24))
    let channelID: String
    let style: GameAnnouncementStyle
    let players: [GameTrackedPlayer]
    let payload: Data
    let baselines: [String: GameRankBaseline]
    var attemptedAt: Date?

    func discordPayload() throws -> [String: Any] {
        guard var object = try JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            throw CocoaError(.coderReadCorrupt)
        }
        object["nonce"] = nonce
        object["enforce_nonce"] = true
        return object
    }

    func canRetry(at now: Date) -> Bool {
        // Discord only remembers nonces for a few minutes. An older unknown
        // result is held for review instead of risking another announcement.
        attemptedAt.map { (0..<120).contains(now.timeIntervalSince($0)) } ?? true
    }
}

struct GameTrackingRuntimeState: Codable, Hashable, Sendable {
    var baselinesByTargetID: [String: GameRankBaseline] = [:]
    var pendingRankPosts: [GameRankPendingPost] = []
    var lastAttemptAt: Date?
    var lastSuccessfulCheckAt: Date?
    var history: [GameTrackingHistoryEntry] = []
    /// Players whose profile answered but has no score to track, keyed like
    /// baselines, with a short label ("Rank hidden"). Not a check failure.
    var rankUnavailableByTargetID: [String: String] = [:]

    private enum CodingKeys: String, CodingKey {
        case baselinesByTargetID
        case pendingRankPosts
        case lastAttemptAt
        case lastSuccessfulCheckAt
        case history
        case rankUnavailableByTargetID
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        baselinesByTargetID = try container.decodeIfPresent(
            [String: GameRankBaseline].self,
            forKey: .baselinesByTargetID
        ) ?? [:]
        pendingRankPosts = try container.decodeIfPresent([GameRankPendingPost].self, forKey: .pendingRankPosts) ?? []
        lastAttemptAt = try container.decodeIfPresent(Date.self, forKey: .lastAttemptAt)
        lastSuccessfulCheckAt = try container.decodeIfPresent(Date.self, forKey: .lastSuccessfulCheckAt)
        history = try container.decodeIfPresent([GameTrackingHistoryEntry].self, forKey: .history) ?? []
        rankUnavailableByTargetID = try container.decodeIfPresent(
            [String: String].self,
            forKey: .rankUnavailableByTargetID
        ) ?? [:]
    }

    @discardableResult
    mutating func acknowledgeRankPost(nonce: String) -> Bool {
        guard let index = pendingRankPosts.firstIndex(where: { $0.nonce == nonce }) else { return false }
        let post = pendingRankPosts.remove(at: index)
        for (id, baseline) in post.baselines { baselinesByTargetID[id] = baseline }
        return true
    }

    mutating func record(_ entry: GameTrackingHistoryEntry) {
        history.insert(entry, at: 0)
        if history.count > 50 {
            history.removeLast(history.count - 50)
        }
    }
}

enum GameRankEvaluation: Hashable, Sendable {
    case establishBaseline
    case unchanged
    case seasonChanged
    case changed(GameRankChange)
}

enum GameRankEvaluator {
    /// `announceOn` is the style's "post when" set; counters in it are ignored.
    static func evaluate(
        target: GameTrackedPlayer,
        current: GameRankSnapshot,
        previous: GameRankBaseline?,
        announceOn: Set<GameMetricID> = GameAnnouncementStyle().announceOn
    ) -> GameRankEvaluation {
        guard let previous else { return .establishBaseline }
        guard previous.game == current.game,
              previous.provider == current.provider,
              previous.playerID == current.playerID else {
            return .establishBaseline
        }

        let previousSeason = previous.season.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentSeason = current.season.trimmingCharacters(in: .whitespacesAndNewlines)
        if !previousSeason.isEmpty, !currentSeason.isEmpty, previousSeason != currentSeason {
            return .seasonChanged
        }
        // Compare every metric the style posts on, falling back to the
        // headline score when the provider reported nothing else.
        let triggers = announceOn.filter(\.canTriggerAnnouncement)
        var movements: [GameMetricChange] = []
        for metric in triggers.sorted(by: { $0.rawValue < $1.rawValue }) {
            guard let currentValue = current.metrics[metric] else { continue }
            let previousValue = previous.metrics[metric]
                ?? (metric == .rankedScore ? Double(previous.score) : nil)
            guard let previousValue, previousValue != currentValue else { continue }
            movements.append(
                GameMetricChange(metric: metric, previous: previousValue, current: currentValue)
            )
        }

        // Nothing the profile cares about moved.
        guard !movements.isEmpty || previous.score != current.score else { return .unchanged }
        // A score move with no metric coverage still counts, so a rating-only
        // provider behaves exactly as it did before metrics existed.
        if movements.isEmpty, triggers.contains(.rankedScore) == false { return .unchanged }

        return .changed(
            GameRankChange(
                targetID: target.id,
                game: target.game,
                provider: target.provider,
                destinationChannelID: target.destinationChannelID,
                playerID: current.playerID,
                displayName: target.resolvedDisplayName,
                season: current.season,
                rankName: current.rankName,
                previousScore: previous.score,
                currentScore: current.score,
                metricChanges: movements,
                contextMetrics: current.metrics,
                previousRankName: previous.rankName,
                previousMetrics: previous.metrics,
                currentMetrics: current.metrics,
                discordUserID: target.discordUserID
            )
        )
    }
}
