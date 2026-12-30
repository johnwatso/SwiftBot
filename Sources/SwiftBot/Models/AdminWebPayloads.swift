import Foundation
import RecordingsKit

struct AdminWebStatusPayload: Codable {
    let botStatus: String
    let botUsername: String
    let botAvatarURL: String?
    let connectedServerCount: Int
    let gatewayEventCount: Int
    let uptimeText: String?
    let webUIEnabled: Bool
    let webUIBaseURL: String
    /// Configured SwiftMesh role on this node ("Standalone" / "Leader" /
    /// "Standby" / "Worker"). Optional so existing Codable consumers keep
    /// working; populated by `adminWebStatusSnapshot()`.
    let clusterMode: String?
    /// Transient runtime state ("idle" / "promoting" / "demoting" /
    /// "isolated" / "recovering"). Optional for back-compat.
    let runtimeState: String?
    /// A standby or worker node is controlled by the active Primary and must
    /// not accept direct browser configuration edits.
    let isFailoverManagedNode: Bool
    /// Diagnostic reachability only; no authority address, identity or credentials.
    var ruruHealth: String? = nil
    var ruruLeaseValid: Bool? = nil
    var runtimeMode: String? = nil
    var outputAllowed: Bool? = nil
    var gatewayProgress: String? = nil
    var uncertainWrites: UInt64? = nil

    var liveState: String {
        guard botStatus == "running" else { return "offline" }
        let role = (runtimeMode ?? clusterMode ?? "").lowercased()
        if role == "standby" || role == "worker" { return "passive" }
        return outputAllowed != false && ruruLeaseValid != false ? "online" : "offline"
    }
}

struct AdminWebLivePayload: Codable {
    let status: String
    let discordConnected: Bool
    let clusterMode: String?
    let runtimeState: String?
    let botUsername: String
    let generatedAt: Date
    /// Runtime browser access, independent of the saved role. Optional for
    /// older clients that consume this public, non-secret liveness response.
    var isFailoverManagedNode: Bool? = nil
    var ruruHealth: String? = nil
    var ruruLeaseValid: Bool? = nil
}

struct AdminWebMetricPayload: Codable {
    let title: String
    let value: String
    let subtitle: String
}

struct AdminWebClusterPayload: Codable {
    let connectedNodes: Int
    let leader: String
    let mode: String
}

struct AdminWebClusterNodePayload: Codable {
    let id: String
    let displayName: String
    let role: String
    let status: String
    let hostname: String
    let hardwareModel: String
    let jobsActive: Int
    let latencyMs: Double?
}

/// GET /api/swiftmesh: everything the native SwiftMesh view shows.
struct AdminWebSwiftMeshPayload: Codable {
    struct Status: Codable {
        let state: String
        let text: String
    }
    struct Follower: Codable {
        let mode: String
        let gatewayConnected: Bool
        let outputAllowed: Bool
        let lastEventAt: Date?
        let activeVoiceMembers: Int
        let discordLatencyMs: Int?
        let collectedAt: Date
    }
    struct Node: Codable {
        let id: String
        let displayName: String
        let hostname: String
        let role: String
        let status: String
        let hardwareModel: String
        let cpuName: String
        let memoryBytes: UInt64
        let uptimeSeconds: Double
        let jobsActive: Int
        let latencyMs: Double?
        let isThisNode: Bool
        let follower: Follower?
        var operatorID: String?
        /// The SF Symbol chosen for this node, nil when auto-detected.
        var iconOverride: String?
    }
    struct IconOption: Codable {
        let symbol: String
        let label: String
    }
    struct Handover: Codable {
        let isActive: Bool
        let scheduledAt: Date?
        let endsAt: Date?
        let lastRunAt: Date?
        let lastRunOK: Bool
        let canRun: Bool
    }

    let configuredMode: String
    let runtimeMode: String
    let runtimeState: String
    let nodeName: String
    let leaderAddress: String
    let leaderPort: Int
    let listenPort: Int
    let leaderTerm: Int
    let workerOffloadEnabled: Bool
    let offloadAIReplies: Bool
    let offloadWikiLookups: Bool
    var automaticHandbackEnabled: Bool = true
    let autoReclaimAfterHours: Int
    let autoReclaimRemainingSeconds: Double?
    var ruruUnreachablePolicy: String = RuruUnreachablePolicy.pauseOnLeaseExpiry.rawValue
    var holdingPrimaryWhileWitnessUnreachable: Bool = false
    let server: Status
    let worker: Status
    let diagnostics: String
    let lastJobRoute: String
    let lastJobNode: String
    let lastJobSummary: String
    let registeredWorkers: Int
    let localGatewayLatencyMs: Int?
    let handover: Handover
    let nodes: [Node]
    var iconOptions: [IconOption] = []
    /// Ruru, the ownership witness: display state only. Its endpoint path,
    /// cluster ID and bearer token stay in this Mac's Keychain.
    struct Witness: Codable {
        let host: String
        /// "checking", "ready", "recovering" or "unreachable".
        let health: String
        /// This Mac holds an unexpired lease.
        let leaseHeld: Bool
        /// Ruru's Preferred Primary: "checking", "current", "unsupported" or
        /// "unavailable". Intent only; `currentOwner` is who runs the bot.
        var preferenceStatus: String = "checking"
        /// Display name of the preferred node; nil when none is set.
        var preferredPrimary: String?
        var preferredIsThisMac = false
        var currentOwner: String = ""
    }
    var witness: Witness?
    /// A pairing started from the web page. Holds no credentials.
    struct RuruPairing: Codable, Equatable {
        /// "waiting", "connected" or "failed".
        let state: String
        var message: String?
    }
    var ruruPairing: RuruPairing?
    var ruruManaged: Bool? = nil
    var canPairBackup: Bool? = nil
    var syncStatus: String? = nil
    var gatewayState: String? = nil
    var gatewayProgress: String? = nil
    var reportDiagnostics: String? = nil
    var checkpointDiagnostics: String? = nil
    var activationDiagnostics: String? = nil
    var automaticFailover: Bool? = nil
    var readyStandbys: Int? = nil
    var evidenceSeconds: Double? = nil
    var serviceEvents: [String]? = nil
}

/// GET /api/member/replay: a member's own Replay for one of their servers.
struct AdminWebMemberReplayPayload: Codable {
    let rewindEnabled: Bool
    let guilds: [AdminWebSimpleOption]
    let guildID: String?
    /// Years and months with archived messages, newest first.
    let periods: [String]
    let periodKey: String?
    let replay: PersonalReplay?
}

/// GET /api/operators: who runs each Mac and which alerts are on.
struct AdminWebOperatorsPayload: Codable {
    struct Node: Codable {
        let name: String
        let operatorID: String?
        let isThisNode: Bool
    }
    struct Alert: Codable {
        let id: String
        let title: String
        let enabled: Bool
    }
    let thisNode: String
    let nodes: [Node]
    let alerts: [Alert]
    let members: [AdminWebMemberOption]
}

/// POST /api/operators: set a node's operator, or switch an alert.
struct AdminWebOperatorsPatch: Codable {
    var node: String?
    var userID: String?
    var alert: String?
    var enabled: Bool?
}

/// POST /api/swiftmesh/action.
struct AdminWebSwiftMeshAction: Codable {
    /// "handoverTest", "cancelHandoverTest", "promote", "forget", "setIcon",
    /// "setRuruUnreachablePolicy", "ruruPair" or "ruruPairCancel".
    let action: String
    /// The node's display name, for "forget" and "setIcon".
    var node: String?
    /// An SF Symbol from `iconOptions` for "setIcon"; nil returns to auto-detect.
    var icon: String?
    /// For "ruruPair": the line Ruru shows, such as `ruru.example.com 7KQ4-M2XP`.
    var pairingCode: String?
    /// For "setRuruUnreachablePolicy": "pauseOnLeaseExpiry" or "stayPrimary".
    var ruruUnreachablePolicy: String?
}

