import UpdateEngine
import AppKit
import RecordingsKit
import AVFoundation
import CryptoKit
import Foundation
import OSLog
import RuruClient
import SwiftUI
import Darwin

@MainActor
final class AppModel: ObservableObject {
    static var isRunningUnderXCTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    static let defaultMediaFastStartCacheRoot: URL = {
        let baseCaches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return baseCaches.appendingPathComponent("SwiftBot/MediaFastStart", isDirectory: true)
    }()

    @Published var settings = BotSettings()
    let managementAccess = ManagementAccess()
    private(set) var gatewayStatusSince = ContinuousClock.now
    private(set) var gatewayLastAck: ContinuousClock.Instant?
    @Published var status: BotStatus = .stopped {
        didSet {
            if status != oldValue {
                gatewayStatusSince = .now
                if status != .running { gatewayLastAck = nil }
                recordServiceEvent("Discord \(status.rawValue)")
                if status != .running {
                    managementAccess.close()
                    botPresenceTask?.cancel()
                    botPresenceTask = nil
                    dynamicStatuses.reset()
                    if status != .reconnecting { botPresence = DiscordBotPresence() }
                }
                configurePatchyMonitoring()
                configureHighlighterMonitoring()
                configureGameTrackingMonitoring()
                configureReplayDrops()
                configureOperatorMonitoring()
            }
        }
    }
    @Published var stats = StatCounter()
    @Published var events: [ActivityEvent] = []
    @Published var commandLog: [CommandLogEntry] = []
    /// Lookup usage per source, refreshed from `wikiUsageStore` after each lookup.
    @Published var wikiUsageSummaries: [UUID: WikiLookupUsageSummary] = [:]
    @Published var auditLog: [AuditLogEntry] = []
    private let auditLogCap = 500

    var automationScheduleTask: Task<Void, Never>?
    var scheduledDiscordEvents: [DiscordScheduledEvent] = []
    var scheduledEventErrors: [String: String] = [:]
    var scheduledEventsRefreshedAt: Date?
    var scheduledEventsRefreshing = false
    @Published var automationLog: [AutomationLogEntry] = []
    private let automationLogCap = 500

    /// Append an audit event. Capped at `auditLogCap` (oldest dropped). Safe to
    /// call from any actor; hops to the main actor for the publish.
    nonisolated func recordAudit(
        source: AuditLogEntry.Source,
        actor: String,
        action: String,
        detail: String? = nil,
        level: AuditLogEntry.Level = .info
    ) {
        let entry = AuditLogEntry(
            source: source,
            actor: actor,
            action: action,
            detail: detail,
            level: level
        )
        Task { @MainActor in
            self.auditLog.append(entry)
            if self.auditLog.count > self.auditLogCap {
                self.auditLog.removeFirst(self.auditLog.count - self.auditLogCap)
            }
            self.persistAnalyticsRuntime()
        }
    }

    nonisolated func recordAutomationRun(
        ruleId: String,
        ruleName: String,
        eventKind: String,
        triggerUser: String,
        stepsCount: Int,
        status: String
    ) {
        let entry = AutomationLogEntry(
            ruleId: ruleId,
            ruleName: ruleName,
            eventKind: eventKind,
            triggerUser: triggerUser,
            stepsCount: stepsCount,
            status: status
        )
        Task { @MainActor in
            self.automationLog.insert(entry, at: 0)
            if self.automationLog.count > self.automationLogCap {
                self.automationLog.removeLast(self.automationLog.count - self.automationLogCap)
            }
            self.persistAnalyticsRuntime()
        }
    }
    @Published var voiceLog: [VoiceEventLogEntry] = []
    @Published var messagesSpokenToday: Int = 0
    @Published var announcerHealth = VoiceAnnouncerHealth()
    var lastSpokenDate: Date = Date()
    var autoDisconnectTask: Task<Void, Never>?
    var emptyChannelDisconnectTask: Task<Void, Never>?
    @Published var announcerRecoveryCircuitBreaker = AnnouncerRecoveryCircuitBreaker()
    /// Member keys ("guildID-userID") currently known to be Go Live streaming,
    /// used to detect the false→true stream-start edge in VOICE_STATE_UPDATE.
    var streamingMemberKeys: Set<String> = []
    @Published var activeVoice: [VoiceMemberPresence] = []
    let dynamicStatuses = DynamicStatuses()
    var botPresence = DiscordBotPresence()
    var botPresenceTask: Task<Void, Never>?
    @Published var uptime: UptimeInfo?
    @Published var connectedServers: [String: String] = [:]
    @Published var guildIconHashes: [String: String] = [:]
    /// Owned by SwiftBotApp; held here so the Web UI can report and drive
    /// software updates.
    weak var appUpdater: AppUpdater?
    @Published var availableVoiceChannelsByServer: [String: [GuildVoiceChannel]] = [:]
    @Published var availableTextChannelsByServer: [String: [GuildTextChannel]] = [:]
    @Published var availableRolesByServer: [String: [GuildRole]] = [:]
    @Published var welcomeFlowInvitesByServer: [String: [WelcomeFlowService.InviteSnapshot]] = [:]
    @Published var knownUsersById: [String: String] = [:]
    /// Discord @usernames, alongside the display names in `knownUsersById`.
    @Published var knownRawUsernamesById: [String: String] = [:]
    @Published var knownBotUserIds: Set<String> = []
    @Published var knownGuildMemberIds: Set<String> = []
    @Published var gatewayEventCount = 0
    @Published var voiceStateEventCount = 0
    @Published var readyEventCount = 0
    @Published var guildCreateEventCount = 0
    @Published var lastGatewayEventName: String = "-"
    @Published var lastVoiceStateAt: Date?
    @Published var lastVoiceStateSummary: String = "-"
    @Published var clusterSnapshot = ClusterSnapshot() {
        didSet {
            // Even a handover shorter than the session monitor's tick ends access.
            guard managementAccess.grant != nil else { return }
            if oldValue.leaderTerm != clusterSnapshot.leaderTerm || !isManagementPrimary {
                managementAccess.close()
            }
        }
    }
    var lastPublishedRole: ClusterMode? {
        didSet {
            if lastPublishedRole != .leader { managementAccess.close() }
        }
    }
    @Published var clusterNodes: [ClusterNodeStatus] = []
    /// Phase 4: seconds remaining until this node auto-reclaims Primary, or
    /// `nil` if auto-reclaim is disabled / not eligible. Refreshed by
    /// `pollClusterStatus()` on the regular mesh polling tick.
    @Published var autoReclaimRemainingSeconds: TimeInterval?
    /// Set when a Failover GUI edit could not be pushed to the Primary
    /// (block-with-error). The Patchy/Automations views present this and clear
    /// it on dismiss; cleared automatically on the next successful mutation.
    @Published var meshConfigMutationError: String?
    @Published var workerConnectionTestStatus: String = "Not tested"
    @Published var workerConnectionTestIsSuccess = false
    @Published var workerConnectionTestInProgress = false
    @Published var workerConnectionTestOutcome: WorkerConnectionTestOutcome?
    @Published var lastClusterStatusRefreshAt: Date?
    /// Primary's publicly-reachable URL, as advertised in the most recent
    /// `MeshLiveSnapshot`. Used by the Standby's `/live` second-signal probe
    /// to confirm a real outage before promoting. Empty when the Primary has
    /// no public URL (e.g. local-only Web UI), in which case the Standby
    /// falls back to mesh-only failure detection.
    @Published var peerPrimaryPublicURL: String = ""
    @Published var appleIntelligenceOnline = false
    /// "Private Cloud Compute" or "On-device · <variant>"; nil when offline.
    @Published var appleIntelligenceModelName: String?
    @Published var recentMediaCount24h = 0
    @Published var patchyIsCycleRunning = false
    @Published var patchyLastCycleAt: Date?
    var patchyTargetValidationCache: [String: (isValid: Bool, detail: String, validatedAt: Date)] = [:]
    /// "targetID|campaignID" pairs being posted, so the webhook and the
    /// backfill can't both post the same campaign to one target.
    var swiftMinerCampaignPostsInFlight: Set<String> = []
    @Published var adminWebResolvedBaseURL: String = ""
    /// Whether the admin web server's listener is up, as of its last configure/restart.
    @Published var adminWebIsListening = false
    @Published var localWebRoute: AdminWebServer.LocalRoute?
    @Published var localWebError: String?
    var adminWebOriginListening = false
    /// A sidebar page another part of the app wants the main window to show
    /// (e.g. Integrations after a SwiftMiner pairing link). RootView consumes it.
    @Published var requestedSidebarItem: SidebarItem?
    @Published var adminWebPublicAccessStatus = AdminWebPublicAccessRuntimeStatus()
    @Published var swiftMinerPairingStatusMessage: String?
    @Published var swiftMinerPairingStatusSucceeded = false
    @Published var gameTrackingStatusText = "Not configured"
    @Published var gameTrackingCheckInProgress = false
    @Published var gameTrackingLastCheckAt: Date?
    @Published var gameTrackingNextCheckAt: Date?
    @Published var gameTrackingBaselines: [UUID: GameRankBaseline] = [:]
    @Published var gameTrackingPendingRankPosts: [GameRankPendingPost] = []
    @Published var gameTrackingRankEmojiStatus = ""
    /// "Rank hidden" / "Unranked this season" for players with no score to track.
    @Published var gameTrackingRankUnavailable: [UUID: String] = [:]
    @Published var gameTrackingHistory: [GameTrackingHistoryEntry] = []
    /// Message from the most recent failed call to each game data provider,
    /// cleared as soon as a call to that provider succeeds. Drives the
    /// "Connection Failed" state in Settings › Integrations, so an unconfigured
    /// provider is never mistaken for a broken one.
    @Published var gameProviderConnectionFailures: [GameProviderID: String] = [:]
    /// Standby: the credential change dates last pulled from the Primary, so
    /// credentials are fetched once per change rather than on every sync.
    var pulledCredentialRevisions: [String: Date]?
    // MARK: - P0.4 Diagnostics state

