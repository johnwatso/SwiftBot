import Foundation
import RecordingsKit

extension AdminWebServer {
    struct DashboardHandlers: Sendable {
        let statusProvider: @Sendable () async -> AdminWebStatusPayload
        let overviewProvider: @Sendable () async -> AdminWebOverviewPayload
        let analyticsProvider: @Sendable (AnalyticsPeriod, Bool) async -> AdminWebAnalyticsPayload
        let rewindProvider: @Sendable () async -> AdminWebRewindPayload
        let activityProvider: @Sendable (Int) async -> AdminWebActivityPayload
        let rewindHandler: @Sendable (AdminWebRewindRequest) async -> AdminWebRewindResult
    }

    struct SettingsHandlers: Sendable {
        let connectedGuildIDsProvider: @Sendable () async -> Set<String>
        let currentPrefixProvider: @Sendable () async -> String
        let updatePrefix: @Sendable (String) async -> Bool
        let configProvider: @Sendable () async -> AdminWebConfigPayload
        let integrationsProvider: @Sendable () async -> AdminWebIntegrations?
        let highlighterHandler: @Sendable (AdminWebHighlighterRequest) async -> (Bool, String)
        let updateConfig: @Sendable (AdminWebConfigPatch) async -> Bool
        let accessProvider: @Sendable () async -> AdminWebAccessPayload
        let accessUpdater: @Sendable (AdminWebAccessUpdate) async -> Bool
        let memberAccessUpdater: (@Sendable (Bool) async -> Bool)?
    }

    struct AutomationsHandlers: Sendable {
        let commandCatalogProvider: @Sendable () async -> AdminWebCommandCatalogPayload
        let updateCommandEnabled: @Sendable (String, String, Bool) async -> Bool
        let automationsProvider: @Sendable (Automations.Category) async -> AdminWebAutomationsPayload
        let upsertAutomation: @Sendable (Automations.Rule) async -> Bool
        let deleteAutomation: @Sendable (String) async -> Bool
        let toggleAutomation: @Sendable (String) async -> Bool
        let draftAutomation: @Sendable (String, Automations.Category) async -> AdminWebAutomationDraftPayload
        let welcomeFlowProvider: @Sendable () async -> AdminWebWelcomeFlowPayload
        let updateWelcomeFlow: @Sendable (WelcomeFlowSettings) async -> Bool
    }

    struct AnnouncerHandlers: Sendable {
        let announcerLiveProvider: @Sendable () async -> AdminWebAnnouncerLiveState?
        let announcerProvider: @Sendable () async -> AdminWebAnnouncerPayload
        let editCustomVoice: CustomVoiceEditor
        let upsertAnnouncerConfig: @Sendable (AnnouncerVoiceChannelConfig) async -> Bool
        let deleteAnnouncerConfig: @Sendable (String) async -> Bool
        let toggleAnnouncerConfig: @Sendable (String, Bool) async -> Bool
        let updateAnnouncerSettings: @Sendable (AdminWebAnnouncerSettingsPatch) async throws -> Bool
        let disconnectAnnouncer: @Sendable () async -> Bool
    }

    struct PatchyHandlers: Sendable {
        let patchyProvider: @Sendable () async -> AdminWebPatchyPayload
        let updatePatchyState: @Sendable (AdminWebPatchyStatePatch) async -> Bool
        let createPatchyTarget: @Sendable () async -> PatchySourceTarget?
        let updatePatchyTarget: @Sendable (PatchySourceTarget) async -> Bool
        let setPatchyTargetEnabled: @Sendable (UUID, Bool) async -> Bool
        let deletePatchyTarget: @Sendable (UUID) async -> Bool
        let sendPatchyTestTarget: @Sendable (UUID) async -> PatchyTestOutcome
        let pullPatchyTarget: @Sendable (UUID) async -> Bool
        let searchSwiftMinerGames: (@Sendable (String) async -> Result<[SwiftMinerGameSearchResult], Error>)?
        let runPatchyCheckNow: @Sendable () async -> Bool
    }

    struct LookupHandlers: Sendable {
        let aiBotsProvider: (@Sendable () async -> AdminWebAIBotsPayload)?
        let clearAIMemory: (@Sendable (AdminWebAIMemoryClearPatch) async -> Bool)?
        let tryAIReply: (@Sendable (AdminWebAITryRequest) async -> AdminWebAITryResponse?)?
        let wikiBridgeProvider: @Sendable () async -> AdminWebWikiBridgePayload
        let updateWikiBridgeState: @Sendable (AdminWebWikiBridgeStatePatch) async -> Bool
        let createWikiSource: @Sendable () async -> WikiSource?
        let updateWikiSource: @Sendable (WikiSource) async -> Bool
        let setWikiSourceEnabled: @Sendable (UUID, Bool) async -> Bool
        let setWikiSourcePrimary: @Sendable (UUID) async -> Bool
        let testWikiSource: @Sendable (UUID) async -> Bool
        let previewWikiSource: (@Sendable (AdminWebWikiPreviewRequest) async -> Data?)?
        let detectWikiSite: (@Sendable (AdminWebWikiDetectRequest) async -> WikiSiteInfo?)?
        let deleteWikiSource: @Sendable (UUID) async -> Bool
    }