/// Local counts for the open soundboard. Never send the identity of the last player.
struct AdminWebSoundUsage: Codable, Sendable {
    struct Counts: Codable, Sendable {
        let totalUses: Int
        let uses30d: Int
        let uses60d: Int
        let uses90d: Int
        let lastUsedAt: Date?
    }

    let guildID: String
    let online: Bool
    let channelName: String?
    let sounds: [String: Counts]
}

/// GET /api/expressions: guild custom emojis & soundboard inventory with usage stats.
struct AdminWebExpressionsPayload: Codable {
    struct EmojiCapacity: Codable {
        let staticUsed: Int
        let staticLimit: Int
        let animatedUsed: Int
        let animatedLimit: Int
    }
    struct SoundboardCapacity: Codable {
        var available: Bool? = nil
        let used: Int
        let limit: Int
    }
    struct EmojiItem: Codable {
        let id: String
        let name: String
        let animated: Bool
        let available: Bool
        let managed: Bool
        let creatorName: String?
        let imageURL: String
        let totalUses: Int
        let uses30d: Int
        var uses60d: Int = 0
        var uses90d: Int = 0
        let messageUses: Int
        let reactionUses: Int
        let lastUsedAt: Date?
        var isBackedUp: Bool = false
        var vaultID: String?
        var isFavourite: Bool = false
        var isProtected: Bool = false
        var isBotManaged: Bool = false
        var collectionIDs: [String] = []
        var poorNameReason: String?
    }
    struct SoundItem: Codable {
        let id: String
        let name: String
        let volume: Double
        let emojiID: String?
        let emojiName: String?
        let available: Bool
        let creatorName: String?
        let audioURL: String
        let totalUses: Int
        let uses30d: Int
        var uses60d: Int = 0
        var uses90d: Int = 0
        let lastUsedAt: Date?
        var durationSeconds: Double?
        var waveformPeaks: [Double]?
        var isBackedUp: Bool = false
        var vaultID: String?
        var isFavourite: Bool = false
        var isProtected: Bool = false
        var isBotManaged: Bool = false
        var collectionIDs: [String] = []
        var poorNameReason: String?
    }

    struct VaultItem: Codable {
        let id: String
        let kind: String
        let guildID: String
        let originalID: String
        var currentDiscordID: String?
        let name: String
        var previousNames: [String] = []
        let animated: Bool
        let volume: Double?
        let emojiID: String?
        let emojiName: String?
        let mediaURL: String
        let byteCount: Int
        var source: ExpressionSource?
        var contentHash: String = ""
        var durationSeconds: Double?
        var waveformPeaks: [Double]?
        var isFavourite: Bool = false
        var isProtected: Bool = false
        var isBotManaged: Bool = false
        var collectionIDs: [String] = []
        var totalUses: Int = 0
        var uses30d: Int = 0
        var lastUsedAt: Date?
        var isOnServer: Bool = false
        var isDuplicate: Bool = false
        let archivedAt: Date
    }

    struct CollectionItem: Codable {
        let id: String
        let name: String
        let kind: String?
        let createdAt: Date
    }

    let servers: [AdminWebSimpleOption]
    let selectedGuildID: String?
    let emojiCapacity: EmojiCapacity
    let soundboardCapacity: SoundboardCapacity
    let emojis: [EmojiItem]
    let sounds: [SoundItem]
    var vault: [VaultItem] = []
    var collections: [CollectionItem] = []
    var providers: [ExpressionProviderInfo]?
    var community: ExpressionCommunity?
    var schedules: [ExpressionVaultStore.Schedule]?
    var revisions: [String: UUID]?
    var emojiInsights: [ExpressionIntelligence.Insight] = []
    var soundInsights: [ExpressionIntelligence.Insight] = []
    var lastSyncedAt: Date?
    var aiAvailable: Bool = false
    var aiProviderLabel: String = "Apple Intelligence (On-Device)"
    let isFailoverManagedNode: Bool
    var error: String?
}

/// POST /api/expressions/action.
struct AdminWebExpressionsAction: Codable {
    let action: String
    let guildID: String
    let id: String
    var kind: String?
    var name: String?
    var volume: Double?
    var animated: Bool?
    var emojiID: String?
    var emojiName: String?
    var targetVaultID: String?
    var outgoingID: String?
    var boolValue: Bool?
    var collectionIDs: [String]?
    var itemIDs: [String]?
    var discoveryID: String?
    var rightsConfirmed: Bool?
    var mediaBase64: String?
    var cropX: Double?
    var cropY: Double?
    var zoom: Double?
    var removeBackground: Bool?
    var policy: ExpressionVaultStore.Policy?
    var date: Double?
    var audioBase64: String?
    var mimeType: String?
}

struct ExpressionCommunity: Codable {
    struct Submission: Codable {
        let id: UUID
        let author: String
        let mine: Bool
        let kind: ExpressionVaultStore.Kind
        let name: String
        let status: String
        let votes: Int
        let voted: Bool
        let volume: Double?
        let emojiName: String?
    }
    var servers: [AdminWebSimpleOption] = []
    var guildID: String?
    var allowed = false
    var dailyLimit: Int?
    var policy: ExpressionVaultStore.Policy?
    var roles: [AdminWebSimpleOption]?
    var submissions: [Submission] = []
    var savedID: UUID?
    var publish: Bool?
    var media: ExpressionVaultStore.Prepared? = nil
    enum CodingKeys: CodingKey { case servers, guildID, allowed, dailyLimit, policy, roles, submissions, savedID, publish }
}

struct ExpressionViewer: Sendable {
    var source: ExpressionSource?
    let user: String
    let name: String
    let guildIDs: [String]?
}

struct AdminWebExpressionsAnalyzeRequest: Codable {
    let guildID: String
    let kind: String
    var targetID: String?
}

struct AdminWebExpressionsAnalyzeResponse: Codable {
    let suggestions: [ExpressionIntelligence.NameSuggestion]
    let aiAvailable: Bool
    let aiProviderLabel: String
}

/// One-off things the Web UI asks the host to do right now: run the bot,
/// send a test, refresh a cache, handle an update. The runner returns nil
/// when done, or the reason it couldn't be.
enum AdminWebHostOperation: Sendable {
    case startBot
    case stopBot
    case restartBot
    case announcerTest
    case announcerReconnect
    case welcomeTest
    case refreshWelcomeInvites
    case sweepTestMVP(SweepPolicy)
    case checkForUpdates
    case installUpdate
    case setAutomaticUpdateChecks(Bool)
    case setUnattendedUpdates(Bool)
    case clearCachedData
    case clearActivity
    /// Leave the server so it can be re-invited with fresh permissions.
    case forceRejoin(guildID: String)
}

/// POST /api/bot/permissions/force-rejoin.
struct AdminWebForceRejoinRequest: Codable {
    let guildID: String
}

/// POST /api/automations/simulate. Missing input fields are filled from the
/// rule itself, the same way the native editor pre-fills its simulator.
struct AdminWebAutomationSimulationRequest: Codable {
    struct Input: Codable {
        var username: String?
        var channelId: String?
        var messageContent: String?
        var voiceDurationSeconds: Int?
    }
    let rule: Automations.Rule
    var input: Input?
}

struct AdminWebAutomationSimulationPayload: Codable {
    let input: Automations.SimulationInput
    let result: Automations.SimulationResult
}

struct AdminWebBotPermissionsPayload: Codable {
    struct Flag: Codable {
        let name: String
        let detail: String
    }

    struct Guild: Codable {
        let id: String
        let name: String
        let isOwner: Bool
        let hasAdministrator: Bool
        let missingEssential: [Flag]
        let missingRecommended: [Flag]
        let missingOptional: [Flag]
        /// Text and announcement channels the bot can see; nil when Discord
        /// wouldn't list them.
        let visibleTextChannels: Int?
        let reinviteURL: String?
        let adminReinviteURL: String?
    }

    let botUsername: String?
    let error: String?
    let guilds: [Guild]
    let checkedAt: Date
}