    @Published var connectionDiagnostics = ConnectionDiagnostics()
    /// Date after which another Test Connection is allowed (10s UI rate limit).
    @Published var testConnectionCooldownUntil: Date?

    /// A configured managed standby can open the console before its first credential sync.
    @Published var isOnboardingComplete: Bool = false

    /// False until saved settings have loaded; the dashboard waits for it.
    var configReloadPending = false
    @Published var settingsLoadFailure: String?
    @Published var hasLoadedSettings = false
    var isTerminating = false
    private var deferredSettingsSave = false
    var changingBotCredentials = false {
        didSet {
            if !changingBotCredentials && deferredSettingsSave {
                deferredSettingsSave = false
                saveSettings(force: true)
            }
        }
    }
    var hasCurrentConfiguration: Bool {
        hasLoadedSettings && settingsLoadFailure == nil && !configReloadPending
            && meshConfigurationSyncsInFlight == 0 && !ruruSyncState.importing
    }

    /// OAuth2 client ID resolved from a validated token; used to build the invite URL.
    @Published var resolvedClientID: String?
    /// Result from the most recent rich token validation; exposed for onboarding UI error display.
    @Published var lastTokenValidationResult: DiscordService.TokenValidationResult?
    let isBetaBuild: Bool = (Bundle.main.object(forInfoDictionaryKey: "ShipHookIsBetaBuild") as? Bool) ?? false

    var logs = LogStore()
    let automationStore = AutomationStore()
    let automationDrafter = AutomationDrafter()

    let store = ConfigStore()
    let analyticsRuntimeStore = AnalyticsRuntimeStore()
    let welcomeFlowService = WelcomeFlowService()
    let swiftMeshConfigStore = SwiftMeshConfigStore()
    let mediaLibraryConfigStore = MediaLibraryConfigStore()
    var recordingCommentLog = RecordingCommentLog()
    let discordCacheStore = DiscordCacheStore()
    let meshCursorStore = MeshCursorStore()
    let gameTrackingStateStore = GameTrackingStateStore()
    let mediaLibraryIndexer = MediaLibraryIndexer()
    let mediaThumbnailCache = MediaThumbnailCache()
    let mediaExportCoordinator = MediaExportCoordinator()
    let mediaTranscodeCache: MediaTranscodeCache = {
        let baseCaches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let root = baseCaches.appendingPathComponent("SwiftBot/MediaTranscodes", isDirectory: true)
        return MediaTranscodeCache(cacheRoot: root)
    }()
    let mediaFastStartCache: MediaFastStartCache = {
        MediaFastStartCache(cacheRoot: AppModel.defaultMediaFastStartCacheRoot)
    }()
    let hlsPackager: HLSPackager = {
        let baseCaches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let root = baseCaches.appendingPathComponent("SwiftBot/MediaHLS", isDirectory: true)
        return HLSPackager(cacheRoot: root, targetSegmentSeconds: 2)
    }()
    let discordCache = DiscordCache()

    /// Shared session for general Discord REST API calls (gateway, guild, message operations).
    /// Uses default configuration for connection pooling and reuse.
    var discordRESTSession = URLSession(configuration: .default)

