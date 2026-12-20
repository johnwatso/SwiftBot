import Foundation
import os
import WebAuthn
import Security
import RecordingsKit
import Network
import Darwin
import CryptoKit
import NIOCore
import NIOPosix
@preconcurrency import NIOSSL

// MARK: - Architecture Note
//
// AdminWebServer intentionally exposes only stateless HTTP endpoints.
// No WebSocket endpoints exist for the admin UI.
// Real-time events are handled internally via the Discord gateway WebSocket
// inside DiscordService.swift (outbound connection to Discord only).
//
// Authentication is the browser session cookie (swiftbot_admin_session),
// issued by Discord OAuth, a passkey, or the local fallback password.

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

private struct AdminWebDiscordUsersResponse: Codable {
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

actor AdminWebServer {
    struct RuntimeState: Equatable {
        var isEnabled: Bool
        var isListening: Bool
        var usesTLS: Bool
        var publicBaseURL: String
    }

    private enum OAuthError: LocalizedError {
        case invalidURL
        case tokenExchangeFailed(Int, String)
        case userFetchFailed(Int, String)
        case guildFetchFailed(Int, String)

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "Invalid Discord OAuth URL."
            case .tokenExchangeFailed(let status, let body):
                return "Token exchange failed (\(status)): \(body)"
            case .userFetchFailed(let status, let body):
                return "User fetch failed (\(status)): \(body)"
            case .guildFetchFailed(let status, let body):
                return "Guild fetch failed (\(status)): \(body)"
            }
        }
    }

    struct Configuration: Equatable {
        struct HTTPSConfiguration: Equatable {
            var certificatePath: String
            var privateKeyPath: String
            var hostOverride: String?
            var reloadToken: String
        }

        var enabled: Bool
        var bindHost: String
        var port: Int
        var publicBaseURL: String
        var https: HTTPSConfiguration?
        /// When true, the server refuses to start if `https` is nil. Prevents
        /// the admin panel from accidentally serving over plain HTTP.
        var requireHTTPS: Bool = false
        var requireProxyHTTPS = false
        var discordOAuth: OAuthProviderSettings
        var localAuthEnabled: Bool
        var localAuthUsername: String
        var localAuthPassword: String
        var redirectPath: String
        var allowedUserIDs: [String]
        var devFeaturesEnabled: Bool
        /// Server members who aren't admins can sign in to a member-only view.
        var memberAccessEnabled: Bool = false
    }

    private struct HTTPRequest {
        let method: String
        let target: String
        let path: String
        let query: [String: String]
        let headers: [String: String]
        let body: Data
        var peerIP: String? = nil
    }

    private enum Role: String, Codable {
        case admin
        case viewer
        /// A server member: their own Replay and clips, nothing else. Kept
        /// to the member routes by the gate at the top of `process`.
        case member
    }

    private struct Session: Codable {
        let id: String
        let userID: String
        let username: String
        let globalName: String?
        let discriminator: String?
        let avatar: String?
        let csrfToken: String
        let expiresAt: Date
        // Hex SHA256 of the User-Agent header captured at login. Empty if no UA was
        // sent, in which case binding is not enforced.
        var userAgentHash: String? = nil
        var role: Role = .admin
        /// Members: the connected servers they belonged to at sign-in, which
        /// scopes what they can see.
        var guildIDs: [String]? = nil
        var signInMethod: String? = nil
        // Secrets remain in the Keychain-backed session store. Never exposed to clients.
        var discordRefreshToken: String? = nil
    }

    private struct PendingState {
        let value: String
        let expiresAt: Date
        let codeVerifier: String?
        /// When set, this OAuth flow authenticates a companion app's user
        /// (e.g. SwiftMiner's web dashboard): on success we redirect here with
        /// a short-lived signed identity assertion instead of creating an
        /// admin session.
        var companionReturnURL: String? = nil
    }

    private struct DiscordUser {
        let id: String
        let username: String
        let globalName: String?
        let discriminator: String?
        let avatar: String?
        let mfaEnabled: Bool
    }

    private struct DiscordGuildSummary {
        let id: String
        let owner: Bool?
        let permissions: String?
    }

    private let encoder = JSONEncoder()
    private let apiEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private let decoder = JSONDecoder()
    private let apiDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
    private var config = Configuration(
        enabled: false,
        bindHost: "127.0.0.1",
        port: 38888,
        publicBaseURL: "",
        https: nil,
        discordOAuth: OAuthProviderSettings(),
        localAuthEnabled: false,
        localAuthUsername: "admin",
        localAuthPassword: "",
        redirectPath: "/auth/discord/callback",
        allowedUserIDs: [],
        devFeaturesEnabled: false
    )
    private var oauthURLSession = URLSession.shared
    private var persistAuthenticationState = true
    private var passkeyState = PasskeyState()
    private var passkeyChallenges: [String: PasskeyChallenge] = [:]
    private var passkeyUsersInFlight: Set<String> = []
    private var passkeyRequestBuckets: [String: [Date]] = [:]
    /// Anonymous Discord sign-in starts per client, so one visitor cannot
    /// fill `pendingStates` (each start allocates a state and PKCE verifier).
    private var oauthStartBuckets: [String: [Date]] = [:]
    private let maxPendingOAuthStates = 1_000
    private let oauthStartsPerClientPerMinute = 30
    /// Distinct HLS seek offsets are expensive because each admitted offset can
    /// start a hardware encoder. Key the rolling budget by the stable account,
    /// not its renewable session or media token, while letting playlist/segment
    /// retries for an already admitted offset continue normally.
    private var mediaSeekStarts: [String: [String: Date]] = [:]
    private let mediaSeekStartsPerAccountPerMinute = 8
    private let maxTrackedMediaSeekAccounts = 1_000
    private var mediaSeekNow: @Sendable () -> Date = { Date() }
    /// Analytics takes seconds to build (Rewind and media scans), so recent
    /// results are reused and concurrent requests share one build instead of
    /// piling up and starving /api/overview.
    private struct AnalyticsCacheKey: Hashable {
        let period: AnalyticsPeriod
        let includeMessageText: Bool
    }
    private static let analyticsCacheLifetime: TimeInterval = 30
    private var analyticsCache: [AnalyticsCacheKey: (payload: AdminWebAnalyticsPayload, builtAt: Date)] = [:]
    private var analyticsInFlight: [AnalyticsCacheKey: Task<AdminWebAnalyticsPayload, Never>] = [:]
    // The tunnel and the LAN share sessions and routes, but never transport trust.
    private enum Transport { case loopback, tls, nioTest }
    @TaskLocal private static var transport: Transport = .loopback
    private typealias TLSListener = (channel: Channel, group: MultiThreadedEventLoopGroup)
    private var localListener: TLSListener?
    private var localGeneration = UUID()

    struct MinerRoute: Equatable, Sendable {
        var hostname: String
        var port: Int
    }

    struct LocalRoute: Equatable, Sendable {
        let hostname: String
        let address: String
        let miner: MinerRoute?

        func accepts(local: String?, peer: String?) -> Bool {
            local == address && AdminWebServer.isLocalNetworkOrLoopbackPeer(peer)
        }

        var hostnames: [String] { [hostname] + (miner.map { [$0.hostname] } ?? []) }

        /// Only report what the system resolver on this Mac sees. A browser
        /// running its own DNS service can still select a different endpoint.
        func unresolvedNames(lookup: (String) -> Set<String> = Self.resolve) -> [String] {
            hostnames.filter { lookup($0) != [address] }
        }

        private static func resolve(_ name: String) -> Set<String> {
            var addresses = Set<String>()
            var results: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(name, nil, nil, &results) == 0, let results else { return [] }
            defer { freeaddrinfo(results) }
            var cursor: UnsafeMutablePointer<addrinfo>? = results
            while let entry = cursor {
                defer { cursor = entry.pointee.ai_next }
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(entry.pointee.ai_addr, entry.pointee.ai_addrlen, &buffer,
                               socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                    addresses.insert(String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self))
                }
            }
            return addresses
        }
    }

    private var listener: NWListener?
    private var nioChannel: Channel?
    private var nioGroup: MultiThreadedEventLoopGroup?
    private var activePublicBaseURL = ""
    private var activeTransportUsesTLS = false
    private var statusProvider: (@Sendable () async -> AdminWebStatusPayload)?
    private var overviewProvider: (@Sendable () async -> AdminWebOverviewPayload)?
    private var analyticsProvider: (@Sendable (AnalyticsPeriod, Bool) async -> AdminWebAnalyticsPayload)?
    private var rewindProvider: (@Sendable () async -> AdminWebRewindPayload)?
    private var connectedGuildIDsProvider: (@Sendable () async -> Set<String>)?
    private var currentPrefixProvider: (@Sendable () async -> String)?
    private var updatePrefix: (@Sendable (String) async -> Bool)?
    private var configProvider: (@Sendable () async -> AdminWebConfigPayload)?
    private var integrationsProvider: (@Sendable () async -> AdminWebIntegrations?)?
    private var highlighterHandler: (@Sendable (AdminWebHighlighterRequest) async -> (Bool, String))?
    private var updateConfig: (@Sendable (AdminWebConfigPatch) async -> Bool)?
    private var commandCatalogProvider: (@Sendable () async -> AdminWebCommandCatalogPayload)?
    private var updateCommandEnabled: (@Sendable (String, String, Bool) async -> Bool)?
    private var automationsProvider: (@Sendable (Automations.Category) async -> AdminWebAutomationsPayload)?
    private var upsertAutomation: (@Sendable (Automations.Rule) async -> Bool)?
    private var deleteAutomation: (@Sendable (String) async -> Bool)?
    private var toggleAutomation: (@Sendable (String) async -> Bool)?
    private var draftAutomation: (@Sendable (String, Automations.Category) async -> AdminWebAutomationDraftPayload)?
    private var welcomeFlowProvider: (@Sendable () async -> AdminWebWelcomeFlowPayload)?
    private var updateWelcomeFlow: (@Sendable (WelcomeFlowSettings) async -> Bool)?
    private var voicePreviewActive = false
    private var nextVoicePreview = ContinuousClock.now
    private var announcerLiveProvider: (@Sendable () async -> AdminWebAnnouncerLiveState?)?
    private var announcerProvider: (@Sendable () async -> AdminWebAnnouncerPayload)?
    typealias CustomVoiceEditor = @Sendable (AnnouncerCustomVoiceEdit) async throws -> [String: String]
    private var editCustomVoice: CustomVoiceEditor?
    private var upsertAnnouncerConfig: (@Sendable (AnnouncerVoiceChannelConfig) async -> Bool)?
    private var deleteAnnouncerConfig: (@Sendable (String) async -> Bool)?
    private var toggleAnnouncerConfig: (@Sendable (String, Bool) async -> Bool)?
    private var updateAnnouncerSettings: (@Sendable (AdminWebAnnouncerSettingsPatch) async throws -> Bool)?
    private var disconnectAnnouncer: (@Sendable () async -> Bool)?
    private var patchyProvider: (@Sendable () async -> AdminWebPatchyPayload)?
    private var updatePatchyState: (@Sendable (AdminWebPatchyStatePatch) async -> Bool)?
    private var createPatchyTarget: (@Sendable () async -> PatchySourceTarget?)?
    private var updatePatchyTarget: (@Sendable (PatchySourceTarget) async -> Bool)?
    private var setPatchyTargetEnabled: (@Sendable (UUID, Bool) async -> Bool)?
    private var deletePatchyTarget: (@Sendable (UUID) async -> Bool)?
    private var sendPatchyTestTarget: (@Sendable (UUID) async -> PatchyTestOutcome)?
    private var pullPatchyTarget: (@Sendable (UUID) async -> Bool)?
    private var searchSwiftMinerGames: (@Sendable (String) async -> Result<[SwiftMinerGameSearchResult], Error>)?
    private var runPatchyCheckNow: (@Sendable () async -> Bool)?
    private var aiBotsProvider: (@Sendable () async -> AdminWebAIBotsPayload)?
    private var clearAIMemory: (@Sendable (AdminWebAIMemoryClearPatch) async -> Bool)?
    private var tryAIReply: (@Sendable (AdminWebAITryRequest) async -> AdminWebAITryResponse?)?
    private var wikiBridgeProvider: (@Sendable () async -> AdminWebWikiBridgePayload)?
    private var updateWikiBridgeState: (@Sendable (AdminWebWikiBridgeStatePatch) async -> Bool)?
    private var createWikiSource: (@Sendable () async -> WikiSource?)?
    private var updateWikiSource: (@Sendable (WikiSource) async -> Bool)?
    private var setWikiSourceEnabled: (@Sendable (UUID, Bool) async -> Bool)?
    private var setWikiSourcePrimary: (@Sendable (UUID) async -> Bool)?
    private var testWikiSource: (@Sendable (UUID) async -> Bool)?
    /// Returns the preview JSON ({ embed, fields }), or nil when nothing matched.
    private var previewWikiSource: (@Sendable (AdminWebWikiPreviewRequest) async -> Data?)?
    private var detectWikiSite: (@Sendable (AdminWebWikiDetectRequest) async -> WikiSiteInfo?)?
    private var deleteWikiSource: (@Sendable (UUID) async -> Bool)?
    private var mediaLibraryProvider: (@Sendable ([String: String]) async -> AdminWebMediaLibraryPayload)?
    private var mediaStreamProvider: (@Sendable (String, String?, String?) async -> BinaryHTTPResponse?)?
    private var mediaHLSPlaylistProvider: (@Sendable (String, String?) async -> BinaryHTTPResponse?)?
    private var mediaHLSSegmentProvider: (@Sendable (String, String, String?) async -> BinaryHTTPResponse?)?
    private var mediaThumbnailProvider: (@Sendable (String) async -> BinaryHTTPResponse?)?
    private var mediaFrameProvider: (@Sendable (String, Double) async -> BinaryHTTPResponse?)?
    private var mediaExportStatusProvider: (@Sendable () async -> MediaExportStatus)?
    private var mediaExportJobsProvider: (@Sendable () async -> MediaExportJobsPayload)?
    private var mediaPlaybackRecorder: (@Sendable (AdminWebMediaPlaybackPatch) async -> Bool)?
    private var mediaClipExportStarter: (@Sendable (MediaExportClipRequest) async -> MediaExportJobResponse)?
    private var mediaMultiViewExportStarter: (@Sendable (MediaExportMultiViewRequest) async -> MediaExportJobResponse)?
    private var sweepProvider: (@Sendable () async -> AdminWebSweepPayload)?
    private var gameTrackerProvider: (@Sendable () async -> AdminWebGameTrackerPayload)?
    private var gameTrackerCheckRunner: (@Sendable () async -> Bool)?
    private var gameTrackerUpdater: (@Sendable (AdminWebGameTrackerUpdate) async -> Bool)?
    private var gameTrackerStylePreviewer: (@Sendable (GameAnnouncementStyle, UUID?) async -> AdminWebGameTrackerStylePreview)?
    /// Saves (token) or removes (nil) a provider credential; returns a
    /// `GameProviderCredentialResult` raw value.
    private var gameProviderCredentialUpdater: (@Sendable (String, String?) async -> String)?
    private var hostOperationRunner: (@Sendable (AdminWebHostOperation) async -> String?)?
    /// Live voice moderation returns nil when it completes, otherwise a
    /// human-readable problem that is safe to show in the WebUI.
    private var voiceMemberActionRunner: (@Sendable (AdminWebVoiceMemberAction) async -> String?)?
    private var automationSimulator: (@Sendable (AdminWebAutomationSimulationRequest) async -> AdminWebAutomationSimulationPayload?)?
    /// The same redacted diagnostic report as the native Activity › Export.
    private var activityReportProvider: (@Sendable () async -> String)?
    private var botPermissionsProvider: (@Sendable () async -> AdminWebBotPermissionsPayload)?
    private var updatesProvider: (@Sendable () async -> AdminWebUpdatesPayload?)?
    /// Credential changes need a sign-in this recent, since sessions last a day.
    private let credentialReauthWindow: TimeInterval = 15 * 60
    private var mediaGameArtworkProvider: (@Sendable (String) async -> BinaryHTTPResponse?)?
    private var accessProvider: (@Sendable () async -> AdminWebAccessPayload)?
    private var activityProvider: (@Sendable (Int) async -> AdminWebActivityPayload)?
    private var rewindHandler: (@Sendable (AdminWebRewindRequest) async -> AdminWebRewindResult)?
    private var accessUpdater: (@Sendable (AdminWebAccessUpdate) async -> Bool)?
    private var memberAccessUpdater: (@Sendable (Bool) async -> Bool)?
    private var setSweepGlobalPaused: (@Sendable (Bool) async -> Bool)?
    private var updateSweepPolicy: (@Sendable (SweepPolicy) async -> Bool)?
    private var deleteSweepPolicy: (@Sendable (UUID) async -> Bool)?
    private var setSweepPolicyEnabled: (@Sendable (UUID, Bool) async -> Bool)?
    private var runSweepPolicy: (@Sendable (AdminWebSweepPolicyIDPatch) async -> AdminWebSweepRunReportPayload?)?
    private var previewSweepPolicy: (@Sendable (UUID) async -> AdminWebSweepRunReportPayload?)?
    private var previewSweepDraft: (@Sendable (SweepPolicy) async -> AdminWebSweepRunReportPayload?)?
    private var scanSweepSuggestions: (@Sendable (AdminWebSweepScanPatch) async -> Bool)?
    private var dismissSweepSuggestion: (@Sendable (UUID) async -> Bool)?
    private var startBot: (@Sendable () async -> Bool)?
    private var stopBot: (@Sendable () async -> Bool)?
    private var refreshSwiftMesh: (@Sendable () async -> Bool)?
    private var swiftMeshProvider: (@Sendable () async -> AdminWebSwiftMeshPayload?)?
    /// (userID, servers a member may see or nil for an admin, guild, period).
    private var memberReplayProvider: (@Sendable (String, [String]?, String?, String?) async -> AdminWebMemberReplayPayload?)?
    /// The Discord message JSON SwiftBot would post for a shared music link.
    private var musicPreviewProvider: (@Sendable (String) async -> Data?)?
    private var musicPreviewCache: [String: (body: Data, builtAt: Date)] = [:]
    private var memberClipsProvider: (@Sendable (String, [String: String]) async -> AdminWebMediaLibraryPayload?)?
    private var memberMayPlay: (@Sendable (String, String) async -> Bool)?
    private var mediaPlaybackChoiceProvider: (@Sendable (String) async -> (quality: String, preparing: Bool)?)?
    private var recordingCommentsProvider: (@Sendable (String) async throws -> [RecordingComment]?)?
    private var recordingCommentWriter: (@Sendable (String, UUID, String, String, String) async throws -> RecordingComment?)?
    private var operatorsProvider: (@Sendable () async -> AdminWebOperatorsPayload?)?
    private var updateOperators: (@Sendable (AdminWebOperatorsPatch) async -> Bool)?
    private var sendOperatorTest: (@Sendable () async -> String?)?
    private var setMediaSourceOwner: (@Sendable (String, String) async -> Bool)?
    private var fixMediaGameMatch: (@Sendable (AdminWebMediaGameMatchPatch) async -> Bool)?
    private var pairBackup: (@Sendable (BackupPairingCommand, String) async -> BackupPairingResult)?
    private var runSwiftMeshAction: (@Sendable (AdminWebSwiftMeshAction) async -> String?)?
    private var communityProvider: (@Sendable (ExpressionViewer, AdminWebExpressionsAction) async throws -> ExpressionCommunity)?
    private var expressionsProvider: (@Sendable (String?) async -> AdminWebExpressionsPayload?)?
    private var soundUsageProvider: (@Sendable (String, Set<String>) async -> AdminWebSoundUsage?)?
    private var runExpressionsAction: (@Sendable (AdminWebExpressionsAction) async -> String?)?
    private var expressionVaultMediaProvider: (@Sendable (UUID) async -> (data: Data, mimeType: String)?)?
    private var expressionDownloadProvider: (@Sendable (String, String, String?) async -> (data: Data, mimeType: String, fileName: String)?)?
    private var expressionAnalyzeNamesProvider: (@Sendable (AdminWebExpressionsAnalyzeRequest) async -> AdminWebExpressionsAnalyzeResponse?)?
    private var swiftMinerWebhookHandler: (@Sendable ([String: String], Data) async -> (status: String, body: Data))?
    /// Registers a companion-app hostname (e.g. SwiftMiner's dashboard) on the
    /// Cloudflare tunnel. HMAC-authenticated inside the handler; fail-closed.
    private var swiftMinerTunnelHostnameHandler: (@Sendable ([String: String], Data) async -> (status: String, body: Data))?
    /// Read-only tunnel info (domain, readiness) for companion apps. No auth:
    /// it reveals only the public domain, which the tunnel URL itself exposes.
    private var swiftMinerTunnelInfoProvider: (@Sendable (Bool) async -> (status: String, body: Data))?
    /// Companion SSO config: the hostnames registered on the tunnel (allowed
    /// `return_to` targets) and the shared pairing secret used to sign identity
    /// assertions. Empty secret disables the flow (fail-closed).
    private var companionSSOConfigProvider: (@Sendable () async -> (hostnames: [String], secret: String))?
    private var discordUsersProvider: (@Sendable () async -> [AdminWebDiscordUser])?
    private var swiftMinerTestDMSender: (@Sendable (SwiftMinerDMRequest, String) async -> Bool)?
    private var swiftMinerContact: (@Sendable () async -> Void)?
    private var swiftMinerPairedProvider: (@Sendable () async -> Bool)?
    private var logger: (@Sendable (String) async -> Void)?
    /// Emits a structured audit event. (source, actor, action, detail, level).
    /// Hooked up by AppModel to feed the unified Activity Log.
    private var auditLogger: (@Sendable (String, String, String, String?, String) -> Void)?
    private var sessions: [String: Session] = [:]
    private var pendingStates: [String: PendingState] = [:]
    private let stateTTL: TimeInterval = 600
    private let sessionTTL: TimeInterval = 24 * 60 * 60
    private let sessionsDefaultsKey = "swiftbot.admin.web.sessions"
    private let sessionsKeychainAccount = "swiftbot.admin.web.sessions"
    private let signingKeyKeychainAccount = KeychainHelper.isRunningUnderXCTest
        ? "test-signing-key-\(UUID())" : "swiftbot.admin.web.signing-key"
    private var sessionStorageReady = true
    private var passkeyStorageReady = true
    private let maxHTTPRequestSize = 1_024 * 1_024
    private let mediaAccessTokenTTL: TimeInterval = 5 * 60
    private let maxConcurrentConnections = 128
    private let requestReadTimeout: TimeInterval = 15
    private var activeConnectionCount = 0
    private var cachedSigningKey: SymmetricKey?

    private struct RateLimitBucket {
        var failures: [Date] = []
        var lockedUntil: Date?
    }
    /// Failed-login buckets keyed by `<peerIP>|<lowercased-username>` so that an
    /// attacker rotating usernames from a single IP still hits the cap. When the
    /// peer IP is unknown (rare) we fall back to keying on the username alone.
    private var localLoginAttempts: [String: RateLimitBucket] = [:]
    private var localLoginIPAttempts: [String: RateLimitBucket] = [:]
    private let localLoginMaxTrackedKeys = 1_000
    private let loginFailureWindow: TimeInterval = 5 * 60
    private let loginFailureThreshold = 5
    private let loginLockoutDuration: TimeInterval = 15 * 60

    func configure(
        config: Configuration,
        statusProvider: @escaping @Sendable () async -> AdminWebStatusPayload,
        overviewProvider: @escaping @Sendable () async -> AdminWebOverviewPayload,
        analyticsProvider: @escaping @Sendable (AnalyticsPeriod, Bool) async -> AdminWebAnalyticsPayload,
        rewindProvider: @escaping @Sendable () async -> AdminWebRewindPayload,
        connectedGuildIDsProvider: @escaping @Sendable () async -> Set<String>,
        currentPrefixProvider: @escaping @Sendable () async -> String,
        updatePrefix: @escaping @Sendable (String) async -> Bool,
        configProvider: @escaping @Sendable () async -> AdminWebConfigPayload,
        integrationsProvider: @escaping @Sendable () async -> AdminWebIntegrations?,
        highlighterHandler: @escaping @Sendable (AdminWebHighlighterRequest) async -> (Bool, String),
        updateConfig: @escaping @Sendable (AdminWebConfigPatch) async -> Bool,
        commandCatalogProvider: @escaping @Sendable () async -> AdminWebCommandCatalogPayload,
        updateCommandEnabled: @escaping @Sendable (String, String, Bool) async -> Bool,
        automationsProvider: @escaping @Sendable (Automations.Category) async -> AdminWebAutomationsPayload,
        upsertAutomation: @escaping @Sendable (Automations.Rule) async -> Bool,
        deleteAutomation: @escaping @Sendable (String) async -> Bool,
        toggleAutomation: @escaping @Sendable (String) async -> Bool,
        draftAutomation: @escaping @Sendable (String, Automations.Category) async -> AdminWebAutomationDraftPayload,
        welcomeFlowProvider: @escaping @Sendable () async -> AdminWebWelcomeFlowPayload,
        updateWelcomeFlow: @escaping @Sendable (WelcomeFlowSettings) async -> Bool,
        announcerLiveProvider: @escaping @Sendable () async -> AdminWebAnnouncerLiveState?,
        announcerProvider: @escaping @Sendable () async -> AdminWebAnnouncerPayload,
        editCustomVoice: @escaping CustomVoiceEditor,
        upsertAnnouncerConfig: @escaping @Sendable (AnnouncerVoiceChannelConfig) async -> Bool,
        deleteAnnouncerConfig: @escaping @Sendable (String) async -> Bool,
        toggleAnnouncerConfig: @escaping @Sendable (String, Bool) async -> Bool,
        updateAnnouncerSettings: @escaping @Sendable (AdminWebAnnouncerSettingsPatch) async throws -> Bool,
        disconnectAnnouncer: @escaping @Sendable () async -> Bool,
        patchyProvider: @escaping @Sendable () async -> AdminWebPatchyPayload,
        updatePatchyState: @escaping @Sendable (AdminWebPatchyStatePatch) async -> Bool,
        createPatchyTarget: @escaping @Sendable () async -> PatchySourceTarget?,
        updatePatchyTarget: @escaping @Sendable (PatchySourceTarget) async -> Bool,
        setPatchyTargetEnabled: @escaping @Sendable (UUID, Bool) async -> Bool,
        deletePatchyTarget: @escaping @Sendable (UUID) async -> Bool,
        sendPatchyTestTarget: @escaping @Sendable (UUID) async -> PatchyTestOutcome,
        pullPatchyTarget: @escaping @Sendable (UUID) async -> Bool,
        searchSwiftMinerGames: (@Sendable (String) async -> Result<[SwiftMinerGameSearchResult], Error>)? = nil,
        runPatchyCheckNow: @escaping @Sendable () async -> Bool,
        aiBotsProvider: (@Sendable () async -> AdminWebAIBotsPayload)? = nil,
        clearAIMemory: (@Sendable (AdminWebAIMemoryClearPatch) async -> Bool)? = nil,
        tryAIReply: (@Sendable (AdminWebAITryRequest) async -> AdminWebAITryResponse?)? = nil,
        wikiBridgeProvider: @escaping @Sendable () async -> AdminWebWikiBridgePayload,
        updateWikiBridgeState: @escaping @Sendable (AdminWebWikiBridgeStatePatch) async -> Bool,
        createWikiSource: @escaping @Sendable () async -> WikiSource?,
        updateWikiSource: @escaping @Sendable (WikiSource) async -> Bool,
        setWikiSourceEnabled: @escaping @Sendable (UUID, Bool) async -> Bool,
        setWikiSourcePrimary: @escaping @Sendable (UUID) async -> Bool,
        testWikiSource: @escaping @Sendable (UUID) async -> Bool,
        previewWikiSource: (@Sendable (AdminWebWikiPreviewRequest) async -> Data?)? = nil,
        detectWikiSite: (@Sendable (AdminWebWikiDetectRequest) async -> WikiSiteInfo?)? = nil,
        deleteWikiSource: @escaping @Sendable (UUID) async -> Bool,
        mediaLibraryProvider: @escaping @Sendable ([String: String]) async -> AdminWebMediaLibraryPayload,
        mediaStreamProvider: @escaping @Sendable (String, String?, String?) async -> BinaryHTTPResponse?,
        mediaHLSPlaylistProvider: @escaping @Sendable (String, String?) async -> BinaryHTTPResponse?,
        mediaHLSSegmentProvider: @escaping @Sendable (String, String, String?) async -> BinaryHTTPResponse?,
        mediaThumbnailProvider: @escaping @Sendable (String) async -> BinaryHTTPResponse?,
        mediaFrameProvider: @escaping @Sendable (String, Double) async -> BinaryHTTPResponse?,
        mediaExportStatusProvider: @escaping @Sendable () async -> MediaExportStatus,
        mediaExportJobsProvider: @escaping @Sendable () async -> MediaExportJobsPayload,
        mediaPlaybackRecorder: @escaping @Sendable (AdminWebMediaPlaybackPatch) async -> Bool,
        mediaClipExportStarter: @escaping @Sendable (MediaExportClipRequest) async -> MediaExportJobResponse,
        mediaMultiViewExportStarter: @escaping @Sendable (MediaExportMultiViewRequest) async -> MediaExportJobResponse,
        gameTrackerProvider: @escaping @Sendable () async -> AdminWebGameTrackerPayload,
        gameTrackerCheckRunner: @escaping @Sendable () async -> Bool,
        gameTrackerUpdater: @escaping @Sendable (AdminWebGameTrackerUpdate) async -> Bool,
        gameTrackerStylePreviewer: (@Sendable (GameAnnouncementStyle, UUID?) async -> AdminWebGameTrackerStylePreview)? = nil,
        mediaGameArtworkProvider: @escaping @Sendable (String) async -> BinaryHTTPResponse?,
        accessProvider: @escaping @Sendable () async -> AdminWebAccessPayload,
        activityProvider: @escaping @Sendable (Int) async -> AdminWebActivityPayload,
        rewindHandler: @escaping @Sendable (AdminWebRewindRequest) async -> AdminWebRewindResult,
        accessUpdater: @escaping @Sendable (AdminWebAccessUpdate) async -> Bool,
        memberAccessUpdater: (@Sendable (Bool) async -> Bool)? = nil,
        sweepProvider: @escaping @Sendable () async -> AdminWebSweepPayload,
        setSweepGlobalPaused: @escaping @Sendable (Bool) async -> Bool,
        updateSweepPolicy: @escaping @Sendable (SweepPolicy) async -> Bool,
        deleteSweepPolicy: @escaping @Sendable (UUID) async -> Bool,
        setSweepPolicyEnabled: @escaping @Sendable (UUID, Bool) async -> Bool,
        runSweepPolicy: @escaping @Sendable (AdminWebSweepPolicyIDPatch) async -> AdminWebSweepRunReportPayload?,
        previewSweepPolicy: @escaping @Sendable (UUID) async -> AdminWebSweepRunReportPayload?,
        previewSweepDraft: @escaping @Sendable (SweepPolicy) async -> AdminWebSweepRunReportPayload?,
        scanSweepSuggestions: @escaping @Sendable (AdminWebSweepScanPatch) async -> Bool,
        dismissSweepSuggestion: @escaping @Sendable (UUID) async -> Bool,
        startBot: @escaping @Sendable () async -> Bool,
        stopBot: @escaping @Sendable () async -> Bool,
        refreshSwiftMesh: @escaping @Sendable () async -> Bool,
        swiftMeshProvider: (@Sendable () async -> AdminWebSwiftMeshPayload?)? = nil,
        memberReplayProvider: (@Sendable (String, [String]?, String?, String?) async -> AdminWebMemberReplayPayload?)? = nil,
        musicPreviewProvider: (@Sendable (String) async -> Data?)? = nil,
        memberClipsProvider: (@Sendable (String, [String: String]) async -> AdminWebMediaLibraryPayload?)? = nil,
        memberMayPlay: (@Sendable (String, String) async -> Bool)? = nil,
        mediaPlaybackChoiceProvider: (@Sendable (String) async -> (quality: String, preparing: Bool)?)? = nil,
        recordingCommentsProvider: (@Sendable (String) async throws -> [RecordingComment]?)? = nil,
        recordingCommentWriter: (@Sendable (String, UUID, String, String, String) async throws -> RecordingComment?)? = nil,
        operatorsProvider: (@Sendable () async -> AdminWebOperatorsPayload?)? = nil,
        updateOperators: (@Sendable (AdminWebOperatorsPatch) async -> Bool)? = nil,
        sendOperatorTest: (@Sendable () async -> String?)? = nil,
        setMediaSourceOwner: (@Sendable (String, String) async -> Bool)? = nil,
        fixMediaGameMatch: (@Sendable (AdminWebMediaGameMatchPatch) async -> Bool)? = nil,
        pairBackup: (@Sendable (BackupPairingCommand, String) async -> BackupPairingResult)? = nil,
        runSwiftMeshAction: (@Sendable (AdminWebSwiftMeshAction) async -> String?)? = nil,
        communityProvider: (@Sendable (ExpressionViewer, AdminWebExpressionsAction) async throws -> ExpressionCommunity)? = nil,
        expressionsProvider: (@Sendable (String?) async -> AdminWebExpressionsPayload?)? = nil,
        soundUsageProvider: (@Sendable (String, Set<String>) async -> AdminWebSoundUsage?)? = nil,
        runExpressionsAction: (@Sendable (AdminWebExpressionsAction) async -> String?)? = nil,
        expressionVaultMediaProvider: (@Sendable (UUID) async -> (data: Data, mimeType: String)?)? = nil,
        expressionDownloadProvider: (@Sendable (String, String, String?) async -> (data: Data, mimeType: String, fileName: String)?)? = nil,
        expressionAnalyzeNamesProvider: (@Sendable (AdminWebExpressionsAnalyzeRequest) async -> AdminWebExpressionsAnalyzeResponse?)? = nil,
        swiftMinerWebhookHandler: @escaping @Sendable ([String: String], Data) async -> (status: String, body: Data),
        swiftMinerTunnelHostnameHandler: (@Sendable ([String: String], Data) async -> (status: String, body: Data))? = nil,
        swiftMinerTunnelInfoProvider: (@Sendable (Bool) async -> (status: String, body: Data))? = nil,
        companionSSOConfigProvider: (@Sendable () async -> (hostnames: [String], secret: String))? = nil,
        discordUsersProvider: @escaping @Sendable () async -> [AdminWebDiscordUser],
        swiftMinerTestDMSender: @escaping @Sendable (SwiftMinerDMRequest, String) async -> Bool,
        swiftMinerContact: @escaping @Sendable () async -> Void,
        swiftMinerPairedProvider: @escaping @Sendable () async -> Bool,
        log: @escaping @Sendable (String) async -> Void
    ) async -> RuntimeState {
        self.statusProvider = statusProvider
        self.overviewProvider = overviewProvider
        self.analyticsProvider = analyticsProvider
        self.rewindProvider = rewindProvider
        self.connectedGuildIDsProvider = connectedGuildIDsProvider
        self.currentPrefixProvider = currentPrefixProvider
        self.updatePrefix = updatePrefix
        self.configProvider = configProvider
        self.integrationsProvider = integrationsProvider
        self.highlighterHandler = highlighterHandler
        self.updateConfig = updateConfig
        self.commandCatalogProvider = commandCatalogProvider
        self.updateCommandEnabled = updateCommandEnabled
        self.automationsProvider = automationsProvider
        self.upsertAutomation = upsertAutomation
        self.deleteAutomation = deleteAutomation
        self.toggleAutomation = toggleAutomation
        self.draftAutomation = draftAutomation
        self.welcomeFlowProvider = welcomeFlowProvider
        self.updateWelcomeFlow = updateWelcomeFlow
        self.announcerLiveProvider = announcerLiveProvider
        self.announcerProvider = announcerProvider
        self.editCustomVoice = editCustomVoice
        self.upsertAnnouncerConfig = upsertAnnouncerConfig
        self.deleteAnnouncerConfig = deleteAnnouncerConfig
        self.toggleAnnouncerConfig = toggleAnnouncerConfig
        self.updateAnnouncerSettings = updateAnnouncerSettings
        self.disconnectAnnouncer = disconnectAnnouncer
        self.patchyProvider = patchyProvider
        self.updatePatchyState = updatePatchyState
        self.createPatchyTarget = createPatchyTarget
        self.updatePatchyTarget = updatePatchyTarget
        self.setPatchyTargetEnabled = setPatchyTargetEnabled
        self.deletePatchyTarget = deletePatchyTarget
        self.sendPatchyTestTarget = sendPatchyTestTarget
        self.pullPatchyTarget = pullPatchyTarget
        self.searchSwiftMinerGames = searchSwiftMinerGames
        self.runPatchyCheckNow = runPatchyCheckNow
        self.aiBotsProvider = aiBotsProvider
        self.clearAIMemory = clearAIMemory
        self.tryAIReply = tryAIReply
        self.wikiBridgeProvider = wikiBridgeProvider
        self.updateWikiBridgeState = updateWikiBridgeState
        self.createWikiSource = createWikiSource
        self.updateWikiSource = updateWikiSource
        self.setWikiSourceEnabled = setWikiSourceEnabled
        self.setWikiSourcePrimary = setWikiSourcePrimary
        self.testWikiSource = testWikiSource
        self.previewWikiSource = previewWikiSource
        self.detectWikiSite = detectWikiSite
        self.deleteWikiSource = deleteWikiSource
        self.mediaLibraryProvider = mediaLibraryProvider
        self.mediaStreamProvider = mediaStreamProvider
        self.mediaHLSPlaylistProvider = mediaHLSPlaylistProvider
        self.mediaHLSSegmentProvider = mediaHLSSegmentProvider
        self.mediaThumbnailProvider = mediaThumbnailProvider
        self.mediaFrameProvider = mediaFrameProvider
        self.mediaExportStatusProvider = mediaExportStatusProvider
        self.mediaExportJobsProvider = mediaExportJobsProvider
        self.mediaPlaybackRecorder = mediaPlaybackRecorder
        self.mediaClipExportStarter = mediaClipExportStarter
        self.mediaMultiViewExportStarter = mediaMultiViewExportStarter
        self.sweepProvider = sweepProvider
        self.gameTrackerProvider = gameTrackerProvider
        self.gameTrackerCheckRunner = gameTrackerCheckRunner
        self.gameTrackerUpdater = gameTrackerUpdater
        self.gameTrackerStylePreviewer = gameTrackerStylePreviewer
        self.mediaGameArtworkProvider = mediaGameArtworkProvider
        self.accessProvider = accessProvider
        self.activityProvider = activityProvider
        self.rewindHandler = rewindHandler
        self.accessUpdater = accessUpdater
        self.memberAccessUpdater = memberAccessUpdater
        self.setSweepGlobalPaused = setSweepGlobalPaused
        self.updateSweepPolicy = updateSweepPolicy
        self.deleteSweepPolicy = deleteSweepPolicy
        self.setSweepPolicyEnabled = setSweepPolicyEnabled
        self.runSweepPolicy = runSweepPolicy
        self.previewSweepPolicy = previewSweepPolicy
        self.previewSweepDraft = previewSweepDraft
        self.scanSweepSuggestions = scanSweepSuggestions
        self.dismissSweepSuggestion = dismissSweepSuggestion
        self.startBot = startBot
        self.stopBot = stopBot
        self.refreshSwiftMesh = refreshSwiftMesh
        self.swiftMeshProvider = swiftMeshProvider
        self.memberReplayProvider = memberReplayProvider
        self.musicPreviewProvider = musicPreviewProvider
        self.memberClipsProvider = memberClipsProvider
        self.memberMayPlay = memberMayPlay
        self.mediaPlaybackChoiceProvider = mediaPlaybackChoiceProvider
        self.recordingCommentsProvider = recordingCommentsProvider
        self.recordingCommentWriter = recordingCommentWriter
        self.operatorsProvider = operatorsProvider
        self.updateOperators = updateOperators
        self.sendOperatorTest = sendOperatorTest
        self.setMediaSourceOwner = setMediaSourceOwner
        self.fixMediaGameMatch = fixMediaGameMatch
        self.pairBackup = pairBackup
        self.runSwiftMeshAction = runSwiftMeshAction
        self.communityProvider = communityProvider
        self.expressionsProvider = expressionsProvider
        self.soundUsageProvider = soundUsageProvider
        self.runExpressionsAction = runExpressionsAction
        self.expressionVaultMediaProvider = expressionVaultMediaProvider
        self.expressionDownloadProvider = expressionDownloadProvider
        self.expressionAnalyzeNamesProvider = expressionAnalyzeNamesProvider
        self.swiftMinerWebhookHandler = swiftMinerWebhookHandler
        self.swiftMinerTunnelHostnameHandler = swiftMinerTunnelHostnameHandler
        self.swiftMinerTunnelInfoProvider = swiftMinerTunnelInfoProvider
        self.companionSSOConfigProvider = companionSSOConfigProvider
        self.discordUsersProvider = discordUsersProvider
        self.swiftMinerTestDMSender = swiftMinerTestDMSender
        self.swiftMinerContact = swiftMinerContact
        self.swiftMinerPairedProvider = swiftMinerPairedProvider
        self.logger = log

        loadPersistedSessions()
        loadPasskeys()
        let previous = self.config
        self.config = config
        revokeSessionsOutsideAllowList(previous: previous.allowedUserIDs)
        if !config.memberAccessEnabled {
            let members = sessions.values.filter { $0.role == .member }
            if !members.isEmpty {
                members.forEach { sessions[$0.id] = nil }
                persistSessions()
            }
        }

        // Refresh the active public base URL so OAuth redirect URIs pick up config changes immediately.
        self.activePublicBaseURL = resolvedPublicBaseURL(usingTLS: activeTransportUsesTLS)

        if !config.enabled {
            await stop()
            return runtimeState()
        }

        let originRequired = config.https != nil || !config.requireHTTPS
        let needsRestart = (originRequired && listener == nil && nioChannel == nil)
            || previous.bindHost != config.bindHost
            || previous.port != config.port
            || previous.https != config.https
            || previous.requireHTTPS != config.requireHTTPS

        if needsRestart {
            await restart()
        } else {
            activePublicBaseURL = resolvedPublicBaseURL(usingTLS: activeTransportUsesTLS)
        }
        return runtimeState()
    }

    func stop() async {
        // Only log if something was actually running. Otherwise reconfigure /
        // settings-save flows that call `stop()` defensively spam the log with
        // "Admin Web UI stopped" lines even when the server was never up.
        let wasRunning = listener != nil || nioChannel != nil || localListener != nil
        listener?.cancel()
        listener = nil
        await stopNIOServer()
        await stopLocalHTTPS()
        activeTransportUsesTLS = false
        activePublicBaseURL = resolvedPublicBaseURL(usingTLS: false)
        pendingStates.removeAll()
        if wasRunning {
            await logger?("Admin Web UI stopped")
        }
    }

    func restartListener() async -> RuntimeState {
        guard config.enabled else {
            await stop()
            return runtimeState()
        }
        await restart()
        return runtimeState()
    }

    private func restart() async {
        listener?.cancel()
        listener = nil
        await stopNIOServer()

        if let httpsConfiguration = config.https {
            do {
                let tls = try await startTLSServer(httpsConfiguration, host: config.bindHost, port: config.port)
                nioChannel = tls.channel
                nioGroup = tls.group
                markListenerReady(usingTLS: true)
                await logger?("Admin Web UI listening on https://\(config.bindHost):\(config.port)")
                return
            } catch {
                // HTTPS was explicitly configured but the cert/key couldn't be loaded.
                // Falling back to HTTP would silently leak the admin cookie + credentials
                // on what the operator thought was a TLS-protected endpoint, so refuse.
                await logger?("Admin Web UI TLS failed: \(error.localizedDescription). Refusing to fall back to HTTP — fix the certificate paths and restart.")
                return
            }
        }

        // No HTTPS configured. Two gates before we'll serve cleartext:
        // 1. If the operator explicitly opted into HTTPS-only via the desktop GUI
        //    (`requireHTTPS`), refuse to start. This is not exposed in the Web UI,
        //    so the admin panel can't disable its own protection.
        if config.requireHTTPS {
            await logger?("Admin Web UI refusing to start: HTTPS is required (per desktop preferences) but no TLS configuration is present. Configure HTTPS or disable 'Require HTTPS' in the SwiftBot desktop app.")
            return
        }
        // 2. Allow cleartext only on loopback interfaces — never serve admin
        //    credentials/cookies in the clear on a routable address.
        guard isLoopbackBindHost(config.bindHost) else {
            await logger?("Admin Web UI refusing to start: bindHost \(config.bindHost) is not loopback and HTTPS is not configured. Configure HTTPS or change the bind host to 127.0.0.1.")
            return
        }

        await startPlainHTTPServer()
    }

    /// True if `host` is a loopback identifier where cleartext HTTP is acceptable
    /// (only this machine can reach it). Routable / wildcard hosts must use TLS.
    private func isLoopbackBindHost(_ host: String) -> Bool {
        let normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "127.0.0.1"
            || normalized == "::1"
            || normalized == "localhost"
            || normalized == "[::1]"
    }

    private func startPlainHTTPServer() async {
        do {
            let port = NWEndpoint.Port(rawValue: UInt16(config.port)) ?? NWEndpoint.Port(integerLiteral: 38888)
            // `NWListener(using:on:)` listens on every interface. Cleartext is
            // only allowed on loopback (see `restart()`), so pin the socket to
            // loopback too: before this the origin answered the whole LAN.
            // cloudflared, and a reverse proxy in OrbStack via
            // host.docker.internal, both arrive on loopback.
            let parameters = NWParameters.tcp
            let normalizedHost = config.bindHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let loopbackHost: NWEndpoint.Host = (normalizedHost == "::1" || normalizedHost == "[::1]") ? .ipv6(.loopback) : .ipv4(.loopback)
            parameters.requiredLocalEndpoint = .hostPort(host: loopbackHost, port: port)
            let listener = try NWListener(using: parameters)
            markListenerReady(usingTLS: false)
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { return }
                connection.start(queue: DispatchQueue.global(qos: .utility))
                Task {
                    await self.handleConnection(connection)
                }
            }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                Task {
                    switch state {
                    case .ready:
                        await self.markListenerReady(usingTLS: false)
                        await self.logger?("Admin Web UI listening on http://\(self.config.bindHost):\(self.config.port)")
                    case .failed(let error):
                        await self.logger?("Admin Web UI failed: \(error.localizedDescription)")
                    default:
                        break
                    }
                }
            }
            listener.start(queue: DispatchQueue.global(qos: .utility))
            self.listener = listener
        } catch {
            await logger?("Admin Web UI failed to start: \(error.localizedDescription)")
        }
    }

    nonisolated static func localHTTPSFailureDescription(_ error: Error) -> String {
        if let io = error as? NIOCore.IOError {
            if io.errnoCode == EADDRINUSE {
                return "Port 443 is in use. If a proxy handles HTTPS, turn on Reverse Proxy. Otherwise free port 443."
            }
            return "Couldn’t start local HTTPS on port 443. " + String(cString: strerror(io.errnoCode))
        }
        return "Check the local HTTPS certificate and port 443. " + error.localizedDescription
    }

    func stopLocalHTTPS() async {
        localGeneration = UUID()
        guard let old = localListener else { return }
        localListener = nil
        try? await old.channel.close().get()
        try? await shutdownEventLoopGroup(old.group)
    }

    /// macOS permits an unprivileged bind on 443 with INADDR_ANY. Reject
    /// sockets on every other destination and non-private peers before TLS.
    @discardableResult
    func startLocalHTTPS(_ certificate: Configuration.HTTPSConfiguration, route: LocalRoute, port: Int = 443) async throws -> Int {
        await stopLocalHTTPS()
        try Task.checkCancellation()
        let generation = localGeneration
        let tls = try await startTLSServer(certificate, host: "0.0.0.0", port: port, route: route, generation: generation)
        guard generation == localGeneration, !Task.isCancelled else {
            try? await tls.channel.close().get()
            try? await shutdownEventLoopGroup(tls.group)
            throw CancellationError()
        }
        localListener = tls
        return tls.channel.localAddress?.port ?? port
    }

    private func startTLSServer(_ httpsConfiguration: Configuration.HTTPSConfiguration, host: String, port: Int,
                                route: LocalRoute? = nil, generation: UUID? = nil) async throws -> TLSListener {
        let certificateChain = try NIOSSLCertificate
            .fromPEMFile(httpsConfiguration.certificatePath)
            .map { NIOSSLCertificateSource.certificate($0) }
        let privateKey = try NIOSSLPrivateKey(file: httpsConfiguration.privateKeyPath, format: .pem)
        let tlsConfiguration = TLSConfiguration.makeServerConfiguration(
            certificateChain: certificateChain,
            privateKey: .privateKey(privateKey)
        )
        let sslContext = try NIOSSLContext(configuration: tlsConfiguration)
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)

        do {
            let bootstrap = ServerBootstrap(group: group)
                .serverChannelOption(ChannelOptions.backlog, value: 256)
                .serverChannelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_REUSEADDR), value: 1)
                .childChannelOption(ChannelOptions.socket(IPPROTO_TCP, TCP_NODELAY), value: 1)
                .childChannelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_REUSEADDR), value: 1)
                .childChannelOption(ChannelOptions.maxMessagesPerRead, value: 16)
                .childChannelOption(ChannelOptions.recvAllocator, value: AdaptiveRecvByteBufferAllocator())
                .childChannelInitializer { channel in
                    do {
                        let peerIP = channel.remoteAddress?.ipAddress
                        if let route, !route.accepts(local: channel.localAddress?.ipAddress, peer: peerIP) {
                            return channel.close()
                        }
                        let tlsHandler = NIOSSLServerHandler(context: sslContext)
                        let idleHandler = IdleStateHandler(readTimeout: .seconds(Int64(self.requestReadTimeout)))
                        let httpHandler = AdminWebNIOHTTPHandler(
                            maxHTTPRequestSize: self.maxHTTPRequestSize,
                            requestReadTimeout: self.requestReadTimeout,
                            maxConcurrentConnections: self.maxConcurrentConnections,
                            processor: { requestData, streamSender in
                                await Self.$transport.withValue(.tls) {
                                    await self.process(requestData, peerIP: peerIP, localRoute: route,
                                                       generation: generation, streamSender: streamSender)
                                }
                            }
                        )
                        try channel.pipeline.syncOperations.addHandlers(tlsHandler, idleHandler, httpHandler)
                        return channel.eventLoop.makeSucceededFuture(())
                    } catch {
                        return channel.eventLoop.makeFailedFuture(error)
                    }
                }

            let channel = try await bootstrap.bind(host: host, port: port).get()
            return (channel, group)
        } catch {
            try? await shutdownEventLoopGroup(group)
            throw error
        }
    }

    private func stopNIOServer() async {
        if let channel = nioChannel {
            nioChannel = nil
            try? await channel.close().get()
        }

        if let group = nioGroup {
            nioGroup = nil
            try? await shutdownEventLoopGroup(group)
        }
    }

    private func shutdownEventLoopGroup(_ group: EventLoopGroup) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            group.shutdownGracefully { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func markListenerReady(usingTLS: Bool) {
        activeTransportUsesTLS = usingTLS
        activePublicBaseURL = resolvedPublicBaseURL(usingTLS: usingTLS)
    }

    private func runtimeState() -> RuntimeState {
        RuntimeState(
            isEnabled: config.enabled,
            isListening: listener != nil || nioChannel != nil || localListener != nil,
            usesTLS: nioChannel != nil || localListener != nil,
            publicBaseURL: activePublicBaseURL.isEmpty
                ? resolvedPublicBaseURL(usingTLS: config.https != nil)
                : activePublicBaseURL
        )
    }

    private func resolvedPublicBaseURL(usingTLS: Bool) -> String {
        let explicit = config.publicBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !explicit.isEmpty {
            return explicit
        }

        let scheme = usingTLS ? "https" : "http"
        let host = usingTLS ? (config.https?.hostOverride ?? config.bindHost) : config.bindHost
        let isDefaultPort = (usingTLS && config.port == 443) || (!usingTLS && config.port == 80)
        if isDefaultPort {
            return "\(scheme)://\(host)"
        }
        return "\(scheme)://\(host):\(config.port)"
    }

    private func handleConnection(_ connection: NWConnection) async {
        defer {
            connection.cancel()
            Task { self.releaseConnectionSlot() }
        }

        guard await acquireConnectionSlot() else {
            let response = httpResponse(
                status: "503 Service Unavailable",
                body: Data("{\"error\":\"server_busy\"}".utf8),
                contentType: "application/json; charset=utf-8",
                headers: ["Retry-After": "5"]
            )
            try? await send(response, over: connection)
            return
        }

        let peerIP = Self.peerIP(of: connection)
        do {
            let requestData = try await withReadTimeout(connection: connection) {
                try await self.receiveHTTPRequest(from: connection)
            }
            let response = await process(requestData, peerIP: peerIP, streamSender: { data in
                try await self.send(data, over: connection)
            })
            if !response.isEmpty { try await send(response, over: connection) }
        } catch {
            let response = httpResponse(
                status: "400 Bad Request",
                body: Data("{\"error\":\"bad_request\"}".utf8),
                contentType: "application/json; charset=utf-8"
            )
            try? await send(response, over: connection)
        }
    }

    /// Extract the remote peer's IP string from an accepted NWConnection, if any.
    nonisolated private static func peerIP(of connection: NWConnection) -> String? {
        switch connection.endpoint {
        case .hostPort(let host, _):
            switch host {
            case .ipv4(let addr):
                return addr.debugDescription
            case .ipv6(let addr):
                return addr.debugDescription
            case .name(let name, _):
                return name
            @unknown default:
                return nil
            }
        default:
            return nil
        }
    }

    private func acquireConnectionSlot() async -> Bool {
        if activeConnectionCount >= maxConcurrentConnections { return false }
        activeConnectionCount += 1
        return true
    }

    private func releaseConnectionSlot() {
        if activeConnectionCount > 0 { activeConnectionCount -= 1 }
    }

    /// On timeout we cancel the connection *before* throwing: `NWConnection.receive`
    /// does not observe Swift task cancellation, so without the explicit cancel the
    /// read child task would stay suspended on its continuation and the task group
    /// could never finish tearing down (the caller's `defer` cancel can't run until
    /// this returns).
    private func withReadTimeout<T: Sendable>(
        connection: NWConnection,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask { [requestReadTimeout] in
                try await Task.sleep(nanoseconds: UInt64(requestReadTimeout * 1_000_000_000))
                connection.cancel()
                throw NSError(domain: "AdminWebServer", code: 408, userInfo: [NSLocalizedDescriptionKey: "Request read timed out"])
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    private func receiveHTTPRequest(from connection: NWConnection) async throws -> Data {
        var buffer = Data()

        while true {
            let chunk = try await receiveChunk(from: connection)
            if chunk.isEmpty { break }
            buffer.append(chunk)

            if buffer.count > maxHTTPRequestSize {
                throw NSError(domain: "AdminWebServer", code: 1)
            }

            if let headerRange = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buffer[..<headerRange.upperBound]
                let contentLength = parseContentLength(headerData)
                let bodyLength = buffer.count - headerRange.upperBound
                if bodyLength >= contentLength {
                    return buffer
                }
            }
        }

        return buffer
    }

    private func receiveChunk(from connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(returning: Data())
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    private func send(_ data: Data, over connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            })
        }
    }

    private func parseContentLength(_ headerData: Data.SubSequence) -> Int {
        guard let text = String(data: Data(headerData), encoding: .utf8) else { return 0 }
        for line in text.split(separator: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:"),
               let value = lower.split(separator: ":").last,
               let count = Int(value.trimmingCharacters(in: .whitespaces)) {
                return min(max(count, 0), Int(Int32.max))
            }
        }
        return 0
    }

    private struct RecordingCommentPatch: Decodable {
        let id: UUID
        let text: String
    }

    private struct RecordingCommentsPayload: Encodable {
        let comments: [RecordingComment]
        let canComment: Bool
    }

    private func handleRecordingComments(_ request: HTTPRequest) async -> Data {
        // Comments require a real signed-in session, never a video URL grant.
        guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
        guard let token = request.query["id"], !token.isEmpty, token.utf8.count <= 4096 else {
            return jsonResponse(["error": "invalid_recording"], status: "400 Bad Request")
        }
        if session.role == .member, await memberMayPlay?(session.userID, token) != true {
            return jsonResponse(["error": "not_your_clip"], status: "403 Forbidden")
        }
        do {
            if request.method == "GET" {
                guard let provider = recordingCommentsProvider else {
                    return jsonResponse(["error": "comments_unavailable"], status: "503 Service Unavailable")
                }
                guard let comments = try await provider(token) else {
                    return jsonResponse(["error": "recording_not_found"], status: "404 Not Found")
                }
                return codableResponse(RecordingCommentsPayload(comments: comments, canComment: session.role != .viewer))
            }
            guard session.role != .viewer else { return forbiddenResponse() }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard request.body.count <= 16 * 1024,
                  let patch = try? decoder.decode(RecordingCommentPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            let text = patch.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.utf16.count <= 2000 else { throw RecordingCommentError.invalidText }
            guard let writer = recordingCommentWriter else {
                return jsonResponse(["error": "comments_unavailable"], status: "503 Service Unavailable")
            }
            guard let comment = try await writer(token, patch.id, session.userID, session.globalName ?? session.username, text) else {
                return jsonResponse(["error": "recording_not_found"], status: "404 Not Found")
            }
            await logger?("Recording comment saved: \(comment.id.uuidString) by \(session.userID)")
            return codableResponse(comment)
        } catch RecordingCommentError.invalidText {
            return jsonResponse(["error": "invalid_comment", "message": "Enter a comment of up to 2,000 characters."], status: "400 Bad Request")
        } catch RecordingCommentError.full {
            return jsonResponse(["error": "comments_full", "message": "The comment log is full. Existing comments have been kept."], status: "409 Conflict")
        } catch RecordingCommentError.conflictingRetry {
            return jsonResponse(["error": "comment_conflict", "message": "This comment ID has already been used."], status: "409 Conflict")
        } catch {
            return jsonResponse(["error": "comment_storage_failed", "message": "Comments couldn’t be read or saved. Try again shortly."], status: "503 Service Unavailable")
        }
    }

    private static let memberPlaybackPaths: Set<String> = [
        "/api/media/stream", "/api/media/download", "/api/media/hls", "/api/media/hls-segment",
        "/api/media/thumbnail", "/api/media/frame", "/api/media/game-art", "/api/media/game-details",
        "/api/media/playback"
    ]

    /// What a viewer may see of a rule: webhook steps lose their URL and body,
    /// which can carry the webhook's credential or private data.
    static func viewerProjection(_ rule: Automations.Rule) -> Automations.Rule {
        var projected = rule
        for index in projected.steps.indices where projected.steps[index].kind == .webhook {
            projected.steps[index].webhookUrl = nil
            projected.steps[index].webhookContent = nil
            projected.steps[index].webhookCredentialId = nil
        }
        return projected
    }

    private static func isMemberRoute(method: String, path: String) -> Bool {
        if method == "HEAD", ["/", "/index.html", "/health"].contains(path) { return true }
        if path == "/api/media/comments", ["GET", "POST"].contains(method) { return true }
        if path.hasPrefix("/api/member/") { return true }
        if path.hasPrefix("/auth/") { return true }
        switch path {
        case "/api/me", "/api/auth/options":
            return true
        default:
            // The page and its static files; never another API.
            return method == "GET" && !path.hasPrefix("/api/") && !path.hasPrefix("/v1/") && !path.hasPrefix("/media")
        }
    }

    private func requireRole(_ role: Role, session: Session) -> Bool {
        if session.role == .admin { return true }
        return session.role == role
    }

    private var meshRequestHandler: (@Sendable (Data, String?) async -> Data)?
    private var recordingRequestHandler: (@Sendable (Data, String?) async -> Data)?

    func setRecordingRequestHandler(_ handler: @escaping @Sendable (Data, String?) async -> Data) {
        recordingRequestHandler = handler
    }

    func setMeshRequestHandler(_ handler: @escaping @Sendable (Data, String?) async -> Data) {
        meshRequestHandler = handler
    }

    private func process(_ requestData: Data, peerIP: String? = nil,
                         localRoute: LocalRoute? = nil, generation: UUID? = nil,
                         streamSender: (@Sendable (Data) async throws -> Void)? = nil) async -> Data {
        guard var request = parseRequest(requestData) else {
            return httpResponse(status: "400 Bad Request", body: Data("Invalid request".utf8))
        }
        request.peerIP = peerIP
        if let route = localRoute {
            guard generation == localGeneration else { return Data() }
            let authority = request.headers["host"]?.lowercased() ?? ""
            if let miner = route.miner, authority == miner.hostname || authority == miner.hostname + ":443" {
                return await forwardMinerDashboard(request, to: miner)
            }
            guard authority == route.hostname || authority == route.hostname + ":443" else {
                return httpResponse(status: "421 Misdirected Request", body: Data())
            }
        }
        if request.path.hasPrefix("/v1/media/") {
            // Explicit read-only allowlist: exports must never inherit the
            // independent recording-serving permission.
            let paths: Set<String> = ["/v1/media/library", "/v1/media/playback", "/v1/media/stream",
                                      "/v1/media/thumbnail", "/v1/media/frame", "/v1/media/hls", "/v1/media/hls-segment"]
            guard request.method == "GET", paths.contains(request.path), let handler = recordingRequestHandler else {
                return httpResponse(status: "404 Not Found", body: Data())
            }
            return await handler(requestData, peerIP)
        }
        if request.path.hasPrefix("/v1/mesh/") || ["/cluster/status", "/cluster/register", "/cluster/ping"].contains(request.path) {
            guard let handler = meshRequestHandler else {
                return httpResponse(status: "404 Not Found", body: Data())
            }
            return await handler(requestData, peerIP)
        }

        if let refusal = proxyTransportResponse(request) { return refusal }
        pruneExpiredState()
        pruneExpiredSessions()

        // Browser edits must never bypass SwiftMesh failover ownership. The
        // native app may explicitly forward selected edits to the Primary,
        // but the WebUI has no such acknowledgement flow, so it is strictly
        // read-only on standby and worker nodes. Keep this at the router
        // boundary so new mutation endpoints cannot accidentally omit it.
        if !["GET", "HEAD"].contains(request.method),
           request.path.hasPrefix("/api/") {
            if let status = await statusProvider?(), status.isFailoverManagedNode {
                return jsonResponse(
                    ["error": "failover_managed", "message": "This node is managed by the active Primary and is read-only in WebUI."],
                    status: "409 Conflict"
                )
            }
        }

        if request.method == "GET" && request.path == config.redirectPath {
            return await handleDiscordCallback(request: request)
        }

        // Members only reach the page, sign-in and their own routes. One gate
        // here, rather than trusting every admin endpoint to check the role.
        let effectiveSession = authenticatedSession(for: request)
            ?? (Self.memberPlaybackPaths.contains(request.path) ? mediaSession(for: request) : nil)
        if let session = effectiveSession, session.role == .member,
           !Self.isMemberRoute(method: request.method, path: request.path) {
            // Playback is allowed only for clips this member is in.
            guard Self.memberPlaybackPaths.contains(request.path), ["GET", "HEAD"].contains(request.method) else {
                return jsonResponse(["error": "admins_only"], status: "403 Forbidden")
            }
            // Game art and Steam details aren't anyone's clips.
            if request.path != "/api/media/game-art" && request.path != "/api/media/game-details" {
                guard let token = request.query["id"], !token.isEmpty,
                      await memberMayPlay?(session.userID, token) == true else {
                    return jsonResponse(["error": "not_your_clip"], status: "403 Forbidden")
                }
            }
        }

        if request.path.hasPrefix("/auth/passkeys/") {
            return await handlePasskeys(request: request)
        }

        switch (request.method, request.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            return await serveBrowserIndex()
        case ("HEAD", "/"), ("HEAD", "/index.html"):
            // Uptime monitors and link checkers probe with HEAD.
            return headersOnly(await serveBrowserIndex())
        case ("GET", "/favicon.ico"), ("GET", "/favicon.png"):
            return serveAsset(named: "favicon", ext: "png")
        case ("GET", "/assets/EmojiGGLogo.svg"):
            return serveAsset(named: "EmojiGGLogo", ext: "svg", subdirectories: ["admin/assets"], headers: ["Cache-Control": "no-cache"])
        case ("GET", "/assets/MyInstantsLogo.png"), ("GET", "/assets/Highlighter-Default.png"), ("GET", "/assets/Highlighter-Dark.png"),
             ("GET", "/assets/SwiftMiner-Default.png"), ("GET", "/assets/SwiftMiner-Dark.png"):
            let name = URL(fileURLWithPath: request.path).deletingPathExtension().lastPathComponent
            return serveAsset(named: name, ext: "png", subdirectories: ["admin/assets"], headers: ["Cache-Control": "no-cache"])
        case ("GET", "/assets/AppIcon.png"):
            return serveAsset(named: "AppIcon", ext: "png")
        case ("GET", "/assets/SwiftBird.png"):
            return serveAsset(named: "SwiftBird", ext: "png")
        case ("GET", "/assets/SwiftBird3.png"):
            return serveAsset(named: "SwiftBird3", ext: "png")
        case ("GET", "/assets/lucide.min.js"):
            return serveAsset(named: "lucide.min", ext: "js")
        case ("GET", "/assets/hls.min.js"):
            return serveAsset(named: "hls.min", ext: "js")
        case ("GET", "/assets/node-role.js"):
            return serveAsset(named: "node-role", ext: "js")
        case ("GET", let path) where path.hasPrefix("/css/"):
            let filename = path.replacingOccurrences(of: "/css/", with: "")
            guard !filename.contains("/"), !filename.contains(".."),
                  filename.range(of: "^[a-z0-9-]+\\.css$", options: .regularExpression) != nil else {
                return httpResponse(status: "404 Not Found", body: Data("Not Found".utf8))
            }
            let stem = String(filename.dropLast(4))
            return serveAsset(named: stem, ext: "css", subdirectories: ["admin/css", "Resources/admin/css"], headers: ["Cache-Control": "no-cache"])
        case ("GET", let path) where path.hasPrefix("/js/components/"):
            let filename = path.replacingOccurrences(of: "/js/components/", with: "")
            guard !filename.contains("/"), !filename.contains(".."),
                  filename.range(of: "^[a-z0-9-]+\\.js$", options: .regularExpression) != nil else {
                return httpResponse(status: "404 Not Found", body: Data("Not Found".utf8))
            }
            let stem = String(filename.dropLast(3))
            return serveAsset(named: stem, ext: "js", subdirectories: ["admin/js/components", "Resources/admin/js/components"], headers: ["Cache-Control": "no-cache"])
        case ("GET", let path) where path.hasPrefix("/js/views/"):
            let filename = path.replacingOccurrences(of: "/js/views/", with: "")
            guard !filename.contains("/"), !filename.contains(".."),
                  filename.range(of: "^[a-z0-9-]+\\.js$", options: .regularExpression) != nil else {
                return httpResponse(status: "404 Not Found", body: Data("Not Found".utf8))
            }
            let stem = String(filename.dropLast(3))
            return serveAsset(named: stem, ext: "js", subdirectories: ["admin/js/views", "Resources/admin/js/views"], headers: ["Cache-Control": "no-cache"])
        case ("GET", let path) where path.hasPrefix("/js/"):
            let filename = path.replacingOccurrences(of: "/js/", with: "")
            guard !filename.contains("/"), !filename.contains(".."),
                  filename.range(of: "^[a-z0-9-]+\\.js$", options: .regularExpression) != nil else {
                return httpResponse(status: "404 Not Found", body: Data("Not Found".utf8))
            }
            let stem = String(filename.dropLast(3))
            return serveAsset(named: stem, ext: "js", subdirectories: ["admin/js", "Resources/admin/js"], headers: ["Cache-Control": "no-cache"])
        case ("GET", let path) where path.hasPrefix("/assets/games/"):
            let filename = path.replacingOccurrences(of: "/assets/games/", with: "")
            guard !filename.contains("/"), !filename.contains(".."),
                  filename.range(of: "^[a-z0-9-]+\\.png$", options: .regularExpression) != nil else {
                return httpResponse(status: "404 Not Found", body: Data("Not Found".utf8))
            }
            let stem = String(filename.dropLast(4))
            return serveAsset(named: stem, ext: "png", subdirectories: ["admin/games", "Resources/admin/games"])
        case ("GET", "/health"), ("HEAD", "/health"):
            let paired = await swiftMinerPairedProvider?() ?? false
            let response = jsonResponse(["status": "ok", "paired": paired])
            return request.method == "HEAD" ? headersOnly(response) : response
        case ("GET", "/live"):
            // Public liveness probe — no auth. Reveals only whether the bot
            // is currently connected to Discord, which any user could infer
            // by watching the bot in a server.
            //
            // Three states:
            //   online  — node is serving Discord traffic (Primary/Standalone, status=running).
            //   passive — node is connected but in Failover mode; gateway is open in
            //             passive mode (output muted), takes over on promotion.
            //   offline — node is not connected (stopped/reconnecting/etc.).
            //
            // Content-negotiated: browsers (Accept: text/html) get a styled
            // status page; everything else (curl, UptimeRobot, BetterStack,
            // k8s probes) gets the plain-text state for trivial scraping.
            let liveStatus = await statusProvider?()
            let botStatus = liveStatus?.botStatus ?? "stopped"
            let isRunning = botStatus == "running"
            let isStandby = (liveStatus?.clusterMode ?? "") == "Standby"
            // Standby with a running gateway is "passive" — connected to
            // Discord but with output muted. Reporting "online" here would lie
            // to uptime monitors; reporting "offline" would lie too. The
            // distinct "passive" state lets each monitor decide whether to
            // alert on it.
            let isPassive = isRunning && isStandby
            let isOnline = isRunning && !isStandby
            let rawName = liveStatus?.botUsername.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let botName = rawName.isEmpty || rawName == "OnlineBot" ? "SwiftBot" : rawName

            let plainBody: String
            let pageTitle: String
            let pageMessage: String
            let pageDetail: String
            let pageVariant: AuthStatusVariant
            if isOnline {
                plainBody = "online"
                pageTitle = "\(botName) is online ✓"
                pageMessage = "Connected to Discord and responding to events."
                pageDetail = "If you're seeing this page you've reached the live SwiftBot node successfully."
                pageVariant = .liveOnline
            } else if isPassive {
                plainBody = "passive"
                pageTitle = "\(botName) is on standby"
                pageMessage = "Connected to Discord in passive Failover mode. The bot does not send messages until this node is promoted to Primary."
                pageDetail = "If the Primary disappears, this node will take over automatically."
                pageVariant = .mfaRequired // amber/gold palette — informational, not an error
            } else {
                plainBody = "offline"
                pageTitle = "\(botName) is offline"
                pageMessage = "The bot is not currently connected to Discord."
                pageDetail = "The node is reachable but the bot itself is stopped or reconnecting. Check the dashboard for details."
                pageVariant = .error
            }

            let acceptHeader = request.headers["accept"] ?? ""
            if acceptHeader.contains("application/json") {
                return codableResponse(AdminWebLivePayload(
                    status: plainBody,
                    discordConnected: isRunning,
                    clusterMode: liveStatus?.clusterMode,
                    runtimeState: liveStatus?.runtimeState,
                    botUsername: botName,
                    generatedAt: Date(),
                    isFailoverManagedNode: liveStatus?.isFailoverManagedNode,
                    ruruHealth: liveStatus?.ruruHealth,
                    ruruLeaseValid: liveStatus?.ruruLeaseValid
                ))
            }

            let wantsHTML = acceptHeader.contains("text/html")
            if wantsHTML {
                return authStatusPageResponse(
                    status: "200 OK",
                    title: pageTitle,
                    eyebrow: "Status",
                    message: pageMessage,
                    detail: pageDetail,
                    actionTitle: "Open dashboard",
                    actionURL: "/",
                    variant: pageVariant
                )
            }
            return httpResponse(status: "200 OK", body: Data(plainBody.utf8))
        case ("GET", "/v1/users"):
            guard await companionRequestAllowed(request) else {
                return companionForbiddenResponse()
            }
            let users = (await discordUsersProvider?() ?? [])
                .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            return codableResponse(AdminWebDiscordUsersResponse(users: users))
        case ("POST", let path) where path.hasPrefix("/v1/users/") && path.hasSuffix("/dm/test"):
            let segments = path.split(separator: "/").map(String.init)
            // Expected: ["v1", "users", "<discordUserId>", "dm", "test"]
            guard await companionRequestAllowed(request) else {
                return companionForbiddenResponse()
            }
            guard segments.count == 5, Self.isDiscordSnowflake(segments[2]) else {
                return jsonResponse(["error": "invalid_path"], status: "400 Bad Request")
            }
            let discordUserId = segments[2]
            let dmRequest: SwiftMinerDMRequest
            if !request.body.isEmpty {
                do {
                    dmRequest = try JSONDecoder().decode(SwiftMinerDMRequest.self, from: request.body)
                } catch {
                    return jsonResponse(["error": "invalid_payload", "detail": error.localizedDescription], status: "400 Bad Request")
                }
            } else {
                dmRequest = SwiftMinerDMRequest(messageType: .linked)
            }
            await logger?("[SwiftMiner] DM request type=\(dmRequest.messageType.rawValue) debug=\(dmRequest.debug) for \(discordUserId)")
            let sent = await swiftMinerTestDMSender?(dmRequest, discordUserId) ?? false
            return jsonResponse(["ok": sent], status: sent ? "200 OK" : "502 Bad Gateway")
        case ("POST", "/webhooks/swiftminer/events"):
            guard let handler = swiftMinerWebhookHandler else {
                return jsonResponse(["error": "swiftminer_unavailable"], status: "503 Service Unavailable")
            }
            let result = await handler(request.headers, request.body)
            return httpResponse(status: result.status, body: result.body, contentType: "application/json; charset=utf-8")
        case ("GET", "/v1/tunnel/info"):
            guard let provider = swiftMinerTunnelInfoProvider else {
                return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
            }
            let host = request.headers["host"].flatMap { URLComponents(string: "http://" + $0)?.host }
            let local = Self.isLoopbackPeer(peerIP) && !isPublicTunnelRequest(request)
                && (host == "localhost" || Self.isLoopbackPeer(host))
                && request.headers["x-forwarded-for"] == nil && Self.transport == .loopback
            let result = await provider(local)
            return httpResponse(status: result.status, body: result.body, contentType: "application/json; charset=utf-8")
        case ("POST", "/v1/tunnel/hostnames"):
            // Companion-app (SwiftMiner) hostname registration. Reject requests
            // arriving over the public tunnel or non-loopback peers, then verify
            // the shared-secret HMAC inside the handler (fail-closed).
            guard Self.isLoopbackPeer(request.peerIP), !isPublicTunnelRequest(request) else {
                audit(
                    source: "Tunnel",
                    actor: rateLimitClientKey(request),
                    action: "Tunnel registration rejected",
                    detail: "POST /v1/tunnel/hostnames blocked from non-loopback or public tunnel ingress",
                    level: "warning"
                )
                return jsonResponse(
                    ["error": "tunnel_registration_local_only", "message": "Companion tunnel registration is only permitted from loopback on this Mac."],
                    status: "403 Forbidden"
                )
            }
            guard let handler = swiftMinerTunnelHostnameHandler else {
                return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
            }
            let result = await handler(request.headers, request.body)
            return httpResponse(status: result.status, body: result.body, contentType: "application/json; charset=utf-8")
        case ("GET", "/api/status"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            let payload = await statusProvider?() ?? AdminWebStatusPayload(
                botStatus: "stopped",
                botUsername: "SwiftBot",
                botAvatarURL: nil,
                connectedServerCount: 0,
                gatewayEventCount: 0,
                uptimeText: nil,
                webUIEnabled: false,
                webUIBaseURL: "",
                clusterMode: nil,
                runtimeState: nil,
                isFailoverManagedNode: false
            )
            return codableResponse(payload)
        case ("GET", "/api/overview"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            let payload = await overviewProvider?() ?? AdminWebOverviewPayload(
                metrics: [],
                cluster: AdminWebClusterPayload(connectedNodes: 0, leader: "Unavailable", mode: "standalone"),
                clusterNodes: [],
                activeVoice: [],
                recentVoice: [],
                recentCommands: [],
                botInfo: AdminWebBotInfoPayload(uptime: "--", errors: 0, state: "Stopped", cluster: nil)
            )
            return codableResponse(payload)
        case ("POST", "/api/voice/member/action"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let action = try? decoder.decode(AdminWebVoiceMemberAction.self, from: request.body),
                  Self.isDiscordSnowflake(action.guildID), Self.isDiscordSnowflake(action.userID) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard let runner = voiceMemberActionRunner else {
                return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
            }
            if let problem = await runner(action) {
                return jsonResponse(["error": "failed", "message": problem], status: "409 Conflict")
            }
            let verb = action.action == .disconnect ? "Disconnected voice member" : "Kicked voice member"
            audit(source: "Moderation", actor: actorLabel(session), action: verb,
                  detail: "user \(action.userID) in server \(action.guildID)", level: "ok")
            return jsonResponse(["ok": true])
        case ("GET", "/api/analytics"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            // Word and emoji counts are message fragments, so only admins get
            // them, matching /api/rewind.
            let payload = await cachedAnalytics(
                period: AnalyticsPeriod(query: request.query["period"]),
                includeMessageText: session.role == .admin
            )
            return codableResponse(payload)
        case ("GET", "/api/rewind/replay"), ("GET", "/api/rewind/member"), ("GET", "/api/rewind/phrase"), ("GET", "/api/rewind/recaps"), ("GET", "/api/rewind/recipients"):
            // Admin-only like /api/rewind: replays and phrase counts are built
            // from members' messages.
            guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
            guard requireRole(.admin, session: session) else { return forbiddenResponse() }
            let guildID = request.query["guild"] ?? ""
            let period = ReplayPeriod(key: request.query["period"] ?? "") ?? .year(Calendar.current.component(.year, from: Date()))
            let rewindRequest: AdminWebRewindRequest
            switch request.path {
            case "/api/rewind/replay": rewindRequest = .replay(guildID: guildID, period: period)
            case "/api/rewind/member": rewindRequest = .member(guildID: guildID, userID: request.query["user"] ?? "", period: period)
            case "/api/rewind/phrase": rewindRequest = .phrase(guildID: guildID, phrase: request.query["q"] ?? "")
            case "/api/rewind/recipients": rewindRequest = .recipients(guildID: guildID, period: period)
            default: rewindRequest = .recaps
            }
            return rewindResponse(await rewindHandler?(rewindRequest) ?? .failure("rewind_unavailable"))
        case ("POST", "/api/rewind/recaps/update"), ("POST", "/api/rewind/recaps/post"), ("POST", "/api/rewind/recaps/dm"):
            guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
            guard requireRole(.admin, session: session) else { return forbiddenResponse() }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            let result: AdminWebRewindResult
            if request.path == "/api/rewind/recaps/update" {
                guard let update = try? decoder.decode(AdminWebRewindRecapUpdate.self, from: request.body) else {
                    return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
                }
                result = await rewindHandler?(.updateRecap(update)) ?? .failure("rewind_unavailable")
                audit(source: "Web Config", actor: actorLabel(session), action: "Updated Replay recap drops",
                      detail: "monthly \(update.monthly ? "on" : "off") · yearly \(update.yearly ? "on" : "off")")
            } else {
                struct PostBody: Decodable { let guildID: String; let period: String }
                guard let body = try? decoder.decode(PostBody.self, from: request.body),
                      let period = ReplayPeriod(key: body.period) else {
                    return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
                }
                if request.path == "/api/rewind/recaps/dm" {
                    result = await rewindHandler?(.sendDMs(guildID: body.guildID, period: period)) ?? .failure("rewind_unavailable")
                    audit(source: "Web Config", actor: actorLabel(session), action: "Sent personal Replay DMs", detail: period.key)
                } else {
                    result = await rewindHandler?(.postRecap(guildID: body.guildID, period: period)) ?? .failure("rewind_unavailable")
                    audit(source: "Web Config", actor: actorLabel(session), action: "Posted a Replay recap", detail: period.key)
                }
            }
            return rewindResponse(result)
        case ("GET", "/api/rewind"):
            // Admin-only, unlike /api/analytics. Rewind's "top words" and "top
            // phrases" are verbatim fragments of members' messages, not
            // operational metrics — a viewer session should not read them, and
            // this endpoint is reachable over the public tunnel when that is on.
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            let payload = await rewindProvider?() ?? AdminWebRewindPayload.empty
            return codableResponse(payload)
        case ("GET", "/api/me"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            // Admins and members; a viewer session has no page to show.
            guard session.role == .admin || session.role == .member else {
                return forbiddenResponse()
            }
            return jsonResponse([
                "id": session.userID,
                "username": session.username,
                "globalName": session.globalName ?? "",
                "discriminator": session.discriminator ?? "",
                "avatar": session.avatar ?? "",
                "csrfToken": session.csrfToken,
                "role": session.role.rawValue,
                // For the Preferences page's account card.
                "signInMethod": session.signInMethod ?? (session.userID.hasPrefix("local:") ? "password" : "discord"),
                "sessionExpiresAt": ISO8601DateFormatter().string(from: session.expiresAt)
            ])
        case ("GET", "/api/media/access-token"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard let minted = mintMediaAccessToken(sessionID: session.id) else { return storageUnavailable() }
            return jsonResponse([
                "token": minted.token,
                "expiresAt": ISO8601DateFormatter().string(from: minted.expiresAt)
            ])
        case ("GET", "/api/settings"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            let prefix = await currentPrefixProvider?() ?? "/"
            return jsonResponse(["prefix": prefix])
        case ("GET", "/api/integrations"):
            guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
            guard requireRole(.admin, session: session) else { return forbiddenResponse() }
            guard let data = await integrationsProvider?() else {
                return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
            }
            return codableResponse(data)
        case ("POST", "/api/integrations/highlighter"):
            guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
            guard requireRole(.admin, session: session) else { return forbiddenResponse() }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let input = try? decoder.decode(AdminWebHighlighterRequest.self, from: request.body),
                  let highlighterHandler else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            let (ok, message) = await highlighterHandler(input)
            audit(source: "Web Config", actor: actorLabel(session), action: "Highlighter " + input.action.rawValue,
                  detail: ok ? "Completed" : "Failed")
            return jsonResponse(["ok": ok, "message": message], status: ok ? "200 OK" : "400 Bad Request")
        case ("GET", "/api/config"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            if let payload = await configProvider?() {
                return codableResponse(payload)
            }
            return jsonResponse(["error": "config_unavailable"], status: "503 Service Unavailable")
        case ("POST", "/api/settings/prefix"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard
                let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
                let prefix = body["prefix"] as? String,
                await updatePrefix?(prefix) == true
            else {
                return jsonResponse(["error": "invalid_prefix"], status: "400 Bad Request")
            }
            await logger?("Admin Web UI updated command prefix")
            audit(source: "Web Config", actor: actorLabel(session), action: "Updated command prefix", detail: prefix)
            return jsonResponse(["ok": true])
        case ("POST", "/api/config"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebConfigPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            if patch.discordStatus?.isValid == false {
                return jsonResponse(["error": "invalid_status", "message": "Check the triggers and enter 1–10 lines per situation, up to 128 characters each."], status: "400 Bad Request")
            }
            guard await updateConfig?(patch) == true else {
                return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
            }
            await logger?("Admin Web UI updated configuration")
            audit(source: "Web Config", actor: actorLabel(session), action: "Updated configuration")
            return jsonResponse(["ok": true])
        case ("GET", "/api/activity"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            let limit = min(1_000, max(1, Int(request.query["limit"] ?? "") ?? 400))
            if let payload = await activityProvider?(limit) {
                return codableResponse(payload)
            }
            return jsonResponse(["error": "activity_unavailable"], status: "503 Service Unavailable")
        case ("GET", "/api/activity/export"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard let report = await activityReportProvider?() else {
                return jsonResponse(["error": "activity_unavailable"], status: "503 Service Unavailable")
            }
            let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate, .withTime])
            return httpResponse(
                status: "200 OK",
                body: Data(report.utf8),
                headers: ["Content-Disposition": "attachment; filename=\"SwiftBot-Diagnostics-\(stamp).txt\""]
            )
        case ("GET", "/api/access"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            if let payload = await accessProvider?() {
                return codableResponse(payload)
            }
            return jsonResponse(["error": "access_unavailable"], status: "503 Service Unavailable")
        case ("POST", "/api/access/update"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let update = try? decoder.decode(AdminWebAccessUpdate.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            do {
                try update.validate(editorUserID: session.userID)
            } catch let failure as AdminWebAccessUpdate.GuardFailure {
                return jsonResponse(["error": failure.rawValue], status: "400 Bad Request")
            } catch {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await accessUpdater?(update) == true else {
                return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
            }
            audit(source: "Web Config", actor: actorLabel(session), action: "Updated sign-in access",
                  detail: update.restrictToListedUsers ? "Only \(update.normalizedIDs.count) listed people" : "Server managers")
            return jsonResponse(["ok": true])
        case ("POST", "/api/access/members"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let update = try? decoder.decode(AdminWebMemberAccessUpdate.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await memberAccessUpdater?(update.enabled) == true else {
                return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
            }
            audit(source: "Web Config", actor: actorLabel(session), action: update.enabled ? "Let server members sign in" : "Stopped member sign-in")
            return jsonResponse(["ok": true])
        case ("GET", "/api/music/preview"):
            // Runs the real lookup (oEmbed + Apple search), so admins only, and
            // cached so reopening the dialog doesn't search again.
            guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
            guard requireRole(.admin, session: session) else { return forbiddenResponse() }
            let link = (request.query["url"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !link.isEmpty, link.count <= 2048 else {
                return jsonResponse(["error": "missing_url", "message": "Paste a song link to preview."], status: "400 Bad Request")
            }
            musicPreviewCache = musicPreviewCache.filter { Date().timeIntervalSince($0.value.builtAt) < 600 }
            if let cached = musicPreviewCache[link] {
                return httpResponse(status: "200 OK", body: cached.body, contentType: "application/json; charset=utf-8")
            }
            guard let body = await musicPreviewProvider?(link) else {
                return jsonResponse(["error": "not_found", "message": "That isn’t a song link SwiftBot recognises, or it couldn’t be identified."], status: "404 Not Found")
            }
            if musicPreviewCache.count > 50 { musicPreviewCache.removeAll() }
            musicPreviewCache[link] = (body, Date())
            return httpResponse(status: "200 OK", body: body, contentType: "application/json; charset=utf-8")
        case ("GET", "/api/commands"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            if let payload = await commandCatalogProvider?() {
                return codableResponse(payload)
            }
            return jsonResponse(["error": "commands_unavailable"], status: "503 Service Unavailable")
        case ("POST", "/api/commands/toggle"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebCommandTogglePatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await updateCommandEnabled?(patch.name, patch.surface, patch.enabled) == true else {
                return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
            }
            await logger?("Admin Web UI toggled command \(patch.surface):\(patch.name) -> \(patch.enabled)")
            audit(source: "Web Config", actor: actorLabel(session), action: patch.enabled ? "Enabled command" : "Disabled command", detail: "\(patch.surface):\(patch.name)")
            return jsonResponse(["ok": true])
        // /api/actions/* (legacy block-builder rule endpoints) retired; the
        // current automations + moderation surfaces live under /api/automations.
        case ("GET", "/api/automations"), ("GET", "/api/events"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            let category: Automations.Category = request.path == "/api/events" ? .events : categoryParam(from: request)
            if category != .automation, !requireRole(.admin, session: session) {
                return forbiddenResponse()
            }
            if let provider = automationsProvider {
                var payload = await provider(category)
                if !requireRole(.admin, session: session) {
                    payload.history = []; payload.diagnostics = []
                    payload.scheduledEvents = []; payload.eventErrors = [:]
                    payload.servers = []; payload.textChannelsByServer = [:]
                    payload.rules = payload.rules.map(Self.viewerProjection)
                }
                return codableResponse(payload)
            }
            return jsonResponse(["error": "automations_unavailable"], status: "503 Service Unavailable")

        case ("POST", "/api/automations/upsert"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            do {
                let patch = try decoder.decode(AdminWebAutomationRulePatch.self, from: request.body)
                try patch.validate()
                guard await upsertAutomation?(patch.rule) == true else {
                    return jsonResponse(["error": "upsert_failed", "message": "Couldn’t save the automation. Check that Keychain is unlocked, then try again."], status: "400 Bad Request")
                }
                return jsonResponse(["ok": true])
            } catch {
                return jsonResponse(["error": "validation_failed", "message": error.localizedDescription], status: "400 Bad Request")
            }

        case ("POST", "/api/automations/validate"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            do {
                let patch = try decoder.decode(AdminWebAutomationRulePatch.self, from: request.body)
                try patch.validate()
                return jsonResponse(["ok": true])
            } catch {
                return jsonResponse(["error": "validation_failed", "message": error.localizedDescription], status: "400 Bad Request")
            }

        case ("POST", "/api/automations/delete"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebAutomationRuleIDPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await deleteAutomation?(patch.id) == true else {
                return jsonResponse(["error": "delete_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])

        case ("POST", "/api/automations/toggle"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebAutomationRuleIDPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await toggleAutomation?(patch.id) == true else {
                return jsonResponse(["error": "toggle_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])

        case ("POST", "/api/automations/simulate"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let body = try? decoder.decode(AdminWebAutomationSimulationRequest.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            do { try body.rule.validate() } catch { return jsonResponse(["error": "validation_failed", "message": error.localizedDescription], status: "400 Bad Request") }
            guard let payload = await automationSimulator?(body) else {
                return jsonResponse(["error": "simulation_unavailable"], status: "503 Service Unavailable")
            }
            return codableResponse(payload)

        case ("POST", "/api/automations/draft"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebAutomationDraftPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            let payload = await draftAutomation?(patch.prompt, patch.category)
                ?? AdminWebAutomationDraftPayload(rule: nil, error: "Automations drafting is unavailable.", unavailableReason: nil)
            return codableResponse(payload)

        case ("GET", "/api/announcer/live"):
            guard authenticatedSession(for: request) != nil else { return unauthorizedResponse() }
            // A status tick should never enumerate installed voices or rebuild channel lists.
            guard let state = await announcerLiveProvider?() else {
                return jsonResponse(["error": "announcer_unavailable"], status: "503 Service Unavailable")
            }
            return codableResponse(state)

        case ("GET", "/api/announcer"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            if var payload = await announcerProvider?() {
                if !requireRole(.admin, session: session) {
                    payload.customVoices = [:]
                }
                for i in payload.configs.indices {
                    payload.configs[i].preferredVoiceIdentifier = ""
                    payload.configs[i].memberVoices = [:]
                }
                return codableResponse(payload)
            }
            return jsonResponse(["error": "announcer_unavailable"], status: "503 Service Unavailable")

        case ("POST", "/api/announcer/custom-voice"):
            return await handleCustomVoice(request)

        case ("POST", "/api/announcer/voice-preview"):
            return await handleAnnouncerPreview(request)

        case ("POST", "/api/announcer/config/upsert"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebAnnouncerConfigUpsertPatch.self, from: request.body),
                  patch.config.preferredVoiceIdentifier.isEmpty, patch.config.memberVoices.isEmpty else {
                return jsonResponse(["error": "invalid_payload", "message": "Set the voice in Announcer voice, then reload the channel editor."], status: "400 Bad Request")
            }
            guard await upsertAnnouncerConfig?(patch.config) == true else {
                return jsonResponse(["error": "upsert_failed"], status: "400 Bad Request")
            }
            audit(source: "webui", actor: actorLabel(session), action: "announcer.config.upsert", detail: "Upserted announcer configuration for channel \(patch.config.voiceChannelName)")
            return jsonResponse(["ok": true])

        case ("POST", "/api/announcer/config/toggle"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebAnnouncerConfigTogglePatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await toggleAnnouncerConfig?(patch.id, patch.enabled) == true else {
                return jsonResponse(["error": "toggle_failed"], status: "400 Bad Request")
            }
            audit(source: "webui", actor: actorLabel(session), action: "announcer.config.toggle", detail: "\(patch.enabled ? "Enabled" : "Disabled") announcer config ID \(patch.id)")
            return jsonResponse(["ok": true])

        case ("POST", "/api/announcer/config/delete"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebAnnouncerConfigDeletePatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await deleteAnnouncerConfig?(patch.id) == true else {
                return jsonResponse(["error": "delete_failed"], status: "400 Bad Request")
            }
            audit(source: "webui", actor: actorLabel(session), action: "announcer.config.delete", detail: "Deleted announcer config ID \(patch.id)")
            return jsonResponse(["ok": true])

        case ("POST", "/api/announcer/settings"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebAnnouncerSettingsPatch.self, from: request.body),
                  Self.validAnnouncerVoice(patch.preferredVoiceIdentifier ?? "") else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            do {
                guard try await updateAnnouncerSettings?(patch) == true else {
                    return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
                }
            } catch { return staleVoiceResponse() }
            audit(source: "webui", actor: actorLabel(session), action: "announcer.settings.update", detail: "Updated global announcer settings")
            return jsonResponse(["ok": true])

        case ("POST", "/api/announcer/disconnect"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard await disconnectAnnouncer?() == true else {
                return jsonResponse(["error": "not_connected"], status: "400 Bad Request")
            }
            audit(source: "webui", actor: actorLabel(session), action: "announcer.disconnect", detail: "Disconnected the active announcer")
            return jsonResponse(["ok": true])

        case ("GET", "/api/welcome-flow"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            if let provider = welcomeFlowProvider {
                let payload = await provider()
                return codableResponse(payload)
            }
            return jsonResponse(["error": "welcome_flow_unavailable"], status: "503 Service Unavailable")

        case ("POST", "/api/welcome-flow"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            do {
                let patch = try apiDecoder.decode(AdminWebWelcomeFlowPatch.self, from: request.body)
                try patch.validate()
                guard await updateWelcomeFlow?(patch.settings) == true else {
                    return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
                }
                return jsonResponse(["ok": true])
            } catch {
                return jsonResponse(["error": "validation_failed", "message": error.localizedDescription], status: "400 Bad Request")
            }

        case ("GET", "/api/patchy"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            if let payload = await patchyProvider?() {
                return codableResponse(payload)
            }
            return jsonResponse(["error": "patchy_unavailable"], status: "503 Service Unavailable")
        case ("POST", "/api/patchy/state"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebPatchyStatePatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await updatePatchyState?(patch) == true else {
                return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/patchy/check"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard await runPatchyCheckNow?() == true else {
                return jsonResponse(["error": "run_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/patchy/target/new"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let target = await createPatchyTarget?() else {
                return jsonResponse(["error": "create_failed"], status: "400 Bad Request")
            }
            return codableResponse(target)
        case ("POST", "/api/patchy/target/upsert"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            do {
                let patch = try apiDecoder.decode(AdminWebPatchyTargetPatch.self, from: request.body)
                try patch.validate()
                guard await updatePatchyTarget?(patch.target) == true else {
                    return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
                }
                return jsonResponse(["ok": true])
            } catch {
                return jsonResponse(["error": "validation_failed", "message": error.localizedDescription], status: "400 Bad Request")
            }
        case ("POST", "/api/patchy/target/toggle"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebPatchyTargetEnabledPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await setPatchyTargetEnabled?(patch.targetID, patch.enabled) == true else {
                return jsonResponse(["error": "toggle_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/patchy/target/delete"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebPatchyTargetIDPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await deletePatchyTarget?(patch.targetID) == true else {
                return jsonResponse(["error": "delete_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/patchy/target/test"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebPatchyTargetIDPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            // Waits for the real send so the WebUI can say "sent" or show
            // Discord's or the source's actual error.
            guard let outcome = await sendPatchyTestTarget?(patch.targetID) else {
                return jsonResponse(["error": "test_failed", "message": "Patchy isn't available."], status: "503 Service Unavailable")
            }
            guard outcome.ok else {
                return jsonResponse(["error": "test_failed", "message": outcome.message], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true, "message": outcome.message])
        case ("POST", "/api/patchy/target/pull"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebPatchyTargetIDPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await pullPatchyTarget?(patch.targetID) == true else {
                return jsonResponse(["error": "pull_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("GET", "/api/patchy/swiftminer/games"):
            // Admin-only: it spends SwiftMiner's Twitch API calls.
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            let query = (request.query["q"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard (2...100).contains(query.count) else {
                return jsonResponse(["error": "invalid_query"], status: "400 Bad Request")
            }
            switch await searchSwiftMinerGames?(query) {
            case .success(let games):
                return codableResponse(AdminWebSwiftMinerGameSearchPayload(games: games))
            case .failure(let error):
                return jsonResponse(["error": "search_failed", "message": error.localizedDescription], status: "502 Bad Gateway")
            case nil:
                return jsonResponse(["error": "search_unavailable"], status: "503 Service Unavailable")
            }
        case ("GET", "/api/gametracker"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            if let payload = await gameTrackerProvider?() {
                return codableResponse(payload)
            }
            return jsonResponse(["error": "gametracker_unavailable"], status: "503 Service Unavailable")
        case ("POST", "/api/gametracker/check"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard await gameTrackerCheckRunner?() == true else {
                return jsonResponse(["error": "check_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/gametracker/update"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            do {
                let update = try apiDecoder.decode(AdminWebGameTrackerUpdate.self, from: request.body)
                try update.validate()
                guard await gameTrackerUpdater?(update) == true else {
                    return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
                }
                return jsonResponse(["ok": true])
            } catch {
                return jsonResponse(["error": "validation_failed", "message": error.localizedDescription], status: "400 Bad Request")
            }
        case ("POST", "/api/gametracker/preview"):
            // Renders an unsaved style so the editor preview follows the
            // draft. Read-only: nothing is stored or posted.
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard var style = try? apiDecoder.decode(GameAnnouncementStyle.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            style.normalize()
            let selection = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
            let playerID = (selection?["previewPlayerID"] as? String).flatMap(UUID.init(uuidString:))
            if let preview = await gameTrackerStylePreviewer?(style, playerID) {
                return codableResponse(preview)
            }
            return jsonResponse(["error": "gametracker_unavailable"], status: "503 Service Unavailable")
        case ("POST", "/api/gametracker/credential"):
            return await handleGameProviderCredential(request)
        case ("GET", "/api/bot/permissions"), ("GET", "/api/updates"):
            return await handleHostSnapshot(request)
        case ("POST", let path) where Self.hostOperationPaths.contains(path):
            return await handleHostOperation(request)
        case ("GET", "/api/sweep"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            if var payload = await sweepProvider?() {
                // Run previews quote members' messages, so only admins get
                // them, matching /api/analytics and /api/rewind.
                if session.role != .admin {
                    payload.recentReports = payload.recentReports.map(\.withoutMessageText)
                    payload.suggestions = []
                    payload.policies = []
                    payload.observations = [:]
                }
                return codableResponse(payload)
            }
            return jsonResponse(["error": "sweep_unavailable"], status: "503 Service Unavailable")
        case ("POST", "/api/sweep/pause"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebSweepGlobalPausedPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await setSweepGlobalPaused?(patch.paused) == true else {
                return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/sweep/policy/update"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            do {
                let patch = try apiDecoder.decode(SweepPolicy.self, from: request.body)
                try patch.validate()
                guard await updateSweepPolicy?(patch) == true else {
                    return jsonResponse(["error": "update_failed", "message": "Rule or recommendation changed. Simulate again before saving."], status: "400 Bad Request")
                }
                return jsonResponse(["ok": true])
            } catch {
                return jsonResponse(["error": "validation_failed", "message": error.localizedDescription], status: "400 Bad Request")
            }
        case ("POST", "/api/sweep/policy/delete"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebSweepPolicyIDPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await deleteSweepPolicy?(patch.policyID) == true else {
                return jsonResponse(["error": "delete_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/sweep/policy/toggle"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebSweepPolicyEnabledPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await setSweepPolicyEnabled?(patch.policyID, patch.enabled) == true else {
                return jsonResponse(["error": "toggle_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/sweep/policy/run"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebSweepPolicyIDPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard let result = await runSweepPolicy?(patch) else {
                return jsonResponse(["error": "run_failed", "message": "Run unavailable. Check pauses, ownership and simulation freshness."], status: "400 Bad Request")
            }
            return codableResponse(result)
        case ("POST", "/api/sweep/policy/preview"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebSweepPolicyIDPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            if let report = await previewSweepPolicy?(patch.policyID) {
                return codableResponse(report)
            }
            return jsonResponse(["error": "preview_failed"], status: "400 Bad Request")
        case ("POST", "/api/sweep/draft/preview"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? apiDecoder.decode(SweepPolicy.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            if let report = await previewSweepDraft?(patch) {
                return codableResponse(report)
            }
            return jsonResponse(["error": "preview_failed"], status: "400 Bad Request")
        case ("POST", "/api/sweep/suggestions/scan"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebSweepScanPatch.self, from: request.body),
                  await scanSweepSuggestions?(patch) == true else {
                return jsonResponse(["error": "scan_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/sweep/suggestions/dismiss"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebSweepSuggestionIDPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await dismissSweepSuggestion?(patch.suggestionID) == true else {
                return jsonResponse(["error": "dismiss_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("GET", "/api/aibots"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            if let payload = await aiBotsProvider?() {
                return codableResponse(payload)
            }
            return jsonResponse(["error": "aibots_unavailable"], status: "503 Service Unavailable")
        case ("POST", "/api/aibots/memory/clear"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebAIMemoryClearPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await clearAIMemory?(patch) == true else {
                return jsonResponse(["error": "clear_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/aibots/try"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard var tryRequest = try? decoder.decode(AdminWebAITryRequest.self, from: request.body),
                  !tryRequest.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  tryRequest.message.count <= 1_000,
                  (tryRequest.history ?? []).count <= 8,
                  (tryRequest.history ?? []).allSatisfy({ turn in
                      (turn.role == MessageRole.user.rawValue || turn.role == MessageRole.assistant.rawValue)
                          && !turn.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          && turn.content.count <= 1_000
                  }),
                  (tryRequest.history ?? []).reduce(0, { $0 + $1.content.count }) <= 6_000 else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            tryRequest.askerID = session.userID.hasPrefix("local:") ? nil : session.userID
            guard let reply = await tryAIReply?(tryRequest) else {
                return jsonResponse(["error": "no_reply"], status: "503 Service Unavailable")
            }
            return codableResponse(reply)
        case ("GET", "/api/wikibridge"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            if let payload = await wikiBridgeProvider?() {
                return codableResponse(payload)
            }
            return jsonResponse(["error": "wikibridge_unavailable"], status: "503 Service Unavailable")
        case ("GET", "/api/media"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            if let payload = await mediaLibraryProvider?(request.query) {
                return codableResponse(payload)
            }
            return jsonResponse(["error": "media_unavailable"], status: "503 Service Unavailable")
        case ("GET", "/api/media/comments"), ("POST", "/api/media/comments"):
            return await handleRecordingComments(request)
        case ("GET", "/api/media/ffmpeg"), ("GET", "/api/media/export-status"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            if let payload = await mediaExportStatusProvider?() {
                return codableResponse(payload)
            }
            return jsonResponse(["error": "export_unavailable"], status: "503 Service Unavailable")
        case ("GET", "/api/media/exports"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            if let payload = await mediaExportJobsProvider?() {
                return codableResponse(payload)
            }
            return jsonResponse(["error": "exports_unavailable"], status: "503 Service Unavailable")
        case ("POST", "/api/media/playback"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let body = try? decoder.decode(AdminWebMediaPlaybackPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await mediaPlaybackRecorder?(body) == true else {
                return jsonResponse(["error": "record_failed"], status: "500 Internal Server Error")
            }
            return jsonResponse(["ok": true])
        case ("GET", "/api/media/thumbnail"):
            guard mediaAccessAuthorized(request) else {
                return unauthorizedResponse()
            }
            guard let token = request.query["id"], !token.isEmpty else {
                return jsonResponse(["error": "missing_id"], status: "400 Bad Request")
            }
            guard let response = await mediaThumbnailProvider?(token) else {
                return jsonResponse(["error": "thumbnail_unavailable"], status: "404 Not Found")
            }
            return httpResponse(
                status: response.status,
                body: response.body,
                contentType: response.contentType,
                headers: response.headers
            )
        case ("GET", "/api/media/game-details"):
            guard mediaAccessAuthorized(request) else { return unauthorizedResponse() }
            guard let game = request.query["game"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !game.isEmpty, game.count <= 200 else {
                return jsonResponse(["error": "invalid_game"], status: "400 Bad Request")
            }
            guard let data = await RecordingSteamArtworkService.shared.gameDetailsData(for: game) else {
                return jsonResponse(["error": "details_unavailable"], status: "404 Not Found")
            }
            return httpResponse(status: "200 OK", body: data, contentType: "application/json")
        case ("GET", "/api/media/game-art"):
            // Portrait poster for a game: custom artwork when set, otherwise
            // Steam library art fetched and cached by the app, so the page
            // never loads images from Steam directly.
            guard mediaAccessAuthorized(request) else {
                return unauthorizedResponse()
            }
            guard let game = request.query["game"]?.trimmingCharacters(in: .whitespacesAndNewlines), !game.isEmpty else {
                return jsonResponse(["error": "missing_game"], status: "400 Bad Request")
            }
            guard let response = await mediaGameArtworkProvider?(game) else {
                return jsonResponse(["error": "artwork_unavailable"], status: "404 Not Found")
            }
            return httpResponse(
                status: response.status,
                body: response.body,
                contentType: response.contentType,
                headers: response.headers
            )
        case ("GET", "/api/media/frame"):
            guard mediaAccessAuthorized(request) else {
                return unauthorizedResponse()
            }
            guard let token = request.query["id"], !token.isEmpty else {
                return jsonResponse(["error": "missing_id"], status: "400 Bad Request")
            }
            let seconds = Double(request.query["t"] ?? "0") ?? 0
            guard let response = await mediaFrameProvider?(token, seconds) else {
                return jsonResponse(["error": "thumbnail_unavailable"], status: "404 Not Found")
            }
            return httpResponse(
                status: response.status,
                body: response.body,
                contentType: response.contentType,
                headers: response.headers
            )
        case ("GET", "/api/media/playback"):
            guard mediaAccessAuthorized(request) else { return unauthorizedResponse() }
            guard let token = request.query["id"], !token.isEmpty,
                  let choice = await mediaPlaybackChoiceProvider?(token) else {
                return jsonResponse(["error": "unknown_item"], status: "404 Not Found")
            }
            return jsonResponse(["quality": choice.quality, "preparing": choice.preparing])
        case ("GET", "/api/media/download"), ("HEAD", "/api/media/download"):
            guard mediaAccessAuthorized(request) else { return unauthorizedResponse() }
            guard let token = request.query["id"], !token.isEmpty else {
                return jsonResponse(["error": "missing_id"], status: "400 Bad Request")
            }
            return await transferOriginalRecording(request: request, token: token, streamSender: streamSender)
        case ("GET", "/api/media/stream"):
            guard mediaAccessAuthorized(request) else {
                return unauthorizedResponse()
            }
            guard let token = request.query["id"], !token.isEmpty else {
                return jsonResponse(["error": "missing_id"], status: "400 Bad Request")
            }
            let rangeHeader = request.headers["range"]
            let quality = request.query["quality"]
            guard let response = await mediaStreamProvider?(token, rangeHeader, quality) else {
                return jsonResponse(["error": "stream_unavailable"], status: "404 Not Found")
            }
            return httpResponse(
                status: response.status,
                body: response.body,
                contentType: response.contentType,
                headers: response.headers
            )
        case ("HEAD", "/api/media/stream"):
            guard mediaAccessAuthorized(request) else {
                return unauthorizedResponse()
            }
            guard let token = request.query["id"], !token.isEmpty else {
                return jsonResponse(["error": "missing_id"], status: "400 Bad Request")
            }
            let rangeHeader = request.headers["range"] ?? "bytes=0-0"
            let quality = request.query["quality"]
            guard let response = await mediaStreamProvider?(token, rangeHeader, quality) else {
                return jsonResponse(["error": "stream_unavailable"], status: "404 Not Found")
            }
            return httpResponse(
                status: response.status,
                body: response.body,
                contentType: response.contentType,
                headers: response.headers
            )
        case ("GET", "/api/media/hls"):
            guard mediaAccessAuthorized(request) else {
                return unauthorizedResponse()
            }
            guard let token = request.query["id"], !token.isEmpty else {
                return jsonResponse(["error": "missing_id"], status: "400 Bad Request")
            }
            let accessToken = request.query["token"]
            guard let response = await mediaHLSPlaylistProvider?(token, accessToken) else {
                return jsonResponse(["error": "hls_unavailable"], status: "404 Not Found")
            }
            return httpResponse(
                status: response.status,
                body: response.body,
                contentType: response.contentType,
                headers: response.headers
            )
        case ("GET", "/api/media/hls-segment"):
            guard let mediaSession = mediaSession(for: request) else {
                return unauthorizedResponse()
            }
            guard let token = request.query["id"], !token.isEmpty,
                  let segment = request.query["seg"], !segment.isEmpty else {
                return jsonResponse(["error": "missing_id"], status: "400 Bad Request")
            }
            if let retryAfter = mediaSeekRetryAfter(
                session: mediaSession,
                itemToken: token,
                segment: segment,
                now: mediaSeekNow()
            ) {
                return jsonResponse(
                    ["error": "hls_seek_rate_limited"],
                    status: "429 Too Many Requests",
                    headers: ["Retry-After": String(retryAfter)]
                )
            }
            guard let response = await mediaHLSSegmentProvider?(token, segment, request.query["token"]) else {
                return jsonResponse(["error": "hls_segment_unavailable"], status: "404 Not Found")
            }
            return httpResponse(
                status: response.status,
                body: response.body,
                contentType: response.contentType,
                headers: response.headers
            )
        case ("POST", "/api/media/export/clip"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let body = try? decoder.decode(MediaExportClipRequest.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            if let response = await mediaClipExportStarter?(body) {
                return codableResponse(response)
            }
            return jsonResponse(["error": "export_unavailable"], status: "503 Service Unavailable")
        case ("POST", "/api/media/export/multiview"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let body = try? decoder.decode(MediaExportMultiViewRequest.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            if let response = await mediaMultiViewExportStarter?(body) {
                return codableResponse(response)
            }
            return jsonResponse(["error": "export_unavailable"], status: "503 Service Unavailable")
        case ("POST", "/api/wikibridge/state"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebWikiBridgeStatePatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await updateWikiBridgeState?(patch) == true else {
                return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/wikibridge/source/new"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let source = await createWikiSource?() else {
                return jsonResponse(["error": "create_failed"], status: "400 Bad Request")
            }
            return codableResponse(source)
        case ("POST", "/api/wikibridge/source/upsert"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            do {
                let patch = try apiDecoder.decode(AdminWebWikiSourcePatch.self, from: request.body)
                try patch.validate()
                guard await updateWikiSource?(patch.source) == true else {
                    return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
                }
                return jsonResponse(["ok": true])
            } catch {
                return jsonResponse(["error": "validation_failed", "message": error.localizedDescription], status: "400 Bad Request")
            }
        case ("POST", "/api/wikibridge/source/toggle"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebPatchyTargetEnabledPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await setWikiSourceEnabled?(patch.targetID, patch.enabled) == true else {
                return jsonResponse(["error": "toggle_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/wikibridge/source/primary"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebWikiSourceIDPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await setWikiSourcePrimary?(patch.sourceID) == true else {
                return jsonResponse(["error": "update_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/wikibridge/source/test"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebWikiSourceIDPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await testWikiSource?(patch.sourceID) == true else {
                return jsonResponse(["error": "test_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/wikibridge/source/detect"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let detect = try? decoder.decode(AdminWebWikiDetectRequest.self, from: request.body),
                  detect.baseURL.count <= 300 else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            let detectTrimmed = detect.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let detectPrefixed = detectTrimmed.lowercased().hasPrefix("https://") ? detectTrimmed : (detectTrimmed.lowercased().hasPrefix("http://") ? detectTrimmed : "https://\(detectTrimmed)")
            do {
                let validBase = try OutboundURLValidator.validatePublicHTTPSURL(detectPrefixed, resolveDNS: false)
                if let apiPath = detect.apiPath, !apiPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    _ = try OutboundURLValidator.validatedRelativeURL(baseURL: validBase, relativePath: apiPath)
                }
            } catch {
                audit(source: "WikiBridge", actor: "\(session.username) (\(session.userID))", action: "Outbound URL rejected", detail: "detect blocked unsafe URL", level: "warning")
                return jsonResponse(["error": "unsafe_url", "message": error.localizedDescription], status: "400 Bad Request")
            }
            guard let site = await detectWikiSite?(detect) else {
                return jsonResponse(["error": "not_mediawiki"], status: "404 Not Found")
            }
            return jsonResponse(["siteName": site.siteName, "apiPath": site.apiPath])
        case ("POST", "/api/wikibridge/source/preview"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let preview = try? apiDecoder.decode(AdminWebWikiPreviewRequest.self, from: request.body),
                  !preview.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  preview.query.count <= 200 else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            do {
                try AdminWebWikiSourcePatch(source: preview.source).validate()
            } catch {
                audit(source: "WikiBridge", actor: "\(session.username) (\(session.userID))", action: "Outbound URL rejected", detail: "preview blocked unsafe URL", level: "warning")
                return jsonResponse(["error": "unsafe_url", "message": error.localizedDescription], status: "400 Bad Request")
            }
            guard let body = await previewWikiSource?(preview) else {
                return jsonResponse(["error": "no_result"], status: "404 Not Found")
            }
            return httpResponse(status: "200 OK", body: body, contentType: "application/json; charset=utf-8", headers: [:])
        case ("POST", "/api/wikibridge/source/delete"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebWikiSourceIDPatch.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard await deleteWikiSource?(patch.sourceID) == true else {
                return jsonResponse(["error": "delete_failed"], status: "400 Bad Request")
            }
            return jsonResponse(["ok": true])
        case ("POST", "/api/swiftmesh/refresh"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            _ = await refreshSwiftMesh?()
            await logger?("Admin Web UI requested SwiftMesh refresh")
            return jsonResponse(["ok": true])
        case ("GET", "/api/member/expressions"), ("GET", "/api/member/expressions/media"),
             ("POST", "/api/member/expressions"), ("POST", "/api/expressions/import"):
            guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
            guard session.role != .viewer else { return forbiddenResponse() }
            var viewer = ExpressionViewer(user: session.userID, name: session.globalName ?? session.username,
                                          guildIDs: session.role == .member ? (session.guildIDs ?? []) : nil)
            let action: AdminWebExpressionsAction
            if request.method == "POST" {
                guard validateCSRF(session: session, request: request),
                      let body = try? decoder.decode(AdminWebExpressionsAction.self, from: request.body) else { return forbiddenResponse() }
                if request.path == "/api/expressions/import" {
                    guard session.role == .admin, ["import", "approve"].contains(body.action) else { return forbiddenResponse() }
                    if let token = body.discoveryID {
                        guard body.action == "import", body.rightsConfirmed == true, body.targetVaultID == nil, body.kind != nil else {
                            return jsonResponse(["error": "Confirm the source licence before importing."], status: "409 Conflict")
                        }
                        guard let source = try? await ExpressionProviderHub.shared.attribution(token, session: session.id, kind: body.kind) else {
                            return jsonResponse(["error": "discovery_expired", "message": "This result expired or the provider was disabled. Refresh Discover and choose it again."], status: "410 Gone")
                        }
                        viewer.source = source
                    }
                } else {
                    guard session.role == .member, ["submit", "vote"].contains(body.action) else { return forbiddenResponse() }
                }
                action = body
            } else {
                action = AdminWebExpressionsAction(action: request.path.hasSuffix("/media") ? "media" : "list",
                                                   guildID: request.query["guild"] ?? "", id: request.query["id"] ?? "")
            }
            do {
                guard let communityProvider else { return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable") }
                let result = try await communityProvider(viewer, action)
                if let media = result.media {
                    return httpResponse(status: "200 OK", body: media.bytes, contentType: media.mime,
                                        headers: ["Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff"])
                }
                if request.method == "POST" {
                    let credit = viewer.source.map { " from " + $0.provider + " #" + $0.itemID } ?? ""
                    audit(source: "Expressions", actor: actorLabel(session), action: action.action + credit + " in " + action.guildID)
                }
                return codableResponse(result)
            } catch {
                return jsonResponse(["error": error.localizedDescription], status: "409 Conflict")
            }
        case ("GET", "/api/member/replay"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            // Admins can open it too (to see their own); members only ever
            // get their own user ID and servers.
            let guildIDs = session.role == .member ? (session.guildIDs ?? []) : nil
            guard let payload = await memberReplayProvider?(session.userID, guildIDs, request.query["guild"], request.query["period"]) else {
                return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
            }
            return codableResponse(payload)
        case ("GET", "/api/member/clips"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard let payload = await memberClipsProvider?(session.userID, request.query) else {
                return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
            }
            return codableResponse(payload)
        case ("POST", "/api/media/source-owner"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebMediaSourceOwnerPatch.self, from: request.body),
                  await setMediaSourceOwner?(patch.sourceID, patch.userID) == true else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            audit(source: "Web Config", actor: actorLabel(session), action: "Set who records a folder", detail: patch.userID.isEmpty ? "Cleared" : patch.userID)
            return jsonResponse(["ok": true])
        case ("POST", "/api/media/game-match"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebMediaGameMatchPatch.self, from: request.body),
                  await fixMediaGameMatch?(patch) == true else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            let scope = patch.fromGame.map { "all \($0) clips" }
                ?? (patch.applyToDetected == true ? "all clips of its detected game" : "one clip")
            audit(source: "Web Config", actor: actorLabel(session), action: "Fixed a recording's game",
                  detail: patch.gameName.isEmpty ? "Reset \(scope)" : "\(patch.gameName) (\(scope))")
            return jsonResponse(["ok": true])
        case ("GET", "/api/media/game-search"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            let term = request.query["q"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !term.isEmpty, term.count <= 100 else {
                return codableResponse([AdminWebGameSearchResult]())
            }
            let results = await RecordingSteamArtworkService.shared.searchGames(term: term)
            return codableResponse(results.map { AdminWebGameSearchResult(name: $0.name, steamAppID: $0.id) })
        case ("GET", "/api/operators"):
            guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
            guard requireRole(.admin, session: session) else { return forbiddenResponse() }
            guard let payload = await operatorsProvider?() else {
                return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
            }
            return codableResponse(payload)
        case ("POST", "/api/operators"):
            guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
            guard requireRole(.admin, session: session) else { return forbiddenResponse() }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let patch = try? decoder.decode(AdminWebOperatorsPatch.self, from: request.body),
                  await updateOperators?(patch) == true else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            audit(source: "Web Config", actor: actorLabel(session), action: patch.node != nil ? "Set the operator for \(patch.node ?? "")" : "Changed operator alerts",
                  detail: patch.alert.map { "\($0): \(patch.enabled == true ? "on" : "off")" } ?? (patch.userID?.isEmpty == false ? patch.userID! : "Cleared"))
            return jsonResponse(["ok": true])
        case ("POST", "/api/operators/test"):
            guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
            guard requireRole(.admin, session: session) else { return forbiddenResponse() }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            if let problem = await sendOperatorTest?() {
                return jsonResponse(["error": problem], status: "409 Conflict")
            }
            return jsonResponse(["ok": true])
        case ("GET", "/api/swiftmesh"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard var payload = await swiftMeshProvider?() else {
                return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
            }
            if session.role != .admin { payload.canPairBackup = false }
            return codableResponse(payload)
        case ("POST", "/api/swiftmesh/backup"):
            guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
            guard requireRole(.admin, session: session), validateCSRF(session: session, request: request),
                  isHTTPSRequest(request) || (Self.isLoopbackPeer(request.peerIP) && !isPublicTunnelRequest(request)) else {
                return forbiddenResponse()
            }
            if let refusal = sensitiveSecretRefusal(session: session, request: request, purpose: "pair a backup Mac") {
                return refusal
            }
            guard request.body.count <= 4096, let input = try? decoder.decode(BackupPairingCommand.self, from: request.body),
                  ["start", "status", "close"].contains(input.operation) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            guard let pairBackup else { return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable") }
            let result = await pairBackup(input, session.id)
            if input.operation != "status" {
                audit(source: "Web Config", actor: actorLabel(session), action: "Backup pairing \(input.operation) · \(result.state)")
            }
            return httpResponse(status: "200 OK", body: (try? apiEncoder.encode(result)) ?? Data(),
                                contentType: "application/json; charset=utf-8", headers: ["Cache-Control": "no-store"])
        case ("POST", "/api/swiftmesh/action"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let action = try? decoder.decode(AdminWebSwiftMeshAction.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            // nil means done; a string is the reason it couldn't be.
            if let problem = await runSwiftMeshAction?(action) {
                return jsonResponse(["error": problem], status: "409 Conflict")
            }
            audit(source: "Web Config", actor: actorLabel(session), action: "SwiftMesh \(action.action)\(action.node.map { " \($0)" } ?? "")")
            return jsonResponse(["ok": true])
        case ("GET", "/api/expressions/discover"), ("GET", "/api/expressions/discover/media"):
            guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
            guard session.role == .admin, (await statusProvider?())?.isFailoverManagedNode != true else { return forbiddenResponse() }
            do {
                if request.path.hasSuffix("/media") {
                    guard let id = request.query["id"], UUID(uuidString: id) != nil else { throw DiscoveryFailure.invalid }
                    let media = try await ExpressionProviderHub.shared.preview(id, session: session.id)
                    return discoveryMediaResponse(media, range: request.headers["range"])
                }
                guard let duration = ExpressionQuery.Duration(rawValue: request.query["duration"] ?? "reaction") else {
                    throw DiscoveryFailure.invalid
                }
                let query = ExpressionQuery(
                    text: request.query["q"] ?? "", category: request.query["category"] ?? "",
                    popular: request.query["sort"] == "popular", page: Int(request.query["page"] ?? "1") ?? 0,
                    duration: duration, animated: request.query["animated"].flatMap(Bool.init)
                )
                let page = try await ExpressionProviderHub.shared.search(request.query["provider"] ?? "", query: query, session: session.id)
                return codableResponse(page)
            } catch {
                let failure = error as? DiscoveryFailure ?? .unavailable
                if case .expired = failure { return jsonResponse(["error": failure.message], status: "410 Gone") }
                if case .throttle(let seconds) = failure {
                    return jsonResponse(["error": failure.message, "retryAfter": seconds],
                                        status: "429 Too Many Requests", headers: ["Retry-After": String(seconds)])
                }
                return jsonResponse(["error": failure.message], status: "400 Bad Request")
            }
        case ("GET", "/api/expressions"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            let guildID = request.query["guildId"]
            guard var payload = await expressionsProvider?(guildID) else {
                return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
            }
            if authenticatedSession(for: request)?.role != .admin { payload.community = nil }
            else if !payload.isFailoverManagedNode { payload.providers = await ExpressionProviderHub.shared.available() }
            return codableResponse(payload)
        case ("GET", "/api/expressions/sound-usage"):
            guard authenticatedSession(for: request) != nil else { return unauthorizedResponse() }
            let ids = Set((request.query["ids"] ?? "").split(separator: ",").map(String.init))
            guard let guildID = request.query["guildId"], !guildID.isEmpty, ids.count <= 128,
                  ids.allSatisfy({ UInt64($0) != nil }) else {
                return jsonResponse(["error": "Invalid soundboard request"], status: "400 Bad Request")
            }
            guard let usage = await soundUsageProvider?(guildID, ids) else {
                return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
            }
            return codableResponse(usage)
        case ("GET", "/api/expressions/vault-media"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            guard let rawID = request.query["id"], let uuid = UUID(uuidString: rawID),
                  let media = await expressionVaultMediaProvider?(uuid) else {
                return jsonResponse(["error": "not_found"], status: "404 Not Found")
            }
            return httpResponse(
                status: "200 OK",
                body: media.data,
                contentType: media.mimeType.isEmpty ? "application/octet-stream" : media.mimeType,
                headers: ["Cache-Control": "private, max-age=300"]
            )
        case ("GET", "/api/expressions/download"):
            guard authenticatedSession(for: request) != nil else {
                return unauthorizedResponse()
            }
            let kind = request.query["kind"] ?? ""
            let id = request.query["id"] ?? ""
            let guildID = request.query["guildId"]
            guard !kind.isEmpty, !id.isEmpty,
                  let asset = await expressionDownloadProvider?(kind, id, guildID) else {
                return jsonResponse(["error": "not_found"], status: "404 Not Found")
            }
            let safeName = asset.fileName.replacingOccurrences(of: "\"", with: "")
            return httpResponse(
                status: "200 OK",
                body: asset.data,
                contentType: asset.mimeType.isEmpty ? "application/octet-stream" : asset.mimeType,
                headers: [
                    "Content-Disposition": "attachment; filename=\"\(safeName)\"",
                    "Cache-Control": "no-store"
                ]
            )
        case ("POST", "/api/expressions/analyze-names"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let body = try? decoder.decode(AdminWebExpressionsAnalyzeRequest.self, from: request.body),
                  let response = await expressionAnalyzeNamesProvider?(body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            return codableResponse(response)
        case ("POST", "/api/expressions/action"):
            guard let session = authenticatedSession(for: request) else {
                return unauthorizedResponse()
            }
            guard requireRole(.admin, session: session) else {
                return forbiddenResponse()
            }
            guard validateCSRF(session: session, request: request) else {
                return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
            }
            guard let action = try? decoder.decode(AdminWebExpressionsAction.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            if let problem = await runExpressionsAction?(action) {
                if action.action == "restoreVaultItem" {
                    audit(source: "Expressions", actor: actorLabel(session), action: "Publish from Vault failed",
                          detail: String(problem.prefix(320)), level: "warning")
                }
                return jsonResponse(["error": problem], status: "409 Conflict")
            }
            audit(source: "Web Config", actor: actorLabel(session), action: "Expressions \(action.action) \(action.id)")
            return jsonResponse(["ok": true])

        // MARK: - OAuth Authentication
        //
        // The Discord OAuth routes sign people in to the WebUI:
        //
        // Browser → /auth/discord/login
        //         → Discord OAuth
        //         → /auth/discord/callback
        //         → session cookie set
        //
        // NOTE FOR FUTURE SWIFTMESH WORK:
        //
        // SwiftMesh nodes currently authenticate using mesh tokens.
        // However, this OAuth identity system may later be reused for:
        //
        // • administrative access to cluster nodes
        // • remote mesh management
        // • node approval flows
        //
        // SwiftMesh authentication should remain separate from user OAuth
        // unless explicitly designed to share the same identity layer.
        //
        case ("GET", "/auth/discord/login"):
            return await handleDiscordLogin(request: request)
        case ("GET", "/auth/companion/discord"):
            return await handleCompanionDiscordLogin(request: request)
        case ("POST", "/auth/local/login"):
            return handleLocalLogin(request: request)
        case ("POST", "/auth/logout"):
            return handleLogout(request: request)
        case ("GET", "/api/auth/options"):
            return await handleAuthOptions(request)
        case ("GET", "/api/server/info"):
            return await handleServerInfo(request: request)
        default:
            // GET requests to unknown non-API paths get the styled 404 page so
            // a misclicked link in the browser lands somewhere friendly. API
            // and non-GET routes keep the plain text response.
            if request.method == "GET" && !request.path.hasPrefix("/api/") {
                return notFoundPageResponse(path: request.path)
            }
            return httpResponse(status: "404 Not Found", body: Data("Not Found".utf8))
        }
    }

    private func oauthErrorPageResponse(
        status: String,
        title: String,
        message: String,
        detail: String
    ) -> Data {
        return authStatusPageResponse(
            status: status,
            title: title,
            eyebrow: "SwiftBot Web Admin",
            message: message,
            detail: detail,
            actionTitle: "Back to sign in",
            actionURL: "/",
            variant: .error
        )
    }

    private func notFoundPageResponse(path: String) -> Data {
        return authStatusPageResponse(
            status: "404 Not Found",
            title: "Page not found",
            eyebrow: "SwiftBot Web Admin",
            message: "We couldn't find the page you were looking for.",
            detail: "The link may be broken or the page may have moved. Head back to the dashboard to keep going.",
            actionTitle: "Back to dashboard",
            actionURL: "/",
            variant: .notFound
        )
    }

    private func parseRequest(_ data: Data) -> HTTPRequest? {
        guard let marker = data.range(of: Data("\r\n\r\n".utf8)),
              let headerText = String(data: data[..<marker.lowerBound], encoding: .utf8) else {
            return nil
        }

        let body = Data(data[marker.upperBound...])
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        let rawTarget = String(parts[1])
        let components = URLComponents(string: "http://localhost\(rawTarget)")
        let path = components?.path.isEmpty == false ? components?.path ?? "/" : "/"
        var query: [String: String] = [:]
        // Browsers' URLSearchParams send a space as "+", which URLComponents
        // leaves alone; decode it as a form would ("Call+of+Duty" was being
        // looked up literally). A real "+" arrives as %2B and stays one.
        components?.percentEncodedQueryItems?.forEach { item in
            let name = item.name.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? item.name
            let value = item.value?.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
            query[name] = value
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            if ["host", "x-forwarded-host", "x-forwarded-proto"].contains(key), headers[key] != nil { return nil }
            headers[key] = value
        }

        return HTTPRequest(method: String(parts[0]), target: rawTarget, path: path, query: query, headers: headers, body: body)
    }

    // Only a previously paired, registered SwiftMiner dashboard can share 443.
    // Never send Bot credentials, follow OAuth redirects, or share a cookie jar.
    private static let minerSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration, delegate: NoRedirectURLSessionDelegate.shared, delegateQueue: nil)
    }()

    private func forwardMinerDashboard(_ request: HTTPRequest, to miner: MinerRoute) async -> Data {
        let allowed = ["/", "/invite", "/favicon.ico", "/health"].contains(request.path)
            || ["/app", "/me", "/login", "/logout", "/oauth"].contains { request.path == $0 || request.path.hasPrefix($0 + "/") }
        guard allowed, ["GET", "HEAD", "POST", "PUT", "DELETE", "PATCH"].contains(request.method),
              request.target.hasPrefix("/"), !request.target.hasPrefix("//"),
              !request.path.contains("\\"), !request.path.split(separator: "/").contains(".."),
              let url = URL(string: "http://127.0.0.1:\(miner.port)" + request.target),
              url.host == "127.0.0.1", url.port == miner.port else {
            return httpResponse(status: "404 Not Found", body: Data())
        }
        var outbound = URLRequest(url: url)
        outbound.httpMethod = request.method
        if !request.body.isEmpty { outbound.httpBody = request.body }
        for key in ["accept", "content-type", "cookie", "origin", "referer", "user-agent", "x-sm-csrf", "sec-fetch-site"] {
            outbound.setValue(request.headers[key], forHTTPHeaderField: key)
        }
        outbound.setValue(miner.hostname, forHTTPHeaderField: "Host")
        outbound.setValue("https", forHTTPHeaderField: "X-Forwarded-Proto")
        outbound.setValue(request.peerIP, forHTTPHeaderField: "X-Forwarded-For")
        do {
            let (body, raw) = try await Self.minerSession.data(for: outbound)
            guard let response = raw as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            var headers: [String: String] = [:]
            for key in ["Content-Type", "Cache-Control", "Location", "Set-Cookie", "Content-Security-Policy", "Referrer-Policy", "Retry-After"] {
                headers[key] = response.value(forHTTPHeaderField: key)
            }
            if request.method == "HEAD" { headers["Content-Length"] = response.value(forHTTPHeaderField: "Content-Length") }
            let code = response.statusCode
            return httpResponse(status: "\(code) \(HTTPURLResponse.localizedString(forStatusCode: code))", body: body, headers: headers)
        } catch {
            return httpResponse(status: "502 Bad Gateway", body: Data("SwiftMiner dashboard unavailable".utf8))
        }
    }

    private func serveBrowserIndex() async -> Data {
        let managed = (await statusProvider?())?.isFailoverManagedNode == true
        return serveIndex(named: managed ? "standby" : "index")
    }

    private func serveIndex(named name: String = "index") -> Data {
        var candidates: [(Bundle, String)] = [
            (.main, "admin"),
            (.main, "Resources/admin")
        ]

#if SWIFT_PACKAGE
        candidates.append((.module, "admin"))
#endif

        for (bundle, subdirectory) in candidates {
            if let url = bundle.url(forResource: name, withExtension: "html", subdirectory: subdirectory),
               let data = try? Data(contentsOf: url) {
                return serveIndexHTML(data)
            }
        }

        if let url = Bundle.main.url(forResource: name, withExtension: "html"),
           let data = try? Data(contentsOf: url) {
            return serveIndexHTML(data)
        }

        let fallback = "<html><body><h1>SwiftBot Admin UI</h1><p>Missing bundled resource.</p></body></html>"
        return httpResponse(status: "200 OK", body: Data(fallback.utf8), contentType: "text/html; charset=utf-8")
    }

    /// Adds a per-response CSP nonce to inline `<script>` blocks in the served
    /// index page and returns the response with the matching `Content-Security-Policy`
    /// header. Injected `<script>` blocks without the nonce are blocked by the browser.
    private func serveIndexHTML(_ data: Data) -> Data {
        let nonce = base64URLEncode(Data((0..<16).map { _ in UInt8.random(in: 0...255) }))
        var body = data
        if let html = String(data: data, encoding: .utf8) {
            // Regex to find `<script>` tags that do NOT have a `src` attribute.
            // Matches `<script>` or `<script type="...">` but skips `<script src="...">`.
            let regex = try? NSRegularExpression(
                pattern: "<script(?![^>]*\\bsrc=)([^>]*)>",
                options: [.caseInsensitive]
            )
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            let rewritten = regex?.stringByReplacingMatches(
                in: html,
                options: [],
                range: range,
                withTemplate: "<script nonce=\"\(nonce)\"$1>"
            ) ?? html

            body = Data(rewritten.utf8)
        }
        return httpResponse(
            status: "200 OK",
            body: body,
            contentType: "text/html; charset=utf-8",
            headers: ["Content-Security-Policy": contentSecurityPolicy(scriptNonce: nonce)]
        )
    }

    /// CSP for HTML responses. With a nonce set, injected `<script>` blocks
    /// (the dominant XSS pivot) cannot execute. Inline event-handler attributes
    /// are forbidden — the admin UI uses a centralized data-action dispatcher.
    /// Inline styles are allowed (style XSS cannot execute JS in modern browsers).
    private func contentSecurityPolicy(scriptNonce: String?) -> String {
        var scriptSrc = "'self'"
        if let scriptNonce {
            scriptSrc += " 'nonce-\(scriptNonce)'"
        }
        // Music card previews show cover art straight from the services it
        // comes from: Apple (iTunes search), and the oEmbed thumbnails of
        // Spotify, YouTube and SoundCloud links Apple couldn't match.
        let musicArtworkHosts = "https://*.mzstatic.com https://i.scdn.co https://*.spotifycdn.com https://i.ytimg.com https://*.sndcdn.com"
        let parts = [
            "default-src 'self'",
            "script-src \(scriptSrc)",
            "script-src-attr 'none'",
            "style-src 'self' 'unsafe-inline'",
            "img-src 'self' data: blob: https://cdn.discordapp.com https://media.discordapp.net \(musicArtworkHosts)",
            "media-src 'self' blob:",
            "connect-src 'self'",
            "font-src 'self' data:",
            "frame-ancestors 'none'",
            "base-uri 'none'",
            "form-action 'self'",
            "object-src 'none'"
        ]
        return parts.joined(separator: "; ")
    }

    private func serveAsset(named name: String, ext: String, subdirectories: [String] = [], headers: [String: String] = [:]) -> Data {
        let baseDirectories = ["Resources", "admin", "admin/assets", "Resources/admin", "Resources/admin/assets"]
        let candidates: [(Bundle, String)] = subdirectories.isEmpty
            ? baseDirectories.map { (.main, $0) }
            : subdirectories.map { (.main, $0) }

        let contentType: String = {
            switch ext.lowercased() {
            case "png": return "image/png"
            case "svg": return "image/svg+xml"
            case "jpg", "jpeg": return "image/jpeg"
            case "gif": return "image/gif"
            case "js": return "application/javascript; charset=utf-8"
            case "css": return "text/css; charset=utf-8"
            case "html": return "text/html; charset=utf-8"
            default: return "application/octet-stream"
            }
        }()

        for (bundle, subdirectory) in candidates {
            if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: subdirectory),
               let data = try? Data(contentsOf: url) {
                return httpResponse(status: "200 OK", body: data, contentType: contentType, headers: headers)
            }
        }

        if subdirectories.isEmpty,
           let url = Bundle.main.url(forResource: name, withExtension: ext),
           let data = try? Data(contentsOf: url) {
            return httpResponse(status: "200 OK", body: data, contentType: contentType, headers: headers)
        }

        return httpResponse(status: "404 Not Found", body: Data("Not Found".utf8))
    }

    private func handleDiscordLogin(request: HTTPRequest) async -> Data {
        let clientID = config.discordOAuth.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let clientSecret = config.discordOAuth.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty, !clientSecret.isEmpty else {
            return oauthErrorPageResponse(
                status: "503 Service Unavailable",
                title: "Discord sign-in unavailable",
                message: "Discord OAuth hasn't been configured on this SwiftBot instance.",
                detail: "Ask an administrator to add the Discord client ID and secret in the bot's settings."
            )
        }

        let uri = redirectURI()

        // Discord returns to the configured public address. Started from
        // another address (the LAN or 127.0.0.1), the state cookie would sit
        // on that host and the callback would reject the sign-in, so start
        // over on the callback's own host first.
        if let callbackOrigin = Self.origin(of: uri),
           let requestHost = request.headers["host"]?.lowercased(),
           callbackOrigin.host != requestHost,
           !(callbackOrigin.url.hasPrefix("https://") && (
                requestHost == callbackOrigin.host + ":443" ||
                (Self.transport == .loopback && isHTTPSRequest(request))
           )) {
            return redirectResponse(to: callbackOrigin.url + "/auth/discord/login")
        }

        if let refusal = oauthStartRefusal(request) { return refusal }
        let state = randomToken()
        let codeVerifier = randomToken() // High-entropy random string
        let codeChallenge = base64URLEncode(sha256(codeVerifier))

        pendingStates[state] = PendingState(
            value: state,
            expiresAt: Date().addingTimeInterval(stateTTL),
            codeVerifier: codeVerifier
        )

        var components = URLComponents(string: "https://discord.com/oauth2/authorize")
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: uri),
            URLQueryItem(name: "scope", value: "identify guilds"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "prompt", value: "consent")
        ]

        guard let url = components?.url else {
            return oauthErrorPageResponse(
                status: "500 Internal Server Error",
                title: "Something went wrong",
                message: "We couldn't build the Discord sign-in URL.",
                detail: "This is usually transient. Try again in a moment, or contact an administrator if it keeps happening."
            )
        }

        // Bind the OAuth state to the originating browser so a leaked `state`
        // query value can't be redeemed from a different client.
        let stateCookie = cookieHeader(
            name: "swiftbot_oauth_state",
            value: state,
            maxAge: Int(stateTTL),
            secure: isHTTPSRequest(request)
        )
        return redirectResponse(to: url.absoluteString, headers: ["Set-Cookie": stateCookie])
    }

    /// Starts a Discord OAuth flow on behalf of a companion app (SwiftMiner's
    /// web dashboard). Identity-only: on success the callback redirects back to
    /// the companion with a short-lived HMAC-signed assertion of the Discord
    /// user id — no admin session, no allow-list or MFA requirements, because
    /// the companion only lets a user manage their own miner.
    private func handleCompanionDiscordLogin(request: HTTPRequest) async -> Data {
        let clientID = config.discordOAuth.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let clientSecret = config.discordOAuth.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty, !clientSecret.isEmpty else {
            return oauthErrorPageResponse(
                status: "503 Service Unavailable",
                title: "Discord sign-in unavailable",
                message: "Discord OAuth hasn't been configured on this SwiftBot instance.",
                detail: "Ask the operator to add the Discord client ID and secret in SwiftBot's settings."
            )
        }

        guard let sso = await companionSSOConfigProvider?(),
              !sso.secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return oauthErrorPageResponse(
                status: "503 Service Unavailable",
                title: "Companion sign-in unavailable",
                message: "SwiftBot isn't paired with a companion app.",
                detail: "Pair SwiftMiner with SwiftBot first."
            )
        }

        // `return_to` must be an https URL on a hostname this tunnel actually
        // carries for a companion — anything else is an open-redirect attempt.
        guard let returnRaw = request.query["return_to"],
              let returnURL = URL(string: returnRaw),
              returnURL.scheme?.lowercased() == "https",
              let returnHost = returnURL.host?.lowercased(),
              sso.hostnames.contains(where: { $0.lowercased() == returnHost }) else {
            await logger?("Companion SSO rejected: return_to not a registered companion hostname")
            return oauthErrorPageResponse(
                status: "400 Bad Request",
                title: "Sign-in request rejected",
                message: "The return address isn't a registered companion app.",
                detail: "Register the companion's hostname on SwiftBot's tunnel first."
            )
        }

        if let refusal = oauthStartRefusal(request) { return refusal }
        let state = randomToken()
        let codeVerifier = randomToken()
        let codeChallenge = base64URLEncode(sha256(codeVerifier))

        pendingStates[state] = PendingState(
            value: state,
            expiresAt: Date().addingTimeInterval(stateTTL),
            codeVerifier: codeVerifier,
            companionReturnURL: returnURL.absoluteString
        )

        var components = URLComponents(string: "https://discord.com/oauth2/authorize")
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI()),
            URLQueryItem(name: "scope", value: "identify guilds"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let url = components?.url else {
            return oauthErrorPageResponse(
                status: "500 Internal Server Error",
                title: "Something went wrong",
                message: "We couldn't build the Discord sign-in URL.",
                detail: "Try again in a moment."
            )
        }

        let stateCookie = cookieHeader(
            name: "swiftbot_oauth_state",
            value: state,
            maxAge: Int(stateTTL),
            secure: isHTTPSRequest(request)
        )
        return redirectResponse(to: url.absoluteString, headers: ["Set-Cookie": stateCookie])
    }

    private func handleLocalLogin(request: HTTPRequest) -> Data {
        // Local-password sign-in is available in every build, but only on the
        // Mac or its local network. Public tunnel requests must use Discord OAuth.
        guard config.localAuthEnabled else {
            return jsonResponse(["error": "local_auth_disabled"], status: "403 Forbidden")
        }
        guard !isPublicTunnelRequest(request), Self.isLocalNetworkOrLoopbackPeer(request.peerIP) else {
            audit(source: "Web Auth", actor: "local", action: "Login blocked", detail: "Password sign-in tried from non-local or public address", level: "warning")
            return jsonResponse(["error": "local_auth_local_only"], status: "403 Forbidden")
        }

        guard
            let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
            let username = (object["username"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
            let password = (object["password"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else {
            return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
        }

        let peerKey = rateLimitClientKey(request)
        let attemptKey = "\(peerKey)|\(username.lowercased())"
        // The next attempt must clear both limits. Only disclose the combined wait.
        let now = Date()
        if let until = [localLoginAttempts[attemptKey]?.lockedUntil, localLoginIPAttempts[peerKey]?.lockedUntil]
            .compactMap({ $0 }).max(), until > now {
            let seconds = Int(ceil(until.timeIntervalSince(now)))
            audit(source: "Web Auth", actor: "local:\(username)", action: "Login blocked", detail: "Rate limit lockout · \(peerKey)", level: "warning")
            return jsonResponse(["error": "rate_limited", "retryAfterSeconds": seconds],
                                status: "429 Too Many Requests", headers: ["Retry-After": String(seconds)])
        }

        let expectedUsername = config.localAuthUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedPassword = config.localAuthPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        let credentialsValid =
            !expectedUsername.isEmpty &&
            !expectedPassword.isEmpty &&
            constantTimeEquals(username, expectedUsername) &&
            constantTimeEquals(password, expectedPassword)

        guard credentialsValid else {
            pruneLocalLoginBucketsIfNeeded()
            var bucket = localLoginAttempts[attemptKey] ?? RateLimitBucket()
            registerFailedAttempt(&bucket, threshold: loginFailureThreshold)
            localLoginAttempts[attemptKey] = bucket
            var ipBucket = localLoginIPAttempts[peerKey] ?? RateLimitBucket()
            registerFailedAttempt(&ipBucket, threshold: loginFailureThreshold * 2)
            localLoginIPAttempts[peerKey] = ipBucket
            audit(source: "Web Auth", actor: "local:\(username)", action: "Login failed", detail: "Invalid credentials · \(peerKey)", level: "warning")
            return jsonResponse(["error": "invalid_credentials"], status: "401 Unauthorized")
        }

        localLoginAttempts[attemptKey] = nil
        localLoginIPAttempts[peerKey] = nil

        let session = makeSession(
            userID: "local:\(expectedUsername)",
            username: expectedUsername,
            globalName: "Local Admin",
            discriminator: nil,
            avatar: nil,
            userAgentHash: userAgentHash(for: request)
        )
        audit(source: "Web Auth", actor: "local:\(expectedUsername)", action: "Logged in", detail: "Local fallback auth", level: "ok")
        guard commitSession(session) else { return storageUnavailable() }
        return jsonResponse(
            [
                "ok": true,
                "user": expectedUsername
            ],
            headers: ["Set-Cookie": sessionCookie(for: session.id, secure: isHTTPSRequest(request))]
        )
    }

    private func handleDiscordCallback(request: HTTPRequest) async -> Data {
        // The bot re-invite flow reuses this redirect URI (Discord requires a
        // pre-registered one) but returns `guild_id`/`permissions` and no
        // `state` — the bot is already added by Discord on Authorize, so just
        // acknowledge it instead of running the user-login path.
        if let guildID = request.query["guild_id"] {
            await logger?("Bot re-invite callback for guild \(guildID)")
            return authStatusPageResponse(
                status: "200 OK",
                title: "Bot permissions updated",
                eyebrow: "Discord authorization",
                message: "SwiftBot's permissions have been refreshed.",
                detail: "Guild \(guildID). You can close this tab and return to the app.",
                actionTitle: "Open Web UI",
                actionURL: "/"
            )
        }
        guard let code = request.query["code"], let state = request.query["state"] else {
            return oauthErrorPageResponse(
                status: "400 Bad Request",
                title: "Sign-in didn't complete",
                message: "Discord didn't send back the information we needed to finish signing you in.",
                detail: "Head back to the sign-in screen and try again."
            )
        }
        guard let pendingState = pendingStates.removeValue(forKey: state) else {
            return oauthErrorPageResponse(
                status: "400 Bad Request",
                title: "Sign-in link expired",
                message: "This Discord sign-in link is no longer valid.",
                detail: "Sign-in links expire after a short time. Start over from the login screen to get a fresh link."
            )
        }

        // Verify the state cookie set at /auth/discord/login matches the `state`
        // query parameter. This binds the OAuth flow to the originating browser
        // and prevents login-CSRF via a leaked `state` value.
        let stateCookieValue = cookie(named: "swiftbot_oauth_state", request: request) ?? ""
        if !constantTimeEquals(stateCookieValue, state) {
            return oauthErrorPageResponse(
                status: "400 Bad Request",
                title: "Sign-in didn't complete",
                message: "The browser session that started this sign-in no longer matches.",
                detail: "Start over from the login screen in the same browser you started in."
            )
        }

        // Companion SSO: hand the verified Discord identity back to the
        // companion app as a short-lived signed assertion. Deliberately no
        // admin session, allow-list, or MFA gate — the companion only lets a
        // user manage their own miner, and authorization happens there.
        if let companionReturnURL = pendingState.companionReturnURL {
            return await completeCompanionSSO(
                code: code,
                codeVerifier: pendingState.codeVerifier,
                returnURL: companionReturnURL
            )
        }

        do {
            let token = try await exchangeDiscordCode(code: code, codeVerifier: pendingState.codeVerifier)
            let user = try await fetchDiscordUser(accessToken: token.accessToken)
            let guilds = try await fetchDiscordGuilds(accessToken: token.accessToken)
            let isAdmin = await isAuthorized(userID: user.id, guilds: guilds)
            let connectedGuildIDs = await connectedGuildIDsProvider?() ?? []
            let memberGuildIDs = guilds.map(\.id).filter { connectedGuildIDs.contains($0) }
            if !isAdmin, config.memberAccessEnabled, !memberGuildIDs.isEmpty {
                return await startMemberSession(user: user, guildIDs: memberGuildIDs, request: request, pendingState: pendingState)
            }
            guard isAdmin else {
                await logger?("Admin Web UI login denied for \(user.username) (\(user.id))")
                audit(source: "Web Auth", actor: "\(user.username) (\(user.id))", action: "Login denied", detail: "User not authorized for this bot", level: "warning")
                return authStatusPageResponse(
                    status: "403 Forbidden",
                    title: "Access not allowed",
                    eyebrow: "SwiftBot Web Admin",
                    message: "You're signed in to Discord as @\(user.username), but that account can't sign in here.",
                    detail: config.allowedUserIDs.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                        ? "Only people on SwiftBot's sign-in list can use this page. Ask a SwiftBot administrator to add you."
                        : "Sign in with an account that owns or can manage one of the connected servers, or ask a SwiftBot administrator to add you to the sign-in list.",
                    actionTitle: "Try another Discord account",
                    actionURL: "/auth/discord/login",
                    variant: .denied
                )
            }
            guard user.mfaEnabled else {
                await logger?("Admin Web UI MFA denied for \(user.username) (\(user.id))")
                audit(source: "Web Auth", actor: "\(user.username) (\(user.id))", action: "Login denied", detail: "Discord 2FA not enabled", level: "warning")
                return authStatusPageResponse(
                    status: "403 Forbidden",
                    title: "Two-factor authentication required",
                    eyebrow: "SwiftBot Web Admin",
                    message: "Your Discord account must have two-factor authentication enabled to sign in.",
                    detail: "Open Discord → User Settings → My Account → Enable Two-Factor Auth, then try again.",
                    actionTitle: "Try again",
                    actionURL: "/auth/discord/login",
                    variant: .mfaRequired
                )
            }

            let session = Session(
                id: randomToken(),
                userID: user.id,
                username: user.username,
                globalName: user.globalName,
                discriminator: user.discriminator,
                avatar: user.avatar,
                csrfToken: randomToken(),
                expiresAt: Date().addingTimeInterval(sessionTTL),
                userAgentHash: userAgentHash(for: request),
                role: .admin,
                discordRefreshToken: token.refreshToken
            )
            if let refreshToken = token.refreshToken,
               passkeyState.credentials.values.contains(where: { $0.userID == user.id }) {
                var state = passkeyState
                state.refreshTokens[user.id] = refreshToken
                try savePasskeys(state)
            }
            guard commitSession(session) else { return storageUnavailable() }
            await logger?("Admin Web UI login for \(user.username) (\(user.id))")
            audit(source: "Web Auth", actor: "\(user.username) (\(user.id))", action: "Logged in", detail: "Discord OAuth", level: "ok")
            return redirectResponse(
                to: "/",
                headers: ["Set-Cookie": sessionCookie(for: session.id, secure: isHTTPSRequest(request))]
            )
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            await logger?("Admin Web UI OAuth failed: \(message)")
            return oauthErrorPageResponse(
                status: "502 Bad Gateway",
                title: "Discord sign-in failed",
                message: "We couldn't complete the Discord sign-in.",
                detail: message
            )
        }
    }

    /// Finishes a companion SSO flow: exchanges the code, fetches the Discord
    /// identity, and redirects to the companion with `sso` (base64url payload)
    /// + `sig` (hex HMAC-SHA256 over the payload, keyed by the pairing secret).
    /// The payload carries a 120s expiry and a single-use nonce; the companion
    /// enforces both.
    private func completeCompanionSSO(code: String, codeVerifier: String?, returnURL: String) async -> Data {
        guard let sso = await companionSSOConfigProvider?() else {
            return oauthErrorPageResponse(
                status: "503 Service Unavailable",
                title: "Companion sign-in unavailable",
                message: "SwiftBot isn't paired with a companion app.",
                detail: "Pair SwiftMiner with SwiftBot first."
            )
        }
        let secret = sso.secret.trimmingCharacters(in: .whitespacesAndNewlines)
        // Re-validate the return host against the *current* registrations — the
        // pending state could outlive a removed companion.
        guard !secret.isEmpty,
              let returnComponentsURL = URL(string: returnURL),
              let returnHost = returnComponentsURL.host?.lowercased(),
              sso.hostnames.contains(where: { $0.lowercased() == returnHost }) else {
            return oauthErrorPageResponse(
                status: "400 Bad Request",
                title: "Sign-in request rejected",
                message: "The return address is no longer a registered companion app.",
                detail: "Register the companion's hostname on SwiftBot's tunnel first."
            )
        }

        do {
            let token = try await exchangeDiscordCode(code: code, codeVerifier: codeVerifier)
            let user = try await fetchDiscordUser(accessToken: token.accessToken)
            let guilds = try await fetchDiscordGuilds(accessToken: token.accessToken)
            let isGuildMember = await isMemberOfConnectedGuild(guilds: guilds)

            let payloadObject: [String: Any] = [
                "discordUserId": user.id,
                "username": user.username,
                "exp": Int(Date().timeIntervalSince1970) + 120,
                "nonce": randomToken(),
                "isGuildMember": isGuildMember
            ]
            let payloadData = try JSONSerialization.data(withJSONObject: payloadObject, options: [.sortedKeys])
            let payload = base64URLEncode(payloadData)
            let key = SymmetricKey(data: Data(secret.utf8))
            let mac = HMAC<SHA256>.authenticationCode(for: Data(payload.utf8), using: key)
            let signature = mac.map { String(format: "%02x", $0) }.joined()

            guard var components = URLComponents(string: returnURL) else {
                return oauthErrorPageResponse(
                    status: "500 Internal Server Error",
                    title: "Something went wrong",
                    message: "We couldn't build the return address.",
                    detail: "Try signing in again."
                )
            }
            var items = components.queryItems ?? []
            items.removeAll { $0.name == "sso" || $0.name == "sig" }
            items.append(URLQueryItem(name: "sso", value: payload))
            items.append(URLQueryItem(name: "sig", value: signature))
            components.queryItems = items
            guard let destination = components.url?.absoluteString else {
                return oauthErrorPageResponse(
                    status: "500 Internal Server Error",
                    title: "Something went wrong",
                    message: "We couldn't build the return address.",
                    detail: "Try signing in again."
                )
            }

            await logger?("Companion SSO issued for \(user.username) (\(user.id)) → \(returnHost)")
            audit(source: "Web Auth", actor: "\(user.username) (\(user.id))", action: "Companion SSO issued", detail: returnHost, level: "ok")
            return redirectResponse(to: destination)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            await logger?("Companion SSO failed: \(message)")
            return oauthErrorPageResponse(
                status: "502 Bad Gateway",
                title: "Discord sign-in failed",
                message: "We couldn't complete the Discord sign-in.",
                detail: message
            )
        }
    }

    private func handleLogout(request: HTTPRequest) -> Data {
        if let sessionID = cookie(named: "swiftbot_admin_session", request: request) {
            if let session = sessions[sessionID] {
                guard validateCSRF(session: session, request: request) else {
                    return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
                }
                var next = sessions
                next[sessionID] = nil
                guard commitSessions(next) else { return storageUnavailable() }
                audit(source: "Web Auth", actor: "\(session.username) (\(session.userID))", action: "Logged out", level: "info")
            }
        }
        return jsonResponse(
            ["ok": true],
            headers: [
                "Set-Cookie": cookieHeader(
                    name: "swiftbot_admin_session",
                    value: "",
                    maxAge: 0,
                    secure: isHTTPSRequest(request)
                )
            ]
        )
    }

    private func forbiddenResponse() -> Data {
        jsonResponse(["error": "forbidden", "message": "You do not have permission to perform this action."], status: "403 Forbidden")
    }

    private func handleAuthOptions(_ request: HTTPRequest) async -> Data {
        let discordConfigured =
            !config.discordOAuth.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !config.discordOAuth.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let localEnabled =
            !isPublicTunnelRequest(request) && config.localAuthEnabled &&
            !config.localAuthUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !config.localAuthPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let devFeaturesEnabled = config.devFeaturesEnabled

        // Expose the running bot's identity on the unauthenticated login screen
        // so it can greet the operator personally instead of generic "SwiftBot".
        let status = await statusProvider?()
        let botName = status?.botUsername ?? "SwiftBot"
        let botAvatarURL = status?.botAvatarURL ?? ""

        return jsonResponse([
            "passkeysEnabled": passkeyOrigin() != nil,
            "discordEnabled": discordConfigured,
            "localEnabled": localEnabled,
            "devFeaturesEnabled": devFeaturesEnabled,
            "botName": botName,
            "botAvatarURL": botAvatarURL,
            // Just up or not: nothing about servers or members before sign-in.
            "botOnline": status?.botStatus == "running"
        ])
    }

    private func handleServerInfo(request: HTTPRequest) async -> Data {
        guard authenticatedSession(for: request) != nil else {
            return unauthorizedResponse()
        }

        // Get status info for Discord connection state
        let status = await statusProvider?()
        let discordConnected = status?.botStatus == "online" || status?.botStatus == "connected"

        // Get config info for cluster details
        let config = await configProvider?()
        let clusterMode = config?.swiftMesh.mode ?? "standalone"
        let nodeName = config?.swiftMesh.nodeName ?? "SwiftBot"
        let meshEnabled = config?.general.webUIEnabled ?? false

        return jsonResponse([
            "nodeName": nodeName,
            "version": "1.0",
            "clusterMode": clusterMode,
            "meshEnabled": meshEnabled,
            "discordConnected": discordConnected
        ])
    }

    /// Reads `?category=automation|moderation`, defaulting to `.automation`
    /// when absent or unrecognised.
    private func categoryParam(from request: HTTPRequest) -> Automations.Category {
        if let raw = request.query["category"],
           let kind = Automations.Category(rawValue: raw) {
            return kind
        }
        return .automation
    }

    private func authenticatedSession(for request: HTTPRequest) -> Session? {
        // First try cookie-based session (WebUI)
        if let sessionID = cookie(named: "swiftbot_admin_session", request: request),
           let session = sessions[sessionID],
           session.expiresAt > Date(),
           sessionUserAgentMatches(session, request: request) {
            return session
        }

        return nil
    }

    /// Session was bound to a UA at login — reject if it changed. A session with
    /// no recorded UA (the browser sent none) isn't bound.
    private func sessionUserAgentMatches(_ session: Session, request: HTTPRequest) -> Bool {
        guard let bound = session.userAgentHash, !bound.isEmpty else { return true }
        return constantTimeEquals(bound, userAgentHash(for: request))
    }

    private func mediaAccessAuthorized(_ request: HTTPRequest) -> Bool {
        mediaSession(for: request) != nil
    }

    private func mediaSession(for request: HTTPRequest) -> Session? {
        if let session = authenticatedSession(for: request) { return session }
        guard let token = request.query["token"], !token.isEmpty,
              let boundSessionID = validateMediaAccessToken(token),
              let session = sessions[boundSessionID],
              session.expiresAt > Date() else {
            return nil
        }
        return session
    }

    /// Returns the number of seconds before a fresh seek may be attempted, or
    /// nil when this request is not a seek or reuses an admitted item/offset.
    private func mediaSeekRetryAfter(
        session: Session,
        itemToken: String,
        segment: String,
        now: Date
    ) -> Int? {
        let parts = segment.split(separator: "-", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "seek", let offset = Int(parts[1]),
              (0...604_800).contains(offset), String(offset) == parts[1] else { return nil }

        mediaSeekStarts = mediaSeekStarts
            .mapValues { starts in starts.filter { now.timeIntervalSince($0.value) < 60 } }
            .filter { !$0.value.isEmpty }

        let accountKey = sha256Hex("hls-seek-account:\(session.userID)")
        let seekKey = sha256Hex("\(itemToken)|\(offset)")
        var starts = mediaSeekStarts[accountKey] ?? [:]
        if starts[seekKey] != nil { return nil }

        guard starts.count < mediaSeekStartsPerAccountPerMinute else {
            let oldest = starts.values.min() ?? now
            return max(1, Int(ceil(60 - now.timeIntervalSince(oldest))))
        }
        guard mediaSeekStarts[accountKey] != nil || mediaSeekStarts.count < maxTrackedMediaSeekAccounts else {
            return 60
        }
        starts[seekKey] = now
        mediaSeekStarts[accountKey] = starts
        return nil
    }

    private func validateCSRF(session: Session, request: HTTPRequest) -> Bool {
        guard let provided = request.headers["x-admin-csrf"] else { return false }
        return constantTimeEquals(provided, session.csrfToken)
    }

    private func cookie(named name: String, request: HTTPRequest) -> String? {
        guard let cookieHeader = request.headers["cookie"] else { return nil }
        let cookies = cookieHeader.split(separator: ";")
        for cookie in cookies {
            let parts = cookie.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            if key == name {
                return String(parts[1])
            }
        }
        return nil
    }

    /// Signs out Discord sessions the allow-list no longer covers, so removing
    /// someone or switching authorization modes takes effect immediately rather
    /// than when their session expires.
    /// Local fallback sessions (`local:`) never go through the list.
    private func revokeSessionsOutsideAllowList(previous: [String]) {
        func normalizedIDs(_ ids: [String]) -> Set<String> {
            Set(ids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        }

        let allowed = normalizedIDs(config.allowedUserIDs)
        guard allowed != normalizedIDs(previous) else { return }
        let revoked = sessions.values.filter {
            $0.role != .member
                && !$0.userID.hasPrefix("local:")
                && (allowed.isEmpty || !allowed.contains($0.userID))
        }
        guard !revoked.isEmpty else { return }
        let detail = allowed.isEmpty ? "Sign-in policy changed to server managers" : "Removed from the access list"
        for session in revoked {
            sessions[session.id] = nil
            audit(source: "Web Auth", actor: "\(session.username) (\(session.userID))", action: "Signed out", detail: detail, level: "warning")
        }
        persistSessions()
    }

    private func isAuthorized(userID: String, guilds: [DiscordGuildSummary]) async -> Bool {
        // A non-empty list is a strict allow-list: only the listed people get
        // in, server managers included. The list only reaches here when
        // "Only allow specific people" is on (see configureAdminWebServer).
        let allowed = config.allowedUserIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !allowed.isEmpty {
            return allowed.contains(userID)
        }

        let connectedGuildIDs = await connectedGuildIDsProvider?() ?? []
        guard Self.isMemberOfConnectedGuild(guilds: guilds, connectedGuildIDs: connectedGuildIDs) else { return false }
        return guilds.contains { guild in
            guard connectedGuildIDs.contains(guild.id) else { return false }
            if guild.owner == true { return true }
            guard let raw = guild.permissions, let permissions = UInt64(raw) else { return false }
            let administratorBit: UInt64 = 1 << 3
            let manageGuildBit: UInt64 = 1 << 5
            return (permissions & administratorBit) != 0 || (permissions & manageGuildBit) != 0
        }
    }

    /// Signs a server member in to the member view. No 2FA requirement:
    /// members only ever see their own Replay and clips.
    private func startMemberSession(user: DiscordUser, guildIDs: [String], request: HTTPRequest, pendingState: PendingState) async -> Data {
        var session = Session(
            id: randomToken(),
            userID: user.id,
            username: user.username,
            globalName: user.globalName,
            discriminator: user.discriminator,
            avatar: user.avatar,
            csrfToken: randomToken(),
            expiresAt: Date().addingTimeInterval(sessionTTL),
            userAgentHash: userAgentHash(for: request),
            role: .member
        )
        session.guildIDs = guildIDs
        guard commitSession(session) else { return storageUnavailable() }
        await logger?("Web UI member sign-in for \(user.username) (\(user.id))")
        audit(source: "Web Auth", actor: "\(user.username) (\(user.id))", action: "Member signed in", detail: "\(guildIDs.count) server\(guildIDs.count == 1 ? "" : "s")", level: "ok")
        return redirectResponse(to: "/", headers: ["Set-Cookie": sessionCookie(for: session.id, secure: isHTTPSRequest(request))])
    }

    private func isMemberOfConnectedGuild(guilds: [DiscordGuildSummary]) async -> Bool {
        let connectedGuildIDs = await connectedGuildIDsProvider?() ?? []
        return Self.isMemberOfConnectedGuild(guilds: guilds, connectedGuildIDs: connectedGuildIDs)
    }

    private static func isMemberOfConnectedGuild(guilds: [DiscordGuildSummary], connectedGuildIDs: Set<String>) -> Bool {
        guard !connectedGuildIDs.isEmpty else { return false }
        return guilds.contains { connectedGuildIDs.contains($0.id) }
    }

    private struct DiscordToken {
        let accessToken: String
        let refreshToken: String?
    }

    private func exchangeDiscordCode(code: String, codeVerifier: String?) async throws -> DiscordToken {
        guard let url = URL(string: "https://discord.com/api/oauth2/token") else {
            throw OAuthError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = [
            "client_id": config.discordOAuth.clientID,
            "client_secret": config.discordOAuth.clientSecret,
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI()
        ]
        if let codeVerifier {
            form["code_verifier"] = codeVerifier
        }
        request.httpBody = form
            .map { key, value in
                "\(percentEncode(key))=\(percentEncode(value))"
            }
            .sorted()
            .joined(separator: "&")
            .data(using: .utf8)

        let (data, response) = try await oauthURLSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw OAuthError.tokenExchangeFailed((response as? HTTPURLResponse)?.statusCode ?? -1, "Discord rejected the token exchange.")
        }

        guard
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let accessToken = object["access_token"] as? String,
            !accessToken.isEmpty
        else {
            throw OAuthError.tokenExchangeFailed(http.statusCode, "Discord returned an invalid token response.")
        }

        return DiscordToken(accessToken: accessToken, refreshToken: object["refresh_token"] as? String)
    }

    private func fetchDiscordUser(accessToken: String) async throws -> DiscordUser {
        guard let url = URL(string: "https://discord.com/api/users/@me") else {
            throw OAuthError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await oauthURLSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OAuthError.userFetchFailed((response as? HTTPURLResponse)?.statusCode ?? -1, body)
        }

        guard
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let id = object["id"] as? String,
            let username = object["username"] as? String
        else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OAuthError.userFetchFailed(http.statusCode, "Unexpected user payload: \(body)")
        }

        return DiscordUser(
            id: id,
            username: username,
            globalName: object["global_name"] as? String,
            discriminator: object["discriminator"] as? String,
            avatar: object["avatar"] as? String,
            mfaEnabled: (object["mfa_enabled"] as? Bool) ?? false
        )
    }

    private func fetchDiscordGuilds(accessToken: String) async throws -> [DiscordGuildSummary] {
        guard let url = URL(string: "https://discord.com/api/users/@me/guilds") else {
            throw OAuthError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await oauthURLSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OAuthError.guildFetchFailed((response as? HTTPURLResponse)?.statusCode ?? -1, body)
        }

        guard let array = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OAuthError.guildFetchFailed(http.statusCode, "Unexpected guild payload: \(body)")
        }

        return array.compactMap { item in
            guard let id = item["id"] as? String else { return nil }

            let owner: Bool?
            if let value = item["owner"] as? Bool {
                owner = value
            } else {
                owner = nil
            }

            let permissions = (item["permissions"] as? String)
                ?? (item["permissions_new"] as? String)
                ?? (item["permissions"] as? NSNumber)?.stringValue
                ?? (item["permissions_new"] as? NSNumber)?.stringValue

            return DiscordGuildSummary(id: id, owner: owner, permissions: permissions)
        }
    }

    private func redirectURI() -> String {
        let resolvedBase = activePublicBaseURL.isEmpty
            ? resolvedPublicBaseURL(usingTLS: config.https != nil)
            : activePublicBaseURL

        Task {
            await logger?("[OAuth] Constructing redirectURI from base='\(resolvedBase)' and path='\(config.redirectPath)'")
        }

        let result = adminWebOAuthRedirectURL(baseURL: resolvedBase, redirectPath: config.redirectPath)

        Task {
            await logger?("[OAuth] Resulting redirectURI: \(result)")
        }

        return result
    }

    /// Scheme, host and port of a URL: `url` for building links, `host` as a
    /// browser sends it in the Host header (port included unless default).
    static func origin(of rawURL: String) -> (url: String, host: String)? {
        guard let components = URLComponents(string: rawURL),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host?.lowercased(), !host.isEmpty else { return nil }
        let isDefaultPort = components.port == nil
            || (scheme == "https" && components.port == 443)
            || (scheme == "http" && components.port == 80)
        let hostHeader = isDefaultPort ? host : "\(host):\(components.port!)"
        return ("\(scheme)://\(hostHeader)", hostHeader)
    }

    /// Whether a request arrived through the public Cloudflare tunnel rather
    /// than from this Mac or the local network. Cloudflare adds these headers
    /// to every tunnelled request and visitors can't remove them; someone on
    /// the LAN adding them only locks themselves out.
    /// SwiftMiner's companion routes (`GET /v1/users`, `POST /v1/users/{id}/dm/test`)
    /// list every member and make the bot DM anyone, so the internet must not
    /// reach them. A valid SwiftMiner signature is accepted from anywhere.
    /// Unsigned calls are accepted only on a direct connection (this Mac or the
    /// LAN), which is how SwiftMiner reaches SwiftBot today; through the public
    /// tunnel they are refused.
    private func companionRequestAllowed(_ request: HTTPRequest) async -> Bool {
        let secret = (await companionSSOConfigProvider?().secret ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else {
            return false
        }
        if Self.hasValidSwiftMinerSignature(headers: request.headers, body: request.body, secret: secret) {
            await swiftMinerContact?()
            return true
        }
        audit(
            source: "Companion Auth",
            actor: rateLimitClientKey(request),
            action: "Companion request rejected",
            detail: "Missing or invalid SwiftMiner HMAC signature on \(request.path)",
            level: "warning"
        )
        return false
    }

    private func pruneLocalLoginBucketsIfNeeded(now: Date = Date()) {
        if localLoginAttempts.count >= localLoginMaxTrackedKeys {
            localLoginAttempts = localLoginAttempts.filter { _, bucket in
                (bucket.lockedUntil.map { $0 > now } ?? false)
                    || bucket.failures.contains(where: { now.timeIntervalSince($0) < loginFailureWindow })
            }
            if localLoginAttempts.count >= localLoginMaxTrackedKeys {
                localLoginAttempts.removeAll(keepingCapacity: true)
            }
        }
        if localLoginIPAttempts.count >= localLoginMaxTrackedKeys {
            localLoginIPAttempts = localLoginIPAttempts.filter { _, bucket in
                (bucket.lockedUntil.map { $0 > now } ?? false)
                    || bucket.failures.contains(where: { now.timeIntervalSince($0) < loginFailureWindow })
            }
            if localLoginIPAttempts.count >= localLoginMaxTrackedKeys {
                localLoginIPAttempts.removeAll(keepingCapacity: true)
            }
        }
    }

    /// Returns `true` when `peerIP` is a loopback, RFC 1918 LAN, IPv6 ULA, or link-local address.
    /// Rejects nil/unknown or globally routable internet IPs so direct-TLS callers cannot
    /// spoof `Host: 127.0.0.1` to reach `/auth/local/login`.
    static func isLocalNetworkOrLoopbackPeer(_ peerIP: String?) -> Bool {
        guard let raw = peerIP?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        if isLoopbackPeer(raw) { return true }
        var host = raw.lowercased()
        if let zone = host.firstIndex(of: "%") { host = String(host[..<zone]) }
        if host.hasPrefix("::ffff:") { host = String(host.dropFirst(7)) }
        var v4 = in_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            let ip = UInt32(bigEndian: v4.s_addr)
            return (ip & 0xFF00_0000) == 0x0A00_0000 // 10.0.0.0/8
                || (ip & 0xFFF0_0000) == 0xAC10_0000 // 172.16.0.0/12
                || (ip & 0xFFFF_0000) == 0xC0A8_0000 // 192.168.0.0/16
                || (ip & 0xFFFF_0000) == 0xA9FE_0000 // 169.254.0.0/16
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, host, &v6) == 1 {
            let bytes = withUnsafeBytes(of: &v6) { Array($0) }
            return (bytes[0] & 0xFE) == 0xFC || (bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80)
        }
        return false
    }

    private func companionForbiddenResponse() -> Data {
        jsonResponse(
            ["error": "companion_local_only", "message": "This SwiftMiner route needs a SwiftMiner signature when called through the public address."],
            status: "403 Forbidden"
        )
    }

    /// Same scheme as SwiftMiner's webhooks: `v1=` + hex HMAC-SHA256 of
    /// "<timestamp>.<body>", with the timestamp within five minutes.
    static func hasValidSwiftMinerSignature(headers: [String: String], body: Data, secret: String, now: Date = Date()) -> Bool {
        guard let timestamp = headers["x-swiftminer-timestamp"],
              let signature = headers["x-swiftminer-signature"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let timestampValue = TimeInterval(timestamp),
              abs(now.timeIntervalSince1970 - timestampValue) <= 300 else {
            return false
        }
        let mac = HMAC<SHA256>.authenticationCode(for: Data("\(timestamp).".utf8) + body, using: SymmetricKey(data: Data(secret.utf8)))
        let expected = "v1=" + mac.map { String(format: "%02x", $0) }.joined()
        return Data(signature.utf8).count == Data(expected.utf8).count
            && zip(Data(signature.utf8), Data(expected.utf8)).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    // Only the loopback transport can vouch for a TLS terminator. Never
    // construct a redirect or a Discord callback from forwarding headers.
    private func proxyTransportResponse(_ request: HTTPRequest) -> Data? {
        guard Self.transport == .loopback,
              !request.path.hasPrefix("/v1/"),
              !["/health", "/live", "/webhooks/swiftminer/events"].contains(request.path),
              let origin = Self.origin(of: config.publicBaseURL), origin.url.hasPrefix("https://")
        else { return nil }
        let local = Self.isLoopbackPeer(request.peerIP)
        if local, let host = request.headers["x-forwarded-host"]?.lowercased(),
           host != origin.host && host != origin.host + ":443" {
            return httpResponse(status: "421 Misdirected Request", body: Data())
        }
        if isHTTPSRequest(request) { return nil }
        let proto = request.headers["x-forwarded-proto"]?.lowercased()
        let upgrade = local && proto == "http"
        guard config.requireProxyHTTPS || upgrade else { return nil }
        if (upgrade || (local && !isPublicTunnelRequest(request))),
           ["GET", "HEAD"].contains(request.method),
           request.target.hasPrefix("/"), !request.target.hasPrefix("//"),
           !request.target.contains("\\"), request.target.rangeOfCharacter(from: .controlCharacters) == nil {
            return redirectResponse(to: origin.url + request.target)
        }
        return httpResponse(status: "403 Forbidden", body: Data("HTTPS required. Check the proxy's X-Forwarded-Proto header.".utf8))
    }

    private func isPublicTunnelRequest(_ request: HTTPRequest) -> Bool {
        if ["cf-connecting-ip", "cf-ray", "forwarded", "x-forwarded-for", "x-forwarded-host", "x-forwarded-proto"]
            .contains(where: { request.headers[$0] != nil }) { return true }
        guard let publicHost = passkeyOrigin().flatMap({ Self.origin(of: $0)?.host }),
              let requestHost = request.headers["host"]?.lowercased() else { return false }
        return requestHost == publicHost || requestHost == publicHost + ":443"
    }

    private func percentEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
    }

    /// Discord snowflakes are decimal unsigned integers. Keeping this check at
    /// the HTTP boundary prevents malformed identifiers being interpolated into
    /// a Discord REST route by a future action runner.
    private static func isDiscordSnowflake(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 32 && value.allSatisfy(\.isNumber)
    }

    private func randomToken() -> String {
        // Use 48 bytes to ensure we get a 64-character string after base64 encoding.
        // RFC 7636 (PKCE) requires code_verifier to be between 43 and 128 characters.
        let bytes = (0..<48).map { _ in UInt8.random(in: 0...255) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    func setHostOperations(
        run: @escaping @Sendable (AdminWebHostOperation) async -> String?,
        permissions: @escaping @Sendable () async -> AdminWebBotPermissionsPayload,
        updates: @escaping @Sendable () async -> AdminWebUpdatesPayload?
    ) {
        hostOperationRunner = run
        botPermissionsProvider = permissions
        updatesProvider = updates
    }

    func setVoiceMemberActions(
        run: @escaping @Sendable (AdminWebVoiceMemberAction) async -> String?
    ) {
        voiceMemberActionRunner = run
    }

    static let hostOperationPaths: Set<String> = [
        "/api/bot/start", "/api/bot/stop", "/api/bot/restart",
        "/api/announcer/test", "/api/announcer/reconnect",
        "/api/welcome-flow/test", "/api/welcome-flow/invites/refresh",
        "/api/sweep/draft/test-mvp",
        "/api/updates/check", "/api/updates/install", "/api/updates/settings",
        "/api/cache/clear", "/api/activity/clear", "/api/bot/permissions/force-rejoin"
    ]

    private func staleVoiceResponse() -> Data {
        jsonResponse(["error": "stale_voice", "message": "Another admin changed this voice. Reload Announcer to see the latest blend."], status: "409 Conflict")
    }

    private func handleCustomVoice(_ request: HTTPRequest) async -> Data {
        guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
        guard requireRole(.admin, session: session) else { return forbiddenResponse() }
        guard validateCSRF(session: session, request: request) else {
            return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
        }
        guard request.body.count <= 2048,
              let edit = try? decoder.decode(AnnouncerCustomVoiceEdit.self, from: request.body) else {
            return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
        }
        guard let editCustomVoice else {
            return jsonResponse(["error": "announcer_unavailable"], status: "503 Service Unavailable")
        }
        do {
            let voices = try await editCustomVoice(edit)
            audit(source: "webui", actor: actorLabel(session), action: "announcer.voice." + edit.action.rawValue,
                  detail: edit.action == .update ? "Updated a custom voice" :
                    (edit.action == .remove ? "Removed a custom voice" : "Saved a custom voice"))
            return jsonResponse(["ok": true, "customVoices": voices])
        } catch AnnouncerCustomVoiceEdit.Failure.stale {
            return staleVoiceResponse()
        } catch AnnouncerCustomVoiceEdit.Failure.duplicateBlend {
            return jsonResponse(["error": "duplicate_blend", "message": "Another custom voice already uses this blend and speed."], status: "409 Conflict")
        } catch AnnouncerCustomVoiceEdit.Failure.duplicateName {
            return jsonResponse(["error": "duplicate_name", "message": "That name is already in use. Choose another name."], status: "409 Conflict")
        } catch AnnouncerCustomVoiceEdit.Failure.invalidName {
            return jsonResponse(["error": "invalid_name", "message": "Enter a name of up to 48 characters on one line."], status: "400 Bad Request")
        } catch AnnouncerCustomVoiceEdit.Failure.invalidBlend {
            return jsonResponse(["error": "invalid_blend", "message": "Choose two different Kokoro voices."], status: "400 Bad Request")
        } catch {
            return jsonResponse(["error": "announcer_unavailable"], status: "503 Service Unavailable")
        }
    }

    private static func validAnnouncerVoice(_ id: String) -> Bool {
        guard id.utf8.count <= 512 else { return false }
        guard id.hasPrefix(KokoroVoice.prefix) else { return true }
        return KokoroVoice(String(id.dropFirst(KokoroVoice.prefix.count))) != nil
    }

    private func handleAnnouncerPreview(_ request: HTTPRequest) async -> Data {
        guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
        guard requireRole(.admin, session: session) else { return forbiddenResponse() }
        guard validateCSRF(session: session, request: request) else {
            return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
        }
        // Match the single-line browser input and its UTF-16 maxlength.
        guard request.body.count <= 2048,
              let fields = try? decoder.decode([String: String].self, from: request.body),
              fields.keys.allSatisfy({ $0 == "voiceID" || $0 == "text" || $0 == "scope" }),
              let selected = fields["voiceID"], selected.utf8.count <= 512,
              fields["scope"] == nil || (fields["scope"] == "automatic" && selected.isEmpty) else {
            return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
        }
        let text = fields["text"] ?? ""
        guard text.utf16.count <= 120,
              !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || CharacterSet.newlines.contains($0) }) else {
            return jsonResponse(["error": "invalid_preview_text"], status: "400 Bad Request")
        }
        guard !voicePreviewActive, ContinuousClock.now >= nextVoicePreview else {
            return jsonResponse(["error": "preview_busy"], status: "429 Too Many Requests")
        }
        voicePreviewActive = true
        nextVoicePreview = .now.advanced(by: .milliseconds(500))
        defer { voicePreviewActive = false }
        do {
            var identifier = selected
            // Preview Auto independently of the current voice. Older clients
            // may still request the current voice with an empty selection.
            if selected.isEmpty, fields["scope"] != "automatic" {
                identifier = await announcerProvider?().preferredVoiceIdentifier ?? ""
            }
            guard let wav = try await VoiceTTSSource.browserPreview(identifier: identifier, text: text) else {
                return jsonResponse(["error": "voice_unavailable"], status: "422 Unprocessable Content")
            }
            return httpResponse(status: "200 OK", body: wav, contentType: "audio/wav")
        } catch VoiceTTSSource.PreviewError.tooLong {
            return jsonResponse(["error": "preview_too_long"], status: "413 Content Too Large")
        } catch {
            return jsonResponse(["error": "preview_failed"], status: "503 Service Unavailable")
        }
    }

    /// `GET /api/bot/permissions` and `GET /api/updates`.
    private func handleHostSnapshot(_ request: HTTPRequest) async -> Data {
        guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
        guard requireRole(.admin, session: session) else { return forbiddenResponse() }
        if request.path == "/api/bot/permissions" {
            guard let provider = botPermissionsProvider else {
                return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
            }
            return codableResponse(await provider())
        }
        guard let payload = await updatesProvider?() else {
            return jsonResponse(["error": "unavailable", "message": "Software updates aren’t available yet. Open SwiftBot on the Mac once."], status: "503 Service Unavailable")
        }
        return codableResponse(payload)
    }

    private func handleHostOperation(_ request: HTTPRequest) async -> Data {
        guard let session = authenticatedSession(for: request) else { return unauthorizedResponse() }
        guard requireRole(.admin, session: session) else { return forbiddenResponse() }
        guard validateCSRF(session: session, request: request) else {
            return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
        }

        let operation: AdminWebHostOperation
        let auditAction: String?
        switch request.path {
        case "/api/bot/start": (operation, auditAction) = (.startBot, "Started the bot")
        case "/api/bot/stop": (operation, auditAction) = (.stopBot, "Stopped the bot")
        case "/api/bot/restart": (operation, auditAction) = (.restartBot, "Restarted the bot")
        case "/api/announcer/test": (operation, auditAction) = (.announcerTest, nil)
        case "/api/announcer/reconnect": (operation, auditAction) = (.announcerReconnect, "Reconnected the announcer")
        case "/api/welcome-flow/test": (operation, auditAction) = (.welcomeTest, "Sent a test welcome")
        case "/api/welcome-flow/invites/refresh": (operation, auditAction) = (.refreshWelcomeInvites, nil)
        case "/api/sweep/draft/test-mvp":
            guard let policy = try? apiDecoder.decode(SweepPolicy.self, from: request.body) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            (operation, auditAction) = (.sweepTestMVP(policy), "Sent a test weekly MVP")
        case "/api/updates/check": (operation, auditAction) = (.checkForUpdates, nil)
        case "/api/updates/install": (operation, auditAction) = (.installUpdate, "Installed a software update")
        case "/api/updates/settings":
            guard let patch = try? apiDecoder.decode(AdminWebUpdatesSettingsPatch.self, from: request.body),
                  patch.automaticChecks != nil || patch.unattended != nil else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            if let automatic = patch.automaticChecks {
                (operation, auditAction) = (.setAutomaticUpdateChecks(automatic), "\(automatic ? "Turned on" : "Turned off") automatic update checks")
            } else {
                let unattended = patch.unattended ?? false
                (operation, auditAction) = (.setUnattendedUpdates(unattended), "\(unattended ? "Turned on" : "Turned off") unattended updates")
            }
        case "/api/cache/clear": (operation, auditAction) = (.clearCachedData, "Cleared cached server data")
        case "/api/activity/clear": (operation, auditAction) = (.clearActivity, "Cleared activity")
        case "/api/bot/permissions/force-rejoin":
            guard let body = try? apiDecoder.decode(AdminWebForceRejoinRequest.self, from: request.body),
                  !body.guildID.isEmpty, body.guildID.allSatisfy(\.isNumber) else {
                return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
            }
            (operation, auditAction) = (.forceRejoin(guildID: body.guildID), "Removed SwiftBot from server \(body.guildID) to re-invite it")
        default:
            return jsonResponse(["error": "not_found"], status: "404 Not Found")
        }

        guard let runner = hostOperationRunner else {
            return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
        }
        if let problem = await runner(operation) {
            return jsonResponse(["error": "failed", "message": problem], status: "409 Conflict")
        }
        if let auditAction {
            audit(source: "Web Config", actor: actorLabel(session), action: auditAction, level: "ok")
        }
        return jsonResponse(["ok": true])
    }

    /// Installs (or replaces) the structured audit-log sink. Hooks AppModel's
    /// `recordAudit(...)` to the web server's auth/config events.
    func setAutomationSimulator(_ simulator: @escaping @Sendable (AdminWebAutomationSimulationRequest) async -> AdminWebAutomationSimulationPayload?) {
        automationSimulator = simulator
    }

    #if DEBUG
    func setAutomationsProviderForTesting(_ provider: @escaping @Sendable (Automations.Category) async -> AdminWebAutomationsPayload) {
        automationsProvider = provider
    }
    #endif

    func setActivityReportProvider(_ provider: @escaping @Sendable () async -> String) {
        activityReportProvider = provider
    }

    func setGameProviderCredentialUpdater(_ updater: @escaping @Sendable (String, String?) async -> String) {
        self.gameProviderCredentialUpdater = updater
    }

    /// Extra checks for routes that write or hand out a secret: an encrypted
    /// connection (or a loopback peer) and a sign-in within the last 15
    /// minutes. Returns the refusal, or nil when the request may proceed.
    private func sensitiveSecretRefusal(session: Session, request: HTTPRequest, purpose: String) -> Data? {
        guard Self.transport == .tls || Self.isLoopbackPeer(request.peerIP) else {
            return jsonResponse([
                "error": "insecure_transport",
                "message": "Open the WebUI over https to \(purpose). Over plain http the secret could be read by anyone on the network."
            ], status: "400 Bad Request")
        }
        let signedInAt = session.expiresAt.addingTimeInterval(-sessionTTL)
        guard Date().timeIntervalSince(signedInAt) <= credentialReauthWindow else {
            return jsonResponse([
                "error": "reauth_required",
                "message": "For security, sign out and back in to \(purpose). You signed in more than 15 minutes ago."
            ], status: "401 Unauthorized")
        }
        return nil
    }

    /// `POST /api/gametracker/credential`. Write-only: a stolen session can
    /// replace or remove a key but never read one. On top of the usual admin
    /// and CSRF checks it needs a recent sign-in and an encrypted connection.
    private func handleGameProviderCredential(_ request: HTTPRequest) async -> Data {
        guard let session = authenticatedSession(for: request) else {
            return unauthorizedResponse()
        }
        guard requireRole(.admin, session: session) else {
            return forbiddenResponse()
        }
        guard validateCSRF(session: session, request: request) else {
            return jsonResponse(["error": "csrf_mismatch"], status: "403 Forbidden")
        }
        if let refusal = sensitiveSecretRefusal(session: session, request: request, purpose: "change API keys") {
            return refusal
        }
        guard let update = try? apiDecoder.decode(AdminWebGameProviderCredentialUpdate.self, from: request.body),
              let providerID = GameProviderID(rawValue: update.provider) else {
            return jsonResponse(["error": "invalid_payload"], status: "400 Bad Request")
        }
        let removing = update.remove == true
        guard removing || !(update.token ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return jsonResponse(["error": "invalid_payload", "message": "Paste a key, or remove the current one."], status: "400 Bad Request")
        }
        guard let updater = gameProviderCredentialUpdater else {
            return jsonResponse(["error": "unavailable"], status: "503 Service Unavailable")
        }

        let isTeam = update.team == true
        guard !isTeam || GameProviderCatalog.descriptor(for: providerID)?.supportsTeamCredential == true else {
            return jsonResponse(["error": "unsupported"], status: "400 Bad Request")
        }
        let result = await updater(isTeam ? providerID.rawValue + ".team" : providerID.rawValue, removing ? nil : update.token)
        let label = "\(providerID.displayName) \(isTeam ? "Team " : "")\(GameProviderCatalog.descriptor(for: providerID)?.auth.credentialLabel ?? "credential")"
        switch result {
        case GameProviderCredentialResult.saved.rawValue:
            audit(source: "Web Config", actor: actorLabel(session), action: removing ? "Removed \(label)" : "Replaced \(label)", level: "ok")
            return jsonResponse(["ok": true])
        case GameProviderCredentialResult.rejected.rawValue:
            audit(source: "Web Config", actor: actorLabel(session), action: "Tried a \(label) that was rejected", level: "warning")
            return jsonResponse(["error": "rejected", "message": "\(providerID.displayName) didn’t accept that key. Nothing was changed."], status: "400 Bad Request")
        case GameProviderCredentialResult.unreachable.rawValue:
            return jsonResponse(["error": "unreachable", "message": "Couldn’t reach \(providerID.displayName) to check the key, so it wasn’t saved. Try again in a minute."], status: "502 Bad Gateway")
        case GameProviderCredentialResult.misconfigured.rawValue:
            return jsonResponse(["error": "misconfigured", "message": "\(providerID.displayName)’s API address is set up wrong. Fix it under Integrations in the SwiftBot app on the Mac."], status: "400 Bad Request")
        default:
            return jsonResponse(["error": "invalid_payload", "message": "That doesn’t look like a valid key."], status: "400 Bad Request")
        }
    }

    /// Who to rate-limit. Behind cloudflared every visitor's socket peer is
    /// 127.0.0.1, so a per-socket bucket is one bucket for the whole internet
    /// and a single visitor can exhaust it. Only a loopback peer (cloudflared
    /// on this Mac) is trusted to name the real client; a direct LAN or TLS
    /// client could put anything in the header.
    private func rateLimitClientKey(_ request: HTTPRequest) -> String {
        if Self.isLoopbackPeer(request.peerIP),
           let forwarded = request.headers["cf-connecting-ip"]?.trimmingCharacters(in: .whitespaces),
           !forwarded.isEmpty, forwarded.count <= 64,
           forwarded.allSatisfy({ $0.isHexDigit || $0 == "." || $0 == ":" }) {
            return "cf:" + forwarded.lowercased()
        }
        return request.peerIP ?? "unknown"
    }

    /// Sliding one-minute window: true (and records the hit) while `key` is
    /// under `limit`, and the table under `maxKeys`.
    private func allowRequest(_ buckets: inout [String: [Date]], key: String, limit: Int, maxKeys: Int = 1_000, now: Date = Date()) -> Bool {
        buckets = buckets.mapValues { $0.filter { now.timeIntervalSince($0) < 60 } }.filter { !$0.value.isEmpty }
        guard (buckets[key]?.count ?? 0) < limit, buckets[key] != nil || buckets.count < maxKeys else { return false }
        buckets[key, default: []].append(now)
        return true
    }

    /// Bounds anonymous OAuth starts. Returns a 429 page when refused.
    private func oauthStartRefusal(_ request: HTTPRequest) -> Data? {
        pruneExpiredState()
        guard pendingStates.count < maxPendingOAuthStates,
              allowRequest(&oauthStartBuckets, key: rateLimitClientKey(request), limit: oauthStartsPerClientPerMinute) else {
            return oauthErrorPageResponse(
                status: "429 Too Many Requests",
                title: "Too many sign-in attempts",
                message: "Wait a minute, then try signing in again.",
                detail: "SwiftBot limits how often sign-in can be started."
            )
        }
        return nil
    }

    /// Loopback peers: a local browser, or a tunnel (cloudflared) on the same
    /// Mac that has already terminated TLS.
    nonisolated static func isLoopbackPeer(_ peerIP: String?) -> Bool {
        guard var address = peerIP?.lowercased() else { return false }
        if let scope = address.firstIndex(of: "%") { address = String(address[..<scope]) }
        return address == "127.0.0.1" || address == "::1" || address == "::ffff:127.0.0.1" || address.hasPrefix("127.")
    }

    func setAuditLogger(_ sink: @escaping @Sendable (String, String, String, String?, String) -> Void) {
        self.auditLogger = sink
    }

    /// Internal helper to emit a structured audit event.
    private func audit(
        source: String,
        actor: String,
        action: String,
        detail: String? = nil,
        level: String = "info"
    ) {
        auditLogger?(source, actor, action, detail, level)
    }

    /// Human-readable identifier for audit-log "actor" field given a session.
    private func actorLabel(_ session: Session) -> String {
        if session.userID.hasPrefix("local:") {
            return "local:\(session.username)"
        }
        return "\(session.username) (\(session.userID))"
    }

    private func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        var diff = UInt(a.count ^ b.count)
        for i in 0..<Swift.max(a.count, b.count) {
            let lb = i < a.count ? a[i] : 0
            let rb = i < b.count ? b[i] : 0
            diff |= UInt(lb ^ rb)
        }
        return diff == 0
    }

    private func serverSigningKey() -> SymmetricKey? {
        if let cachedSigningKey { return cachedSigningKey }
        do {
            let key: SymmetricKey
            if let encoded = try KeychainHelper.read(account: signingKeyKeychainAccount) {
                guard let data = Data(base64Encoded: encoded), data.count == 32 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                key = SymmetricKey(data: data)
            } else {
                key = SymmetricKey(size: .bits256)
                let encoded = key.withUnsafeBytes { Data($0) }.base64EncodedString()
                try KeychainHelper.storeVerified(encoded, account: signingKeyKeychainAccount)
            }
            cachedSigningKey = key
            return key
        } catch {
            Logger().error("Media signing key unavailable: \(error.localizedDescription)")
            return nil
        }
    }

    private func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func userAgentHash(for request: HTTPRequest) -> String {
        let ua = request.headers["user-agent"] ?? ""
        if ua.isEmpty { return "" }
        return sha256Hex(ua)
    }

    /// Mints a short-lived signed token granting media access for the given session.
    /// Format: base64url(payload) "." base64url(hmac) where payload is "<session binding>:<expiryEpoch>".
    private func mintMediaAccessToken(sessionID: String) -> (token: String, expiresAt: Date)? {
        guard let key = serverSigningKey() else { return nil }
        let expiresAt = Date().addingTimeInterval(mediaAccessTokenTTL)
        // The token travels in media URLs (history, logs, shared links), so it
        // must never carry the session cookie value. Bind it to a keyed digest
        // of the session instead; only this server can map it back.
        let payload = "\(mediaSessionBinding(for: sessionID, key: key)):\(Int(expiresAt.timeIntervalSince1970))"
        let payloadData = Data(payload.utf8)
        let signature = HMAC<SHA256>.authenticationCode(for: payloadData, using: key)
        let signatureData = Data(signature)
        let token = "\(base64URLEncode(payloadData)).\(base64URLEncode(signatureData))"
        return (token, expiresAt)
    }

    /// Keyed, one-way stand-in for a session ID inside media tokens.
    private func mediaSessionBinding(for sessionID: String, key: SymmetricKey) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data("media-session:\(sessionID)".utf8), using: key)
        return base64URLEncode(Data(mac))
    }

    /// Validates a media access token; returns the bound session ID on success.
    private func validateMediaAccessToken(_ token: String) -> String? {
        guard let binding = validatedMediaTokenBinding(token), let key = cachedSigningKey else { return nil }
        return sessions.keys.first { constantTimeEquals(mediaSessionBinding(for: $0, key: key), binding) }
    }

    private func validatedMediaTokenBinding(_ token: String) -> String? {
        let parts = token.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2,
              let payloadData = base64URLDecode(parts[0]),
              let signatureData = base64URLDecode(parts[1]),
              let payload = String(data: payloadData, encoding: .utf8) else {
            return nil
        }
        guard let key = serverSigningKey() else { return nil }
        let expected = HMAC<SHA256>.authenticationCode(for: payloadData, using: key)
        guard Data(expected).count == signatureData.count else { return nil }
        var diff: UInt8 = 0
        let expectedBytes = Data(expected)
        for i in 0..<expectedBytes.count {
            diff |= expectedBytes[i] ^ signatureData[i]
        }
        guard diff == 0 else { return nil }
        let segments = payload.split(separator: ":", maxSplits: 1).map(String.init)
        guard segments.count == 2,
              let expiry = TimeInterval(segments[1]),
              Date(timeIntervalSince1970: expiry) > Date() else {
            return nil
        }
        return segments[0]
    }

    private func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func sha256(_ string: String) -> Data {
        Data(CryptoKit.SHA256.hash(data: Data(string.utf8)))
    }

    private func base64URLDecode(_ input: String) -> Data? {
        var s = input.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s.append("=") }
        return Data(base64Encoded: s)
    }

    private func registerFailedAttempt(_ bucket: inout RateLimitBucket, threshold: Int, now: Date = Date()) {
        bucket.failures.removeAll { now.timeIntervalSince($0) > loginFailureWindow }
        bucket.failures.append(now)
        if bucket.failures.count >= threshold {
            bucket.lockedUntil = now.addingTimeInterval(loginLockoutDuration)
            bucket.failures.removeAll()
        }
    }

    private func isBucketLocked(_ bucket: RateLimitBucket, now: Date = Date()) -> Bool {
        if let until = bucket.lockedUntil, until > now { return true }
        return false
    }

    private func makeSession(
        userID: String,
        username: String,
        globalName: String?,
        discriminator: String?,
        avatar: String?,
        role: Role = .admin,
        userAgentHash: String? = nil
    ) -> Session {
        Session(
            id: randomToken(),
            userID: userID,
            username: username,
            globalName: globalName,
            discriminator: discriminator,
            avatar: avatar,
            csrfToken: randomToken(),
            expiresAt: Date().addingTimeInterval(sessionTTL),
            userAgentHash: userAgentHash,
            role: role
        )
    }

    private func sessionCookie(for sessionID: String, secure: Bool) -> String {
        cookieHeader(
            name: "swiftbot_admin_session",
            value: sessionID,
            maxAge: Int(sessionTTL),
            secure: secure
        )
    }

    private func cookieHeader(name: String, value: String, maxAge: Int, secure: Bool) -> String {
        "\(name)=\(value); Path=/; Max-Age=\(maxAge); HttpOnly\(secure ? "; Secure" : ""); SameSite=Lax"
    }

    /// Whether the browser reached us over HTTPS: TLS terminated here, or by
    /// a tunnel on this Mac (cloudflared) that says so. Only a loopback peer
    /// is trusted to set X-Forwarded-Proto. Plain-HTTP LAN visits get cookies
    /// without Secure, which browsers would otherwise refuse to store.
    private func isHTTPSRequest(_ request: HTTPRequest) -> Bool {
        if Self.transport == .tls { return true }
        guard Self.isLoopbackPeer(request.peerIP) else { return false }
        return request.headers["x-forwarded-proto"]?.lowercased() == "https"
    }

    private func pruneExpiredState() {
        let now = Date()
        pendingStates = pendingStates.filter { $0.value.expiresAt > now }
    }

    private func pruneExpiredSessions() {
        let now = Date()
        let beforeCount = sessions.count
        sessions = sessions.filter { $0.value.expiresAt > now }
        if sessions.count != beforeCount {
            persistSessions()
        }
    }

    private func storageUnavailable() -> Data {
        jsonResponse(["error": "storage_unavailable"], status: "503 Service Unavailable")
    }

    private var sessionDefaults: UserDefaults? {
        KeychainHelper.isRunningUnderXCTest ? nil : .standard
    }

    private func loadPersistedSessions() {
        guard persistAuthenticationState else { return }
        do {
            let stored = try KeychainHelper.read(account: sessionsKeychainAccount)
            let legacy = sessionDefaults?.data(forKey: sessionsDefaultsKey)
            var decoded: [String: Session] = [:]
            if let data = stored.map({ Data($0.utf8) }) ?? legacy {
                decoded = try decoder.decode([String: Session].self, from: data)
                if legacy != nil {
                    if stored == nil {
                        try KeychainHelper.storeVerified(String(decoding: data, as: UTF8.self), account: sessionsKeychainAccount)
                    }
                    // A previously committed Keychain snapshot takes precedence
                    // over stale legacy sessions, including revoked ones.
                    sessionDefaults?.removeObject(forKey: sessionsDefaultsKey)
                }
            }
            sessionStorageReady = true
            if sessionDefaults?.bool(forKey: sessionsDefaultsKey + ".revoked") == true {
                decoded.removeAll()
                try KeychainHelper.remove(account: sessionsKeychainAccount)
                sessionDefaults?.removeObject(forKey: sessionsDefaultsKey + ".revoked")
            }
            let now = Date()
            sessions = decoded.filter { $0.value.expiresAt > now }
        } catch {
            sessionStorageReady = false
            sessions.removeAll()
            Logger().error("Session restore failed: \(error.localizedDescription)")
        }
    }

    private func commitSession(_ session: Session) -> Bool {
        var next = sessions
        next[session.id] = session
        return commitSessions(next)
    }

    private func commitSessions(_ next: [String: Session]) -> Bool {
        if persistAuthenticationState {
            guard sessionStorageReady else { return false }
            do {
                if next.isEmpty {
                    try KeychainHelper.remove(account: sessionsKeychainAccount)
                } else {
                    try KeychainHelper.write(encoder.encode(next), account: sessionsKeychainAccount)
                }
                sessionDefaults?.removeObject(forKey: sessionsDefaultsKey + ".revoked")
            } catch {
                Logger().error("Session persistence failed: \(error.localizedDescription)")
                return false
            }
        }
        sessions = next
        return true
    }

    // Policy revocation must take effect even if the Keychain is locked.
    // Mark the old snapshot invalid so a restart cannot resurrect it.
    @discardableResult
    private func persistSessions() -> Bool {
        guard commitSessions(sessions) else {
            sessionDefaults?.set(true, forKey: sessionsDefaultsKey + ".revoked")
            return false
        }
        return true
    }

    private func rewindResponse(_ result: AdminWebRewindResult) -> Data {
        switch result {
        case .replay(let value): return codableResponse(value)
        case .member(let value): return codableResponse(value)
        case .phrase(let value): return codableResponse(value)
        case .recaps(let value): return codableResponse(value)
        case .recipients(let count): return jsonResponse(["count": count])
        case .ok: return jsonResponse(["ok": true])
        case .failure(let code): return jsonResponse(["error": code], status: "400 Bad Request")
        }
    }

    // Safari probes audio with a small range before requesting the rest of the preview.
    func discoveryMediaResponse(_ media: ExpressionProviderHub.Preview, range: String?) -> Data {
        var headers = ["Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff", "Accept-Ranges": "bytes"]
        let size = media.bytes.count
        guard let range else {
            return httpResponse(status: "200 OK", body: media.bytes, contentType: media.mime, headers: headers)
        }
        guard let part = AppModel.parseByteRange(range, fileSize: UInt64(size)) else {
            headers["Content-Range"] = "bytes */\(size)"
            return httpResponse(status: "416 Range Not Satisfiable", body: Data(), headers: headers)
        }
        let start = Int(part.offset), end = start + Int(part.length)
        headers["Content-Range"] = "bytes \(start)-\(end - 1)/\(size)"
        return httpResponse(status: "206 Partial Content", body: media.bytes.subdata(in: start..<end),
                            contentType: media.mime, headers: headers)
    }

    private func codableResponse<T: Encodable>(_ value: T) -> Data {
        let body = (try? apiEncoder.encode(value)) ?? Data("{}".utf8)
        return httpResponse(status: "200 OK", body: body, contentType: "application/json; charset=utf-8")
    }

    private func jsonResponse(_ object: [String: Any], status: String = "200 OK", headers: [String: String] = [:]) -> Data {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return httpResponse(status: status, body: data, contentType: "application/json; charset=utf-8", headers: headers)
    }

    private func cachedAnalytics(period: AnalyticsPeriod, includeMessageText: Bool) async -> AdminWebAnalyticsPayload {
        let key = AnalyticsCacheKey(period: period, includeMessageText: includeMessageText)
        if let cached = analyticsCache[key], Date().timeIntervalSince(cached.builtAt) < Self.analyticsCacheLifetime {
            return cached.payload
        }
        if let pending = analyticsInFlight[key] {
            return await pending.value
        }
        guard let provider = analyticsProvider else { return .empty }
        let build = Task { await provider(period, includeMessageText) }
        analyticsInFlight[key] = build
        let payload = await build.value
        analyticsInFlight[key] = nil
        analyticsCache[key] = (payload, Date())
        return payload
    }

    private func unauthorizedResponse() -> Data {
        jsonResponse(["error": "unauthorized"], status: "401 Unauthorized")
    }

    enum AuthStatusVariant {
        case success
        case denied
        case notFound
        case error
        case mfaRequired
        case liveOnline
    }

    private func authStatusPageResponse(
        status: String,
        title: String,
        eyebrow: String,
        message: String,
        detail: String,
        actionTitle: String,
        actionURL: String,
        variant: AuthStatusVariant = .success
    ) -> Data {
        let safeTitle = escapedHTML(title)
        let safeEyebrow = escapedHTML(eyebrow)
        let safeMessage = escapedHTML(message)
        let safeDetail = escapedHTML(detail)
        let safeActionTitle = escapedHTML(actionTitle)
        let safeActionURL = escapedHTML(actionURL)
        let isDenied = (variant == .denied)
        let isNotFound = (variant == .notFound)
        let isError = (variant == .error)
        let isMFARequired = (variant == .mfaRequired)
        let isLiveOnline = (variant == .liveOnline)
        let heroHTML: String
        let extraStyles: String
        let bgStreamHTML: String
        heroHTML = "<img src=\"/assets/SwiftBird3.png\" alt=\"SwiftBot Logo\">"

        extraStyles = """
        .bg-symbols {
          position: fixed;
          inset: 0;
          overflow: hidden;
          pointer-events: none;
          z-index: 0;
        }
        .bg-symbols span {
          position: absolute;
          bottom: -10vh;
          display: inline-flex;
          opacity: 0;
          will-change: transform, opacity;
          animation-name: status-float-up;
          animation-timing-function: linear;
          animation-iteration-count: infinite;
        }
        .bg-symbols svg {
          width: 100%;
          height: 100%;
          stroke-width: 1.6;
        }
        @keyframes status-float-up {
          0%   { transform: translateY(0) rotate(0deg); opacity: 0; }
          15%  { opacity: 0.55; }
          85%  { opacity: 0.55; }
          100% { transform: translateY(-120vh) rotate(360deg); opacity: 0; }
        }
        """

        let icons: [String]
        let palette: [String]
        if isDenied {
            icons = [
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/></svg>"#,
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3 4 6v6c0 5 3.5 8.5 8 10 4.5-1.5 8-5 8-10V6l-8-3z"/><path d="M9 9l6 6M15 9l-6 6"/></svg>"#,
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><path d="M5.6 5.6l12.8 12.8"/></svg>"#,
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3 2 20h20L12 3z"/><path d="M12 10v5M12 18h.01"/></svg>"#,
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><circle cx="8" cy="15" r="3"/><path d="M10 13l8-8M14 7l3 3M3 21 21 3"/></svg>"#
            ]
            palette = ["#ff8a3d", "#ff4d4d", "#ff6b35", "#e0392b", "#ffa066", "#c2410c", "#f97316"]
        } else if isNotFound {
            icons = ["?"]
            palette = ["#5b8def", "#7c5cff", "#3aa0ff", "#8aa6ff", "#a78bfa", "#60a5fa", "#818cf8"]
        } else if isError {
            icons = [
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3 2 20h20L12 3z"/><path d="M12 10v5M12 18h.01"/></svg>"#,
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M14.7 6.3a4 4 0 0 0 5 5L21 12.6 12.6 21a2 2 0 0 1-2.8-2.8L18.2 9.7a4 4 0 0 0-5-5L11.4 3 3 11.4a2 2 0 0 0 2.8 2.8z"/></svg>"#,
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M9 2v6M15 2v6M6 8h12v4a6 6 0 0 1-12 0z"/><path d="M12 18v4"/></svg>"#,
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M3 12a9 9 0 0 1 15-6.7L21 8"/><path d="M21 3v5h-5"/><path d="M21 12a9 9 0 0 1-15 6.7L3 16"/><path d="M3 21v-5h5"/></svg>"#
            ]
            palette = ["#f59e0b", "#fbbf24", "#facc15", "#eab308", "#d97706", "#fb923c", "#f97316"]
        } else if isMFARequired {
            // 2FA-themed glyphs: padlock, key, shield with check, authenticator
            // phone with shield, fingerprint, KeyRound, and a TOTP-style hexagon.
            icons = [
                // Padlock (closed)
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/></svg>"#,
                // Key
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><circle cx="7.5" cy="15.5" r="3.5"/><path d="M10 13 21 2"/><path d="M16 7l3 3"/><path d="M18 5l3 3"/></svg>"#,
                // Shield with checkmark
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3 4 6v6c0 5 3.5 8.5 8 10 4.5-1.5 8-5 8-10V6l-8-3z"/><path d="M9 12l2 2 4-4"/></svg>"#,
                // Phone with shield (authenticator app)
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><rect x="6" y="2" width="12" height="20" rx="2"/><path d="M12 18h.01"/><path d="M9 7l3-1 3 1v2.5c0 1.7-1.3 3-3 3.5-1.7-.5-3-1.8-3-3.5V7z"/></svg>"#,
                // Fingerprint
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M12 11v2a9 9 0 0 1-.6 3"/><path d="M9 13a3 3 0 1 1 6 0 9 9 0 0 1-.4 2.5"/><path d="M6 13a6 6 0 0 1 12 0v.5"/><path d="M3.5 12a8.5 8.5 0 0 1 17 0"/><path d="M7 18.8q.5-1 .8-2.3"/><path d="M16.5 19a17 17 0 0 0 1-3.5"/></svg>"#,
                // Lock with rounded keyhole (KeyRound style)
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><circle cx="8" cy="15" r="4"/><path d="M10.85 12.15 19 4"/><path d="M18 5l3 3"/><path d="M15 8l3 3"/></svg>"#,
                // TOTP hexagon
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><polygon points="12 2 21 7 21 17 12 22 3 17 3 7 12 2"/><circle cx="12" cy="12" r="3"/></svg>"#
            ]
            // Warm amber/gold palette — security warning without the harshness of red.
            palette = ["#f59e0b", "#fbbf24", "#fcd34d", "#facc15", "#eab308", "#d97706", "#f97316"]
        } else if isLiveOnline {
            // Approval / good / online glyphs for the public /live page.
            icons = [
                // Check in circle
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><polyline points="9 12 11 14 15 10"/></svg>"#,
                // Bare checkmark
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"/></svg>"#,
                // Shield with check (approved)
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3 4 6v6c0 5 3.5 8.5 8 10 4.5-1.5 8-5 8-10V6l-8-3z"/><polyline points="9 12 11 14 15 10"/></svg>"#,
                // Badge / award
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="9" r="6"/><polyline points="8.21 13.89 7 22 12 19 17 22 15.79 13.88"/></svg>"#,
                // Thumbs up
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M7 10v12"/><path d="M15 5.88 14 10h5.83a2 2 0 0 1 1.92 2.56l-2.33 8A2 2 0 0 1 17.5 22H7V10l4.7-7.4a1.5 1.5 0 0 1 2.6 1.4l-.3 1.88z"/></svg>"#,
                // Heart (alive / healthy)
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M20.84 4.61a5.5 5.5 0 0 0-7.78 0L12 5.67l-1.06-1.06a5.5 5.5 0 0 0-7.78 7.78l1.06 1.06L12 21.23l7.78-7.78 1.06-1.06a5.5 5.5 0 0 0 0-7.78z"/></svg>"#,
                // Sparkles
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3v4M12 17v4M3 12h4M17 12h4M5.6 5.6l2.8 2.8M15.6 15.6l2.8 2.8M5.6 18.4l2.8-2.8M15.6 8.4l2.8-2.8"/></svg>"#,
                // Signal/wifi waves
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12.55a11 11 0 0 1 14 0"/><path d="M2 8.82a15 15 0 0 1 20 0"/><path d="M8.5 16.43a6 6 0 0 1 7 0"/><circle cx="12" cy="20" r="1"/></svg>"#
            ]
            // Green / mint palette — universally "good".
            palette = ["#22c55e", "#16a34a", "#4ade80", "#34d399", "#10b981", "#86efac", "#15803d"]
        } else {
            // Success/Generic
            icons = [
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M22 11.08V12a10 10 0 1 1-5.93-9.14"/><polyline points="22 4 12 14.01 9 11.01"/></svg>"#,
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"/></svg>"#,
                #"<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round"><path d="M12 2L2 7l10 5 10-5-10-5zM2 17l10 5 10-5M2 12l10 5 10-5"/></svg>"#
            ]
            palette = ["#5865f2", "#4752c4", "#3b82f6", "#6366f1", "#818cf8"]
        }

        let count = 90
        var iconsHTML = ""
        var seed: UInt32 = 0x9E3779B1
        func next() -> Double {
            seed &+= 0x6D2B79F5
            var t = seed
            t = (t ^ (t >> 15)) &* (t | 1)
            t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
            return Double((t ^ (t >> 14)) & 0xFFFFFF) / Double(0xFFFFFF)
        }
        for _ in 0..<count {
            let leftPct = next() * 100.0
            let duration = 30.0 + next() * 40.0
            let delay = next() * duration
            let svg = icons[Int(next() * Double(icons.count)) % icons.count]
            let color = palette[Int(next() * Double(palette.count)) % palette.count]
            let size: String = (icons.count == 1 && icons[0] == "?") ? "font-size:\(18 + Int(next() * 40))px" : "width:\(14 + Int(next() * 22))px;height:\(14 + Int(next() * 22))px"
            iconsHTML += "<span style=\"left:\(String(format: "%.2f", leftPct))%;\(size);color:\(color);animation-duration:\(String(format: "%.2f", duration))s;animation-delay:-\(String(format: "%.2f", delay))s\">\(svg)</span>"
        }
        bgStreamHTML = "<div class=\"bg-symbols\" aria-hidden=\"true\">\(iconsHTML)</div>"
        let body = """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>\(safeTitle) - SwiftBot</title>
          <link rel="icon" type="image/png" href="/favicon.png">
          <style>
            :root {
              color-scheme: light dark;
              --page-bg: #080b11;
              --text: rgba(255, 255, 255, 0.94);
              --muted: rgba(255, 255, 255, 0.62);
              --soft: rgba(255, 255, 255, 0.42);
              --card: rgba(10, 10, 15, 0.45);
              --stroke: rgba(255, 255, 255, 0.15);
              --button: linear-gradient(135deg, #5865f2 0%, #4c57d6 100%);
            }
            @media (prefers-color-scheme: light) {
              :root {
                --page-bg: #f4f5f7;
                --text: #1d1d1f;
                --muted: rgba(0, 0, 0, 0.66);
                --soft: rgba(0, 0, 0, 0.50);
                --card: rgba(255, 255, 255, 0.45);
                --stroke: rgba(255, 255, 255, 0.45);
              }
            }
            * { box-sizing: border-box; }
            body {
              min-height: 100vh;
              margin: 0;
              display: grid;
              place-items: center;
              padding: 24px 20px;
              overflow: hidden;
              background: var(--page-bg);
              color: var(--text);
              font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "SF Pro Text", system-ui, sans-serif;
            }
            body::before {
              content: "";
              position: fixed;
              width: 40rem;
              height: 40rem;
              top: -10rem;
              left: 50%;
              transform: translateX(-50%);
              border-radius: 999px;
              background: radial-gradient(circle, rgba(32, 140, 255, 0.34), transparent 70%);
              filter: blur(80px);
              pointer-events: none;
            }
            body::after {
              content: "";
              position: fixed;
              inset: 0;
              opacity: 0.03;
              background-image: radial-gradient(circle at center, currentColor 1px, transparent 1px);
              background-size: 32px 32px;
              pointer-events: none;
            }
            main {
              position: relative;
              z-index: 1;
              width: min(440px, 100%);
              padding: 28px 22px 22px;
              border: 1px solid var(--stroke);
              border-radius: 24px;
              background: var(--card);
              box-shadow: 0 20px 50px rgba(0, 0, 0, 0.24);
              backdrop-filter: blur(12px) saturate(1.8);
              -webkit-backdrop-filter: blur(12px) saturate(1.8);
              text-align: center;
            }
            img {
              width: 88px;
              height: 88px;
              object-fit: contain;
              border-radius: 999px;
              filter: drop-shadow(0 0 20px rgba(255, 255, 255, 0.15));
            }
            .eyebrow {
              margin: 18px 0 8px;
              color: var(--soft);
              font-size: 11px;
              font-weight: 700;
              letter-spacing: 0.12em;
              text-transform: uppercase;
            }
            h1 {
              margin: 0;
              font-size: 32px;
              line-height: 1.05;
              letter-spacing: -0.03em;
            }
            p {
              margin: 10px auto 0;
              max-width: 336px;
              color: var(--muted);
              font-size: 14px;
              line-height: 1.48;
            }
            .detail {
              color: var(--soft);
              font-size: 13px;
            }
            a {
              width: 100%;
              height: 56px;
              margin-top: 24px;
              border-radius: 14px;
              display: inline-flex;
              align-items: center;
              justify-content: center;
              color: #fff;
              background: var(--button);
              font-size: 16px;
              font-weight: 650;
              text-decoration: none;
              box-shadow: 0 4px 15px rgba(88, 101, 242, 0.25);
            }
            a:hover { transform: translateY(-1px); }
            \(extraStyles)
          </style>
        </head>
        <body>
          \(bgStreamHTML)
          <main>
            \(heroHTML)
            <div class="eyebrow">\(safeEyebrow)</div>
            <h1>\(safeTitle)</h1>
            <p>\(safeMessage)</p>
            <p class="detail">\(safeDetail)</p>
            <a href="\(safeActionURL)">\(safeActionTitle)</a>
          </main>
        </body>
        </html>
        """
        return httpResponse(
            status: status,
            body: Data(body.utf8),
            contentType: "text/html; charset=utf-8",
            headers: ["Content-Security-Policy": contentSecurityPolicy(scriptNonce: nil)]
        )
        }

    private func escapedHTML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// A HEAD reply: the GET response's status and headers (Content-Length
    /// included) without its body.
    private func headersOnly(_ response: Data) -> Data {
        guard let end = response.range(of: Data("\r\n\r\n".utf8)) else { return response }
        return response.subdata(in: response.startIndex..<end.upperBound)
    }

    private func redirectResponse(to location: String, headers: [String: String] = [:]) -> Data {
        var finalHeaders = headers
        finalHeaders["Location"] = location
        return httpResponse(status: "302 Found", body: Data(), headers: finalHeaders)
    }

    /// The playback provider intentionally caps each read at 8 MiB. Downloads
    /// send those bounded reads sequentially as one full HTTP file response.
    private func transferOriginalRecording(request: HTTPRequest, token: String,
                                          streamSender: (@Sendable (Data) async throws -> Void)?) async -> Data {
        func header(_ response: BinaryHTTPResponse, _ name: String) -> String? {
            response.headers.first { $0.key.lowercased() == name.lowercased() }?.value
        }
        func range(_ response: BinaryHTTPResponse) -> (start: UInt64, end: UInt64, size: UInt64)? {
            guard response.status == "206 Partial Content", let value = header(response, "Content-Range"), value.hasPrefix("bytes ") else { return nil }
            let parts = value.dropFirst(6).split(separator: "/")
            guard parts.count == 2, let size = UInt64(parts[1]), size > 0 else { return nil }
            let bounds = parts[0].split(separator: "-")
            guard bounds.count == 2, let start = UInt64(bounds[0]), let end = UInt64(bounds[1]), start <= end, end < size,
                  end - start + 1 == UInt64(response.body.count), response.body.count <= 8 * 1024 * 1024 else { return nil }
            return (start, end, size)
        }
        guard let first = await mediaStreamProvider?(token, "bytes=0-0", "original"),
              let source = range(first), source.start == 0, source.end == 0 else {
            return jsonResponse(["error": "download_unavailable"], status: "404 Not Found")
        }
        let revision = header(first, "ETag")
        let rangeHeader: String?
        if let validator = request.headers["if-range"], validator != revision { rangeHeader = nil }
        else { rangeHeader = request.headers["range"] }
        let requested = AppModel.parseByteRange(rangeHeader, fileSize: source.size)
        if rangeHeader != nil && requested == nil {
            return httpResponse(status: "416 Range Not Satisfiable", body: Data(), headers: ["Content-Range": "bytes */\(source.size)"])
        }
        let offset = requested?.offset ?? 0
        let length = requested?.length ?? source.size
        let lastByte = offset + length - 1
        var headers = ["Content-Length": "\(length)", "Accept-Ranges": "bytes", "Connection": "close", "Cache-Control": "private, no-store"]
        // This filename comes from the original owner, never a cache filename.
        if let disposition = header(first, "Content-Disposition"), let separator = disposition.firstIndex(of: ";") {
            headers["Content-Disposition"] = "attachment" + disposition[separator...]
        } else { headers["Content-Disposition"] = "attachment; filename=\"recording\"" }
        if let revision { headers["ETag"] = revision }
        if requested != nil { headers["Content-Range"] = "bytes \(offset)-\(lastByte)/\(source.size)" }
        let head = httpResponse(status: requested == nil ? "200 OK" : "206 Partial Content", body: Data(), contentType: first.contentType, headers: headers)
        if request.method == "HEAD" { return head }
        guard let streamSender else { return jsonResponse(["error": "stream_transport_unavailable"], status: "503 Service Unavailable") }
        do {
            try await streamSender(head)
            var cursor = offset
            while cursor <= lastByte {
                try Task.checkCancellation()
                guard mediaAccessAuthorized(request) else { break }
                if let session = mediaSession(for: request), session.role == .member,
                   await memberMayPlay?(session.userID, token) != true { break }
                let chunkEnd = min(lastByte, cursor + 8 * 1024 * 1024 - 1)
                guard let chunk = await mediaStreamProvider?(token, "bytes=\(cursor)-\(chunkEnd)", "original"),
                      let received = range(chunk), received.start == cursor, received.end <= chunkEnd, received.size == source.size,
                      revision == nil || header(chunk, "ETag") == revision else { break }
                try await streamSender(chunk.body)
                cursor = received.end + 1
            }
        } catch {
            // Headers are already sent: close the transfer without inventing a
            // successful shorter file. Content-Length makes truncation detectable.
        }
        return Data()
    }

    private func httpResponse(
        status: String,
        body: Data,
        contentType: String = "text/plain; charset=utf-8",
        headers: [String: String] = [:]
    ) -> Data {
        let normalizedHeaders = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
        var response = "HTTP/1.1 \(status)\r\n"
        if normalizedHeaders["content-length"] == nil {
            response += "Content-Length: \(body.count)\r\n"
        }
        if normalizedHeaders["content-type"] == nil {
            response += "Content-Type: \(contentType)\r\n"
        }
        if normalizedHeaders["cache-control"] == nil {
            response += "Cache-Control: no-store\r\n"
        }
        if normalizedHeaders["x-content-type-options"] == nil {
            response += "X-Content-Type-Options: nosniff\r\n"
        }
        if normalizedHeaders["x-frame-options"] == nil {
            response += "X-Frame-Options: DENY\r\n"
        }
        if normalizedHeaders["referrer-policy"] == nil {
            response += "Referrer-Policy: no-referrer\r\n"
        }
        if normalizedHeaders["permissions-policy"] == nil {
            response += "Permissions-Policy: geolocation=(), microphone=(), camera=(), payment=()\r\n"
        }
        if normalizedHeaders["cross-origin-opener-policy"] == nil {
            response += "Cross-Origin-Opener-Policy: same-origin\r\n"
        }
        if normalizedHeaders["cross-origin-resource-policy"] == nil {
            response += "Cross-Origin-Resource-Policy: same-origin\r\n"
        }
        // Behind a TLS-terminating tunnel (cloudflared) this server speaks
        // plain HTTP, but the public address is HTTPS. Browsers ignore HSTS
        // received over plain HTTP, so LAN access is unaffected.
        let servedOverHTTPS = Self.transport == .tls || activePublicBaseURL.lowercased().hasPrefix("https://")
        if servedOverHTTPS, normalizedHeaders["strict-transport-security"] == nil {
            response += "Strict-Transport-Security: max-age=31536000; includeSubDomains\r\n"
        }
        // For HTML responses without an explicit CSP (e.g. auth status pages), apply
        // a nonce-less default that blocks all inline + external scripts. The index
        // page sets its own header with a nonce.
        if contentType.hasPrefix("text/html"), normalizedHeaders["content-security-policy"] == nil {
            response += "Content-Security-Policy: \(contentSecurityPolicy(scriptNonce: nil))\r\n"
        }
        headers.forEach { key, value in
            response += "\(key): \(value)\r\n"
        }
        if normalizedHeaders["connection"] == nil {
            // Only NIO reads a second request. The loopback NWConnection is
            // cancelled after one response, so proxies must not pool it.
            response += Self.transport == .loopback ? "Connection: close\r\n" : "Connection: keep-alive\r\n"
        }
        response += "\r\n"

        var data = Data(response.utf8)
        data.append(body)
        return data
    }
}

private final class AdminWebNIOHTTPHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    static let badRequestResponse = Data(
        "HTTP/1.1 400 Bad Request\r\nContent-Length: 11\r\nContent-Type: text/plain; charset=utf-8\r\nConnection: close\r\n\r\nBad Request".utf8
    )

    private static let activeConnectionCounter = OSAllocatedUnfairLock(initialState: 0)

    private let maxHTTPRequestSize: Int
    private let requestReadTimeout: TimeInterval
    private let maxConcurrentConnections: Int
    private let processor: @Sendable (Data, @escaping @Sendable (Data) async throws -> Void) async -> Data
    private var buffer = Data()
    private var isProcessing = false
    private var hasWrittenResponse = false
    private var hasAcquiredConnectionSlot = false
    private var requestStartDate: Date?
    private var processorTask: Task<Void, Never>?

    private struct SendableContext: @unchecked Sendable {
        let value: ChannelHandlerContext
    }

    init(
        maxHTTPRequestSize: Int,
        requestReadTimeout: TimeInterval = 15,
        maxConcurrentConnections: Int = 128,
        processor: @escaping @Sendable (Data, @escaping @Sendable (Data) async throws -> Void) async -> Data
    ) {
        self.maxHTTPRequestSize = maxHTTPRequestSize
        self.requestReadTimeout = requestReadTimeout
        self.maxConcurrentConnections = maxConcurrentConnections
        self.processor = processor
    }

    func channelActive(context: ChannelHandlerContext) {
        let allowed = Self.activeConnectionCounter.withLock { count -> Bool in
            guard count < maxConcurrentConnections else { return false }
            count += 1
            return true
        }
        guard allowed else {
            context.close(promise: nil)
            return
        }
        hasAcquiredConnectionSlot = true
        context.fireChannelActive()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var chunk = unwrapInboundIn(data)
        if requestStartDate == nil {
            requestStartDate = Date()
        } else if let started = requestStartDate, Date().timeIntervalSince(started) > requestReadTimeout {
            context.close(promise: nil)
            return
        }
        if let bytes = chunk.readBytes(length: chunk.readableBytes) {
            buffer.append(contentsOf: bytes)
        }

        guard buffer.count <= maxHTTPRequestSize else {
            if hasWrittenResponse { context.close(promise: nil) }
            else { writeResponse(Self.badRequestResponse, context: context, closeAfterWrite: true) }
            return
        }

        tryProcessNextRequest(context: context)
    }

    private func tryProcessNextRequest(context: ChannelHandlerContext) {
        guard !isProcessing, !hasWrittenResponse else { return }
        switch Self.extractNextHTTPRequest(buffer) {
        case .incomplete:
            return
        case .invalid:
            writeResponse(Self.badRequestResponse, context: context, closeAfterWrite: true)
            return
        case .frame(let frame):
            isProcessing = true
            requestStartDate = nil
            let requestData = frame.request
            buffer = frame.remainder
            let clientRequestedClose = frame.connectionClose

            let contextBox = SendableContext(value: context)
            let eventLoop = context.eventLoop
            let processor = processor
            processorTask = Task { [weak self] in
                let streamingHandler = self
                let response = await processor(requestData, { data in
                    let promise = eventLoop.makePromise(of: Void.self)
                    eventLoop.execute {
                        streamingHandler?.hasWrittenResponse = true
                        var chunk = contextBox.value.channel.allocator.buffer(capacity: data.count)
                        chunk.writeBytes(data)
                        contextBox.value.writeAndFlush(NIOAny(chunk), promise: promise)
                    }
                    try await promise.futureResult.get()
                })
                let serverRequestedClose = response.isEmpty || Self.responseRequestsClose(response)
                eventLoop.execute { [weak self] in
                    guard let handler = self else { return }
                    if response.isEmpty { contextBox.value.close(promise: nil); return }
                    handler.writeResponse(
                        response,
                        context: contextBox.value,
                        closeAfterWrite: clientRequestedClose || serverRequestedClose
                    )
                }
            }
        }
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        // Nothing read within the timeout: drop the connection. A request that
        // is already being processed is left to finish.
        if let idle = event as? IdleStateHandler.IdleStateEvent, idle == .read, !isProcessing {
            context.close(promise: nil)
            return
        }
        context.fireUserInboundEventTriggered(event)
    }

    func channelInactive(context: ChannelHandlerContext) {
        if hasAcquiredConnectionSlot {
            hasAcquiredConnectionSlot = false
            Self.activeConnectionCounter.withLock { count in
                count = max(0, count - 1)
            }
        }
        processorTask?.cancel()
        processorTask = nil
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        guard !hasWrittenResponse else {
            context.close(promise: nil)
            return
        }

        writeResponse(Self.badRequestResponse, context: context, closeAfterWrite: true)
    }

    private func writeResponse(_ response: Data, context: ChannelHandlerContext, closeAfterWrite: Bool) {
        guard !hasWrittenResponse else { return }
        hasWrittenResponse = true

        nonisolated(unsafe) let unsafeContext = context
        context.eventLoop.execute {
            var buffer = unsafeContext.channel.allocator.buffer(capacity: response.count)
            buffer.writeBytes(response)
            unsafeContext.writeAndFlush(self.wrapOutboundOut(buffer)).whenComplete { _ in
                if closeAfterWrite {
                    unsafeContext.close(promise: nil)
                    return
                }
                self.hasWrittenResponse = false
                self.isProcessing = false
                self.processorTask = nil
                self.tryProcessNextRequest(context: unsafeContext)
            }
        }
    }

    private struct HTTPFrame {
        let request: Data
        let remainder: Data
        let connectionClose: Bool
    }

    private enum HTTPFrameResult {
        case incomplete
        case invalid
        case frame(HTTPFrame)
    }

    private static func extractNextHTTPRequest(_ buffer: Data) -> HTTPFrameResult {
        guard let headerRange = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            return .incomplete
        }
        let headerData = buffer[..<headerRange.upperBound]
        guard let contentLength = parseValidatedContentLength(headerData) else {
            return .invalid
        }
        let (bodyEnd, overflow) = headerRange.upperBound.addingReportingOverflow(contentLength)
        guard !overflow, bodyEnd >= headerRange.upperBound else { return .invalid }
        guard buffer.count >= bodyEnd else { return .incomplete }
        let request = buffer.subdata(in: 0..<bodyEnd)
        let remainder = buffer.subdata(in: bodyEnd..<buffer.count)
        let close = clientRequestedClose(headerData)
        return .frame(HTTPFrame(request: request, remainder: remainder, connectionClose: close))
    }

    private static func clientRequestedClose(_ headerData: Data.SubSequence) -> Bool {
        guard let text = String(data: Data(headerData), encoding: .utf8) else { return false }
        for line in text.split(separator: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("connection:") {
                return lower.contains("close")
            }
        }
        // HTTP/1.0 defaults to close, HTTP/1.1 defaults to keep-alive.
        return text.contains(" HTTP/1.0")
    }

    private static func responseRequestsClose(_ response: Data) -> Bool {
        guard let headerEnd = response.range(of: Data("\r\n\r\n".utf8)) else { return false }
        let headerData = response[..<headerEnd.upperBound]
        guard let text = String(data: Data(headerData), encoding: .utf8) else { return false }
        for line in text.split(separator: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("connection:") {
                return lower.contains("close")
            }
        }
        return false
    }

    private static func isCompleteHTTPRequest(_ buffer: Data) -> Bool {
        if case .frame = extractNextHTTPRequest(buffer) { return true }
        return false
    }

    /// Rejects `Transfer-Encoding` and duplicate/malformed `Content-Length` headers
    /// to prevent HTTP request smuggling / desync.
    private static func parseValidatedContentLength(_ headerData: Data.SubSequence) -> Int? {
        guard let text = String(data: Data(headerData), encoding: .utf8) else { return nil }
        var foundLength: Int?
        for line in text.split(separator: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name == "transfer-encoding" {
                return nil
            }
            if name == "content-length" {
                guard foundLength == nil,
                      !value.isEmpty,
                      value.allSatisfy(\.isASCII),
                      value.allSatisfy(\.isNumber),
                      let count = Int(value),
                      count >= 0, count <= Int(Int32.max) else {
                    return nil
                }
                foundLength = count
            }
        }
        return foundLength ?? 0
    }
}

#if DEBUG
// MARK: - Test Seam
//
// The auth surface (sessions, CSRF, user-agent binding, role gating, media
// access tokens, login lockout) is reachable only through `process`, and every
// piece of state it reads is `private`. These hooks live in this file because
// Swift scopes `private` to the enclosing file — an extension anywhere else
// could not see them. They deliberately expose behaviour rather than internals:
// tests drive real HTTP bytes through the real router and assert on real
// responses, so they keep holding after a refactor of anything behind them.
extension AdminWebServer {
    func testSetCustomVoiceEditor(_ editor: @escaping CustomVoiceEditor) {
        editCustomVoice = editor
    }

    func testSetSoundUsageProvider(_ provider: @escaping @Sendable (String, Set<String>) async -> AdminWebSoundUsage?) {
        soundUsageProvider = provider
    }

    func testSetCommunityProvider(_ provider: @escaping @Sendable (ExpressionViewer, AdminWebExpressionsAction) async throws -> ExpressionCommunity) {
        communityProvider = provider
    }

    func testSetStatusProvider(_ provider: @escaping @Sendable () async -> AdminWebStatusPayload) {
        statusProvider = provider
    }

    /// Inserts a ready-made admin session and returns the values a client would
    /// need to use it. `userAgent` nil leaves the session unbound, matching a
    /// client that sent no UA header.
    func testSeedSession(
        userAgent: String? = nil,
        expiresIn: TimeInterval = 3_600,
        viewerRole: Bool = false,
        memberRole: Bool = false,
        userID: String = "1234567890"
    ) -> (id: String, csrf: String) {
        let session = Session(
            id: randomToken(),
            userID: userID,
            username: "audit-fixture",
            globalName: "Audit Fixture",
            discriminator: nil,
            avatar: nil,
            csrfToken: randomToken(),
            expiresAt: Date().addingTimeInterval(expiresIn),
            userAgentHash: userAgent.map { sha256Hex($0) },
            role: memberRole ? .member : viewerRole ? .viewer : .admin
        )
        sessions[session.id] = session
        return (session.id, session.csrfToken)
    }

    func testApplyAllowedUserIDs(_ allowedUserIDs: [String]) {
        persistAuthenticationState = false
        let previous = config.allowedUserIDs
        config.allowedUserIDs = allowedUserIDs
        revokeSessionsOutsideAllowList(previous: previous)
    }

    /// Feeds raw request bytes through the same entry point the NIO and Network
    /// listeners use, and hands back the raw response bytes.
    func testProcessRequest(_ raw: Data, peerIP: String? = nil,
                            streamSender: (@Sendable (Data) async throws -> Void)? = nil) async -> Data {
        await process(raw, peerIP: peerIP, streamSender: streamSender)
    }

    func testSetSwiftMinerCompanion(
        secret: String,
        users: @escaping @Sendable () async -> [AdminWebDiscordUser],
        sendDM: @escaping @Sendable (SwiftMinerDMRequest, String) async -> Bool
    ) {
        companionSSOConfigProvider = { (hostnames: [], secret: secret) }
        discordUsersProvider = users
        swiftMinerTestDMSender = sendDM
    }

    func testSetMediaStreamProvider(_ provider: @escaping @Sendable (String, String?, String?) async -> BinaryHTTPResponse?) {
        mediaStreamProvider = provider
    }

    func testSetMediaSeekNow(_ now: @escaping @Sendable () -> Date) {
        mediaSeekNow = now
    }

    func testSetRecordingComments(
        read: @escaping @Sendable (String) async throws -> [RecordingComment]?,
        write: @escaping @Sendable (String, UUID, String, String, String) async throws -> RecordingComment?,
        mayPlay: @escaping @Sendable (String, String) async -> Bool = { _, _ in false }
    ) {
        recordingCommentsProvider = read
        recordingCommentWriter = write
        memberMayPlay = mayPlay
    }

    /// Exercises both production HTTP writers on ephemeral loopback sockets.
    /// The NIO handler is the same one used behind the TLS handler in production.
    func testStartMediaTransport(useNIO: Bool) async throws -> URL {
        if useNIO {
            let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
            do {
                let channel = try await ServerBootstrap(group: group).childChannelInitializer { channel in
                    channel.pipeline.addHandler(AdminWebNIOHTTPHandler(maxHTTPRequestSize: self.maxHTTPRequestSize, processor: { data, sender in
                        await Self.$transport.withValue(.nioTest) {
                            await self.process(data, peerIP: "127.0.0.1", streamSender: sender)
                        }
                    }))
                }.bind(host: "127.0.0.1", port: 0).get()
                nioGroup = group
                nioChannel = channel
                return URL(string: "http://127.0.0.1:\(channel.localAddress!.port!)")!
            } catch { try? await shutdownEventLoopGroup(group); throw error }
        }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let testListener = try NWListener(using: parameters, on: .any)
        listener = testListener
        testListener.newConnectionHandler = { connection in
            connection.start(queue: DispatchQueue.global(qos: .utility))
            Task { await self.handleConnection(connection) }
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            testListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    testListener.stateUpdateHandler = nil
                    continuation.resume(returning: testListener.port!.rawValue)
                case .failed(let error):
                    testListener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            testListener.start(queue: DispatchQueue.global(qos: .utility))
        }
        return URL(string: "http://127.0.0.1:\(port)")!
    }

    /// Mints a media access token exactly as `GET /api/media/access-token` does.
    func testMintMediaAccessToken(sessionID: String) -> String {
        mintMediaAccessToken(sessionID: sessionID)?.token ?? ""
    }

    /// Drops a session from the store without waiting for its TTL, standing in
    /// for logout or eviction.
    func testRevokeSession(_ sessionID: String) {
        sessions.removeValue(forKey: sessionID)
    }

    /// Records `count` failed local logins for one IP/username pair and reports
    /// whether the bucket ended up locked.
    func testRegisterFailedLogins(count: Int, peerIP: String, username: String) -> Bool {
        let attemptKey = "\(peerIP)|\(username.lowercased())"
        var bucket = localLoginAttempts[attemptKey] ?? RateLimitBucket()
        for _ in 0..<count {
            registerFailedAttempt(&bucket, threshold: loginFailureThreshold)
        }
        localLoginAttempts[attemptKey] = bucket
        return isBucketLocked(bucket)
    }
}
#endif

// MARK: - Optional Discord-linked WebAuthn passkeys

extension AdminWebServer {
    private struct PasskeyRecord: Codable {
        let id: String
        let userID: String
        let userHandle: [UInt8]
        let origin: String
        let publicKey: [UInt8]
        var signCount: UInt32
        let name: String
        let createdAt: Date
    }

    private struct PasskeyState: Codable {
        var credentials: [String: PasskeyRecord] = [:]
        var refreshTokens: [String: String] = [:]
    }

    private struct PasskeyChallenge {
        let bytes: [UInt8]
        let origin: String
        let expiresAt: Date
        let sessionID: String?
        let browserHash: String
        let name: String
    }

    private struct PasskeyFinish<T: Decodable>: Decodable {
        let ceremony: String
        let credential: T
    }

    private enum PasskeyError: Error, Equatable { case invalid, storage, authorization }
    private var passkeyKeychainAccount: String { "swiftbot.admin.web.passkeys" }

    /// Use only the explicitly configured HTTPS origin; never trust Host or
    /// forwarded headers to choose a relying party. Credentials are node-local.
    private func passkeyOrigin() -> String? {
        guard let url = URLComponents(string: config.publicBaseURL),
            url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
            !host.isEmpty, !host.contains(":"), url.user == nil, url.password == nil,
            host != "localhost", host != "127.0.0.1", !host.hasSuffix(".local"),
            host.contains(where: { $0.isLetter }),
            url.query == nil, url.fragment == nil
        else { return nil }
        return "https://\(host)" + (url.port.map { $0 == 443 ? "" : ":\($0)" } ?? "")
    }

    private func passkeyManager(origin: String) -> WebAuthnManager {
        WebAuthnManager(
            configuration: .init(
                relyingPartyID: URL(string: origin)!.host!,
                relyingPartyName: "SwiftBot",
                relyingPartyOrigin: origin
            ))
    }

    private func loadPasskeys() {
        guard persistAuthenticationState else { return }
        do {
            passkeyState = try KeychainHelper.read(account: passkeyKeychainAccount).map {
                try decoder.decode(PasskeyState.self, from: Data($0.utf8))
            } ?? PasskeyState()
            passkeyStorageReady = true
        } catch {
            passkeyState = PasskeyState()
            passkeyStorageReady = false
            Logger().error("Passkey restore failed: \(error.localizedDescription)")
        }
    }

    /// Persist before reporting success, so a Keychain failure cannot silently
    /// lose a newly enrolled credential or a rotated Discord refresh token.
    private func savePasskeys(_ state: PasskeyState) throws {
        guard persistAuthenticationState else {
            passkeyState = state
            return
        }
        let data = try encoder.encode(state)
        // Update in place: delete-then-add would lose every passkey if the
        // replacement failed while the Keychain was locked or unavailable.
        guard passkeyStorageReady, KeychainHelper.update(data, account: passkeyKeychainAccount) else { throw PasskeyError.storage }
        passkeyState = state
    }

    private func passkeyBrowserHash(_ request: HTTPRequest) -> String {
        sha256Hex(request.headers["user-agent"] ?? "")
    }

    private func takePasskeyChallenge(_ id: String, request: HTTPRequest, origin: String, sessionID: String?) throws -> PasskeyChallenge {
        guard let challenge = passkeyChallenges.removeValue(forKey: id),
            challenge.expiresAt > Date(), challenge.origin == origin,
            challenge.sessionID == sessionID,
            challenge.browserHash == passkeyBrowserHash(request),
            constantTimeEquals(cookie(named: "swiftbot_passkey_ceremony", request: request) ?? "", id)
        else {
            throw PasskeyError.invalid
        }
        return challenge
    }

    private func passkeyOptions<T: Encodable>(_ options: T, bytes: [UInt8], request: HTTPRequest, origin: String, session: Session?, name: String = "Passkey") throws -> Data {
        let id = randomToken()
        passkeyChallenges[id] = PasskeyChallenge(
            bytes: bytes, origin: origin,
            expiresAt: Date().addingTimeInterval(120), sessionID: session?.id,
            browserHash: passkeyBrowserHash(request), name: name)
        let object = try JSONSerialization.jsonObject(with: encoder.encode(options))
        return jsonResponse(
            ["ceremony": id, "publicKey": object],
            headers: [
                "Set-Cookie": "swiftbot_passkey_ceremony=\(id); Path=/auth/passkeys/; Max-Age=120; HttpOnly; Secure; SameSite=Strict",
                "Cache-Control": "no-store",
            ])
    }

    /// The verifier checks challenge/type/origin. Explicitly reject framed
    /// ceremonies as the library currently does not validate crossOrigin.
    private func validatePasskeyClientData(_ bytes: [UInt8]) throws {
        guard let data = try JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any],
            data["crossOrigin"] == nil || (data["crossOrigin"] as? Bool) == false,
            data["topOrigin"] == nil
        else { throw PasskeyError.invalid }
    }

    private func handlePasskeys(request: HTTPRequest) async -> Data {
        guard let origin = passkeyOrigin() else {
            return jsonResponse(["error": "passkeys_unavailable", "message": "Open SwiftBot at its configured HTTPS address to use passkeys."], status: "400 Bad Request")
        }
        if let status = await statusProvider?(), status.isFailoverManagedNode {
            return jsonResponse(["error": "passkeys_unavailable", "message": "Use the Primary node to manage and use passkeys."], status: "409 Conflict")
        }
        guard request.method == "GET" || (request.headers["origin"] == origin && (Self.transport == .tls || Self.isLoopbackPeer(request.peerIP))) else {
            return forbiddenResponse()
        }
        let session = authenticatedSession(for: request)
        let managing = !request.path.hasPrefix("/auth/passkeys/login/")
        if managing {
            guard let session, session.role == .admin, !session.userID.hasPrefix("local:") else { return forbiddenResponse() }
            if request.method != "GET", !validateCSRF(session: session, request: request) { return forbiddenResponse() }
        }
        passkeyChallenges = passkeyChallenges.filter { $0.value.expiresAt > Date() }
        // Bound anonymous challenge allocation and expensive verification work.
        // Keyed by the real client (see `rateLimitClientKey`): keyed by socket
        // peer, one tunnel visitor could spend everyone's budget.
        if request.method != "GET" {
            guard passkeyChallenges.count < 500,
                allowRequest(&passkeyRequestBuckets, key: rateLimitClientKey(request), limit: 20)
            else {
                return jsonResponse(["error": "rate_limited"], status: "429 Too Many Requests")
            }
        }
        let manager = passkeyManager(origin: origin)
        do {
            switch (request.method, request.path) {
            case ("GET", "/auth/passkeys/list"):
                let records = passkeyState.credentials.values.filter { $0.userID == session!.userID && $0.origin == origin }
                return jsonResponse(
                    [
                        "credentials": records.sorted { $0.createdAt < $1.createdAt }.map {
                            ["id": $0.id, "name": $0.name, "createdAt": ISO8601DateFormatter().string(from: $0.createdAt)]
                        }
                    ], headers: ["Cache-Control": "no-store"])
            case ("POST", "/auth/passkeys/register/options"):
                let session = session!
                guard session.signInMethod != "passkey", session.discordRefreshToken != nil,
                    Date().timeIntervalSince(session.expiresAt.addingTimeInterval(-sessionTTL)) <= 300
                else {
                    return jsonResponse(["error": "reauth_required", "message": "Sign in with Discord again before adding a passkey."], status: "401 Unauthorized")
                }
                guard passkeyState.credentials.values.filter({ $0.userID == session.userID }).count < 10 else { throw PasskeyError.invalid }
                let input = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
                let name = String((input?["name"] as? String ?? "Passkey").trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
                let options = manager.beginRegistration(
                    user: .init(id: Array(session.userID.utf8), name: session.username, displayName: session.globalName ?? session.username),
                    timeout: .seconds(120), authenticatorSelection: .init(residentKey: .required, userVerification: .required))
                return try passkeyOptions(options, bytes: options.challenge, request: request, origin: origin, session: session, name: name.isEmpty ? "Passkey" : name)
            case ("POST", "/auth/passkeys/register/finish"):
                let session = session!
                guard session.signInMethod != "passkey", let refreshToken = session.discordRefreshToken,
                    Date().timeIntervalSince(session.expiresAt.addingTimeInterval(-sessionTTL)) <= 300
                else { throw PasskeyError.authorization }
                let input = try decoder.decode(PasskeyFinish<RegistrationCredential>.self, from: request.body)
                let challenge = try takePasskeyChallenge(input.ceremony, request: request, origin: origin, sessionID: session.id)
                try validatePasskeyClientData(input.credential.attestationResponse.clientDataJSON)
                guard input.credential.id.asString() == base64URLEncode(Data(input.credential.rawID)) else { throw PasskeyError.invalid }
                let credential = try await manager.finishRegistration(
                    challenge: challenge.bytes, credentialCreationData: input.credential,
                    requireUserVerification: true, confirmCredentialIDNotRegisteredYet: { _ in true })
                // Recheck after the verifier's suspension point, including revocation.
                guard authenticatedSession(for: request)?.id == session.id, passkeyOrigin() == origin,
                    passkeyState.credentials[input.credential.id.asString()] == nil,
                    passkeyState.credentials.values.filter({ $0.userID == session.userID }).count < 10
                else { throw PasskeyError.invalid }
                var state = passkeyState
                let id = base64URLEncode(Data(input.credential.rawID))
                state.credentials[id] = PasskeyRecord(
                    id: id, userID: session.userID, userHandle: Array(session.userID.utf8), origin: origin,
                    publicKey: credential.publicKey, signCount: credential.signCount, name: challenge.name, createdAt: Date())
                state.refreshTokens[session.userID] = state.refreshTokens[session.userID] ?? refreshToken
                try savePasskeys(state)
                audit(source: "Web Auth", actor: actorLabel(session), action: "Passkey added", detail: challenge.name, level: "ok")
                return jsonResponse(["ok": true])
            case ("POST", "/auth/passkeys/remove"):
                guard let input = try JSONSerialization.jsonObject(with: request.body) as? [String: String],
                    let id = input["id"], let record = passkeyState.credentials[id], record.userID == session!.userID
                else { throw PasskeyError.invalid }
                var state = passkeyState
                state.credentials[id] = nil
                if !state.credentials.values.contains(where: { $0.userID == record.userID }) { state.refreshTokens[record.userID] = nil }
                try savePasskeys(state)
                // Revocation also ends existing passkey sessions for this account.
                sessions = sessions.filter { $0.value.userID != record.userID || $0.value.signInMethod != "passkey" }
                guard persistSessions() else { throw PasskeyError.storage }
                audit(source: "Web Auth", actor: actorLabel(session!), action: "Passkey removed", detail: record.name, level: "ok")
                return jsonResponse(["ok": true])
            case ("POST", "/auth/passkeys/login/options"):
                let options = manager.beginAuthentication(timeout: .seconds(120), userVerification: .required)
                return try passkeyOptions(options, bytes: options.challenge, request: request, origin: origin, session: nil)
            case ("POST", "/auth/passkeys/login/finish"):
                let input = try decoder.decode(PasskeyFinish<AuthenticationCredential>.self, from: request.body)
                let challenge = try takePasskeyChallenge(input.ceremony, request: request, origin: origin, sessionID: nil)
                let id = base64URLEncode(Data(input.credential.rawID))
                guard input.credential.id.asString() == id, let record = passkeyState.credentials[id], record.origin == origin,
                    input.credential.response.userHandle == record.userHandle,
                    let refreshToken = passkeyState.refreshTokens[record.userID],
                    passkeyUsersInFlight.insert(record.userID).inserted
                else { throw PasskeyError.invalid }
                defer { passkeyUsersInFlight.remove(record.userID) }
                try validatePasskeyClientData(input.credential.response.clientDataJSON)
                let verified = try manager.finishAuthentication(
                    credential: input.credential, expectedChallenge: challenge.bytes,
                    credentialPublicKey: record.publicKey, credentialCurrentSignCount: record.signCount, requireUserVerification: true)
                let token = try await refreshPasskeyDiscordToken(refreshToken)
                // Persist rotation even if subsequent authorization fails.
                guard passkeyState.credentials[id]?.publicKey == record.publicKey else { throw PasskeyError.invalid }
                var state = passkeyState
                state.refreshTokens[record.userID] = token.refreshToken ?? refreshToken
                state.credentials[id]?.signCount = verified.newSignCount
                try savePasskeys(state)
                let user = try await fetchDiscordUser(accessToken: token.accessToken)
                let guilds = try await fetchDiscordGuilds(accessToken: token.accessToken)
                guard user.id == record.userID, user.mfaEnabled,
                    await isAuthorized(userID: user.id, guilds: guilds),
                    passkeyState.credentials[id]?.publicKey == record.publicKey,
                    passkeyOrigin() == origin
                else { throw PasskeyError.authorization }
                let session = Session(
                    id: randomToken(), userID: user.id, username: user.username, globalName: user.globalName,
                    discriminator: user.discriminator, avatar: user.avatar, csrfToken: randomToken(),
                    expiresAt: Date().addingTimeInterval(sessionTTL), userAgentHash: userAgentHash(for: request), role: .admin, signInMethod: "passkey")
                guard commitSession(session) else { return storageUnavailable() }
                audit(source: "Web Auth", actor: actorLabel(session), action: "Logged in", detail: "Passkey", level: "ok")
                return jsonResponse(["ok": true], headers: ["Set-Cookie": sessionCookie(for: session.id, secure: true)])
            default:
                return httpResponse(status: "404 Not Found", body: Data())
            }
        } catch {
            audit(source: "Web Auth", actor: session.map { actorLabel($0) } ?? "Passkey sign-in", action: "Passkey request rejected", level: "warning")
            let storage = (error as? PasskeyError) == .storage
            let message =
                storage
                ? "Keychain storage is unavailable. Try again after unlocking your Mac."
                : "Couldn’t complete the passkey request. Try again or sign in with Discord."
            return jsonResponse(
                ["error": storage ? "storage_unavailable" : "passkey_failed", "message": message],
                status: storage ? "503 Service Unavailable" : "400 Bad Request")
        }
    }

    private func refreshPasskeyDiscordToken(_ refreshToken: String) async throws -> DiscordToken {
        var request = URLRequest(url: URL(string: "https://discord.com/api/oauth2/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let form = [
            "client_id": config.discordOAuth.clientID, "client_secret": config.discordOAuth.clientSecret,
            "grant_type": "refresh_token", "refresh_token": refreshToken,
        ]
        request.httpBody = form.map { "\(percentEncode($0.key))=\(percentEncode($0.value))" }.sorted().joined(separator: "&").data(using: .utf8)
        let (data, response) = try await oauthURLSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let accessToken = object["access_token"] as? String, !accessToken.isEmpty
        else { throw PasskeyError.authorization }
        return DiscordToken(accessToken: accessToken, refreshToken: object["refresh_token"] as? String)
    }
}

#if DEBUG
extension AdminWebServer {
    /// Isolated HTTP fixtures exercise the real verifier without touching the
    /// user's Keychain or contacting Discord.
    func testConfigurePasskeys(origin: String, oauthSession: URLSession) -> (id: String, csrf: String) {
        config.publicBaseURL = origin
        config.allowedUserIDs = ["1234567890"]
        oauthURLSession = oauthSession
        persistAuthenticationState = false
        let session = Session(
            id: randomToken(), userID: "1234567890", username: "passkey-fixture", globalName: nil,
            discriminator: nil, avatar: nil, csrfToken: randomToken(), expiresAt: Date().addingTimeInterval(sessionTTL),
            discordRefreshToken: "fixture-refresh-token")
        sessions[session.id] = session
        return (session.id, session.csrfToken)
    }

    func testExpirePasskeyChallenges() {
        passkeyChallenges = passkeyChallenges.mapValues {
            PasskeyChallenge(bytes: $0.bytes, origin: $0.origin, expiresAt: .distantPast,
                             sessionID: $0.sessionID, browserHash: $0.browserHash, name: $0.name)
        }
    }
}

extension AdminWebServer {
    func testSetPasskeyAllowList(_ ids: [String]) {
        config.allowedUserIDs = ids
    }
}

extension AdminWebServer {
    /// Sign-in settings for tests, kept out of the Keychain.
    func testConfigureSignIn(
        publicBaseURL: String = "",
        discordClient: Bool = false,
        localPassword: String? = nil,
        devFeatures: Bool = false,
        requireProxyHTTPS: Bool = false
    ) {
        config.requireProxyHTTPS = requireProxyHTTPS
        persistAuthenticationState = false
        config.publicBaseURL = publicBaseURL
        if discordClient {
            config.discordOAuth = OAuthProviderSettings(enabled: true, clientID: "123", clientSecret: "fixture-secret")
        }
        if let localPassword {
            config.localAuthEnabled = true
            config.localAuthUsername = "admin"
            config.localAuthPassword = localPassword
        }
        config.devFeaturesEnabled = devFeatures
    }
}
#endif