struct AdminWebUpdatesPayload: Codable {
    let configured: Bool
    let version: String
    let build: String
    let channel: String
    let automaticChecks: Bool
    let unattended: Bool
    let isChecking: Bool
    let lastCheckedAt: Date?
    let availableVersion: String?
    let availableBuild: String?
    let releaseNotesURL: String?
    /// An unattended download is waiting; installing restarts SwiftBot.
    let readyToInstall: Bool
    let lastError: String?
}

struct AdminWebUpdatesSettingsPatch: Codable {
    var automaticChecks: Bool?
    var unattended: Bool?
}

struct AdminWebRecentVoicePayload: Codable {
    let description: String
    let timeText: String
}

struct AdminWebRecentCommandPayload: Codable {
    let title: String
    let timeText: String
    let ok: Bool
}

struct AdminWebActiveVoicePayload: Codable {
    let userId: String
    let guildId: String
    let username: String
    let channelName: String
    let serverName: String
    let joinedText: String
    var joinedAt: Date? = nil
    /// Server avatar when set, else their Discord avatar (cdn.discordapp.com).
    var avatarURL: String? = nil
}

/// A moderation action initiated from a live voice member in the admin WebUI.
/// The server re-checks the member is still present before handing this to the
/// app model, so a stale browser view cannot target a different session.
struct AdminWebVoiceMemberAction: Codable {
    enum Kind: String, Codable {
        case disconnect
        case kick
    }

    let guildID: String
    let userID: String
    let action: Kind
}

struct AdminWebDiscordUser: Codable, Sendable {
    let discordId: String
    let displayName: String
    let username: String?
    let avatarURL: String?
    /// Stated rather than implied: `/v1/users` already leaves bots out, and
    /// saying so lets SwiftMiner drop one on its own should a future caller of
    /// this payload ever include them.
    var isBot: Bool = false

    enum CodingKeys: String, CodingKey {
        case discordId = "discord_id"
        case displayName = "display_name"
        case username
        case avatarURL = "avatar_url"
        case isBot = "bot"
    }

    init(discordId: String, displayName: String, username: String?, avatarURL: String?, isBot: Bool = false) {
        self.discordId = discordId
        self.displayName = displayName
        self.username = username
        self.avatarURL = avatarURL
        self.isBot = isBot
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        discordId = try container.decode(String.self, forKey: .discordId)
        displayName = try container.decode(String.self, forKey: .displayName)
        username = try container.decodeIfPresent(String.self, forKey: .username)
        avatarURL = try container.decodeIfPresent(String.self, forKey: .avatarURL)
        isBot = try container.decodeIfPresent(Bool.self, forKey: .isBot) ?? false
    }
}

struct AdminWebDiscordUsersResponse: Codable {
    let users: [AdminWebDiscordUser]
}

struct AdminWebBotInfoPayload: Codable {
    let uptime: String
    let errors: Int
    let state: String
    let cluster: String?
}

struct AdminWebOverviewPayload: Codable {
    let metrics: [AdminWebMetricPayload]
    let cluster: AdminWebClusterPayload
    let clusterNodes: [AdminWebClusterNodePayload]
    let activeVoice: [AdminWebActiveVoicePayload]
    let recentVoice: [AdminWebRecentVoicePayload]
    let recentCommands: [AdminWebRecentCommandPayload]
    let botInfo: AdminWebBotInfoPayload
    /// Mirrors the native Overview's Operational Status / Attention Required /
    /// Live Activity panels (both are built from OverviewHealthReport).
    var health: AdminWebOverviewHealthPayload?
}

struct AdminWebOverviewHealthPayload: Codable {
    struct Tile: Codable {
        let id: String
        let title: String
        let value: String
        let detail: String
        let icon: String      // lucide icon name
        let state: String     // healthy | warning | critical | neutral
    }

    struct Attention: Codable {
        let id: String
        let title: String
        let detail: String
        let severity: String  // critical | warning | info
        let label: String
    }

    struct Activity: Codable {
        let id: String
        let timestamp: Date
        let title: String
        let detail: String
        let icon: String      // lucide icon name
        let tone: String
    }

    let state: String
    let title: String
    let tiles: [Tile]
    let attention: [Attention]
    let activity: [Activity]
}

struct AdminWebAnalyticsMetricPayload: Codable {
    let id: String
    let title: String
    let value: String
    let detail: String
    let trend: String
    let tone: String
}

struct AdminWebAnalyticsDayPayload: Codable {
    let date: Date
    let label: String
    let count: Int
}

struct AdminWebAnalyticsHourPayload: Codable {
    let hour: Int
    let label: String
    let count: Int
}

struct AdminWebAnalyticsTopUserPayload: Codable {
    let id: String
    let username: String
    let initials: String
    let totalTime: String
    let activityShare: Int
    let isActive: Bool
}

struct AdminWebAnalyticsFeedEntryPayload: Codable {
    let id: String
    let timestamp: Date
    let title: String
    let detail: String
    let category: String
    let tone: String
}

struct AdminWebAnalyticsHealthPayload: Codable {
    let state: String
    let detail: String
    let websocketLatencyMs: Int?
    let reconnectCount: Int
    let activeTasks: Int
    let eventQueueDepth: Int
    let eventQueueLoad: Double
    let memoryText: String
}

struct AdminWebAnalyticsInsightPayload: Codable {
    let title: String
    let body: String
    let tone: String
}

struct AdminWebSweepPayload: Codable {
    let globalPaused: Bool
    let state: String
    let stateTone: String
    let nextRunDescription: String
    let enabledPolicyCount: Int
    let totalPolicyCount: Int
    let messagesTodayCount: Int
    let suppressedTodayCount: Int
    let summariesThisWeekCount: Int
    var policies: [SweepPolicy]
    var observations: [String: SweepObservation] = [:]
    var automaticAnalysis = false
    var pausedGuildIDs: Set<String> = []
    var recentReports: [SweepRunReport]
    var suggestions: [SweepSuggestion]
    let isScanningSuggestions: Bool
    let lastSuggestionScanAt: Date?
    let scanProgressDone: Int
    let scanProgressTotal: Int
    let servers: [AdminWebSimpleOption]
    let textChannelsByServer: [String: [AdminWebSimpleOption]]
    /// Voice channels have their own text chat, where join/leave
    /// announcements land, so Sweep can tidy those too.
    var voiceChannelsByServer: [String: [AdminWebSimpleOption]] = [:]
}

struct AdminWebGameTrackerPlayerPayload: Codable {
    let id: String
    let game: String
    let gameDisplayName: String
    let provider: String
    let providerDisplayName: String
    let playerID: String
    let displayName: String
    let destinationChannelID: String
    let destinationChannelName: String
    let isEnabled: Bool
    let supportsRankedScore: Bool
    let season: String?
    let rankName: String?
    let score: Int?
    let baselineRecordedAt: Date?
    /// "Rank hidden" / "Unranked this season" when the profile has no score.
    var rankUnavailable: String?
    /// Editable fields the WebUI player editor round-trips.
    var discordUserID: String = ""
    /// The linked member's Discord display name and profile picture; nil
    /// when the player isn't linked (or the member isn't known).
    var discordName: String?
    var avatarURL: String?
}

/// What the WebUI needs to offer the same choices as the native player
/// editor: games, the providers for each, and the stats each provider reports.
struct AdminWebGameTrackerCatalog: Codable {
    struct Game: Codable {
        let id: String
        let displayName: String
        let symbolName: String
        let scoreUnit: String
    }

    struct Metric: Codable {
        let id: String
        let displayName: String
        /// Counters only ever climb, so they can't trigger announcements.
        let canTrigger: Bool
    }