    /// Dedicated session for Discord identity/token validation calls.
    /// Uses ephemeral configuration: no disk cache, no credential storage, short timeout.
    /// This ensures token validation responses are never cached and credentials aren't persisted.
    private static let identitySessionConfig: URLSessionConfiguration = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.urlCache = nil
        return c
    }()
    let identitySession = URLSession(configuration: AppModel.identitySessionConfig)

    lazy var aiService = DiscordAIService(session: discordRESTSession)
    lazy var identityRESTClient = DiscordIdentityRESTClient(
        session: discordRESTSession,
        identitySession: identitySession
    )
    lazy var guildRESTClient = DiscordGuildRESTClient(session: discordRESTSession)
    lazy var messageRESTClient = DiscordMessageRESTClient(session: discordRESTSession)
    lazy var wikiLookupService = WikiLookupService()
    /// Real Discord lookups per source, for the Lookup pages' usage lines.
    let wikiUsageStore = WikiLookupUsageStore()
    lazy var musicLookupService = MusicLookupService(session: discordRESTSession)
    lazy var gameProviderRegistry = GameProviderRegistry(session: discordRESTSession)
    /// Direct handle for the finals.id-only latest-round endpoint, which is not
    /// part of the provider-neutral rank protocol yet.
    lazy var finalsIDLatestRoundClient = FinalsIDAPIClient(session: discordRESTSession)
    var wikiPresence = WikiGamePresence()
    var wikiCards: [UUID: WikiCardSession] = [:]
    var gameSessionTracker = GamePresenceSessionTracker()
    /// Operator alerts: the once-a-minute check and what it has seen.
    var operatorMonitorTask: Task<Void, Never>?
    var operatorIssues = OperatorIssueTracker()
    var lastObservedClusterMode: ClusterMode?
    /// Clip lengths read from local files, keyed by library item ID.
    var clipDurationCache: [String: TimeInterval] = [:]
    /// Suggested and member-authorized people per "node|itemID"; rebuilt at most once a minute.
    var clipPeopleCache: (
        builtAt: Date,
        suggestedPeople: [String: [String]],
        authorizedPeople: [String: [String]]
    )?
    var gameSessionSweeperTask: Task<Void, Never>?
    lazy var playlistImportService = PlaylistImportService(session: discordRESTSession)
    lazy var service = DiscordService(
        session: discordRESTSession,
        identitySession: identitySession,
        aiService: aiService,
        wikiLookupService: wikiLookupService
    )
    let cluster: ClusterCoordinator
    let meshCredentialStore = MeshCredentialEnrollmentStore()
    let meshWitnessClient = MeshWitnessClient()
    @Published var ruruSyncStatus = ""
    var ruruSyncTask: Task<Void, Never>?
    var ruruSyncState = RuruSyncState()
    let swiftBotRecovery = SwiftBotRecovery()
    var recoveryGatewayGeneration = UUID()
    var ruruLeaseClient: RuruLeaseClient?
    private let diagnosticsLaunch = UUID()
    private(set) var serviceEvents = [String]()
    func recordServiceEvent(_ description: String) {
        let stamp = Date().ISO8601Format(.iso8601.time(includingFractionalSeconds: true))
        let term = currentRuruLease.map { String($0.term) } ?? "none"
        let context = "launch \(diagnosticsLaunch.uuidString.prefix(8)) · connection \(recoveryGatewayGeneration.uuidString.prefix(8)) · term \(term)"
        serviceEvents.append("\(stamp) · \(description) · \(context)")
        if serviceEvents.count > 32 { serviceEvents.removeFirst(serviceEvents.count - 32) }
    }

    var currentRuruLease: RuruLease? {
        didSet {
            guard oldValue?.term != currentRuruLease?.term else { return }
            managementAccess.close()
            if let oldValue { recordServiceEvent("Retired local term \(oldValue.term)") }
            if currentRuruLease != nil { recordServiceEvent("Local grant installed") }
        }
    }
    var ruruConnectionGeneration = UUID() {
        didSet {
            serviceEvents.removeAll(keepingCapacity: true)
            ruruSyncState.reports.removeAll(keepingCapacity: true)
        }
    }
    var meshConfigurationSyncsInFlight = 0
    let recordingDirectory: RecordingDirectoryClient
    var recordingWitnessConfiguration = MeshWitnessConfiguration()
    var recordingCoordinationTask: Task<Void, Never>?
    @Published var recordingCoordinationStatus = "Sharing is off."
    var sharedRecordingLibraries: [String: MediaLibraryPayload] = [:]
    var sharedRecordingLibraryLastSeen: [String: ContinuousClock.Instant] = [:]
    @Published var meshWritesPaused = false {
        didSet {
            if meshWritesPaused { managementAccess.close() }
        }
    }
    @Published var meshOwnershipDeadline: ContinuousClock.Instant?
    /// Ruru shown on the SwiftMesh map; nil when no witness is configured.
    @Published var meshWitnessHealth: MeshWitnessHealth?
    @Published var meshWitnessEndpoint = ""
    /// Local SwiftBot readiness last submitted to Ruru; display only.
    @Published var meshOperationalReadiness: MeshOperationalReadiness?
    var meshWitnessHealthTask: Task<Void, Never>?
    /// Ruru pairing started from the WebUI; it waits for approval in Ruru.
    @Published var ruruWebPairing: AdminWebSwiftMeshPayload.RuruPairing?
    var ruruWebPairingTask: Task<Void, Never>?
    var backupPairing: BackupPairingSession?
    /// Ruru's Preferred Primary, polled every 5 s while witness-backed SwiftMesh runs.
    @Published var meshPrimaryPreference = MeshPrimaryPreference()
    var meshPrimaryPreferenceTracker = MeshPrimaryPreferenceTracker()
    var meshPrimaryPolicyTask: Task<Void, Never>?
    /// This Mac's stable enrollment node ID (its witness `nodeID`).
    @Published var meshLocalNodeID = ""
    var meshLastSuccessfulSync: Date?
    let adminWebServer = AdminWebServer()
    let certificateManager = CertificateManager()
    let tunnelProvider: any TunnelProvider = TunnelManager.shared
    let clusterStatusService = ClusterStatusPollingService()
    lazy var automationService: AutomationService = buildAutomationService()
    let wikiContextCache = WikiContextCache()
    var guildOwnerIdByGuild: [String: String] = [:]
    var serviceCallbacksConfigured = false
    lazy var gatewayEventDispatcher = makeGatewayEventDispatcher()
    lazy var commandProcessor = makeCommandProcessor()
    let voicePresenceStore = VoicePresenceStore()
    let voiceSessionStore = VoiceSessionStore()
    /// Day totals behind the Analytics period views.
    let communityStatsStore = CommunityStatsStore()
    let expressionUsageStore = ExpressionUsageStore()
    let expressionVaultStore = ExpressionVaultStore()
    let expressionIntelligence = ExpressionIntelligence()
    var expressionVaultSyncedGuildIDs: Set<String> = []
    var activeExpressionMutations: Set<String> = []
    /// Rewind's message archive (see AppModel+Rewind.swift). Kept out of
    /// `AnalyticsRuntimeStore` on purpose: that one rewrites its whole file per
    /// append, which does not survive message volume.
    let rewindStore = RewindStore()
    let rewindActivityStore = RewindActivityStore()
    /// Progress for a running historical import, nil when none is in flight.
    @Published var rewindBackfillProgress: RewindBackfillProgress?
    var rewindBackfillTask: Task<Void, Never>?
    var rewindRetentionTask: Task<Void, Never>?

    // Voice playback / announcement pipeline (see AppModel+Voice.swift).
    var voicePlaybackServiceStorage: VoicePlaybackService?
    var voiceAnnouncementServiceStorage: VoiceAnnouncementService?
    var textChannelAnnouncerStorage: TextChannelAnnouncer?
    var voicePendingGuildID: String?
    var voicePendingChannelID: String?
    var voicePendingSessionID: String?
    var voicePendingServerToken: String?
    var voicePendingServerEndpoint: String?
    /// The voice-gateway session the pending server token/endpoint were received
    /// under. Used to reject credentials left over from a previous session
    /// (the classic close-code-4006 cause) before opening the voice pipeline.
    var voiceCredentialsSessionID: String?
    /// Session currently owning (or negotiating) the playback pipeline. This
    /// suppresses duplicate VOICE_STATE_UPDATE / VOICE_SERVER_UPDATE pairs
    /// that Discord can replay while the main gateway is reconnecting.
    var voicePipelineSessionID: String?
    var voiceRecoveryTask: Task<Void, Never>?
    /// A recovered connection must survive this task before its spent retry
    /// attempts are refunded. This keeps rapid DAVE membership churn bounded.
    var voiceRecoveryStabilityTask: Task<Void, Never>?
    var voiceAutoConnectTask: Task<Void, Never>?
    var announcerHealthWatchdogTask: Task<Void, Never>?
    var voiceSettingsFinalSaveTask: Task<Void, Never>?
    var voiceRecovery = VoiceRecoveryBackoff()
    var voiceDisconnectPreservesAnnouncerSession: Bool = false
    /// A Discord-side removal emits our VOICE_STATE_UPDATE before the old
    /// voice socket closes. Ignore that one expected stale close while the
    /// controlled background rejoin is waiting to start, rather than spending
    /// a second recovery attempt on the same disconnect.
    var voiceRecoveryAwaitingExternalDisconnectClosure = false
    /// Identifies the most recent connectVoice attempt so a stale handshake
    /// timeout can't fail a newer attempt that superseded it.
    var voiceConnectAttemptToken: UUID = UUID()
    /// Voice channels whose REST preflight passed this app run, so repeat
    /// joins skip the round trip. Entries drop on a failed connect.
    var validatedVoiceChannelIDs: Set<String> = []
    /// Rejoin flows wait for Discord's ack of the leave (our own
    /// VOICE_STATE_UPDATE with a null channel) instead of a fixed sleep.
    var voiceLeaveAckState: VoiceLeaveAckState = .none
    var voiceLeaveAckContinuation: CheckedContinuation<Void, Never>?
    /// Intro queued to speak the moment the voice pipeline connects.
    var pendingVoiceJoinIntro: (channelID: String, text: String)?
    /// Thread opened on the `/announce join` reply so listeners can type to be
    /// read aloud. Held only for the life of the session: a rejoin preserves it,
    /// a real disconnect archives it. Nil whenever no such thread is live.
    var announcerReadAloudThreadID: String?
    /// Rate-limit state for the read-aloud thread, keyed by author. The thread
    /// is open to anyone who can see it, so the cap protects the TTS queue from
    /// one person flooding it rather than restricting who may use it.
    var announcerThreadLastSpokenAt: [String: Date] = [:]
    /// When the current join attempt started, for the "announcer live in Xs"
    /// summary log.
    var voiceJoinRequestedAt: ContinuousClock.Instant?
    /// autoConnect fires once per gateway READY; cleared when used or when
    /// the user manually disconnects, so cache syncs can't re-trigger it.
    var voiceAutoConnectArmed: Bool = false
    // A web reconnect is accepted before Discord acknowledges the old session leaving.
    var webAnnouncerRejoining = false
    @Published var voiceConnectionStatus: VoiceConnectionStatus = .idle {
        didSet {
            if oldValue.canQueueAnnouncements != voiceConnectionStatus.canQueueAnnouncements {
                KokoroSpeech.shared.setVoiceSessionActive(voiceConnectionStatus.canQueueAnnouncements)
            }
        }
    }
    /// Retained AVSpeechSynthesizer for in-app preview playback (used while
    /// the Discord voice path is blocked by DAVE).
    let localSpeechPreviewSynthesizer = AVSpeechSynthesizer()
    var uptimeTask: Task<Void, Never>?
    var connectionHealthTask: Task<Void, Never>?
    var discordCacheSaveTask: Task<Void, Never>?
    var meshSyncTask: Task<Void, Never>?
    let conversationStore = ConversationStore()
    /// Tracks the last MemoryRecord ID the standby successfully merged from the leader.
    var localLastMergedRecordID: String?
    var lastCommandTimeByUserId: [String: Date] = [:]
    let commandCooldown: TimeInterval = 3.0
    let maxMediaClipDurationSeconds: Double = 15 * 60
    let aiMemoryStopwords: Set<String> = [
        "a", "an", "and", "are", "as", "at", "be", "but", "by", "for", "from", "hey", "how",
        "i", "if", "in", "into", "is", "it", "its", "me", "my", "of", "on", "or", "our", "so",
        "that", "the", "their", "them", "then", "there", "these", "they", "this", "to", "up",
        "use", "was", "we", "what", "when", "where", "which", "who", "why", "with", "you", "your"
    ]
    lazy var memoryViewModel = MemoryViewModel(store: conversationStore, discordCache: discordCache)
    let eventBus = EventBus()
    let swiftMinerLogger = Logger(subsystem: "com.swiftbot", category: "swiftminer")
    let pluginManager: PluginManager
    var weeklyPlugin: WeeklySummaryPlugin?
    let patchyGitHub = PatchyGitHub()
    let patchyChecker: UpdateChecker?
    let sweepService = SweepService()
    var patchyMonitorTask: Task<Void, Never>?
    var lastPatchyMonitoringSnapshot: PatchyMonitoringSnapshot?
    var gameTrackingMonitorTask: Task<Void, Never>?
    /// Hourly check for due Replay recap drops.
    var replayDropTask: Task<Void, Never>?
    /// A personal-Replay DM run in progress, and its progress for the WebUI.
    var replayDMTask: Task<Void, Never>?
    var replayDMProgress: ReplayDMProgress?
    /// Nightly Rewind catch-up for messages missed while offline.
    var rewindCatchUpTask: Task<Void, Never>?
    var gameTrackingSettingsSaveTask: Task<Void, Never>?
    var lastGameTrackingMonitoringSnapshot: GameTrackingMonitoringSnapshot?
    var adminWebCertificateRenewalTask: Task<Void, Never>?
    var adminWebCertificateRenewalConfiguration: AdminWebCertificateRenewalConfiguration?
    @Published var highlighter = AppModel.isRunningUnderXCTest || ScreenshotDemo.isEnabled
        ? HighlighterState() : HighlighterState.load()
    var highlighterPickers: [UUID: HighlighterReplyBridge.Picker] = [:]
    var highlighterControlSession: URLSession?
    var highlighterMonitorTask: Task<Void, Never>?
    /// A successful response from the current Highlighter configuration.
    @Published var highlighterLastContact: Date?
    var highlighterNextCheck = Date.distantPast
    @Published var highlighterIssue: HighlighterIssue?
    @Published var highlighterReplyIssue: String?
    // Local runtime observations only. Never replicate a peer's contact times.
    @Published var highlighterLastReplySync: Date?
    @Published var swiftMinerLastContact: Date?
    var mediaMonitorTask: Task<Void, Never>?
    var lastSeenMediaItemIDs: Set<String> = []
    var attemptedFastStartPrewarmKeys: Set<String> = []
    var botUserId: String?
    let launchedAt = Date()
    var clusterNodesRefreshTask: Task<Void, Never>?
    var lastClusterStatusSuccessAt: Date?
    var lastGoodClusterNodes: [ClusterNodeStatus] = []
    var registeredWorkersDebugCount: Int = 0
    var registeredWorkersDebugSummary: String = "none"
    private var lastSettingsSaveAt: Date = .distantPast
    private var lastPersistedSettingsSnapshot: BotSettings?
    var lastPersistedMediaLibrarySettingsSnapshot: MediaLibrarySettings?
    // P1b: off-peak background mesh refresh
    var backgroundRefreshScheduler: NSBackgroundActivityScheduler?
    @Published var botUsername: String = "OnlineBot"
    @Published var botDiscriminator: String?
    @Published var botAvatarHash: String?
    @Published var userAvatarHashById: [String: String] = [:]
    @Published var guildAvatarHashByMemberKey: [String: String] = [:]
    /// Accounts already resolved through Discord REST during this process,
    /// including accounts that intentionally use Discord's generated avatar.
    var resolvedSwiftMinerDiscordUserIDs: Set<String> = []
    // Max cache entries to prevent unbounded memory growth during extended operation
    private let maxAvatarCacheCount = 1000

    var resolvedBotUsername: String {
        let live = botUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        if !live.isEmpty, live != "OnlineBot" {
            return live
        }
        let cached = settings.cachedBotIdentity.username.trimmingCharacters(in: .whitespacesAndNewlines)
        return cached.isEmpty ? "SwiftBot" : cached
    }

    func cacheUserAvatar(_ hash: String, for userId: String) {
        userAvatarHashById[userId] = hash
        if userAvatarHashById.count > maxAvatarCacheCount {
            userAvatarHashById.keys.prefix(200).forEach { userAvatarHashById.removeValue(forKey: $0) }
        }
    }

    func cacheGuildAvatar(_ hash: String, for key: String) {
        guildAvatarHashByMemberKey[key] = hash
        if guildAvatarHashByMemberKey.count > maxAvatarCacheCount {
            guildAvatarHashByMemberKey.keys.prefix(200).forEach { guildAvatarHashByMemberKey.removeValue(forKey: $0) }
        }
    }

    @Published var mediaLibrarySettings = MediaLibrarySettings()
    let mediaActivity = MediaActivity()
    var lastSlashRegistrationAt: Date?
    var lastSlashGuildRegistrationAt: [String: Date] = [:]
    /// Automation command names in the last registration, so a rule edit that
    /// changes them re-registers straight away.
    var registeredAutomationSlashCommandNames: [String] = []
    var clearedGlobalSlashCommands = false
    var lastSlashCommandsEnabledState: Bool?
    var pendingMusicSelectionsByUserID: [String: PendingMusicSelection] = [:]
    var musicInteractionSessionsByID: [String: MusicInteractionSession] = [:]
    var playlistTrackCardsByKey: [String: PlaylistTrackCardState] = [:]

    var botAvatarURL: URL? {
        let cachedUserId = settings.cachedBotIdentity.userId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cachedAvatarHash = settings.cachedBotIdentity.avatarHash.trimmingCharacters(in: .whitespacesAndNewlines)
        let userId = botUserId ?? (cachedUserId.isEmpty ? nil : cachedUserId)
        let hash = botAvatarHash ?? (cachedAvatarHash.isEmpty ? nil : cachedAvatarHash)
        guard let userId, let hash else { return nil }
        let ext = hash.hasPrefix("a_") ? "gif" : "png"
        return URL(string: "https://cdn.discordapp.com/avatars/\(userId)/\(hash).\(ext)?size=128")
    }

    func avatarURL(forUserId userId: String, guildId: String? = nil) -> URL? {
        if let guildId,
           let guildHash = guildAvatarHashByMemberKey["\(guildId)-\(userId)"],
           !guildHash.isEmpty {
            let ext = guildHash.hasPrefix("a_") ? "gif" : "png"
            return URL(string: "https://cdn.discordapp.com/guilds/\(guildId)/users/\(userId)/avatars/\(guildHash).\(ext)?size=96")
        }
        guard let hash = userAvatarHashById[userId], !hash.isEmpty else { return nil }
        let ext = hash.hasPrefix("a_") ? "gif" : "png"
        return URL(string: "https://cdn.discordapp.com/avatars/\(userId)/\(hash).\(ext)?size=96")
    }

    func fallbackAvatarURL(forUserId userId: String) -> URL? {
        guard let numericID = UInt64(userId) else {
            return URL(string: "https://cdn.discordapp.com/embed/avatars/0.png")
        }
        let index = Int(numericID % 6)
        return URL(string: "https://cdn.discordapp.com/embed/avatars/\(index).png")
    }

    func onboardingCompleted(for settings: BotSettings) -> Bool {
        if settings.isManagedStandby { return true }
        switch settings.launchMode {
        case .standaloneBot:
            return !settings.token.isEmpty
        case .swiftMeshClusterNode:
            // Failover / Worker nodes don't always carry their own Discord
            // token — they relay via the Primary. Treat them as onboarded
            // once the cluster is configured (host + shared secret), so that
            // a term update → saveSettings → recompute doesn't kick a
            // tokenless Standby back to the welcome screen mid-failover.
            switch settings.clusterMode {
            case .standby, .worker:
                let host = settings.clusterLeaderAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                let secret = settings.clusterSharedSecret.trimmingCharacters(in: .whitespacesAndNewlines)
                return !host.isEmpty && !secret.isEmpty
            case .leader, .standalone:
                return !settings.token.isEmpty
            }
        }
    }

    init(discordRESTSession: URLSession? = nil,
         recordingDirectory: RecordingDirectoryClient = RecordingDirectoryClient(),
         recordingCluster: ClusterCoordinator = ClusterCoordinator()) {
        self.recordingDirectory = recordingDirectory
        self.cluster = recordingCluster
        if let customSession = discordRESTSession {
            self.discordRESTSession = customSession
        }
        self.pluginManager = PluginManager(bus: eventBus)
        if let store = try? JSONVersionStore(fileURL: PatchyRuntime.checkerStoreURL()) {
            self.patchyChecker = UpdateChecker(store: store)
        } else {
            self.patchyChecker = nil
        }
        self.automationStore.onPersisted = { [weak self] in
            Task { [weak self] in await self?.handleRuleStorePersisted() }
        }

        // Wire Sweep to the real Discord runtime. The dispatcher self-gates via
        // canExecute() so it stays a no-op on non-Primary nodes.
        let discord = self.service
        self.sweepService.scanTargets = { [weak self] in self?.sweepTargets() ?? [] }
        self.sweepService.setDispatcher(
            LiveSweepDispatcher(
                discord: discord,
                isPrimary: { [weak self] in
                    guard let self else { return false }
                    let mode = await MainActor.run { self.clusterSnapshot.mode }
                    return mode == .standalone || mode == .leader
                }
            )
        )
        // On-device digest via Apple Intelligence.
        let aiService = self.aiService
        self.sweepService.setSummariser { channelName, lines in
            await aiService.summarizeSweepDigest(channelName: channelName, lines: lines)
        }
        let voiceSessionStore = self.voiceSessionStore
        self.sweepService.setNoticeAnalyticsProvider { guildID in
            await voiceSessionStore.getTopVoiceUserRollingAveragesLast7Days(guildId: guildID, limit: 5)
        }
        // Forward Sweep run reports into the shared Activity log so the user
        // can see them alongside Patchy / voice activity.
        self.sweepService.setActivityLogger { [weak self] report in
            guard let self else { return }
            let channel = self.sweepChannelName(for: report)
            let prefix: String
            let body: String
            let level: String
            if let err = report.error {
                prefix = "[ERR]"
                level = "error"
                body = "Sweep stopped · \(report.executed) deleted · \(report.policyName) · #\(channel): \(err)"
            } else if report.executed == 0 && report.matched == 0 {
                prefix = "[INFO]"
                level = "info"
                body = "Sweep ran · \(report.policyName) · #\(channel): nothing to tidy (\(report.scanned) scanned)"
            } else if report.dryRun {
                prefix = "[INFO]"
                level = "info"
                body = "Sweep dry-run · \(report.policyName) · #\(channel): would delete \(report.matched), \(report.suppressed) protected"
            } else {
                prefix = "[INFO]"
                level = "info"
                body = "Sweep deleted \(report.executed) in #\(channel) · \(report.policyName) (\(report.suppressed) protected)"
            }
            // Activity log (the Activity tab reads from logs.lines)
            self.logs.append("\(prefix) \(body)")
            // Also push into the structured event list for analytics consumers.
            let eventKind: ActivityEvent.Kind = level == "error" ? .error : .info
            self.addEvent(.init(timestamp: Date(), kind: eventKind, message: body))

            // Emit a moderation audit only when a non-dry-run deleted something —
            // dry-runs and idle scans are noise.
            if !report.dryRun && report.executed > 0 {
                let stats = self.communityStatsStore
                Task { await stats.recordFeatureUse("sweep", count: report.executed) }
                self.recordAudit(
                    source: .moderation,
                    actor: "Sweep · \(report.policyName)",
                    action: "Deleted \(report.executed) message\(report.executed == 1 ? "" : "s")",
                    detail: "#\(channel) · matched \(report.matched), suppressed \(report.suppressed)",
                    level: .warning
                )
            }
        }
        StreamDebug.inAppSink = { [weak self] line in
            Task { @MainActor [weak self] in
                self?.logs.append(line)
            }
        }
        Task { [weak self] in
            await self?.mediaExportCoordinator.setOnJobFinished { [weak self] (_: MediaExportJob) in
                await self?.mediaLibraryIndexer.invalidate()
            }
        }

        if Self.isRunningUnderXCTest {
            isOnboardingComplete = onboardingCompleted(for: settings)
            hasLoadedSettings = true
            return
        }
        Task { [self] in
            #if DEBUG
            guard !ScreenshotDemo.isEnabled else {
                applyScreenshotDemo()
                return
            }
            #endif

            // Configuring host services is not Start. Autostart, if enabled,
            // goes through startBot after settings and handlers are ready.
            await cluster.setDesiredBotRunning(false)
            await service.setOutputAllowed(false)
            await startRateLimitCleanupTask()

            var loadedSettings: BotSettings
            do {
                loadedSettings = try await store.load()
                loadedSettings.swiftMeshSettings = try await swiftMeshConfigStore.loadOrSeed(from: loadedSettings.swiftMeshSettings)
            } catch {
                settingsLoadFailure = error.localizedDescription
                logs.append("Settings unavailable. Startup stopped: \(error.localizedDescription)")
                return
            }
            guard !isTerminating else { return }
            await voiceSessionStore.load()
            let analyticsRuntimeSnapshot = await analyticsRuntimeStore.load()
            restoreAnalyticsRuntime(analyticsRuntimeSnapshot)
            await communityStatsStore.backfillIfNeeded(from: analyticsRuntimeSnapshot.commandLog)
            let loadedMediaSettings = await mediaLibraryConfigStore.load()
            mediaLibrarySettings = loadedMediaSettings
            await reconcileMediaFastStartCachePolicy(for: loadedMediaSettings)
            var migrated = false

            if migrateLegacyPatchySettingsIfNeeded(&loadedSettings) {
                migrated = true
            }
            let previousPatchyMonitoringEnabled = loadedSettings.patchy.monitoringEnabled
            loadedSettings.patchy.syncMonitoringEnabledWithTargets()
            if loadedSettings.patchy.monitoringEnabled != previousPatchyMonitoringEnabled {
                migrated = true
            }
            if migrateLegacyWikiBridgeSettingsIfNeeded(&loadedSettings) {
                migrated = true
            }
            // Retired workers remain passive. Only explicit pairing can make
            // an installation a managed standby with bot credentials.
            // The Admin Web UI is SwiftBot's primary interface, not an
            // optional service. Migrate older installs that stored it off.
            if !loadedSettings.adminWebUI.enabled {
                loadedSettings.adminWebUI.enabled = true
                migrated = true
            }

            guard !isTerminating else { return }
            settings = loadedSettings
            lastPersistedSettingsSnapshot = migrated ? nil : loadedSettings
            lastPersistedMediaLibrarySettingsSnapshot = loadedMediaSettings
            restoreCachedBotIdentity()
            isOnboardingComplete = onboardingCompleted(for: loadedSettings)

            await MainActor.run {
                self.hasLoadedSettings = true
            }
            if let cachedDiscord = await discordCacheStore.load() {
                await discordCache.replace(with: cachedDiscord)
                await syncPublishedDiscordCacheFromService()
                logs.append("Loaded cached Discord metadata (\(cachedDiscord.connectedServers.count) servers)")
            }
            await refreshAIStatus()
            for target in settings.patchy.sourceTargets where target.source == .steam {
                resolveSteamNameIfNeeded(for: target)
            }

            if migrated {
                do {
                    try await store.save(loadedSettings)
                    try await swiftMeshConfigStore.save(loadedSettings.swiftMeshSettings)
                    lastPersistedSettingsSnapshot = loadedSettings
                } catch {
                    logs.append("Settings migration could not be saved: \(error.localizedDescription)")
                }
            }

            await service.setAutomationService(automationService, store: automationStore)
            await MainActor.run { automationStore.load(); startAutomationScheduler() }
            await service.setHistoryProvider { [weak self] scope in
                guard let self else { return [] }
                return await self.aiHistory(for: scope)
            }
            await service.setActiveVoiceJoinDateProvider { [weak self] guildId, userId in
                guard let self else { return nil }
                return await self.voiceSessionStore.persistedJoinDate(guildId: guildId, userId: userId)
            }
            await cluster.configureHandlers(
                aiHandler: { [weak self] messages, serverName, channelName, input in
                    guard let self else { return nil }
                    return await self.aiService.generateSmartDMReply(
                        messages: messages,
                        serverName: serverName,
                        channelName: channelName,
                        wikiContext: input.context, tools: input.tools, profile: input.profile
                    )
                },
                wikiHandler: { [weak self] query, source in
                    guard let self else { return nil }
                    return await self.wikiLookupService.lookupWiki(query: query, source: source)
                },
                playlistImportHandler: { [weak self] playlistURL, limit in
                    guard let self else { return nil }
                    return await self.playlistImportService.importPlaylist(from: playlistURL, limit: limit)
                },
                onSnapshot: { [weak self] snapshot in
                    let model = self
                    await MainActor.run {
                        model?.clusterSnapshot = snapshot
                        model?.lastPublishedRole = snapshot.mode
                        model?.scheduleClusterNodesRefresh()
                    }
                },
                onJobLog: { [weak self] entry in
                    let model = self
                    await MainActor.run {
                        model?.addCommandLogEntry(entry)
                    }
                },
                onSync: { [weak self] payload in
                    guard let self else { return }
                    await self.handleMeshSync(payload)
                },
                meshHandler: { [weak self] type in
                    guard let self else { return nil }
                    return await self.handleMeshRequest(type: type)
                },
                mediaLibraryProvider: { [weak self] in
                    guard let self else { return MediaLibraryPayload(nodeName: "SwiftBot", configFilePath: "", sources: [], items: [], generatedAt: Date()) }
                    return await self.localMediaLibrarySnapshot()
                },
                mediaPlaybackHandler: { [weak self] itemID in
                    await self?.localMediaPlaybackChoice(itemID: itemID)
                },
                mediaHLSHandler: { [weak self] itemID, segment in
                    await self?.localMediaHLSResponse(itemID: itemID, segment: segment)
                },
                mediaStreamHandler: { [weak self] itemID, rangeHeader, quality in
                    guard let self else { return nil }
                    return await self.localMediaStreamResponse(itemID: itemID, rangeHeader: rangeHeader, quality: quality)
                },
                mediaThumbnailHandler: { [weak self] itemID, _ in
                    guard let self else { return nil }
                    return await self.localMediaThumbnailResponse(itemID: itemID)
                },
                mediaClipHandler: { [weak self] request in
                    guard let self else { return nil }
                    return await self.localMediaClipExport(request: request)
                },
            mediaMultiViewHandler: { [weak self] request in
                guard let self else { return nil }
                return await self.localMediaMultiViewExport(request: request)
            },
            mediaFrameHandler: { [weak self] itemID, seconds in
                guard let self else { return nil }
                return await self.localMediaFrameResponse(itemID: itemID, atSeconds: seconds)
            },
                conversationFetcher: { [weak self] fromRecordID, limit in
                    guard let self else { return ([], false) }
                    return await self.conversationStore.recordsSince(fromRecordID: fromRecordID, limit: limit)
                },
                onPromotion: { [weak self] in
                    guard let self else { return }
                    await self.meshDidPromote()
                }
            )
            await aiService.configureLocalAIDMReplies(
                enabled: settings.localAIDMReplyEnabled || settings.behavior.useAIInGuildChannels,
                profile: settings.botProfile
            )
            guard !isTerminating else { return }
            // Failed credential recovery installs denying ownership handlers.
            // Finish passive setup so a later manual Start has sync and admin
            // callbacks after the Keychain becomes accessible.
            let recoveryReady = await configureMeshRecovery()
            guard !isTerminating else { return }
            await cluster.applySettings(
                mode: settings.clusterMode,
                nodeName: settings.clusterNodeName,
                leaderAddress: settings.clusterLeaderAddress,
                leaderPort: settings.clusterLeaderPort,
                listenPort: settings.clusterListenPort,
                sharedSecret: settings.clusterSharedSecret,
                leaderTerm: settings.clusterLeaderTerm
            )
            await cluster.setOffloadPolicy(
                workerOffloadEnabled: settings.clusterWorkerOffloadEnabled,
                aiReplies: settings.clusterOffloadAIReplies,
                wikiLookups: settings.clusterOffloadWikiLookups
            )
            await service.setOutputAllowed(false)
            await cluster.setTermChangedHandler { [weak self] newTerm in
                guard let self else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.settings.clusterLeaderTerm != newTerm else { return }
                    self.settings.clusterLeaderTerm = newTerm
                    self.saveSettings()
                }
            }
            await cluster.setCursorsChangedHandler { [weak self] cursors in
                Task { [weak self] in
                    await self?.saveMeshCursors(cursors)
                }
            }
            // Primary-side: serve Keychain-held credentials the same way,
            // since settings.json reaches the Standby with them blanked.
            await cluster.setCredentialsProvider { [weak self] in
                guard let self else { return MeshCredentialsResponse() }
                return await self.meshCredentialsSnapshot()
            }
            // Primary-side: serve the Discord token to mesh-authenticated
            // peers so a Failover can pull it after onboarding.
            await cluster.setDiscordTokenProvider { [weak self] in
                guard let self else { return nil }
                return await MainActor.run {
                    let trimmed = self.settings.token.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? nil : trimmed
                }
            }
            // Standby/Worker-side: receive a pulled token from the Primary
            // and persist via the existing Keychain-backed save path. Only
            // applies when the local node has no token yet — the guard here
            // prevents a stale Primary from overwriting a known-good local.
            await cluster.setDiscordTokenFetchedHandler { [weak self] pulled in
                guard let self else { return }
                let trimmed = pulled.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                await MainActor.run {
                    let existing = self.settings.token.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard existing.isEmpty else { return }
                    self.settings.token = trimmed
                    self.logs.append("[INFO] SwiftMesh pulled Discord token from Primary (via mesh handshake).")
                    self.saveSettings()
                }
            }
            await cluster.setLeaderRegistrationSyncHandler { [weak self] _ in
                guard let self else { return }
                await MainActor.run {
                    self.logs.append("[INFO] SwiftMesh registered with Primary — pulling immediate failover sync.")
                }
                await self.pullConfigFilesFromLeader()
                await self.pullWikiCacheFromLeader()
                await self.pullSweepPoliciesFromLeader()
                await self.requestResyncFromLeader(fromRecordID: await MainActor.run { self.localLastMergedRecordID })
            }
            await cluster.setHandoverTestPassedHandler { [weak self] in
                guard let self else { return }
                await MainActor.run {
                    self.settings.clusterLastHandoverTestAt = Date()
                    self.settings.clusterLastHandoverTestOK = true
                    self.logs.append("[OK] SwiftMesh handover test completed end-to-end.")
                    self.saveSettings()
                }
            }
            await cluster.setConfirmPrimaryPubliclyReachableHandler { [weak self] in
                guard let self else { return nil }
                return await self.probePrimaryLiveEndpoint()
            }
            // Per-step trace of the handover drill. Each event lands in the
            // Activity Log under the SwiftMesh filter (any line containing
            // "SwiftMesh" / "Primary" / "Standby" auto-categorises as mesh —
            // see ActivityCategory.infer).
            await cluster.setHandoverTestStepHandler { [weak self] step in
                guard let self else { return }
                await MainActor.run {
                    self.logs.append("[INFO] SwiftMesh handover test: \(step)")
                }
            }
            await cluster.setDemotionHandler { [weak self] in
                await self?.meshDidDemote()
            }
            // Phase 3: provide this node's follower-state summary on demand.
            // Called by the local /v1/mesh/follower-state endpoint when the
            // primary polls. Read on MainActor since most of the source fields
            // are @Published; bridge into a Sendable struct before returning.
            // Primary-side: apply config edits pushed up from a Failover's GUI.
            await cluster.setConfigMutationHandler { [weak self] request in
                guard let self else {
                    return MeshConfigMutationResponse(applied: false, reason: "node unavailable")
                }
                return await self.applyMeshConfigMutation(request)
            }
            await cluster.setFollowerStateProvider { [weak self] in
                guard let self else {
                    return FollowerStateSummary(
                        nodeName: Host.current().localizedName ?? "SwiftBot Node",
                        baseURL: "",
                        mode: "unknown",
                        leaderTerm: 0,
                        gatewayConnected: false,
                        outputAllowed: false,
                        lastEventAt: nil,
                        recentLogTail: [],
                        activeVoiceMembers: 0,
                        collectedAt: Date(),
                        discordGatewayLatencyMs: nil
                    )
                }
                let outputAllowed = await self.service.outputAllowed
                let setup = await ExpressionProviderHub.shared.meshSetup()
                return await MainActor.run { [weak self] in
                    guard let self else {
                        return FollowerStateSummary(
                            nodeName: Host.current().localizedName ?? "SwiftBot Node",
                            baseURL: "",
                            mode: "unknown",
                            leaderTerm: 0,
                            gatewayConnected: false,
                            outputAllowed: false,
                            lastEventAt: nil,
                            recentLogTail: [],
                            activeVoiceMembers: 0,
                            collectedAt: Date(),
                            discordGatewayLatencyMs: nil
                        )
                    }
                    let tail = self.logs.lines.suffix(8).map(SwiftBotLogRedactor.redact)
                    return FollowerStateSummary(
                        nodeName: self.settings.clusterNodeName.isEmpty
                            ? (Host.current().localizedName ?? "SwiftBot Node")
                            : self.settings.clusterNodeName,
                        baseURL: "http://127.0.0.1:\(self.settings.clusterListenPort)",
                        mode: self.runtimeClusterMode.rawValue,
                        leaderTerm: self.settings.clusterLeaderTerm,
                        gatewayConnected: self.status == .running,
                        outputAllowed: outputAllowed,
                        lastEventAt: self.lastVoiceStateAt,
                        recentLogTail: tail,
                        activeVoiceMembers: self.voiceStateEventCount,
                        collectedAt: Date(),
                        discordGatewayLatencyMs: self.connectionDiagnostics.heartbeatLatencyMs,
                        configuredExpressionProviders: self.runtimeClusterMode == .standby ? setup : nil
                    )
                }
            }
            let restoredCursors = await meshCursorStore.load()
            await cluster.applyRestoredCursors(restoredCursors)
            await configureAdminWebServer()
            configureMeshSync()
            setupBackgroundRefreshScheduler()
            await pollClusterStatus()
            await configureServiceCallbacks()
            configurePatchyMonitoring()
            configureGameTrackingMonitoring()
            configureReplayDrops()
            if recoveryReady, !isTerminating, settings.autoStart, !settings.token.isEmpty || settings.isManagedStandby {
                await startBot()
            }
        }
    }

    /// Regular and quiet autosaves must not replay old credentials after
    /// setup. Fold edits made during the commit into one fresh snapshot.
    func canPersistSettingsSnapshot(_ snapshot: BotSettings) -> Bool {
        guard hasCurrentConfiguration, !isTerminating else { return false }
        if changingBotCredentials {
            deferredSettingsSave = true
            return false
        }
        return snapshot.token == settings.token
            && snapshot.adminWebUI.localAuthPassword == settings.adminWebUI.localAuthPassword
            && snapshot.adminWebUI.cloudflareAPIToken == settings.adminWebUI.cloudflareAPIToken
            && snapshot.adminWebUI.publicAccessTunnelToken == settings.adminWebUI.publicAccessTunnelToken
    }

    func saveSettings(force: Bool = false) {
        guard hasCurrentConfiguration, !isTerminating else { return }
        let now = Date()
        let throttleInterval: TimeInterval = 3
        if !force && now.timeIntervalSince(lastSettingsSaveAt) < throttleInterval {
            // Too soon — skip the save to prevent cascading config-change storms.
            return
        }
        lastSettingsSaveAt = now

        let normalizedToken = normalizedDiscordToken(from: settings.token)
        if normalizedToken != settings.token {
            settings.token = normalizedToken
            logs.append("[WARN] Token format normalized (removed surrounding whitespace or Bot prefix)")
        }

        let trimmedPrefix = settings.prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedPrefix.isEmpty {
            settings.prefix = "/"
            logs.append("[WARN] Prefix cannot be empty. Reset to default.")
        } else if trimmedPrefix == "!" {
            settings.prefix = "/"
            logs.append("[INFO] Legacy command prefix migrated to '/'.")
        } else {
            settings.prefix = trimmedPrefix
        }
        settings.wikiBot.normalizeSources()
        settings.adminWebUI.redirectPath = normalizedAdminRedirectPath(settings.adminWebUI.redirectPath)
        settings.adminWebUI.discordOAuth.clientID = settings.adminWebUI.discordOAuth.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.adminWebUI.discordOAuth.clientSecret = settings.adminWebUI.discordOAuth.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.adminWebUI.localAuthUsername = settings.adminWebUI.localAuthUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        if settings.adminWebUI.localAuthUsername.isEmpty {
            settings.adminWebUI.localAuthUsername = "admin"
        }
        settings.adminWebUI.localAuthPassword = settings.adminWebUI.localAuthPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.adminWebUI.hostname = settings.adminWebUI.normalizedHostname
        settings.adminWebUI.cloudflareAPIToken = CloudflareDNSProvider.normalizedAPIToken(from: settings.adminWebUI.cloudflareAPIToken)
        settings.adminWebUI.publicAccessTunnelToken = settings.adminWebUI.publicAccessTunnelToken.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.adminWebUI.importedCertificateFile = settings.adminWebUI.normalizedImportedCertificateFile
        settings.adminWebUI.importedPrivateKeyFile = settings.adminWebUI.normalizedImportedPrivateKeyFile
        settings.adminWebUI.importedCertificateChainFile = settings.adminWebUI.normalizedImportedCertificateChainFile
        settings.adminWebUI.publicBaseURL = settings.adminWebUI.publicBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.adminWebUI.allowedUserIDs = settings.adminWebUI.normalizedAllowedUserIDs
        settings.patchy.syncMonitoringEnabledWithTargets()
        settings.gameTracking.normalize()
        settings.gameProviders.normalize()
        mediaLibrarySettings.fastStartOutputPath = mediaLibrarySettings.fastStartOutputPath
            .trimmingCharacters(in: .whitespacesAndNewlines)
        isOnboardingComplete = onboardingCompleted(for: settings)

        let settingsSnapshot = settings
        let mediaLibrarySettingsSnapshot = mediaLibrarySettings
        if lastPersistedSettingsSnapshot == settingsSnapshot,
           lastPersistedMediaLibrarySettingsSnapshot == mediaLibrarySettingsSnapshot {
            return
        }

        Task {
            guard canPersistSettingsSnapshot(settingsSnapshot) else { return }
            do {
                try await store.save(settingsSnapshot)
                try await swiftMeshConfigStore.save(settingsSnapshot.swiftMeshSettings)
                try await mediaLibraryConfigStore.save(mediaLibrarySettingsSnapshot)
                await mediaLibraryIndexer.invalidate()
                await reconcileMediaFastStartCachePolicy(for: mediaLibrarySettingsSnapshot)
                lastPersistedSettingsSnapshot = settingsSnapshot
                lastPersistedMediaLibrarySettingsSnapshot = mediaLibrarySettingsSnapshot
                logs.append("[OK] Settings saved")
                await refreshAIStatus()
            } catch {
                stats.errors += 1
                logs.append("[ERR] Failed saving settings: \(error.localizedDescription)")
                return
            }

            await aiService.configureLocalAIDMReplies(
                enabled: settings.localAIDMReplyEnabled || settings.behavior.useAIInGuildChannels,
                profile: settings.botProfile
            )
            await applyClusterSettingsRuntime(
                mode: settings.clusterMode,
                nodeName: settings.clusterNodeName,
                leaderAddress: settings.clusterLeaderAddress,
                leaderPort: settings.clusterLeaderPort,
                listenPort: settings.clusterListenPort,
                sharedSecret: settings.clusterSharedSecret
            )
            await configureAdminWebServer()
            configurePatchyMonitoring()
            configureGameTrackingMonitoring()

            await notifyConfigFilesChangedIfLeader()
        }
    }

    func handleRuleStorePersisted() async {
        await notifyConfigFilesChangedIfLeader()
        await refreshAutomationSlashCommandsIfChanged()
    }

    func notifyConfigFilesChangedIfLeader() async {
        guard await cluster.acceptsClusterWrites() else { return }
        let currentTerm = await cluster.currentLeaderTerm()
        let configFiles = await store.exportMeshSyncedFiles(
            excludingFileNames: Set([
                SwiftBotStorage.swiftMeshConfigFileName,
                SwiftBotStorage.clusterStateFileName
            ]), leaderTerm: currentTerm
        )
        let payload = MeshSyncPayload(
            conversations: [],
            configFilesChanged: true,
            configFiles: configFiles,
            leaderTerm: currentTerm
        )
        await cluster.pushSyncPayloadToNodes(payload)
    }

    // MARK: - Media (see AppModel+Media.swift)

    func refreshAIStatus() async {
        appleIntelligenceOnline = await aiService.currentAIStatus()
        appleIntelligenceModelName = await aiService.currentAIModelName()
    }

    // MARK: - Patchy (see AppModel+Patchy.swift)

    // MARK: - WikiBridge (see AppModel+WikiBridge.swift)

    // MARK: - Bot Lifecycle (see AppModel+BotLifecycle.swift)

    // MARK: - Admin Web Server (see AppModel+AdminWeb.swift)

    func stopBot(releaseWitnessOwnership: Bool = true) async {
        invalidateDiscordActivation()
        await cluster.setDesiredBotRunning(false)
        stopMediaMonitor()
        await disconnectVoice()
        await service.disconnect()
        await cluster.stopAll(releaseOwnership: releaseWitnessOwnership)
        await meshDidStop()
        meshSyncTask?.cancel()
        meshSyncTask = nil
        clusterNodesRefreshTask?.cancel()
        clusterNodesRefreshTask = nil
        patchyMonitorTask?.cancel()
        patchyMonitorTask = nil
        gameTrackingMonitorTask?.cancel()
        gameTrackingMonitorTask = nil
        connectionHealthTask?.cancel()
        connectionHealthTask = nil
        uptimeTask?.cancel()
        uptime = nil
        await clearVoicePresence()
        await stopRewind()
        if hasCurrentConfiguration {
            await communityStatsStore.flush()
            await expressionUsageStore.flush()
        }
        userAvatarHashById.removeAll()
        guildAvatarHashByMemberKey.removeAll()
        lastGatewayEventName = "-"
        lastVoiceStateAt = nil
        lastVoiceStateSummary = "-"
        restoreCachedBotIdentity()
        clusterNodes = []
        lastGoodClusterNodes = []
        lastClusterStatusSuccessAt = nil
        clusterSnapshot = await cluster.currentSnapshot()
        await pluginManager.removeAll()
        connectionDiagnostics.lastGatewayCloseCode = nil
        status = .stopped
        logs.append("Bot stopped (SwiftMesh listener stopped)")
    }

    // MARK: - Cluster (see AppModel+Cluster.swift)

    // MARK: - P1b: Off-peak background mesh refresh

    /// Schedules a low-priority background activity (15 min / 5 min tolerance) that fires
    /// existing standby/worker sync paths when the system is idle (NSBackgroundActivityScheduler).

    /// Leader: push incremental conversation batches to each registered node using per-node cursors.

    var runtimeClusterMode: ClusterMode {
        lastPublishedRole ?? clusterSnapshot.mode
    }

    var isWorkerServiceRunning: Bool {
        guard settings.clusterMode == .worker else { return false }
        switch clusterSnapshot.serverState {
        case .starting, .listening, .connected:
            return true
        default:
            return false
        }
    }

    var primaryServiceStatusText: String {
        runtimeClusterMode == .worker
            ? (isWorkerServiceRunning ? "Worker Online" : "Worker Offline")
            : (status == .running ? "Online" : "Offline")
    }

    var primaryServiceIsOnline: Bool {
        runtimeClusterMode == .worker ? isWorkerServiceRunning : status == .running
    }

    var isFailoverManagedNode: Bool {
        meshWritesPaused || meshOwnershipExpired || clusterSnapshot.runtimeState == .demoting || runtimeClusterMode == .worker || runtimeClusterMode == .standby
    }

    /// True when this node is acting as a Failover (Standby) and config edits
    /// made in its GUI should be forwarded to the Primary (the sole writer)
    /// instead of applied locally. Drives the editable surfaces that support
    /// bidirectional sync (Patchy targets, Automations) — those views stay
    /// enabled and route writes through `forwardConfigMutationToPrimary`.
    /// Keyed on the *runtime* role so a demoted former-leader also forwards,
    /// while a Standby temporarily promoted during a handover writes locally.
    var forwardsConfigEditsToPrimary: Bool {
        runtimeClusterMode == .standby
    }

    var shouldProcessPrimaryGatewayActions: Bool {
        activationAllowsOutput && !meshWritesPaused && !meshOwnershipExpired && clusterSnapshot.runtimeState != .demoting && (runtimeClusterMode == .standalone || runtimeClusterMode == .leader)
    }

    /// Management requires a settled SwiftMesh Primary, even for read-only sessions.
    var isManagementPrimary: Bool {
        guard runtimeClusterMode == .leader, clusterSnapshot.mode == .leader,
              clusterSnapshot.runtimeState == .idle, shouldProcessPrimaryGatewayActions else { return false }
        if settings.requiredRuruService == nil && currentRuruLease == nil { return true }
        guard let lease = currentRuruLease, meshHasValidLocalLease,
              lease.ownerNodeID == meshLocalNodeID else { return false }
        return settings.requiredRuruService == nil || lease.isSessionBound
    }

    func configureServiceCallbacks() async {
        if serviceCallbacksConfigured { return }

        await service.setOnConnectionState { [weak self] state in
            await MainActor.run {
                if self?.status != state { self?.recoveryGatewayGeneration = UUID() }
                if state == .reconnecting { self?.gatewayLastAck = nil }
                self?.status = state
                self?.logs.append("Connection state: \(state.rawValue)")
            }
        }

        await service.setOnPayload { [weak self] payload in
            await self?.handlePayload(payload)
        }

        await service.setOnHeartbeatLatency { [weak self] latencyMs in
            await MainActor.run {
                self?.gatewayLastAck = .now
                self?.connectionDiagnostics.recordHeartbeatLatency(latencyMs)
                self?.observeRuruRecovery()
            }
        }

        await service.setOnGatewayClose { [weak self] code in
            await MainActor.run {
                guard let self else { return }
                self.connectionDiagnostics.lastGatewayCloseCode = code
                // The gateway stops itself after these, so the bot is no longer up.
                if ConnectionDiagnostics.isUnrecoverableGatewayCloseCode(code) {
                    self.uptimeTask?.cancel()
                    self.uptime = nil
                }
            }
            if ConnectionDiagnostics.isUnrecoverableGatewayCloseCode(code) {
                await self?.discordActivationRejected(code: code)
            }
        }

        await service.setOnReconnectDiagnostic { [weak self] diagnostic in
            await MainActor.run {
                guard let self else { return }
                let entry = GatewayReconnectDiagnostic(
                    at: diagnostic.at,
                    generation: diagnostic.generation,
                    delaySeconds: diagnostic.delaySeconds,
                    closeCode: diagnostic.closeCode,
                    reason: diagnostic.reason
                )
                self.connectionDiagnostics.recordGatewayReconnect(entry)
                self.recordServiceEvent("Socket \(entry.generation) retry in \(entry.delaySeconds)s · \(entry.reason) · close \(entry.closeCode.map(String.init) ?? "unknown")")
                let close = diagnostic.closeCode.map(String.init) ?? "-"
                self.logs.append(
                    "Gateway reconnect scheduled in \(diagnostic.delaySeconds)s (generation \(diagnostic.generation), close \(close)): \(diagnostic.reason)"
                )
            }
        }

        serviceCallbacksConfigured = true
    }

    func startUptimeTicker() {
        uptimeTask?.cancel()
        uptimeTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self = self else { return }
                await MainActor.run {
                    if let startedAt = self.uptime?.startedAt {
                        self.uptime = UptimeInfo(startedAt: startedAt)
                    }
                }
            }
        }
    }

    /// Periodic connection-health probe. Fires once immediately and then every
    /// 10 minutes for as long as the bot is running. Replaces the manual
    /// "Test Connection" button that used to live in the Connection Health
    /// card on the Overview.
    func startConnectionHealthMonitor() {
        connectionHealthTask?.cancel()
        connectionHealthTask = Task { [weak self] in
            // Initial probe — small delay so token/identity loading settles.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            while !Task.isCancelled {
                guard let self = self else { return }
                await self.runTestConnection()
                // 10 minutes between probes.
                try? await Task.sleep(nanoseconds: 600_000_000_000)
            }
        }
    }

    /// Resolves the channel display name for a Sweep run report by looking up
    /// the policy that ran. Falls back to the policy name if the policy isn't
    /// found (e.g. it was deleted between run and log).
    func sweepChannelName(for report: SweepRunReport) -> String {
        if let policy = sweepService.policies.first(where: { $0.id == report.policyID }),
           !policy.channelName.isEmpty {
            return policy.channelName
        }
        return report.policyName
    }

    func addEvent(_ event: ActivityEvent) {
        events.insert(event, at: 0)
        if events.count > 20 { events.removeLast(events.count - 20) }
        persistAnalyticsRuntime()
    }

    func addCommandLogEntry(_ entry: CommandLogEntry) {
        commandLog.insert(entry, at: 0)
        persistAnalyticsRuntime()
        let stats = communityStatsStore
        Task { await stats.recordCommand(entry) }
    }

    func addVoiceLogEntry(_ entry: VoiceEventLogEntry) {
        voiceLog.insert(entry, at: 0)
        if voiceLog.count > 200 { voiceLog.removeLast(voiceLog.count - 200) }
        persistAnalyticsRuntime()
    }

    func setPatchyLastCycleAt(_ date: Date?) {
        patchyLastCycleAt = date
        persistAnalyticsRuntime()
    }

    /// Clear cached Discord server data — the in-memory cache, the on-disk
    /// `discord-cache.json`, and the derived published lists (channels, roles,
    /// members, invites). Useful after moving the bot to a different server so
    /// names/IDs from the old server don't linger. Live data repopulates from
    /// gateway events the next time the bot connects.
    func clearCachedData() async {
        await discordCache.replace(with: DiscordCacheSnapshot())
        await discordCacheStore.delete()
        connectedServers = [:]
        guildIconHashes = [:]
        availableVoiceChannelsByServer = [:]
        availableTextChannelsByServer = [:]
        availableRolesByServer = [:]
        welcomeFlowInvitesByServer = [:]
        knownGuildMemberIds = []
        guildAvatarHashByMemberKey = [:]
        addVoiceLogEntry(VoiceEventLogEntry(time: Date(), description: "Cleared cached Discord server data."))
    }

    private func restoreAnalyticsRuntime(_ snapshot: AnalyticsRuntimeSnapshot) {
        events = snapshot.events
        commandLog = snapshot.commandLog
        voiceLog = snapshot.voiceLog
        auditLog = snapshot.auditLog
        patchyLastCycleAt = snapshot.patchyLastCycleAt
        automationLog = snapshot.automationLog ?? []
    }

    func persistAnalyticsRuntime() {
        let snapshot = AnalyticsRuntimeSnapshot(
            events: events,
            commandLog: commandLog,
            voiceLog: voiceLog,
            auditLog: auditLog,
            patchyLastCycleAt: patchyLastCycleAt,
            automationLog: automationLog
        )
        Task {
            await analyticsRuntimeStore.save(snapshot)
        }
    }

    // MARK: - P0.5: Member join welcome

    // MARK: - Discord Events (see AppModel+DiscordEvents.swift)

    func commandServerName(from map: [String: DiscordJSON]) -> String {
        guard case let .string(guildId)? = map["guild_id"] else {
            return "Direct Message"
        }
        return connectedServers[guildId] ?? "Server \(guildId.suffix(4))"
    }

    func effectivePrefix() -> String {
        let trimmed = settings.prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "/" : trimmed
    }

    func formatDuration(from: Date, to: Date) -> String {
        let interval = Int(to.timeIntervalSince(from))
        let m = interval / 60
        let s = interval % 60
        return "\(m)m \(s)s"
    }

    func restoreCachedBotIdentity() {
        let cached = settings.cachedBotIdentity
        let cachedUserId = cached.userId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cachedUserId.isEmpty {
            botUserId = cachedUserId
        }
        let cachedUsername = cached.username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cachedUsername.isEmpty {
            botUsername = cachedUsername
        }
        let cachedDiscriminator = cached.discriminator.trimmingCharacters(in: .whitespacesAndNewlines)
        botDiscriminator = cachedDiscriminator.isEmpty ? nil : cachedDiscriminator
        let cachedAvatarHash = cached.avatarHash.trimmingCharacters(in: .whitespacesAndNewlines)
        botAvatarHash = cachedAvatarHash.isEmpty ? nil : cachedAvatarHash
    }

    func persistCachedBotIdentityIfNeeded() {
        var cached = settings.cachedBotIdentity
        let nextUserId = botUserId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? cached.userId
        let nextUsername = botUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextDiscriminator = botDiscriminator?.trimmingCharacters(in: .whitespacesAndNewlines) ?? cached.discriminator
        let nextAvatarHash = botAvatarHash?.trimmingCharacters(in: .whitespacesAndNewlines) ?? cached.avatarHash

        guard !nextUsername.isEmpty, nextUsername != "OnlineBot" else { return }

        cached.userId = nextUserId
        cached.username = nextUsername
        cached.discriminator = nextDiscriminator == "0" ? "" : nextDiscriminator
        cached.avatarHash = nextAvatarHash

        guard cached != settings.cachedBotIdentity else { return }
        settings.cachedBotIdentity = cached
        saveSettings()
    }

    deinit {
        recordingCoordinationTask?.cancel()
    }
}

