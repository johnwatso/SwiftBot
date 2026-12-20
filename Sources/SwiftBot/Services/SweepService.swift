import Foundation
import SwiftUI

actor SweepStore {
    private let url: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(filename: String = "sweep-policies.json") {
        let folder = SwiftBotStorage.folderURL()
            .appendingPathComponent("Sweep", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.url = folder.appendingPathComponent(filename)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    func load() -> SweepSnapshot {
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? decoder.decode(SweepSnapshot.self, from: data) else {
            return SweepSnapshot()
        }
        return snapshot
    }

    func save(_ snapshot: SweepSnapshot) {
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - Dispatcher (Discord transport boundary)

/// `SweepDispatcher` is the seam between Sweep and the existing Discord REST
/// runtime. Live requests use the original ownership generation for every retry.
protocol SweepDispatcher: Sendable {
    func canExecute() async -> Bool
    func generation() async -> UInt64?
    func verifyChannel(_ channelID: String, guildID: String) async throws
    func fetchRecentMessages(channelID: String, limit: Int) async throws -> [SweepFetchedMessage]
    func deleteMessage(channelID: String, messageID: String) async throws
    /// Delete many messages, returning how many were actually removed. The
    /// live implementation batches via Discord bulk-delete with rate-limit
    /// backoff; the default falls back to sequential single deletes.
    func deleteMessages(channelID: String, messageIDs: [String], generation: UInt64, allowed: @escaping @Sendable () async -> Bool) async -> Int
    /// Post a new embed notice and pin it; returns the new message ID. `guildID`
    /// lets the live dispatcher resolve `:name:` custom-emoji shorthand.
    func postPinnedNotice(
        channelID: String,
        guildID: String,
        title: String,
        body: String,
        voiceAverages: [VoiceUserRollingAverage]
    ) async throws -> String
    /// Edit an existing pinned notice so changes to the schedule, template, or
    /// analytics field are reflected without posting a duplicate.
    func editPinnedNotice(
        channelID: String,
        guildID: String,
        messageID: String,
        title: String,
        body: String,
        voiceAverages: [VoiceUserRollingAverage]
    ) async throws
    /// Whether a previously-posted notice still exists in the channel, so the
    /// caller can post once and only re-post if it was deleted.
    func noticeExists(channelID: String, messageID: String) async -> Bool
    /// Post and pin the durable MVP card. The companion notification is sent
    /// separately so an edited card does not have to rely on edit-notification
    /// behaviour in Discord clients.
    func postPinnedWeeklyMVP(channelID: String, guildID: String, content: String) async throws -> String
    func editPinnedWeeklyMVP(channelID: String, guildID: String, messageID: String, content: String) async throws
    func postWeeklyMVP(channelID: String, guildID: String, content: String) async throws
}

extension SweepDispatcher {
    // Default no-op notice handling — only the live dispatcher touches Discord.
    func postPinnedNotice(
        channelID: String,
        guildID: String,
        title: String,
        body: String,
        voiceAverages: [VoiceUserRollingAverage]
    ) async throws -> String { "" }

    func editPinnedNotice(
        channelID: String,
        guildID: String,
        messageID: String,
        title: String,
        body: String,
        voiceAverages: [VoiceUserRollingAverage]
    ) async throws {}

    func noticeExists(channelID: String, messageID: String) async -> Bool { true }

    func postPinnedWeeklyMVP(channelID: String, guildID: String, content: String) async throws -> String { "" }

    func editPinnedWeeklyMVP(channelID: String, guildID: String, messageID: String, content: String) async throws {}

    func postWeeklyMVP(channelID: String, guildID: String, content: String) async throws {}

    // Default sequential delete — preserves prior behaviour for dispatchers
    // (e.g. the preview shim) that don't implement bulk deletion.
    func deleteMessages(channelID: String, messageIDs: [String], generation: UInt64, allowed: @escaping @Sendable () async -> Bool) async -> Int {
        var deleted = 0
        for id in messageIDs {
            guard await allowed(), await self.generation() == generation else { break }
            guard (try? await deleteMessage(channelID: channelID, messageID: id)) != nil else { break }
            deleted += 1
        }
        return deleted
    }
}

struct SweepFetchedMessage: Sendable, Hashable {
    let id: String
    let authorID: String
    let authorName: String
    let isBot: Bool
    let content: String
    let createdAt: Date
    let isPinned: Bool
    let hasReactions: Bool
    var webhookID: String?
    var hasAttachments = false
    var hasEmbeds = false
    var embedTitle: String?
    var isReply = false
    var replyToID: String?
    var isSpecial = false
}

/// Live dispatcher: routes Sweep through the real Discord REST runtime via
/// `DiscordService`. Execution is gated by the cluster role — `canExecute`
/// reports `true` only when the node is Primary (Standalone/Leader) and the
/// bot token is loaded.
struct LiveSweepDispatcher: SweepDispatcher {
    func generation() async -> UInt64? {
        guard await isPrimary() else { return nil }
        return await discord.sweepGeneration()
    }

    func verifyChannel(_ channelID: String, guildID: String) async throws {
        try await discord.verifySweepChannel(channelID, guildID: guildID)
    }

    let discord: DiscordService
    let isPrimary: @Sendable () async -> Bool

    func canExecute() async -> Bool {
        guard await isPrimary() else { return false }
        return await discord.outputAllowed
    }

    func fetchRecentMessages(channelID: String, limit: Int) async throws -> [SweepFetchedMessage] {
        try await discord.sweepFetchRecentMessages(channelId: channelID, limit: limit)
    }

    func deleteMessage(channelID: String, messageID: String) async throws {
        try await discord.sweepDeleteMessage(channelId: channelID, messageId: messageID)
    }

    func deleteMessages(channelID: String, messageIDs: [String], generation: UInt64, allowed: @escaping @Sendable () async -> Bool) async -> Int {
        await discord.sweepDeleteMessages(channelId: channelID, messageIds: messageIDs, expectedGeneration: generation, allowed: allowed)
    }

    func postPinnedNotice(
        channelID: String,
        guildID: String,
        title: String,
        body: String,
        voiceAverages: [VoiceUserRollingAverage]
    ) async throws -> String {
        let resolvedTitle = await discord.sweepResolveCustomEmoji(guildId: guildID, in: title)
        let resolvedBody = await discord.sweepResolveCustomEmoji(guildId: guildID, in: body)
        return try await discord.sweepPostPinnedNotice(
            channelId: channelID,
            embed: Self.embed(title: resolvedTitle, body: resolvedBody, voiceAverages: voiceAverages)
        )
    }

    func editPinnedNotice(
        channelID: String,
        guildID: String,
        messageID: String,
        title: String,
        body: String,
        voiceAverages: [VoiceUserRollingAverage]
    ) async throws {
        let resolvedTitle = await discord.sweepResolveCustomEmoji(guildId: guildID, in: title)
        let resolvedBody = await discord.sweepResolveCustomEmoji(guildId: guildID, in: body)
        try await discord.sweepEditPinnedNotice(
            channelId: channelID,
            messageId: messageID,
            embed: Self.embed(title: resolvedTitle, body: resolvedBody, voiceAverages: voiceAverages)
        )
    }

    func noticeExists(channelID: String, messageID: String) async -> Bool {
        await discord.sweepMessageExists(channelId: channelID, messageId: messageID)
    }

    func postPinnedWeeklyMVP(channelID: String, guildID: String, content: String) async throws -> String {
        let resolved = await discord.sweepResolveCustomEmoji(guildId: guildID, in: content)
        return try await discord.sweepPostPinnedMessage(channelId: channelID, content: resolved)
    }

    func editPinnedWeeklyMVP(channelID: String, guildID: String, messageID: String, content: String) async throws {
        let resolved = await discord.sweepResolveCustomEmoji(guildId: guildID, in: content)
        try await discord.sweepEditPinnedMessage(channelId: channelID, messageId: messageID, content: resolved)
    }

    func postWeeklyMVP(channelID: String, guildID: String, content: String) async throws {
        let resolved = await discord.sweepResolveCustomEmoji(guildId: guildID, in: content)
        try await discord.sweepPostMessage(channelId: channelID, content: resolved)
    }

    /// Discord embed payload. Colour is SwiftBot's blurple accent (decimal int).
    private static func embed(title: String, body: String, voiceAverages: [VoiceUserRollingAverage]) -> [String: Any] {
        var embed: [String: Any] = ["title": title, "description": body, "color": 0x5B5BD6]
        if !voiceAverages.isEmpty {
            embed["fields"] = [[
                "name": "7 Day Voice Leaderboard",
                "value": voiceAverages.enumerated().map { index, average in
                    "\(index + 1). \(mentionText(for: average)) @ \(formatDuration(average.totalSeconds))"
                }.joined(separator: "\n"),
                "inline": false
            ]]
        }
        return embed
    }

    private static func mentionText(for average: VoiceUserRollingAverage) -> String {
        let userId = average.userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !userId.isEmpty else {
            return sanitisedDiscordLine(average.username)
        }
        return "<@\(userId)>"
    }

    private static func sanitisedDiscordLine(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func formatDuration(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 { return "\(max(1, minutes)) min" }
        let hours = Double(minutes) / 60.0
        if hours.rounded() == hours { return "\(Int(hours)) hours" }
        return String(format: "%.1f hours", hours)
    }
}

/// Default dispatcher: returns a small synthetic sample so the UI is fully
/// exercisable, and refuses to execute anything (forces dry-run).
struct PreviewSweepDispatcher: SweepDispatcher {
    func generation() async -> UInt64? { nil }
    func verifyChannel(_ channelID: String, guildID: String) async throws { throw SweepWeeklyMVPTestError.outputUnavailable }
    func canExecute() async -> Bool { false }

    func fetchRecentMessages(channelID: String, limit: Int) async throws -> [SweepFetchedMessage] {
        let now = Date()
        let samples: [SweepFetchedMessage] = [
            SweepFetchedMessage(id: "m1", authorID: "NVIDIA-News", authorName: "NVIDIA-News",
                                isBot: true, content: "GeForce 555.42 driver released",
                                createdAt: now.addingTimeInterval(-3_600 * 72),
                                isPinned: false, hasReactions: false),
            SweepFetchedMessage(id: "m2", authorID: "NVIDIA-News", authorName: "NVIDIA-News",
                                isBot: true, content: "GeForce 555.85 driver released",
                                createdAt: now.addingTimeInterval(-3_600 * 36),
                                isPinned: false, hasReactions: false),
            SweepFetchedMessage(id: "m3", authorID: "NVIDIA-News", authorName: "NVIDIA-News",
                                isBot: true, content: "GeForce 556.10 driver released",
                                createdAt: now.addingTimeInterval(-3_600 * 6),
                                isPinned: false, hasReactions: false),
            SweepFetchedMessage(id: "m4", authorID: "alice", authorName: "alice",
                                isBot: false, content: "Pinned: server rules",
                                createdAt: now.addingTimeInterval(-3_600 * 240),
                                isPinned: true, hasReactions: true),
            SweepFetchedMessage(id: "m5", authorID: "voice-log", authorName: "voice-log",
                                isBot: true, content: "bob joined #lounge",
                                createdAt: now.addingTimeInterval(-3_600 * 5 - 120),
                                isPinned: false, hasReactions: false),
            SweepFetchedMessage(id: "m6", authorID: "voice-log", authorName: "voice-log",
                                isBot: true, content: "bob left #lounge",
                                createdAt: now.addingTimeInterval(-3_600 * 5),
                                isPinned: false, hasReactions: false)
        ]
        return Array(samples.prefix(max(1, limit)))
    }

    func deleteMessage(channelID: String, messageID: String) async throws {
        // No-op — dry-run only.
    }
}

// MARK: - Service

private enum SweepWeeklyMVPTestError: LocalizedError {
    case missingChannel
    case outputUnavailable
    case noVoiceActivity
    case emptyMessage

    var errorDescription: String? {
        switch self {
        case .missingChannel:
            return "Choose a server and channel before sending a test MVP."
        case .outputUnavailable:
            return "Sweep requires the active Primary bot. Check ownership and connection."
        case .noVoiceActivity:
            return "No voice activity was found for this server in the rolling seven-day window."
        case .emptyMessage:
            return "Enter an MVP message before sending a test."
        }
    }
}

@MainActor
final class SweepService: ObservableObject {
    @Published private(set) var policies: [SweepPolicy] = []
    @Published private(set) var recentReports: [SweepRunReport] = []
    @Published private(set) var state: SweepRuntimeState = .idle
    @Published private(set) var lastError: String?
    @Published private(set) var pausedGuildIDs: Set<String> = []

    func setScheduledPause(_ paused: Bool, for guildID: String) {
        if paused { pausedGuildIDs.insert(guildID) } else { pausedGuildIDs.remove(guildID) }
        refreshAggregateState()
        Task { await persist() }
    }

    @Published var globalPaused: Bool = false {
        didSet { if oldValue != globalPaused { refreshAggregateState(); Task { await persist() } } }
    }
    @Published private(set) var activePolicyID: UUID?
    @Published private(set) var suggestions: [SweepSuggestion] = []
    private struct Simulation {
        let policy: SweepPolicy
        let baseline: SweepPolicy?
        let date: Date
        let deletions: Set<String>
    }
    private var simulations: [UUID: Simulation] = [:]
    private(set) var observations: [String: SweepObservation] = [:]
    private(set) var automaticAnalysis = false
    var scanTargets: (() -> [SweepScanTarget])?
    private var scanTask: Task<Void, Never>?
    private var nextAnalysis = Date.distantPast
    @Published private(set) var isScanningSuggestions: Bool = false
    @Published private(set) var lastSuggestionScanAt: Date?
    @Published private(set) var scanProgress: (done: Int, total: Int) = (0, 0)
    /// Dismissed suggestions stay hidden this long, so every scan doesn't
    /// bring back what someone already said no to.
    static let dismissalLifetime: TimeInterval = 30 * 24 * 60 * 60
    private var dismissedSuggestions: [String: Date] = [:]

    private static func dismissalKey(channelID: String, kind: SweepStrategyKind) -> String {
        "\(channelID)|\(kind.rawValue)"
    }

    private let store: SweepStore
    private var dispatcher: SweepDispatcher = PreviewSweepDispatcher()
    private var summariser: (@Sendable (String, [String]) async -> String?)?
    private var noticeAnalyticsProvider: (@Sendable (String) async -> [VoiceUserRollingAverage])?
    private var activityLogger: ((SweepRunReport) -> Void)?
    private var tickTask: Task<Void, Never>?

    init(store: SweepStore = SweepStore(), start: Bool = true) {
        self.store = store
        if start { Task { await self.hydrate() } }
    }

    func setDispatcher(_ dispatcher: SweepDispatcher) {
        self.dispatcher = dispatcher
    }

    /// Inject an async function that turns a channel name + ordered message
    /// lines into a digest string. Sweep calls this when a run produces
    /// `.summarise` actions; the resulting text is stored on the run report.
    func setSummariser(_ summariser: @escaping @Sendable (String, [String]) async -> String?) {
        self.summariser = summariser
    }

    func setNoticeAnalyticsProvider(_ provider: @escaping @Sendable (String) async -> [VoiceUserRollingAverage]) {
        self.noticeAnalyticsProvider = provider
    }

    /// Called once per completed run (manual or scheduled). AppModel uses this
    /// to forward Sweep activity into the shared Activity log.
    func setActivityLogger(_ logger: @escaping (SweepRunReport) -> Void) {
        self.activityLogger = logger
    }

    private func hydrate() async {
        let snapshot = await store.load()
        self.policies = snapshot.restoredPolicies
        automaticAnalysis = snapshot.automaticAnalysis ?? false
        self.recentReports = snapshot.recentReports.map(\.historyOnly)
        observations = snapshot.observations ?? [:]
        self.pausedGuildIDs = snapshot.pausedGuildIDs ?? []
        self.globalPaused = snapshot.globalPaused
        // Scans before 2026-10 could leave several cards per channel; keep
        // each channel's first (best-ranked) one.
        var seenChannels = Set<String>()
        self.suggestions = snapshot.suggestions.filter { $0.proposedStrategy.target?.valid == true && seenChannels.insert($0.channelID).inserted }
        self.lastSuggestionScanAt = snapshot.lastSuggestionScanAt
        self.dismissedSuggestions = snapshot.dismissedSuggestions ?? [:]
        recomputeNextRuns()
        startTickLoop()
    }

    private func persist() async {
        let snapshot = SweepSnapshot(
            schemaVersion: 2,
            policies: [],
            globalPaused: globalPaused,
            pausedGuildIDs: pausedGuildIDs,
            recentReports: recentReports,
            suggestions: suggestions,
            lastSuggestionScanAt: lastSuggestionScanAt,
            dismissedSuggestions: dismissedSuggestions, observations: observations,
            automaticAnalysis: automaticAnalysis, scopedPolicies: policies
        )
        await store.save(snapshot)
    }

    // MARK: Policy CRUD

    private func accepts(_ policy: SweepPolicy) -> Bool {
        guard (try? policy.validate()) != nil,
              policy.strategies.allSatisfy({ task in
                  guard let id = task.target?.sourceID else { return true }
                  return UInt64(id).map { $0 > 0 && String($0) == id } ?? false
              }),
              policy.revision == policies.first(where: { $0.id == policy.id })?.revision else { return false }
        guard let id = policy.suggestionID else { return true }
        guard let proposal = suggestions.first(where: { $0.id == id }),
              Date().timeIntervalSince(proposal.createdAt) < 86400,
              proposal.channelID == policy.channelID, proposal.guildID == policy.guildID,
              policy.strategies.count == 1, let task = policy.strategies.first,
              task.target == proposal.proposedStrategy.target,
              task.fromBotsOnly == proposal.proposedStrategy.fromBotsOnly,
              task.kind == proposal.strategyKind, task.keepCount >= proposal.proposedStrategy.keepCount else { return false }
        return true
    }

    private func consume(_ id: UUID?, for policy: SweepPolicy) -> Set<String>? {
        guard let id, let sim = simulations.removeValue(forKey: id),
              sim.policy == policy.configuration, Date().timeIntervalSince(sim.date) < 300,
              sim.baseline == policies.first(where: { $0.id == policy.id })?.configuration else { return nil }
        return sim.deletions
    }

    @discardableResult
    func upsert(_ policy: SweepPolicy) -> Bool {
        guard accepts(policy), consume(policy.simulationID, for: policy) != nil else { return false }
        let previous = policies.first { $0.id == policy.id }
        let sameChannel = previous?.channelID == policy.channelID && previous?.guildID == policy.guildID
        var updated = policy.configuration
        updated.notice?.pinnedMessageID = sameChannel ? previous?.notice?.pinnedMessageID : nil
        updated.weeklyMVP?.pinnedMessageID = sameChannel ? previous?.weeklyMVP?.pinnedMessageID : nil
        updated.weeklyMVP?.lastPostedWeekKey = sameChannel ? previous?.weeklyMVP?.lastPostedWeekKey : nil
        updated.suggestionID = nil
        updated.revision = UUID()
        updated.createdAt = previous?.createdAt ?? Date()
        updated.updatedAt = Date()
        updated.nextRunAt = updated.isEnabled ? updated.schedule.nextFireDate(after: updated.updatedAt) : nil
        if let i = policies.firstIndex(where: { $0.id == updated.id }) {
            policies[i] = updated
        } else {
            policies.append(updated)
        }
        suggestions.removeAll { $0.id == policy.suggestionID }
        refreshAggregateState()
        Task { await persist() }
        return true
    }

    func delete(policyID: UUID) {
        policies.removeAll { $0.id == policyID }
        refreshAggregateState()
        Task { await persist() }
    }

    @discardableResult
    func setEnabled(_ enabled: Bool, for policyID: UUID) -> Bool {
        guard let i = policies.firstIndex(where: { $0.id == policyID }),
              !enabled || (policies[i].needsReview != true && policies[i].safety.dryRunOnly) else { return false }
        policies[i].isEnabled = enabled
        policies[i].revision = UUID()
        policies[i].nextRunAt = enabled ? policies[i].schedule.nextFireDate(after: Date()) : nil
        refreshAggregateState()
        Task { await persist() }
        return true
    }

    // MARK: Mesh sync (Failover ⇄ Primary)
    // Sweep policies live in their own store (not the replicated BotSettings),
    // so they ride a dedicated pull channel — see `pullSweepPoliciesFromLeader`.

    /// Encode the replicated slice of state (policies + pause settings) for a
    /// Failover to pull. Run reports / suggestions stay node-local.
    func exportSyncData() -> Data? {
        let snapshot = SweepSnapshot(
            schemaVersion: 2,
            policies: [],
            globalPaused: globalPaused,
            pausedGuildIDs: pausedGuildIDs,
            recentReports: [],
            suggestions: [],
            lastSuggestionScanAt: nil, dismissedSuggestions: dismissedSuggestions,
            automaticAnalysis: automaticAnalysis, scopedPolicies: policies
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return try? enc.encode(snapshot)
    }

    /// Adopt a Primary-authored snapshot on a Failover. Only policies and the
    /// pause settings are replaced; local run history is preserved.
    func importSyncData(_ data: Data) {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let snapshot = try? dec.decode(SweepSnapshot.self, from: data) else { return }
        policies = snapshot.restoredPolicies
        automaticAnalysis = snapshot.automaticAnalysis ?? false
        simulations.removeAll()
        suggestions.removeAll()
        dismissedSuggestions = snapshot.dismissedSuggestions ?? [:]
        pausedGuildIDs = snapshot.pausedGuildIDs ?? []
        if globalPaused != snapshot.globalPaused {
            globalPaused = snapshot.globalPaused   // didSet persists
        }
        recomputeNextRuns()
        Task { await persist() }
    }

    /// Await a persist so a Failover's immediate reconcile pull reads fresh
    /// data right after the Primary applies a forwarded mutation.
    func flushPersist() async {
        await persist()
    }

    // MARK: Scheduling

    private func recomputeNextRuns() {
        let now = Date()
        for i in policies.indices {
            guard policies[i].isEnabled, policies[i].needsReview != true, policies[i].schedule != .manual else {
                policies[i].nextRunAt = nil
                continue
            }
            if policies[i].nextRunAt == nil {
                policies[i].nextRunAt = policies[i].schedule.nextFireDate(after: now)
            }
        }
        refreshAggregateState()
    }

    private func refreshAggregateState() {
        if globalPaused { state = .paused; return }
        if activePolicyID != nil { state = .running; return }
        if lastError != nil { state = .error; return }
        let hasScheduled = policies.contains { $0.isEnabled && $0.nextRunAt != nil && !pausedGuildIDs.contains($0.guildID) }
        state = hasScheduled ? .scheduled : .idle
    }

    var nextRunDescription: String {
        guard !globalPaused else { return "Paused" }
        let upcoming = policies.filter { !pausedGuildIDs.contains($0.guildID) }.compactMap { $0.nextRunAt }.min()
        guard let upcoming else { return "No schedule" }
        let delta = upcoming.timeIntervalSince(Date())
        if delta <= 0 { return "Due now" }
        if delta < 60 { return "In <1m" }
        if delta < 3_600 { return "In \(Int(delta / 60))m" }
        if delta < 86_400 { return "In \(Int(delta / 3_600))h" }
        return "In \(Int(delta / 86_400))d"
    }

    var enabledPolicyCount: Int { policies.filter { $0.isEnabled && $0.needsReview != true }.count }

    var messagesTodayCount: Int {
        let dayStart = Calendar.current.startOfDay(for: Date())
        return recentReports
            .filter { $0.startedAt >= dayStart }
            .reduce(0) { $0 + $1.executed }
    }

    var suppressedTodayCount: Int {
        let dayStart = Calendar.current.startOfDay(for: Date())
        return recentReports
            .filter { $0.startedAt >= dayStart }
            .reduce(0) { $0 + $1.suppressed }
    }

    var summariesThisWeekCount: Int {
        let weekStart = Date().addingTimeInterval(-7 * 86_400)
        return recentReports
            .filter { $0.startedAt >= weekStart }
            .reduce(0) { acc, report in
                acc + (report.summary == nil ? 0 : 1)
            }
    }

    var lastReport: SweepRunReport? { recentReports.first }

    // MARK: Tick loop

    private func startTickLoop() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000) // 30s
                await self?.tick()
            }
        }
    }

    private func tick() async {
        guard !globalPaused, await dispatcher.canExecute() else { return }
        let now = Date()
        if automaticAnalysis, now >= nextAnalysis, !isScanningSuggestions, let targets = scanTargets?() {
            nextAnalysis = now.addingTimeInterval(300)
            let due = targets.filter { now.timeIntervalSince(observations[$0.channel.id]?.checkedAt ?? .distantPast) >= 86_400 }
                .sorted { (observations[$0.channel.id]?.checkedAt ?? .distantPast) < (observations[$1.channel.id]?.checkedAt ?? .distantPast) }
            if !due.isEmpty { startScan(Array(due.prefix(5))) }
        }
        let due = policies.filter { policy in
            policy.isEnabled && (policy.nextRunAt.map { $0 <= now } ?? false)
        }
        for policy in due {
            await run(policyID: policy.id, manual: false)
        }
        await announceWeeklyMVPs(now: now)
    }

    private func announceWeeklyMVPs(now: Date) async {
        for policy in policies {
            guard !globalPaused, policy.isEnabled, !policy.safety.dryRunOnly, !pausedGuildIDs.contains(policy.guildID),
                  let announcement = policy.weeklyMVP,
                  announcement.isDue(at: now),
                  await dispatcher.canExecute() else {
                continue
            }

            guard let winner = (await noticeAnalyticsProvider?(policy.guildID))?.first else {
                continue
            }

            let content = announcement.rendered(winner: winner)
            guard !content.isEmpty else { continue }
            do {
                try await dispatcher.verifyChannel(policy.channelID, guildID: policy.guildID)
                guard !globalPaused, !pausedGuildIDs.contains(policy.guildID), policies.contains(policy),
                      try await ensureWeeklyMVPCard(
                    announcement,
                    for: policy,
                    content: String(content.prefix(1_900))
                ) != nil else {
                    continue
                }
                guard !globalPaused, !pausedGuildIDs.contains(policy.guildID),
                      policies.contains(where: { $0.id == policy.id && $0.revision == policy.revision && $0.isEnabled }) else { continue }
                try await dispatcher.postWeeklyMVP(
                    channelID: policy.channelID,
                    guildID: policy.guildID,
                    content: String(announcement.notification(winner: winner).prefix(1_900))
                )
                guard let index = policies.firstIndex(where: { $0.id == policy.id && $0.updatedAt == policy.updatedAt }) else { continue }
                policies[index].weeklyMVP?.lastPostedWeekKey = announcement.weekKey(for: now)
                await persist()
            } catch {
                lastError = "Weekly MVP for #\(policy.channelName): \(error.localizedDescription)"
            }
        }
    }

    /// Keep one pinned MVP card per policy. If a moderator deletes it, Sweep
    /// recreates and pins a replacement at the next scheduled announcement.
    private func ensureWeeklyMVPCard(
        _ announcement: SweepWeeklyMVPAnnouncement,
        for policy: SweepPolicy,
        content: String
    ) async throws -> String? {
        if let existing = announcement.pinnedMessageID,
           await dispatcher.noticeExists(channelID: policy.channelID, messageID: existing) {
            try await dispatcher.editPinnedWeeklyMVP(
                channelID: policy.channelID,
                guildID: policy.guildID,
                messageID: existing,
                content: content
            )
            return existing
        }

        let newID = try await dispatcher.postPinnedWeeklyMVP(
            channelID: policy.channelID,
            guildID: policy.guildID,
            content: content
        )
        guard !newID.isEmpty else { return nil }
        if let index = policies.firstIndex(where: { $0.id == policy.id && $0.revision == policy.revision }) {
            policies[index].weeklyMVP?.pinnedMessageID = newID
            await persist()
        }
        return newID
    }

    /// Sends the configured MVP wording immediately without changing the
    /// weekly delivery marker. This is deliberately separate from the
    /// scheduler so operators can verify the channel, mention and template
    /// before the real scheduled announcement.
    func sendTestWeeklyMVP(for policy: SweepPolicy) async throws {
        guard !policy.channelID.isEmpty, !policy.guildID.isEmpty else {
            throw SweepWeeklyMVPTestError.missingChannel
        }
        guard await dispatcher.canExecute() else {
            throw SweepWeeklyMVPTestError.outputUnavailable
        }
        guard let announcement = policy.weeklyMVP else {
            throw SweepWeeklyMVPTestError.emptyMessage
        }
        guard let winner = (await noticeAnalyticsProvider?(policy.guildID))?.first else {
            throw SweepWeeklyMVPTestError.noVoiceActivity
        }

        let content = announcement.rendered(winner: winner)
        guard !content.isEmpty else {
            throw SweepWeeklyMVPTestError.emptyMessage
        }
        try await dispatcher.verifyChannel(policy.channelID, guildID: policy.guildID)
        try await dispatcher.postWeeklyMVP(
            channelID: policy.channelID,
            guildID: policy.guildID,
            content: String(content.prefix(1_900))
        )
    }

    // MARK: Simulation and execution

    private func announcements(in channel: String) -> Set<String> {
        Set(policies.filter { $0.channelID == channel }.flatMap {
            [$0.notice?.pinnedMessageID, $0.weeklyMVP?.pinnedMessageID].compactMap { $0 }
        })
    }

    private func current(_ policy: SweepPolicy) -> Bool {
        !globalPaused && !pausedGuildIDs.contains(policy.guildID) && !Task.isCancelled &&
        policies.contains { $0.id == policy.id && $0.revision == policy.revision && $0.isEnabled && $0.needsReview != true }
    }

    private func read(_ policy: SweepPolicy, generation: UInt64) async throws -> [SweepAction] {
        try await dispatcher.verifyChannel(policy.channelID, guildID: policy.guildID)
        let messages = try await dispatcher.fetchRecentMessages(channelID: policy.channelID, limit: SweepPlanner.window)
        guard await dispatcher.generation() == generation else { throw SweepWeeklyMVPTestError.outputUnavailable }
        return SweepPlanner.plan(policy, messages: messages, now: Date(), announcements: announcements(in: policy.channelID))
    }

    private func report(_ policy: SweepPolicy, start: Date, plan: [SweepAction], dry: Bool,
                        executed: Int = 0, error: String? = nil, summary: String? = nil) -> SweepRunReport {
        let matched = plan.filter { $0.kind == .delete }.count
        return SweepRunReport(policyID: policy.id, policyName: policy.name, startedAt: start,
                              durationMS: Int(Date().timeIntervalSince(start) * 1000), scanned: plan.count,
                              matched: matched, executed: executed, suppressed: plan.filter { $0.kind == .skip }.count,
                              dryRun: dry, actions: [], error: error, summary: summary, groups: SweepActionGroup.summarise(plan),
                              channelID: policy.channelID, failed: dry ? 0 : matched - executed, revision: policy.revision)
    }

    @discardableResult
    func run(policyID: UUID, manual: Bool, simulationID: UUID? = nil, confirmChannelID: String? = nil,
             liveOnce: Bool = false) async -> SweepRunReport? {
        guard activePolicyID == nil, let policy = policies.first(where: { $0.id == policyID }),
              manual || policy.schedule != .manual,
              current(policy), accepts(policy),
              !liveOnce || (manual && policy.safety.dryRunOnly) else { return nil }
        let dry = policy.safety.dryRunOnly && !liveOnce
        guard !policy.isClearAll || (manual && (dry || confirmChannelID == policy.channelID)) else { return nil }
        let expected = manual && !dry ? consume(simulationID, for: policy) : nil
        guard !manual || dry || expected != nil else { return nil }
        activePolicyID = policyID
        refreshAggregateState()
        defer {
            activePolicyID = nil
            refreshAggregateState()
        }
        let start = Date()
        var plan: [SweepAction] = []
        var executed = 0
        var failure: String?
        var digest: String?
        do {
            guard let generation = await dispatcher.generation() else { return nil }
            plan = try await read(policy, generation: generation)
            let ids = plan.filter { $0.kind == .delete }.map(\.messageID)
            if !current(policy) || (expected != nil && expected != Set(ids)) {
                failure = "Rule or candidates changed. Simulate again."
            } else if !dry {
                if !ids.isEmpty {
                    executed = await dispatcher.deleteMessages(channelID: policy.channelID, messageIDs: ids,
                                                               generation: generation, allowed: { [weak self] in await self?.current(policy) == true })
                    if executed != ids.count {
                        failure = "\(ids.count - executed) deletions unconfirmed. Check Manage Messages, pauses and Primary ownership."
                    }
                }
                if failure == nil, let notice = policy.notice, notice.isEnabled,
                   await dispatcher.generation() == generation, current(policy) {
                    lastError = nil
                    _ = await ensureNotice(notice, for: policy)
                    failure = lastError
                }
                let lines = plan.filter { $0.kind == .summarise }.map(\.preview)
                if !lines.isEmpty { digest = await summariser?(policy.channelName, lines) }
            }
        } catch {
            failure = Self.describeFetchError(error, channelName: policy.channelName)
        }
        let result = report(policy, start: start, plan: plan, dry: dry, executed: executed, error: failure, summary: digest)
        if manual && dry && failure == nil {
            rememberSimulation(result, policy: policy, baseline: policy.configuration, plan: plan)
        }
        lastError = failure
        recordReport(result)
        if current(policy) { markRan(policyID: policy.id, at: Date(), manual: manual) }
        return result
    }

    private func rememberSimulation(_ report: SweepRunReport, policy: SweepPolicy, baseline: SweepPolicy?, plan: [SweepAction]) {
        simulations = simulations.filter { report.startedAt.timeIntervalSince($0.value.date) < 300 }
        if simulations.count >= 64, let oldest = simulations.min(by: { $0.value.date < $1.value.date }) {
            simulations.removeValue(forKey: oldest.key)
        }
        simulations[report.id] = Simulation(policy: policy.configuration, baseline: baseline, date: report.startedAt,
                                            deletions: Set(plan.filter { $0.kind == .delete }.map(\.messageID)))
    }

    func previewDraft(_ policy: SweepPolicy) async -> SweepRunReport? {
        guard accepts(policy), let generation = await dispatcher.generation() else { return nil }
        let start = Date()
        let baseline = policies.first { $0.id == policy.id }?.configuration
        // Notice IDs are owned by the service. A draft must not invent a
        // protection that would disappear on the first scheduled run.
        var evaluated = policy
        let sameChannel = baseline?.channelID == policy.channelID
        evaluated.notice?.pinnedMessageID = sameChannel ? baseline?.notice?.pinnedMessageID : nil
        evaluated.weeklyMVP?.pinnedMessageID = sameChannel ? baseline?.weeklyMVP?.pinnedMessageID : nil
        do {
            let plan = try await read(evaluated, generation: generation)
            let preview = report(policy, start: start, plan: plan, dry: true)
            rememberSimulation(preview, policy: policy, baseline: baseline, plan: plan)
            return preview
        } catch {
            return report(policy, start: start, plan: [], dry: true,
                          error: Self.describeFetchError(error, channelName: policy.channelName))
        }
    }

    func preview(policyID: UUID) async -> SweepRunReport? {
        guard let policy = policies.first(where: { $0.id == policyID }), policy.needsReview != true else { return nil }
        return await previewDraft(policy)
    }

    static func describeFetchError(_ error: Error, channelName: String) -> String {
        let channelLabel = channelName.isEmpty ? "this channel" : "#\(channelName)"
        let ns = error as NSError
        if ns.domain == "DiscordService" {
            switch ns.code {
            case -2:
                return "SwiftBot isn’t connected to Discord. Tap Start Bot in the sidebar and try again."
            case 401:
                return "Discord rejected the bot token (401). Reconnect SwiftBot in Discord preferences."
            case 403:
                return "The bot can’t read \(channelLabel) (403). Grant SwiftBot the Read Message History permission in this channel."
            case 404:
                return "Channel not found (404). \(channelLabel) may have been deleted or renamed."
            case 429:
                return "Rate-limited by Discord (429). Wait a few seconds and try again."
            default:
                return "Discord returned \(ns.code) for \(channelLabel)."
            }
        }
        return ns.localizedDescription
    }

    /// Refresh the managed notice after a live run.
    /// Existing notices are edited in-place so schedule/template/analytics
    /// changes show up without posting duplicates. Failures are swallowed — a
    /// notice hiccup never fails the sweep — returning the last known ID.
    @discardableResult
    private func ensureNotice(_ notice: SweepNotice, for policy: SweepPolicy) async -> String? {
        let title = ":swiftbird: Channel managed by Swiftbot"
        let body = notice.rendered(for: policy.schedule)
        let averages = notice.showVoiceAverages
            ? (await noticeAnalyticsProvider?(policy.guildID) ?? [])
            : []

        // Already posted and still present → keep the same message, but refresh
        // its embed so the rolling analytics stay current.
        if let existing = notice.pinnedMessageID,
           await dispatcher.noticeExists(channelID: policy.channelID, messageID: existing) {
            do {
                try await dispatcher.editPinnedNotice(
                    channelID: policy.channelID,
                    guildID: policy.guildID,
                    messageID: existing,
                    title: title,
                    body: body,
                    voiceAverages: averages
                )
            } catch {
                lastError = "Sweep notice for #\(policy.channelName): \(error.localizedDescription)"
            }
            return existing
        }
        do {
            let newID = try await dispatcher.postPinnedNotice(
                channelID: policy.channelID,
                guildID: policy.guildID,
                title: title,
                body: body,
                voiceAverages: averages
            )
            if !newID.isEmpty, let i = policies.firstIndex(where: { $0.id == policy.id && $0.revision == policy.revision }) {
                policies[i].notice?.pinnedMessageID = newID
                await persist()
            }
            return newID.isEmpty ? notice.pinnedMessageID : newID
        } catch {
            lastError = "Sweep notice for #\(policy.channelName): \(error.localizedDescription)"
            return notice.pinnedMessageID
        }
    }

    private func markRan(policyID: UUID, at date: Date, manual: Bool) {
        guard let i = policies.firstIndex(where: { $0.id == policyID }) else { return }
        policies[i].lastRunAt = date
        if !manual { policies[i].nextRunAt = policies[i].schedule.nextFireDate(after: date) }
        Task { await persist() }
    }

    private func recordReport(_ report: SweepRunReport) {
        recentReports.insert(report.historyOnly, at: 0)
        if recentReports.count > 50 { recentReports = Array(recentReports.prefix(50)) }
        activityLogger?(report)
        Task { await persist() }
    }

    // MARK: Read-only channel analysis

    struct SweepScanTarget: Sendable, Hashable {
        let guildID: String
        let guildName: String
        let channel: GuildTextChannel
    }

    func configureAnalysis(_ enabled: Bool) {
        automaticAnalysis = enabled
        if !enabled { cancelScan() }
        nextAnalysis = .distantPast
        Task { await persist() }
    }

    func cancelScan() { scanTask?.cancel() }

    @discardableResult
    func startScan(_ targets: [SweepScanTarget]) -> Bool {
        guard !isScanningSuggestions, !targets.isEmpty, !globalPaused else { return false }
        let work = targets.filter { !pausedGuildIDs.contains($0.guildID) }
        guard !work.isEmpty else { return false }
        isScanningSuggestions = true
        scanProgress = (0, work.count)
        scanTask = Task { [weak self] in await self?.scanForSuggestions(targets: work) }
        return true
    }

    private func scanForSuggestions(targets: [SweepScanTarget]) async {
        defer {
            isScanningSuggestions = false
            scanTask = nil
            if scanProgress.done > 0 { lastSuggestionScanAt = Date() }
            Task { await persist() }
        }
        guard let generation = await dispatcher.generation() else { return }
        dismissedSuggestions = dismissedSuggestions.filter { Date().timeIntervalSince($0.value) < Self.dismissalLifetime }
        for (index, target) in targets.enumerated() {
            if index > 0 { try? await Task.sleep(for: .milliseconds(1500)) }
            guard !Task.isCancelled, !globalPaused, await dispatcher.generation() == generation else { return }
            guard !pausedGuildIDs.contains(target.guildID) else { continue }
            let channel = target.channel.id
            var observation = SweepObservation(guildID: target.guildID, channelName: target.channel.name,
                                               checkedAt: Date(), scanned: 0, bots: 0, webhooks: 0, engaged: 0, rich: 0)
            var proposals: [SweepSuggestion] = []
            do {
                try await dispatcher.verifyChannel(channel, guildID: target.guildID)
                let messages = try await dispatcher.fetchRecentMessages(channelID: channel, limit: SweepPlanner.window)
                guard !Task.isCancelled, !globalPaused, await dispatcher.generation() == generation else { return }
                observation.scanned = messages.count
                observation.bots = messages.filter(\.isBot).count
                observation.webhooks = messages.filter { $0.webhookID != nil }.count
                observation.engaged = messages.filter { $0.hasReactions || $0.isPinned || $0.isReply }.count
                observation.rich = messages.filter { $0.hasEmbeds || $0.hasAttachments }.count
                observation.context = SweepObservation.context(for: messages)
                observation.oldest = messages.map(\.createdAt).min()
                observation.newest = messages.map(\.createdAt).max()
                let notices = announcements(in: channel)
                var covered = Set<String>()
                var overlap = Set<String>()
                for policy in policies where policy.isEnabled && policy.channelID == channel && policy.needsReview != true {
                    let actions = SweepPlanner.plan(policy, messages: messages, now: observation.checkedAt, announcements: notices)
                    let ids = Set(actions.filter { $0.kind == .delete || $0.kind == .deferred }.map(\.messageID))
                    overlap.formUnion(covered.intersection(ids))
                    covered.formUnion(ids)
                }
                observation.overlap = overlap.count
                proposals = SweepSuggestionEngine.analyse(guildID: target.guildID, guildName: target.guildName,
                                                          channelID: channel, channelName: target.channel.name, messages: messages, now: observation.checkedAt,
                                                          covered: covered, announcements: notices)
            } catch {
                guard !Task.isCancelled else { return }
                observation.error = Self.describeFetchError(error, channelName: target.channel.name)
            }
            suggestions.removeAll { $0.channelID == channel }
            observations[channel] = observation
            for proposal in proposals where dismissedSuggestions[proposal.dismissalKey] == nil &&
                dismissedSuggestions[Self.dismissalKey(channelID: channel, kind: proposal.strategyKind)] == nil {
                suggestions.append(proposal)
            }
            scanProgress.done = index + 1
        }
        suggestions.sort {
            $0.confidence == $1.confidence ? $0.channelID < $1.channelID : $0.confidence > $1.confidence
        }
    }

    func dismissSuggestion(_ suggestion: SweepSuggestion) {
        suggestions.removeAll { $0.id == suggestion.id }
        dismissedSuggestions[suggestion.dismissalKey] = Date()
        Task { await persist() }
    }
}

extension SweepRunReport {
    /// Keep the requested local digest, but never store raw examples.
    var historyOnly: SweepRunReport {
        var result = withoutMessageText
        result.summary = summary
        return result
    }
    /// Counts and authors only: no message previews, examples or digest.
    var withoutMessageText: SweepRunReport {
        SweepRunReport(
            id: id, policyID: policyID, policyName: policyName, startedAt: startedAt,
            durationMS: durationMS, scanned: scanned, matched: matched, executed: executed,
            suppressed: suppressed, dryRun: dryRun, actions: [], error: error,
            summary: nil,
            groups: (groups ?? SweepActionGroup.summarise(actions)).map { group in
                var redacted = group
                redacted.examples = []
                return redacted
            }, channelID: channelID, failed: failed, revision: revision
        )
    }
}