    struct Provider: Codable {
        let id: String
        let displayName: String
        let supportedGames: [String]
        let playerIDHint: String
        let capabilities: [String]
        let clubGame: String?
        let badgeGame: String?
        let metrics: [Metric]
        let isConfigured: Bool
        /// "API Token" or "API Key". The credential itself never leaves the
        /// Mac; the WebUI only learns whether one is set, its last four
        /// characters and when it changed.
        var credentialLabel: String = "API Key"
        var hasCredential: Bool = false
        var credentialHint: String?
        var credentialUpdatedAt: Date?
        /// Whether a second, scoped key (finals.id Team) is offered.
        var supportsTeamCredential: Bool = false
        var hasTeamCredential: Bool = false
        var teamCredentialHint: String?
        var teamCredentialUpdatedAt: Date?
        /// Why the connection isn't usable yet, if it isn't.
        var issue: String?
    }

    let games: [Game]
    let providers: [Provider]
}

struct AdminWebGameTrackerPayload: Codable {
    let enabled: Bool
    let dailyCheckEnabled: Bool
    let sessionTrackingEnabled: Bool
    let statusText: String
    let statusTone: String
    let configurationIssue: String?
    let checkInProgress: Bool
    let scheduleDescription: String
    let lastCheckAt: Date?
    let nextCheckAt: Date?
    let enabledPlayerCount: Int
    let totalPlayerCount: Int
    let players: [AdminWebGameTrackerPlayerPayload]
    let history: [GameTrackingHistoryEntry]
    let isPollingRuntime: Bool
    var checkHour: Int = 9
    var timeZoneIdentifier: String = ""
    var linkedPlayerCount: Int = 0
    var sessionMinimumMinutes: Int = 5
    var sessionGraceMinutes: Int = 3
    var isFailoverManagedNode: Bool = false
    var catalog: AdminWebGameTrackerCatalog?
    var channels: [AdminWebSimpleOption] = []
    /// Server members for the "Discord member" picker; `name` is the
    /// display name and `username` the @handle when it differs.
    var members: [AdminWebMemberOption] = []
    /// How announcements look, and sample Discord payloads rendered with it
    /// by the same code that posts them.
    var announcementStyle: GameAnnouncementStyle = GameAnnouncementStyle()
    var postStyles: [String: GameAnnouncementStyle] = [:]
    var stylePreview: AdminWebGameTrackerStylePreview?
    var clubSync: AdminWebGameTrackerClubSyncPayload = AdminWebGameTrackerClubSyncPayload()
    var clubRecap: AdminWebGameTrackerClubRecapPayload = AdminWebGameTrackerClubRecapPayload()
    var pendingRankDeliveries: [AdminWebGameRankDelivery] = []
    var emojiServers: [AdminWebEmojiServerOption] = []
    var rankEmojiStatus: String = ""
}

struct AdminWebEmojiServerOption: Codable {
    let id: String
    let name: String
    var installedCount: Int?
    var expectedCount: Int = 6
}

struct AdminWebGameRankDelivery: Codable {
    let payload: String
    let nonce: String
    let channelID: String
    let players: [String]
    let attemptedAt: Date?
}

/// Weekly club recap state for the Automation card.
struct AdminWebGameTrackerClubRecapPayload: Codable {
    var enabled = false
    var destinationChannelID = ""
    /// 1 = Sunday … 7 = Saturday.
    var weekday = 2
    var lastPostedAt: Date?
}

/// finals.id club sync state for the Automation card.
struct AdminWebGameTrackerClubSyncPayload: Codable {
    var enabled = false
    var destinationChannelID = ""
    var includeLeaderboardMembers = true
    /// Whether a finals.id key is set; sync can't run without one.
    var hasCredential = false
    var clubName: String?
    var lastSyncedAt: Date?
    var lastSyncNote: String?
    var syncedPlayerCount = 0
    var pausedPlayerCount = 0
}

/// Discord message JSON (`content`, `embeds`) for the style editor preview.
struct AdminWebGameTrackerStylePreview: Codable {
    let rankUpdate: String
    let session: String
    var combinedRankUpdate: String? = nil
}

struct AdminWebMemberOption: Codable {
    let id: String
    let name: String
    let username: String?
}

/// Sets or removes a Game Tracker provider credential from the WebUI. The
/// response never carries the credential back.
struct AdminWebGameProviderCredentialUpdate: Codable {
    let provider: String
    /// The new credential; nil with `remove` to delete it.
    var token: String?
    var remove: Bool?
    /// The scoped team key rather than the personal one.
    var team: Bool?
}

/// One WebUI edit to Game Tracker. Mirrors what the native view can change.
struct AdminWebGameTrackerUpdate: Codable, Validatable {
    enum Action: String, Codable {
        case upsertPlayer
        case deletePlayer
        case setPlayerEnabled
        case updateSettings
        case updateStyle
        /// Posts sample announcements to a player's channel.
        case sendTest
        /// Posts the weekly club recap now.
        case postClubRecap
        case resolveRankDelivery
        case installRankEmojis
    }

    struct PlayerInput: Codable {
        /// Nil for a new player.
        let id: String?
        let game: String
        let provider: String
        let playerID: String
        let displayName: String
        let destinationChannelID: String
        let isEnabled: Bool
        let discordUserID: String
    }

    let action: Action
    var player: PlayerInput?
    var playerID: String?
    var enabled: Bool?
    var dailyCheckEnabled: Bool?
    var sessionTrackingEnabled: Bool?
    var checkHour: Int?
    var style: GameAnnouncementStyle?
    var styleGame: GameID?
    var styleProvider: GameProviderID?
    var resetStyle: Bool?
    var testChannelID: String?
    var combinedPreview: Bool?
    var emojiGuildID: String?
    var deliveryNonce: String?
    var deliveryResolution: String?
    var clubSyncEnabled: Bool?
    var clubSyncChannelID: String?
    var clubSyncIncludeLeaderboard: Bool?
    var clubRecapEnabled: Bool?
    var clubRecapChannelID: String?
    var clubRecapWeekday: Int?

    func validate() throws {
        switch action {
        case .installRankEmojis:
            guard let emojiGuildID, !emojiGuildID.isEmpty, emojiGuildID.allSatisfy(\.isNumber) else {
                throw ValidationError.invalidValue("Choose a server for the rank badges")
            }
        case .resolveRankDelivery:
            guard let deliveryNonce, !deliveryNonce.isEmpty,
                  let deliveryResolution, ["delivered", "missing", "discard"].contains(deliveryResolution) else {
                throw ValidationError.invalidValue("Choose a pending delivery and a resolution")
            }
        case .upsertPlayer:
            guard let player else { throw ValidationError.invalidValue("Player is required") }
            guard let game = GameID(rawValue: player.game),
                  let provider = GameProviderID(rawValue: player.provider),
                  provider.supportedGames.contains(game) else {
                throw ValidationError.invalidValue("Unsupported game or provider")
            }
            if player.playerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw ValidationError.invalidValue("Player ID is required")
            }
            if player.destinationChannelID.isEmpty {
                throw ValidationError.invalidValue("Choose a channel for announcements")
            }
        case .deletePlayer, .setPlayerEnabled:
            guard let playerID, UUID(uuidString: playerID) != nil else {
                throw ValidationError.invalidValue("Player is required")
            }
        case .updateSettings:
            if let checkHour, !(0...23).contains(checkHour) {
                throw ValidationError.outOfRange("checkHour", min: 0, max: 23)
            }
            if let clubSyncChannelID, clubSyncChannelID.count > 64 {
                throw ValidationError.invalidValue("Unknown channel")
            }
            if let clubRecapChannelID, clubRecapChannelID.count > 64 {
                throw ValidationError.invalidValue("Unknown channel")
            }
            if let clubRecapWeekday, !(1...7).contains(clubRecapWeekday) {
                throw ValidationError.outOfRange("clubRecapWeekday", min: 1, max: 7)
            }
        case .updateStyle:
            var descriptor: GameProviderDescriptor?
            if styleGame != nil || styleProvider != nil || resetStyle == true {
                guard let styleGame, let styleProvider,
                      let scope = GameProviderCatalog.descriptor(for: styleProvider),
                      scope.supportedGames.contains(styleGame) else {
                    throw ValidationError.invalidValue("Choose a supported game and provider")
                }
                if resetStyle == true { return }
                descriptor = scope
            }
            guard let style else { throw ValidationError.invalidValue("Style is required") }
            if style.accent == .custom, style.customColorValue == nil {
                throw ValidationError.invalidValue("Custom colour must be a hex value like #D21F3C")
            }
            if let descriptor, !style.sharedStats.union(style.announceOn).isSubset(of: descriptor.supportedMetrics) {
                throw ValidationError.invalidValue("Choose stats supported by this provider")
            }
            if descriptor?.capabilities.contains(.rankedScore) != false && style.effectiveAnnounceOn.isEmpty {
                throw ValidationError.invalidValue("Pick at least one change to post on")
            }
            let limit = GameAnnouncementStyle.maxTemplateLength
            if [style.rankTitleTemplate, style.sessionTitleTemplate, style.footerText].contains(where: { $0.count > limit }) {
                throw ValidationError.invalidValue("Titles and footer must be \(limit) characters or fewer")
            }
        case .sendTest:
            if let playerID, UUID(uuidString: playerID) == nil {
                throw ValidationError.invalidValue("Unknown player")
            }
        case .postClubRecap:
            break
        }
    }
}