@MainActor
final class MemoryViewModel: ObservableObject {
    @Published private(set) var summaries: [MemorySummary] = []
    @Published private(set) var scopeDisplayNames: [MemoryScope: String] = [:]

    let store: ConversationStore
    let discordCache: DiscordCache
    var storeUpdatesTask: Task<Void, Never>?
    var cacheUpdatesTask: Task<Void, Never>?

    init(store: ConversationStore, discordCache: DiscordCache) {
        self.store = store
        self.discordCache = discordCache

        storeUpdatesTask = Task { [weak self] in
            guard let self else { return }
            await self.reloadSummaries()
            let updates = await store.updates
            for await _ in updates {
                if Task.isCancelled { break }
                await self.reloadSummaries()
            }
        }

        cacheUpdatesTask = Task { [weak self] in
            guard let self else { return }
            let updates = await discordCache.updates
            for await _ in updates {
                if Task.isCancelled { break }
                await self.refreshDisplayNames()
            }
        }
    }

    deinit {
        storeUpdatesTask?.cancel()
        cacheUpdatesTask?.cancel()
    }

    var totalMessages: Int {
        summaries.reduce(0) { $0 + $1.messageCount }
    }

    func clearAll() {
        Task { await store.clearAll() }
    }

    func clear(scope: MemoryScope) {
        Task { await store.clear(scope: scope) }
    }