    struct RecordingsHandlers: Sendable {
        let mediaLibraryProvider: @Sendable ([String: String]) async -> AdminWebMediaLibraryPayload
        let mediaStreamProvider: @Sendable (String, String?, String?) async -> BinaryHTTPResponse?
        let mediaHLSPlaylistProvider: @Sendable (String, String?) async -> BinaryHTTPResponse?
        let mediaHLSSegmentProvider: @Sendable (String, String, String?) async -> BinaryHTTPResponse?
        let mediaThumbnailProvider: @Sendable (String) async -> BinaryHTTPResponse?
        let mediaFrameProvider: @Sendable (String, Double) async -> BinaryHTTPResponse?
        let mediaExportStatusProvider: @Sendable () async -> MediaExportStatus
        let mediaExportJobsProvider: @Sendable () async -> MediaExportJobsPayload
        let mediaPlaybackRecorder: @Sendable (AdminWebMediaPlaybackPatch) async -> Bool
        let mediaClipExportStarter: @Sendable (MediaExportClipRequest) async -> MediaExportJobResponse
        let mediaMultiViewExportStarter: @Sendable (MediaExportMultiViewRequest) async -> MediaExportJobResponse
        let mediaGameArtworkProvider: @Sendable (String) async -> BinaryHTTPResponse?
        let mediaPlaybackChoiceProvider: (@Sendable (String) async -> (quality: String, preparing: Bool)?)?
        let recordingCommentsProvider: (@Sendable (String) async throws -> [RecordingComment]?)?
        let recordingCommentWriter: (@Sendable (String, UUID, String, String, String) async throws -> RecordingComment?)?
        let setMediaSourceOwner: (@Sendable (String, String) async -> Bool)?
        let fixMediaGameMatch: (@Sendable (AdminWebMediaGameMatchPatch) async -> Bool)?
    }

    struct GamesHandlers: Sendable {
        let gameTrackerProvider: @Sendable () async -> AdminWebGameTrackerPayload
        let gameTrackerCheckRunner: @Sendable () async -> Bool
        let gameTrackerUpdater: @Sendable (AdminWebGameTrackerUpdate) async -> Bool
        let gameTrackerStylePreviewer: (@Sendable (GameAnnouncementStyle, UUID?) async -> AdminWebGameTrackerStylePreview)?
    }

    struct SweepHandlers: Sendable {
        let sweepProvider: @Sendable () async -> AdminWebSweepPayload
        let setSweepGlobalPaused: @Sendable (Bool) async -> Bool
        let updateSweepPolicy: @Sendable (SweepPolicy) async -> Bool
        let deleteSweepPolicy: @Sendable (UUID) async -> Bool
        let setSweepPolicyEnabled: @Sendable (UUID, Bool) async -> Bool
        let runSweepPolicy: @Sendable (AdminWebSweepPolicyIDPatch) async -> AdminWebSweepRunReportPayload?
        let previewSweepPolicy: @Sendable (UUID) async -> AdminWebSweepRunReportPayload?
        let previewSweepDraft: @Sendable (SweepPolicy) async -> AdminWebSweepRunReportPayload?
        let scanSweepSuggestions: @Sendable (AdminWebSweepScanPatch) async -> Bool
        let dismissSweepSuggestion: @Sendable (UUID) async -> Bool
    }

    struct OperationsHandlers: Sendable {
        let startBot: @Sendable () async -> Bool
        let stopBot: @Sendable () async -> Bool
        let refreshSwiftMesh: @Sendable () async -> Bool
        let swiftMeshProvider: (@Sendable () async -> AdminWebSwiftMeshPayload?)?
        let operatorsProvider: (@Sendable () async -> AdminWebOperatorsPayload?)?
        let updateOperators: (@Sendable (AdminWebOperatorsPatch) async -> Bool)?
        let sendOperatorTest: (@Sendable () async -> String?)?
        let pairBackup: (@Sendable (BackupPairingCommand, String) async -> BackupPairingResult)?
        let runSwiftMeshAction: (@Sendable (AdminWebSwiftMeshAction) async -> String?)?
    }

    struct MembersHandlers: Sendable {
        let memberReplayProvider: (@Sendable (String, [String]?, String?, String?) async -> AdminWebMemberReplayPayload?)?
        let musicPreviewProvider: (@Sendable (String) async -> Data?)?
        let memberClipsProvider: (@Sendable (String, [String: String]) async -> AdminWebMediaLibraryPayload?)?
        let memberMayPlay: (@Sendable (String, String) async -> Bool)?
    }

    struct ExpressionsHandlers: Sendable {
        let communityProvider: (@Sendable (ExpressionViewer, AdminWebExpressionsAction) async throws -> ExpressionCommunity)?
        let expressionsProvider: (@Sendable (String?) async -> AdminWebExpressionsPayload?)?
        let soundUsageProvider: (@Sendable (String, Set<String>) async -> AdminWebSoundUsage?)?
        let runExpressionsAction: (@Sendable (AdminWebExpressionsAction) async -> String?)?
        let expressionVaultMediaProvider: (@Sendable (UUID) async -> (data: Data, mimeType: String)?)?
        let expressionDownloadProvider: (@Sendable (String, String, String?) async -> (data: Data, mimeType: String, fileName: String)?)?
        let expressionAnalyzeNamesProvider: (@Sendable (AdminWebExpressionsAnalyzeRequest) async -> AdminWebExpressionsAnalyzeResponse?)?
    }

    struct CompanionsHandlers: Sendable {
        let swiftMinerWebhookHandler: @Sendable ([String: String], Data) async -> (status: String, body: Data)
        let swiftMinerTunnelHostnameHandler: (@Sendable ([String: String], Data) async -> (status: String, body: Data))?
        let swiftMinerTunnelInfoProvider: (@Sendable (Bool) async -> (status: String, body: Data))?
        let companionSSOConfigProvider: (@Sendable () async -> (hostnames: [String], secret: String))?
        let discordUsersProvider: @Sendable () async -> [AdminWebDiscordUser]
        let swiftMinerTestDMSender: @Sendable (SwiftMinerDMRequest, String) async -> Bool
        let swiftMinerContact: @Sendable () async -> Void
        let swiftMinerPairedProvider: @Sendable () async -> Bool
    }
}