struct AdminWebSweepRunReportPayload: Codable {
    let report: SweepRunReport
}

struct AdminWebRewindTermPayload: Codable {
    let label: String
    let count: Int
}

struct AdminWebRewindGuildPayload: Codable {
    let id: String
    let name: String
    let years: [Int]
    let year: Int
    let totalMessages: Int
    let totalWords: Int
    let activeDays: Int
    let busiestDay: String?
    let peakHour: String?
    let topUsers: [AdminWebRewindTermPayload]
    let topWords: [AdminWebRewindTermPayload]
    let topPhrases: [AdminWebRewindTermPayload]
    let topEmoji: [AdminWebRewindTermPayload]
}

/// Replay requests from the Rewind page. One typed handler rather than a
/// closure per route.
enum AdminWebRewindRequest: Sendable {
    case replay(guildID: String, period: ReplayPeriod)
    case member(guildID: String, userID: String, period: ReplayPeriod)
    case phrase(guildID: String, phrase: String)
    case recaps
    case updateRecap(AdminWebRewindRecapUpdate)
    case postRecap(guildID: String, period: ReplayPeriod)
    case recipients(guildID: String, period: ReplayPeriod)
    case sendDMs(guildID: String, period: ReplayPeriod)
}

enum AdminWebRewindResult: Sendable {
    case replay(ServerReplay)
    case member(PersonalReplay)
    case phrase(AdminWebRewindPhrasePayload)
    case recaps(AdminWebRewindRecapsPayload)
    case recipients(Int)
    case ok
    case failure(String)
}

struct AdminWebRewindPhrasePayload: Codable, Sendable {
    let phrase: String
    let total: Int
    let messages: Int
    let scanned: Int
    let firstSeen: Date?
    let lastSeen: Date?
    let byUser: [ServerReplay.Ranked]
    let byMonth: [ServerReplay.Ranked]
    let topChannel: String?
}

struct AdminWebRewindRecapsPayload: Codable, Sendable {
    struct Guild: Codable, Sendable {
        let id: String
        let name: String
        let channelID: String
        let monthly: Bool
        let yearly: Bool
        let lastMonthlyKey: String?
        let lastYearlyKey: String?
        let channels: [AdminWebSimpleOption]
        var personalDMs: Bool = false
        var onlyDMActiveMembers: Bool = true
    }
    let guilds: [Guild]
    /// Members who turned Replay DMs off.
    var dmOptOutCount: Int = 0
    var lastCatchUpAt: Date?
    /// Whether the archive keeps text, which the nightly catch-up needs.
    var catchUpAvailable: Bool = false
    var dmProgress: ReplayDMProgress?
    /// The months that have archived messages, newest first ("2026-09").
    let months: [String]
}

struct AdminWebRewindRecapUpdate: Codable, Sendable {
    let guildID: String
    let channelID: String
    let monthly: Bool
    let yearly: Bool
    var personalDMs: Bool?
    var onlyDMActiveMembers: Bool?
}

/// Read-only mirror of the native Rewind screen. Collection settings stay
/// native-only on purpose: switching on a message archive is not something the
/// web surface should be able to do remotely.
struct AdminWebRewindPayload: Codable {
    let generatedAt: Date
    let isEnabled: Bool
    let retainsContent: Bool
    let retentionDays: Int
    let messageCount: Int
    let diskBytes: Int
    let earliestDay: String?
    let latestDay: String?
    let guilds: [AdminWebRewindGuildPayload]

    static let empty = AdminWebRewindPayload(
        generatedAt: Date(),
        isEnabled: false,
        retainsContent: false,
        retentionDays: 0,
        messageCount: 0,
        diskBytes: 0,
        earliestDay: nil,
        latestDay: nil,
        guilds: []
    )
}

struct AdminWebAnalyticsPayload: Codable, Sendable {
    let generatedAt: Date
    let peakActivityLabel: String
    let metrics: [AdminWebAnalyticsMetricPayload]
    let dailyActivity: [AdminWebAnalyticsDayPayload]
    let hourlyActivity: [AdminWebAnalyticsHourPayload]
    let topUsers: [AdminWebAnalyticsTopUserPayload]
    let feed: [AdminWebAnalyticsFeedEntryPayload]
    let health: AdminWebAnalyticsHealthPayload
    let insights: [AdminWebAnalyticsInsightPayload]
    /// Who's around and what they use, from the command and voice logs.
    var community: AdminWebAnalyticsCommunityPayload = .init()
    /// The selected time window (`?period=7d|30d|365d`).
    var period: AdminWebAnalyticsPeriodPayload?

    static let empty = AdminWebAnalyticsPayload(
        generatedAt: Date(),
        peakActivityLabel: "Waiting for activity",
        metrics: [],
        dailyActivity: [],
        hourlyActivity: [],
        topUsers: [],
        feed: [],
        health: AdminWebAnalyticsHealthPayload(
            state: "healthy",
            detail: "Runtime analytics are waiting for the app state.",
            websocketLatencyMs: nil,
            reconnectCount: 0,
            activeTasks: 0,
            eventQueueDepth: 0,
            eventQueueLoad: 0,
            memoryText: "-"
        ),
        insights: []
    )
}

struct AdminWebAnalyticsCommunityPayload: Codable {
    struct Ranked: Codable {
        let title: String
        let count: Int
    }
    struct InVoice: Codable {
        let username: String
        let channelName: String
        let since: Date
    }
    var inVoice: [InVoice] = []
    var topCommands: [Ranked] = []
    var topCommandUsers: [Ranked] = []
    var topChannels: [Ranked] = []
    var topVoiceChannels: [Ranked] = []
}

struct AdminWebAnalyticsPeriodPayload: Codable {
    typealias Ranked = AdminWebAnalyticsCommunityPayload.Ranked
    struct Bucket: Codable {
        let label: String
        let start: Date
        let voiceSessions: Int
        let voiceMinutes: Int
        let commands: Int
        let recordings: Int
        let messages: Int
        let joins: Int
        let leaves: Int
    }
    struct Totals: Codable {
        let voiceSessions: Int
        let voiceSeconds: Int
        let averageSessionSeconds: Int
        let commands: Int
        let failedCommands: Int
        let messages: Int
        let joins: Int
        let leaves: Int
        let previousVoiceSessions: Int
        let previousVoiceSeconds: Int
        let previousCommands: Int
        let previousRecordings: Int
        let previousMessages: Int
    }
    struct VoiceUser: Codable {
        let name: String
        let seconds: Int
        let sessions: Int
        let inVoiceNow: Bool
    }
    struct Streak: Codable {
        let name: String
        let days: Int
    }
    struct RankPoint: Codable {
        let date: Date
        let score: Int
        let rankName: String?
    }
    struct RankSeries: Codable {
        let name: String
        let game: String
        let points: [RankPoint]
    }