    func clear(channelID: String) {
        clear(scope: .guildTextChannel(channelID))
    }

    func displayName(for summary: MemorySummary) -> String {
        if let cached = scopeDisplayNames[summary.scope], !cached.isEmpty {
            return cached
        }
        return fallbackTitle(for: summary.scope)
    }

    func reloadSummaries() async {
        summaries = await store.summaries()
        await refreshDisplayNames()
    }

    func refreshDisplayNames() async {
        let current = summaries
        var updated: [MemoryScope: String] = [:]
        for summary in current {
            updated[summary.scope] = await resolvedTitle(for: summary.scope)
        }
        scopeDisplayNames = updated
    }

    func resolvedTitle(for scope: MemoryScope) async -> String {
        switch scope.type {
        case .guildTextChannel:
            if let channelName = await discordCache.channelName(for: scope.id),
               !channelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "#\(channelName)"
            }
            return fallbackTitle(for: scope)
        case .directMessageUser:
            if let userName = await discordCache.userName(for: scope.id),
               !userName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "DM: \(userName)"
            }
            return fallbackTitle(for: scope)
        }
    }

    func fallbackTitle(for scope: MemoryScope) -> String {
        switch scope.type {
        case .guildTextChannel:
            return "Channel \(scope.id)"
        case .directMessageUser:
            return "DM User \(scope.id.suffix(4))"
        }
    }
}