    let period: String
    let label: String
    let buckets: [Bucket]
    let hourlyVoice: [Int]
    let hourlyMessages: [Int]
    let totals: Totals
    let topVoiceUsers: [VoiceUser]
    let voiceChannels: [Ranked]
    let topCommands: [Ranked]
    let topCommandUsers: [Ranked]
    let topPosters: [Ranked]
    let messageChannels: [Ranked]
    /// Admin sessions only: these are fragments of members' messages.
    let topWords: [Ranked]?
    let topEmoji: [Ranked]?
    let streak: Streak?
    let rankSeries: [RankSeries]
    let clipsByGame: [Ranked]
    /// Rewind is on and has archived something.
    let messagesAvailable: Bool
    let rewindEnabled: Bool
    /// Completed feature work in this period; absent on older servers.
    var featureUses: [String: Int]? = nil
}

struct AdminWebConfigPayload: Codable {
    struct Commands: Codable {
        let enabled: Bool
        let prefixEnabled: Bool
        let slashEnabled: Bool
        let prefix: String
    }

    struct AppleIntelligence: Codable {
        let localAIDMReplyEnabled: Bool
        let useAIInGuildChannels: Bool
        let allowDMs: Bool
    }

    struct WikiBridge: Codable {
        let enabled: Bool
        let enabledSources: Int
        let totalSources: Int
    }

    struct Patchy: Codable {
        let monitoringEnabled: Bool
        let enabledTargets: Int
        let totalTargets: Int
    }

    struct SwiftMesh: Codable {
        let mode: String
        let nodeName: String
        let leaderAddress: String
        let leaderPort: Int
        let listenPort: Int
        let workerOffloadEnabled: Bool
        let offloadAIReplies: Bool
        let offloadWikiLookups: Bool
        let autoReclaimAfterHours: Int
    }

    struct General: Codable {
        let autoStart: Bool
        let webUIEnabled: Bool
        let webUIBaseURL: String
        /// Bot install link; nil until the bot's application ID is known.
        var inviteURL: String?
        /// Read-only facts about the Mac running SwiftBot.
        var appVersion: String = ""
        var appBuild: String = ""
        var hostName: String = ""
        var osVersion: String = ""
        /// "Mac mini (M1, 2020) · 16 GB memory".
        var macModel: String = ""
    }

    struct UserTimezones: Codable {
        let mappings: [String: String]
        /// Server members, so the editor can show names instead of IDs.
        var members: [AdminWebMemberOption] = []
    }

    struct SwiftMiner: Codable {
        let enabled: Bool
        let paired: Bool
    }

    let commands: Commands
    let appleIntelligence: AppleIntelligence
    let wikiBridge: WikiBridge
    let patchy: Patchy
    let swiftMesh: SwiftMesh
    let general: General
    let userTimezones: UserTimezones
    let swiftMiner: SwiftMiner
    var highlighter: Highlighter?
    var discordStatus: DiscordStatusSettings?
    var botProfile: BotProfile?

    struct Highlighter: Codable {
        let paired: Bool
        let syncReplies: Bool
        let announcing: Bool
        let quotes: Bool
    }
}

// Only these fields can cross the web boundary. Addresses and pairing material stay on the Mac.
struct AdminWebHighlighterSettings: Codable, Equatable, Sendable {
    let guildID: String
    let channelID: String
    let announcing: Bool
    let quotes: Bool
    let credit: Bool
    let syncReplies: Bool
    let nearbyReplies: Bool
    let replyCredit: Bool

    init(_ value: HighlighterSettings) {
        guildID = value.guildID
        channelID = value.channelID
        announcing = value.notify
        quotes = value.quotes
        credit = value.credit
        syncReplies = value.syncReplies == true
        nearbyReplies = value.nearbyReplies == true
        replyCredit = value.replyCredit == true
    }

    func applying(to current: HighlighterSettings) -> HighlighterSettings {
        var draft = current
        draft.guildID = guildID
        draft.channelID = channelID
        draft.notify = announcing
        draft.quotes = quotes
        draft.credit = credit
        draft.syncReplies = syncReplies
        draft.nearbyReplies = nearbyReplies
        draft.replyCredit = replyCredit
        return draft
    }
}

// Keep addresses scoped to the administrator's integration editor. Never encode a key.
struct AdminWebHighlighterConnection: Codable, Equatable, Sendable {
    let server: String
    let replyServer: String

    init(_ value: HighlighterSettings) {
        server = value.jobsURL == nil ? "" : value.server
        replyServer = value.replyURL == nil ? "" : (value.replyServer ?? HighlighterSettings().server)
    }
}

struct AdminWebIntegrations: Encodable, Sendable {
    struct Provider: Encodable, Sendable {
        let id: String
        let name: String
        let enabled: Bool
        let configured: Bool
        let connected: Bool?
    }
    let highlighter: AdminWebHighlighterSettings
    let connection: AdminWebHighlighterConnection
    let lastReplySync: Date?
    let lastMinerContact: Date?
    let paired: Bool
    /// Omitted until Highlighter answers a check.
    let connected: Bool?
    let issues: [String]
    let swiftMiner: AdminWebConfigPayload.SwiftMiner
    let providers: [Provider]
    let servers: [AdminWebSimpleOption]
    let textChannelsByServer: [String: [AdminWebSimpleOption]]
}

struct AdminWebHighlighterRequest: Decodable, Sendable {
    enum Action: String, Decodable, Sendable { case save, check, status, scan, reel }
    let action: Action
    let current: AdminWebHighlighterSettings
    let settings: AdminWebHighlighterSettings?
    var currentConnection: AdminWebHighlighterConnection?
    var connection: AdminWebHighlighterConnection?
    var replyKey: String?
}

struct AdminWebConfigPatch: Codable {
    var discordStatus: DiscordStatusSettings?
    var botProfile: BotProfile?
    var commandsEnabled: Bool?
    var prefixCommandsEnabled: Bool?
    var slashCommandsEnabled: Bool?
    var prefix: String?
    var localAIDMReplyEnabled: Bool?
    var useAIInGuildChannels: Bool?
    var allowDMs: Bool?
    var aiActivityAnswersEnabled: Bool?
    var wikiBridgeEnabled: Bool?
    var patchyMonitoringEnabled: Bool?
    var clusterMode: String?
    var clusterNodeName: String?
    var clusterLeaderAddress: String?
    var clusterLeaderPort: Int?
    var clusterListenPort: Int?
    var clusterWorkerOffloadEnabled: Bool?
    var clusterOffloadAIReplies: Bool?
    var clusterOffloadWikiLookups: Bool?
    var clusterAutomaticHandbackEnabled: Bool?
    var clusterAutoReclaimAfterHours: Int?
    var autoStart: Bool?
    var musicLinkWatchEnabled: Bool?
    var musicLinkWatchChannelIDs: [String]?
    var userTimezones: [String: String]?
    var swiftMinerEnabled: Bool?
    var highlighterSyncReplies: Bool?
}

struct AdminWebCommandCatalogItem: Codable {
    let id: String
    let name: String
    let usage: String
    let description: String
    let category: String
    let surface: String
    let aliases: [String]
    let adminOnly: Bool
    let enabled: Bool
    let subcommands: [String]?
    let unavailableReason: String?
}

struct AdminWebMusicLinkWatchPayload: Codable {
    let isEnabled: Bool
    let channelIDs: [String]
    let servers: [AdminWebSimpleOption]
    let textChannelsByServer: [String: [AdminWebSimpleOption]]
}

struct AdminWebCommandCatalogPayload: Codable {
    let commandsEnabled: Bool
    let prefixCommandsEnabled: Bool
    let slashCommandsEnabled: Bool
    let items: [AdminWebCommandCatalogItem]
    let musicLinkWatch: AdminWebMusicLinkWatchPayload
}