struct WorkerConnectionTestOutcome {
    let message: String
    let isSuccess: Bool
    var latencyMs: Double?
    var nodeName: String?
}

enum WorkerReachabilityResult {
    case reachable
    case hostUnreachable(reason: String)
}

struct SwiftMeshPingResponse: Decodable {
    let status: String
    let role: String
    let node: String
}

actor ClusterStatusPollingService {
    let decoder = JSONDecoder()

    func fetchStatus(from endpoint: URL, headers: [String: String] = [:]) async -> ClusterStatusResponse? {
        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "GET"
            request.timeoutInterval = 3
            for (header, value) in headers {
                request.setValue(value, forHTTPHeaderField: header)
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                return nil
            }
            return try decoder.decode(ClusterStatusResponse.self, from: data)
        } catch {
            return nil
        }
    }

    func fetchPing(from endpoint: URL, headers: [String: String] = [:]) async -> (response: SwiftMeshPingResponse, latencyMs: Double)? {
        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "GET"
            request.timeoutInterval = 3
            for (header, value) in headers {
                request.setValue(value, forHTTPHeaderField: header)
            }

            let startedAt = Date()
            let (data, response) = try await URLSession.shared.data(for: request)
            let latencyMs = max(0, Date().timeIntervalSince(startedAt) * 1000)

            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                return nil
            }

            let payload = try decoder.decode(SwiftMeshPingResponse.self, from: data)
            return (payload, latencyMs)
        } catch {
            return nil
        }
    }
}