/// The unified activity feed, as the native Activity view shows it.
struct AdminWebActivityPayload: Codable {
    struct Entry: Codable {
        let id: String
        let time: Date
        /// command / system / mesh / audit
        let kind: String
        /// info / ok / warning / error
        let level: String
        /// ActivityCategory raw value, for the row icon and the Gateway chip.
        let category: String
        let title: String
        let detail: String?
    }
    let entries: [Entry]
    let totalCount: Int
}

/// Who may sign in to the WebUI with Discord.
struct AdminWebAccessPayload: Codable {
    let restrictToListedUsers: Bool
    let allowedUserIDs: [String]
    let members: [AdminWebMemberOption]
    /// Password fallback is configured in the macOS app; shown so admins know
    /// there's a way back in.
    let localFallbackEnabled: Bool
    /// Server members can sign in to their own Replay and clips.
    var memberAccessEnabled = false
}

/// POST /api/access/members.
struct AdminWebMemberAccessUpdate: Codable {
    let enabled: Bool
}

struct AdminWebAccessUpdate: Codable {
    let restrictToListedUsers: Bool
    let allowedUserIDs: [String]

    enum GuardFailure: String, Error {
        case emptyList = "empty_list"
        case selfLockout = "self_lockout"
        case invalidID = "invalid_id"
    }

    var normalizedIDs: [String] {
        var seen = Set<String>()
        return allowedUserIDs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The lock-out guards. `editorUserID` is the signed-in admin; local
    /// fallback sessions (`local:`) aren't subject to the list.
    func validate(editorUserID: String) throws {
        let ids = normalizedIDs
        guard ids.allSatisfy({ $0.count >= 15 && $0.count <= 22 && $0.allSatisfy(\.isNumber) }) else { throw GuardFailure.invalidID }
        guard restrictToListedUsers else { return }
        guard !ids.isEmpty else { throw GuardFailure.emptyList }
        if !editorUserID.hasPrefix("local:"), !ids.contains(editorUserID) { throw GuardFailure.selfLockout }
    }
}

struct AdminWebCommandTogglePatch: Codable {
    let name: String
    let surface: String
    let enabled: Bool
}

struct AdminWebSimpleOption: Codable {
    let id: String
    let name: String
}

// MARK: - AI Bots payloads

/// Status, reply rules and memory for Apple Intelligence settings.
struct AdminWebAIBotsPayload: Codable {
    struct Capability: Codable {
        let id: String
        let title: String
        let description: String
        let icon: String
        let tint: String
        let status: String                            // "active" | "ready" | "off"
    }

    struct Conversation: Codable {
        let id: String
        let scopeID: String
        let scopeType: String                         // MemoryScopeType raw value
        let title: String
        let messageCount: Int
    }

    struct Memory: Codable {
        let totalMessages: Int
        let conversations: [Conversation]
    }

    let online: Bool
    /// "Private Cloud Compute" or "On-device · …"; nil when offline.
    var modelName: String?
    let replyScope: String
    let dmRepliesEnabled: Bool
    let guildMentionRepliesEnabled: Bool
    let allowDMs: Bool
    /// Replies can answer member activity questions from voice, Rewind's
    /// in-voice game presence, and message records.
    var activityAnswersEnabled = false
    let isFailoverManagedNode: Bool
    let capabilities: [Capability]
    let memory: Memory
}

/// One earlier turn in the AI Settings test conversation. The browser owns the
/// transcript; SwiftBot validates and uses it for one request, then discards it.
struct AdminWebAITryTurn: Codable {
    let role: String
    let content: String
}

/// One test reply without saving the browser's conversation.
struct AdminWebAITryRequest: Codable {
    let message: String
    let history: [AdminWebAITryTurn]?
    /// The signed-in admin's Discord ID, so "how much have I been in
    /// voice?" is about them. Set by the server, never by the page.
    var askerID: String?
}

struct AdminWebAITryResponse: Codable {
    let reply: String
    /// Verified activity facts that informed this reply, for the admin-only
    /// test conversation. Nil for ordinary model replies and no-data answers.
    let activityContext: String?
}

/// Clears one conversation's memory, or every conversation when both
/// fields are omitted.
struct AdminWebAIMemoryClearPatch: Codable {
    let scopeID: String?
    let scopeType: String?
}

// MARK: - Automations / Moderation payloads

/// Returned by GET /api/automations?category=... — everything the
/// frontend needs to render one tab's worth of UI.
struct AdminWebAutomationsPayload: Codable {
    let category: String                              // "automation" or "moderation"
    var rules: [Automations.Rule]
    let templates: [AdminWebAutomationTemplate]
    let serverContext: AdminWebAutomationServerContext
    let metrics: AdminWebAutomationMetrics
    /// Populated for the admin-only moderation page, newest first.
    var recentModeration: [AuditLogEntry] = []
    var scheduledEvents: [DiscordScheduledEvent] = []
    var servers: [AdminWebSimpleOption] = []
    var textChannelsByServer: [String: [AdminWebSimpleOption]] = [:]
    var eventErrors: [String: String] = [:]
    var history: [AutomationLogEntry] = []
    var diagnostics: [AutomationRunDiagnostic] = []

}

struct AdminWebAutomationTemplate: Codable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let tint: String                                  // "blue" | "green" | "purple" | "orange" | "red" | "indigo"
    let rule: Automations.Rule
}

struct AdminWebAutomationServerContext: Codable {
    let guildName: String?
    let guildId: String?
    let textChannels: [AdminWebSimpleOption]
    let voiceChannels: [AdminWebSimpleOption]
    let roles: [AdminWebSimpleOption]
}

struct AdminWebAutomationMetrics: Codable {
    let total: Int
    let enabled: Int
    let triggerKinds: Int
}

struct AdminWebAutomationRulePatch: Codable, Validatable {
    let rule: Automations.Rule

    func validate() throws {
        try rule.validate()
    }
}

struct AdminWebAutomationRuleIDPatch: Codable {
    let id: String
}

struct AdminWebAutomationDraftPatch: Codable {
    let prompt: String
    let category: Automations.Category
}

struct AdminWebAutomationDraftPayload: Codable {
    let rule: Automations.Rule?
    let error: String?
    let unavailableReason: String?
}

struct AdminWebWelcomeFlowPayload: Codable {
    let settings: WelcomeFlowSettings
    let serverContext: AdminWebAutomationServerContext
    let metrics: AdminWebWelcomeFlowMetrics
    /// The server's invites as last read from Discord, for the invite-role picker.
    var invites: [AdminWebWelcomeInvite] = []
}

struct AdminWebWelcomeInvite: Codable {
    let code: String
    let channelName: String?
    let uses: Int
}

struct AdminWebWelcomeFlowMetrics: Codable {
    let activeRules: Int
    let inviteRules: Int
    let safetyEnabled: Bool
}

struct AdminWebWelcomeFlowPatch: Codable, Validatable {
    let settings: WelcomeFlowSettings

    func validate() throws {
        // WelcomeFlowSettings validation
    }
}

struct AdminWebPatchyPayload: Codable {
    let monitoringEnabled: Bool
    let isCycleRunning: Bool
    let lastCycleAt: Date?
    let sourceKinds: [String]
    let targets: [PatchySourceTarget]
    let servers: [AdminWebSimpleOption]
    let textChannelsByServer: [String: [AdminWebSimpleOption]]
    let rolesByServer: [String: [AdminWebSimpleOption]]
    let steamAppNames: [String: String]
    /// SwiftMiner is paired and switched on, so it can be offered as a source.
    let swiftMinerLinked: Bool
    /// Games SwiftMiner has announced Drops for, newest first.
    let swiftMinerGames: [AdminWebSwiftMinerGame]
    let isFailoverManagedNode: Bool
    let botStatus: String
}

struct AdminWebSwiftMinerGame: Codable {
    let name: String
    let artworkURL: String?
    let latestCampaignName: String
    let latestEndsAt: String?
}

struct AdminWebSwiftMinerGameSearchPayload: Codable {
    let games: [SwiftMinerGameSearchResult]
}

struct AdminWebPatchyStatePatch: Codable {
    let monitoringEnabled: Bool?
}

struct AdminWebPatchyTargetPatch: Codable, Validatable {
    let target: PatchySourceTarget

    func validate() throws {
        // PatchySourceTarget validation
    }
}

struct AdminWebPatchyTargetEnabledPatch: Codable {
    let targetID: UUID
    let enabled: Bool
}

struct AdminWebPatchyTargetIDPatch: Codable {
    let targetID: UUID
}

struct AdminWebWikiBridgePayload: Codable {
    let enabled: Bool
    var answersQuestions: Bool = true
    let sources: [WikiSource]
    /// Keyed by source ID; sources nobody has used yet are missing.
    var usage: [String: WikiLookupUsageSummary] = [:]
    var reservedCommands: [String] = []
    var automaticLookup: Bool = false
    var inlineChannelIDs: [String] = []
    var channels: [AdminWebSimpleOption] = []
}

struct AdminWebWikiBridgeStatePatch: Codable {
    let enabled: Bool?
    var answersQuestions: Bool?
    var inlineChannelIDs: [String]?
}

struct AdminWebWikiDetectRequest: Codable {
    let baseURL: String
    var apiPath: String?
}

struct AdminWebWikiSourcePatch: Codable, Validatable {
    let source: WikiSource

    func validate() throws {
        let trimmedBase = source.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty else {
            throw ValidationError.invalidValue("Wiki base URL must not be empty.")
        }
        let prefixed = trimmedBase.lowercased().hasPrefix("https://") ? trimmedBase : (trimmedBase.lowercased().hasPrefix("http://") ? trimmedBase : "https://\(trimmedBase)")
        let validatedBase: URL
        do {
            validatedBase = try OutboundURLValidator.validatePublicHTTPSURL(prefixed, resolveDNS: false)
        } catch {
            throw ValidationError.unsafeURL(source.baseURL)
        }
        do {
            _ = try OutboundURLValidator.validatedRelativeURL(baseURL: validatedBase, relativePath: source.apiPath)
        } catch {
            throw ValidationError.unsafeURL(source.apiPath)
        }
    }
}

struct AdminWebWikiSourceIDPatch: Codable {
    let sourceID: UUID
}

/// Runs one lookup against an unsaved source draft, like the native
/// editor's Preview section, so the web editor can show the reply embed.
struct AdminWebWikiPreviewRequest: Codable {
    let source: WikiSource
    let query: String
}

/// Read-only mirror of the native Announcer tab's "Current State" panel.
///
/// `guildID` / `voiceChannelID` / `watchedTextChannelID` on the parent payload
/// are live session state that `activateAnnouncerConfig` rewrites on every
/// connect, so the web surfaces them here as status rather than as settings.
struct AdminWebAnnouncerLiveState: Codable {
    let isConnected: Bool
    var isTransitioning = false
    var hasFailed = false
    let connectionLabel: String
    let phaseLabel: String
    let listening: String
    let monitoredFeeds: String
    let queueDepth: Int
    let queueLabel: String
    let manualHold: String?
    let recovery: String?
}

struct AdminWebAnnouncerPayload: Codable {
    var configs: [AnnouncerVoiceChannelConfig]
    let servers: [AdminWebSimpleOption]
    let textChannelsByServer: [String: [AdminWebSimpleOption]]
    let voiceChannelsByServer: [String: [AdminWebSimpleOption]]
    let guildID: String
    let voiceChannelID: String
    let watchedTextChannelID: String
    let preferredVoiceIdentifier: String
    let textChannelSourceEnabled: Bool
    let autoConnect: Bool
    /// System and enabled local Kokoro voices for the Announcer voice picker.
    let installedVoices: [AdminWebSimpleOption]
    let liveState: AdminWebAnnouncerLiveState
    var customVoices: [String: String] = [:]
    var automaticVoiceIdentifier: String? = nil
}

struct AdminWebAnnouncerConfigUpsertPatch: Codable {
    let config: AnnouncerVoiceChannelConfig
}

struct AdminWebAnnouncerConfigTogglePatch: Codable {
    let id: String
    let enabled: Bool
}

struct AdminWebAnnouncerConfigDeletePatch: Codable {
    let id: String
}

struct AdminWebAnnouncerSettingsPatch: Codable {
    var voiceLinks: [String: String]?
    var guildID: String?
    var voiceChannelID: String?
    var watchedTextChannelID: String?
    var preferredVoiceIdentifier: String?
    var textChannelSourceEnabled: Bool?
    var autoConnect: Bool?
}

struct AdminWebMediaSourcePayload: Codable {
    let id: String
    let nodeName: String
    let sourceName: String
    let itemCount: Int
    /// "Recorded by": the member whose voice channel decides who's in its clips.
    var ownerID: String?
}

/// POST /api/media/game-match: Fix Match for a clip's game.
struct AdminWebMediaGameMatchPatch: Codable {
    /// One clip, by its library id; or, with `fromGame`, a whole game.
    var itemID: String?
    /// Every clip filed under this game, now and later.
    var fromGame: String?
    /// Empty returns the clip to the game its filename names.
    let gameName: String
    var steamAppID: String?
    /// Also every clip detected as the same game, now and later.
    var applyToDetected: Bool?
}

/// GET /api/media/game-search: titles to pick from in Fix Match.
struct AdminWebGameSearchResult: Codable {
    let name: String
    let steamAppID: String
}

/// POST /api/media/source-owner.
struct AdminWebMediaSourceOwnerPatch: Codable {
    let sourceID: String
    let userID: String
}

struct AdminWebMediaItemPayload: Codable {
    let id: String
    let nodeName: String
    let sourceName: String
    let gameName: String
    let fileName: String
    let relativePath: String
    let fileExtension: String
    let sizeBytes: Int64
    let modifiedAt: Date
    let thumbnailURL: String
    let streamURL: String
    /// Who was in voice with the recorder while it was recorded.
    var people: [AdminWebSimpleOption] = []
    /// The folder's "Recorded by" member, when one is set.
    var recordedByID: String?
    /// The game its filename names, before any Fix Match.
    var detectedGameName: String?
    /// An admin's Fix Match: "clip" for this clip alone, "detected" for
    /// every clip detected as its game; nil when the filename's game is used.
    var gameMatch: String?
    /// Retained metadata is visible during an outage but cannot start playback.
    var available: Bool? = nil
}

struct AdminWebMediaLibraryPayload: Codable {
    let generatedAt: Date
    let sources: [AdminWebMediaSourcePayload]
    let items: [AdminWebMediaItemPayload]
    let games: [String]
    /// One entry per game for the poster view, honouring the source and
    /// date filters but not the game filter.
    var gameSummaries: [AdminWebMediaGameSummary] = []
    let selectedSourceID: String?
    let selectedDateRange: String
    let selectedGame: String?
    let page: Int
    let pageSize: Int
    let totalItems: Int
    let totalPages: Int
    var coordinationStatus: String? = nil
}

struct AdminWebMediaGameSummary: Codable {
    let name: String
    let clipCount: Int
    let latestAt: Date?
    let totalBytes: Int64
}

struct AdminWebMediaPlaybackPatch: Codable {
    let sessionID: String
    let itemID: String
    let event: String
    let watchedSeconds: Int?
}

struct AdminWebSweepGlobalPausedPatch: Codable {
    let paused: Bool
}

struct AdminWebSweepPolicyEnabledPatch: Codable {
    let policyID: UUID
    let enabled: Bool
}

struct AdminWebSweepPolicyIDPatch: Codable {
    let policyID: UUID
    var simulationID: UUID?
    var confirmChannelID: String?
    var liveOnce: Bool?
}

struct AdminWebSweepScanPatch: Codable {
    var channelID: String?
    var automatic: Bool?
    var cancel: Bool?
}

struct AdminWebSweepSuggestionIDPatch: Codable {
    let suggestionID: UUID
}
