import Foundation
import SwiftUI

// MARK: - Sweep Models

enum SweepStrategyKind: String, Codable, CaseIterable, Identifiable {
    case compact
    case summarise
    case keepLatest
    case deduplicate
    case archive
    case quietChannel
    case reduceNoise
    case clearAll

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .compact: return "Compact"
        case .summarise: return "Summarise"
        case .keepLatest: return "Keep Latest"
        case .deduplicate: return "Deduplicate"
        case .archive: return "Archive"
        case .quietChannel: return "Quiet Channel"
        case .reduceNoise: return "Reduce Noise"
        case .clearAll: return "Clear Channel"
        }
    }

    var symbol: String {
        switch self {
        case .compact: return "rectangle.compress.vertical"
        case .summarise: return "text.bubble"
        case .keepLatest: return "1.circle"
        case .deduplicate: return "square.on.square.dashed"
        case .archive: return "archivebox"
        case .quietChannel: return "bell.slash"
        case .reduceNoise: return "waveform.path.ecg"
        case .clearAll: return "rectangle.stack.slash.fill"
        }
    }

    var blurb: String {
        switch self {
        case .compact:
            return "Deletes eligible messages past the selected age within the chosen scope."
        case .summarise:
            return "Generates a plain-English digest of matching messages on-device (Apple Intelligence). The digest is attached to the run report — Discord is not touched."
        case .keepLatest:
            return "Retains the latest N eligible posts within the selected scope."
        case .deduplicate:
            return "Keeps the latest copy of identical text per source."
        case .archive:
            return "Legacy task. Thread archiving is unavailable."
        case .quietChannel:
            return "In-app only. Marks routine bot chatter as muted so SwiftBot’s UI can collapse it. Nothing is sent to Discord and no messages are deleted."
        case .reduceNoise:
            return "Removes exact repeats and expired posts from bots and webhooks only."
        case .clearAll:
            return "Manually clears one bounded batch of eligible messages after confirmation."
        }
    }

    /// One-word summary of where the action lands. Shown next to the blurb so
    /// users can tell at a glance which strategies actually touch Discord.
    var destinationLabel: String {
        switch self {
        case .compact, .keepLatest, .deduplicate, .reduceNoise, .clearAll: return "Deletes from Discord"
        case .archive: return "Archives Discord threads"
        case .summarise: return "In-app digest only"
        case .quietChannel: return "In-app only"
        }
    }

    var destinationTone: Color {
        switch self {
        case .compact, .keepLatest, .deduplicate, .reduceNoise: return .orange
        case .clearAll: return .red
        case .archive: return .indigo
        case .summarise, .quietChannel: return .blue
        }
    }
}

/// A task runs on the messages left undecided by earlier tasks in this policy.
struct SweepStrategy: Codable, Hashable, Identifiable, Validatable {
    var id: UUID = UUID()
    var kind: SweepStrategyKind
    var ageHours: Int = 24
    /// Used by `.keepLatest`.
    var keepCount: Int = 1
    /// When true, restrict matching to messages authored by bots.
    var fromBotsOnly: Bool = false
    var target: SweepTarget?

    func validate() throws {
        guard let target, target.valid, keepCount > 0,
              ![.compact, .reduceNoise].contains(kind) || ageHours > 0,
              kind != .archive else { throw ValidationError.invalidValue("Check task, source and message pattern.") }
        if ageHours < 0 || ageHours > 8760 {
            throw ValidationError.outOfRange("ageHours", min: 0, max: 8760)
        }
        if keepCount < 0 || keepCount > 1000 {
            throw ValidationError.outOfRange("keepCount", min: 0, max: 1000)
        }
    }
}

enum SweepSchedule: Codable, Hashable {
    case manual
    case interval(minutes: Int)
    case daily(hour: Int)

    var displayName: String {
        switch self {
        case .manual: return "Manual"
        case .interval(let m):
            if m % 60 == 0 { return "Every \(m / 60)h" }
            return "Every \(m)m"
        case .daily(let h):
            let pad = h < 10 ? "0\(h)" : "\(h)"
            return "Daily at \(pad):00"
        }
    }

    func nextFireDate(after date: Date) -> Date? {
        switch self {
        case .manual: return nil
        case .interval(let m):
            return date.addingTimeInterval(TimeInterval(max(1, m) * 60))
        case .daily(let h):
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = .current
            var comps = cal.dateComponents([.year, .month, .day], from: date)
            comps.hour = max(0, min(23, h))
            comps.minute = 0
            comps.second = 0
            guard var next = cal.date(from: comps) else { return nil }
            if next <= date { next = cal.date(byAdding: .day, value: 1, to: next) ?? next }
            return next
        }
    }

    /// Human phrase for the `{time}` placeholder in a pinned notice — e.g.
    /// "at 4 AM" for a daily schedule. Empty for interval/manual schedules
    /// (those carry their cadence entirely in `noticeFrequencyPhrase`).
    var noticeTimePhrase: String {
        switch self {
        case .daily(let h):
            var comps = DateComponents()
            comps.hour = max(0, min(23, h))
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = .current
            guard let date = cal.date(from: comps) else { return "" }
            let fmt = DateFormatter()
            fmt.locale = .current
            fmt.dateFormat = "h a"
            return "at \(fmt.string(from: date))"
        case .interval, .manual:
            return ""
        }
    }

    /// Human phrase for the `{frequency}` placeholder — e.g. "daily",
    /// "every 2 hours", "when triggered manually".
    var noticeFrequencyPhrase: String {
        switch self {
        case .manual:
            return "when triggered manually"
        case .daily:
            return "daily"
        case .interval(let m):
            if m % 60 == 0 {
                let hours = max(1, m / 60)
                return hours == 1 ? "every hour" : "every \(hours) hours"
            }
            return "every \(max(1, m)) minutes"
        }
    }
}

/// Optional pinned "this channel is managed by Swiftbot" notice attached to a
/// policy. When enabled, Sweep posts an embed after a live run and pins it,
/// re-using `pinnedMessageID` to keep a single notice up to date.
struct SweepNotice: Codable, Hashable {
    var isEnabled: Bool = false
    var template: String = ":swiftbird: Swiftbot is managing this channel — it is cleared {time} {frequency}."
    /// When true, the pinned embed includes a 7-day rolling voice leaderboard
    /// sourced from SwiftBot's Analytics voice-session history.
    var showVoiceAverages: Bool = false
    /// Set after the notice is first posted + pinned, so subsequent runs edit
    /// (or, if it was deleted, re-post) the same message instead of duplicating.
    var pinnedMessageID: String?

    enum CodingKeys: String, CodingKey {
        case isEnabled, template, showVoiceAverages, pinnedMessageID
    }

    init(
        isEnabled: Bool = false,
        template: String = ":swiftbird: Swiftbot is managing this channel — it is cleared {time} {frequency}.",
        showVoiceAverages: Bool = false,
        pinnedMessageID: String? = nil
    ) {
        self.isEnabled = isEnabled
        self.template = template
        self.showVoiceAverages = showVoiceAverages
        self.pinnedMessageID = pinnedMessageID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        template = try container.decodeIfPresent(String.self, forKey: .template)
            ?? ":swiftbird: Swiftbot is managing this channel — it is cleared {time} {frequency}."
        showVoiceAverages = try container.decodeIfPresent(Bool.self, forKey: .showVoiceAverages) ?? false
        pinnedMessageID = try container.decodeIfPresent(String.self, forKey: .pinnedMessageID)
    }

    /// Substitute the `{time}` / `{frequency}` placeholders from the schedule
    /// and collapse any double spaces left behind by an empty time phrase.
    func rendered(for schedule: SweepSchedule) -> String {
        var text = template
            .replacingOccurrences(of: "{time}", with: schedule.noticeTimePhrase)
            .replacingOccurrences(of: "{frequency}", with: schedule.noticeFrequencyPhrase)
        while text.contains("  ") {
            text = text.replacingOccurrences(of: "  ", with: " ")
        }
        return text.trimmingCharacters(in: .whitespaces)
    }
}

/// An optional weekly announcement for the member with the most voice time in
/// the rolling seven-day window. It belongs to a Sweep policy so the policy's
/// existing channel, guild scope, persistence, and SwiftMesh replication are
/// used without introducing a separate notification destination.
struct SweepWeeklyMVPAnnouncement: Codable, Hashable {
    var isEnabled: Bool = false
    /// Calendar weekday, where 1 is Sunday and 7 is Saturday.
    var weekday: Int = 2
    /// Local 24-hour clock used by the Sweep scheduler.
    var hour: Int = 20
    var template: String = "🏆 This week's MVP is {winner} with {duration} this week!"
    /// Week identifier written only after the pinned card is updated and the
    /// winner notification is accepted by Discord.
    var lastPostedWeekKey: String?
    /// The durable, pinned MVP card. It is edited in place each week so the
    /// channel does not accumulate leaderboard posts and normal Sweep runs can
    /// protect it from cleanup.
    var pinnedMessageID: String?

    enum CodingKeys: String, CodingKey {
        case isEnabled, weekday, hour, template, lastPostedWeekKey, pinnedMessageID
    }

    init(
        isEnabled: Bool = false,
        weekday: Int = 2,
        hour: Int = 20,
        template: String = "🏆 This week's MVP is {winner} with {duration} this week!",
        lastPostedWeekKey: String? = nil,
        pinnedMessageID: String? = nil
    ) {
        self.isEnabled = isEnabled
        self.weekday = min(max(weekday, 1), 7)
        self.hour = min(max(hour, 0), 23)
        self.template = template
        self.lastPostedWeekKey = lastPostedWeekKey
        self.pinnedMessageID = pinnedMessageID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        weekday = min(max(try container.decodeIfPresent(Int.self, forKey: .weekday) ?? 2, 1), 7)
        hour = min(max(try container.decodeIfPresent(Int.self, forKey: .hour) ?? 20, 0), 23)
        template = try container.decodeIfPresent(String.self, forKey: .template)
            ?? "🏆 This week's MVP is {winner} with {duration} this week!"
        lastPostedWeekKey = try container.decodeIfPresent(String.self, forKey: .lastPostedWeekKey)
        pinnedMessageID = try container.decodeIfPresent(String.self, forKey: .pinnedMessageID)
    }

    func isDue(at date: Date, calendar: Calendar = .current) -> Bool {
        guard isEnabled,
              calendar.component(.weekday, from: date) == weekday,
              calendar.component(.hour, from: date) == hour else {
            return false
        }
        return lastPostedWeekKey != weekKey(for: date, calendar: calendar)
    }

    func weekKey(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return "\(components.yearForWeekOfYear ?? 0)-\(components.weekOfYear ?? 0)"
    }

    func rendered(winner: VoiceUserRollingAverage) -> String {
        return template
            .replacingOccurrences(of: "{winner}", with: winnerMention(winner))
            .replacingOccurrences(of: "{duration}", with: Self.formatDuration(winner.totalSeconds))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Discord does not reliably issue a fresh push notification for a
    /// message edit. This one-line companion announcement ensures every
    /// weekly winner receives a real mention while the pinned card is updated
    /// in place.
    func notification(winner: VoiceUserRollingAverage) -> String {
        "🏆 Congratulations \(winnerMention(winner)) — you’re this week’s Voice MVP!"
    }

    private func winnerMention(_ winner: VoiceUserRollingAverage) -> String {
        let userID = winner.userId.trimmingCharacters(in: .whitespacesAndNewlines)
        return userID.isEmpty
            ? winner.username.trimmingCharacters(in: .whitespacesAndNewlines)
            : "<@\(userID)>"
    }

    private static func formatDuration(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 { return "\(max(1, minutes)) minutes" }
        let hours = Double(minutes) / 60.0
        if hours.rounded() == hours { return "\(Int(hours)) hours" }
        return String(format: "%.1f hours", hours)
    }
}

struct SweepSafetyRails: Codable, Hashable, Validatable {
    var maxMessagesPerRun: Int = 200
    var dryRunOnly: Bool = false
    var minMessageAgeMinutes: Int = 5
    var protectPinned: Bool = true
    var protectReacted: Bool = true

    func validate() throws {
        guard protectPinned, protectReacted, minMessageAgeMinutes >= 5 else {
            throw ValidationError.invalidValue("Protect pins, reactions and the first five minutes.")
        }
        if maxMessagesPerRun < 1 || maxMessagesPerRun > SweepPlanner.window {
            throw ValidationError.outOfRange("maxMessagesPerRun", min: 1, max: Double(SweepPlanner.window))
        }
        if minMessageAgeMinutes < 0 || minMessageAgeMinutes > 43200 { // 30 days
            throw ValidationError.outOfRange("minMessageAgeMinutes", min: 0, max: 43200)
        }
    }
}

struct SweepPolicy: Codable, Identifiable, Hashable, Validatable {
    var id: UUID = UUID()
    var name: String
    var guildID: String
    var guildName: String
    var channelID: String
    var channelName: String
    var strategies: [SweepStrategy]
    var schedule: SweepSchedule
    var safety: SweepSafetyRails
    /// Optional pinned management notice. Optional (not a defaulted value) so
    /// snapshots written before this field existed still decode cleanly.
    var notice: SweepNotice?
    /// Optional weekly voice MVP message sent to this policy's channel.
    var weeklyMVP: SweepWeeklyMVPAnnouncement?
    var isEnabled: Bool = true
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var lastRunAt: Date?
    var nextRunAt: Date?
    var needsReview: Bool?
    var suggestionID: UUID?
    var simulationID: UUID?
    var revision: UUID?

    var configuration: Self {
        var copy = self
        copy.simulationID = nil
        copy.needsReview = nil
        copy.lastRunAt = nil
        copy.nextRunAt = nil
        copy.createdAt = .distantPast
        copy.updatedAt = .distantPast
        return copy
    }

    var strategyChipSummary: String {
        if strategies.isEmpty { return "No strategies" }
        return strategies.map { $0.kind.displayName }.joined(separator: " · ")
    }

    var isClearAll: Bool {
        strategies.contains { $0.kind == .clearAll }
    }

    func validate() throws {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ValidationError.invalidValue("Policy name cannot be empty")
        }
        guard !guildID.isEmpty, !channelID.isEmpty, (1...8).contains(strategies.count) else {
            throw ValidationError.invalidValue("Choose a server, channel and one to eight tasks.")
        }
        switch schedule {
        case .interval(let m) where !(5...43200).contains(m), .daily(let m) where !(0...23).contains(m):
            throw ValidationError.invalidValue("Invalid schedule")
        default: break
        }
        if isClearAll && (schedule != .manual || strategies.count != 1 ||
                          strategies.first?.target != SweepTarget(source: .everyone)) {
            throw ValidationError.invalidValue("Clear requires a separate manual rule.")
        }
        for strategy in strategies {
            try strategy.validate()
        }
        try safety.validate()
    }
}

enum SweepActionKind: String, Codable {
    case delete
    case keep
    case archive
    case summarise
    case pin
    case quiet
    case skip, outside, deferred
}

/// How an action is realised. `virtual` actions stay inside SwiftBot (collapsed
/// views, digests held in the app, muted notifications). `destructive` actions
/// reach Discord through `ActionDispatcher` and only run on Primary nodes.
enum SweepActionMode: String, Codable, Hashable {
    case virtual
    case destructive

    var displayName: String {
        switch self {
        case .virtual: return "Virtual"
        case .destructive: return "Live"
        }
    }
}

struct SweepAction: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    let kind: SweepActionKind
    let mode: SweepActionMode
    let messageID: String
    let preview: String
    let reason: String
    var authorName: String?
    var isBot: Bool?

    init(
        id: UUID = UUID(),
        kind: SweepActionKind,
        mode: SweepActionMode? = nil,
        messageID: String,
        preview: String,
        reason: String,
        authorName: String? = nil,
        isBot: Bool? = nil
    ) {
        self.id = id
        self.kind = kind
        self.mode = mode ?? SweepAction.defaultMode(for: kind)
        self.messageID = messageID
        self.preview = preview
        self.reason = reason
        self.authorName = authorName
        self.isBot = isBot
    }

    static func defaultMode(for kind: SweepActionKind) -> SweepActionMode {
        switch kind {
        case .delete, .archive, .pin: return .destructive
        case .keep, .summarise, .quiet, .skip, .outside, .deferred: return .virtual
        }
    }

    static func from(
        _ message: SweepFetchedMessage,
        kind: SweepActionKind,
        reason: String,
        mode: SweepActionMode? = nil
    ) -> SweepAction {
        SweepAction(
            kind: kind,
            mode: mode,
            messageID: message.id,
            preview: message.content.isEmpty ? message.embedTitle ?? "" : message.content,
            reason: reason,
            authorName: message.authorName,
            isBot: message.isBot
        )
    }
}

struct SweepRunReport: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    let policyID: UUID
    let policyName: String
    let startedAt: Date
    let durationMS: Int
    let scanned: Int
    let matched: Int
    let executed: Int
    let suppressed: Int
    let dryRun: Bool
    let actions: [SweepAction]
    let error: String?
    var summary: String?
    /// Every action of the run, counted by what happened and why. `actions`
    /// is only a sample once a run gets large, so previews read this instead.
    var groups: [SweepActionGroup]?
    var channelID: String?
    var failed: Int?
    var revision: UUID?

}

/// Actions that share a kind and reason ("Delete · Older than 48h"), with
/// who posted them and a few examples, so a preview reads as a summary
/// rather than a wall of individual messages.
struct SweepActionGroup: Codable, Hashable {
    struct Author: Codable, Hashable {
        let name: String
        let count: Int
    }

    let kind: SweepActionKind
    let reason: String
    var count: Int
    var botCount: Int
    var authors: [Author]
    var examples: [String]

    static let maxAuthors = 3
    static let maxExamples = 3

    static func summarise(_ actions: [SweepAction]) -> [SweepActionGroup] {
        merge([], with: actions)
    }

    /// Adds another pass's actions; used by multi-pass clears.
    static func merge(_ groups: [SweepActionGroup], with actions: [SweepAction]) -> [SweepActionGroup] {
        struct Key: Hashable { let kind: SweepActionKind; let reason: String }
        var order: [Key] = groups.map { Key(kind: $0.kind, reason: $0.reason) }
        var byKey: [Key: SweepActionGroup] = Dictionary(uniqueKeysWithValues: groups.map { (Key(kind: $0.kind, reason: $0.reason), $0) })
        var authorCounts: [Key: [String: Int]] = byKey.mapValues { Dictionary(uniqueKeysWithValues: $0.authors.map { ($0.name, $0.count) }) }

        for action in actions {
            let key = Key(kind: action.kind, reason: action.reason)
            if byKey[key] == nil {
                order.append(key)
                byKey[key] = SweepActionGroup(kind: action.kind, reason: action.reason, count: 0, botCount: 0, authors: [], examples: [])
            }
            byKey[key]?.count += 1
            if action.isBot == true { byKey[key]?.botCount += 1 }
            if let name = action.authorName, !name.isEmpty {
                authorCounts[key, default: [:]][name, default: 0] += 1
            }
            let preview = action.preview.trimmingCharacters(in: .whitespacesAndNewlines)
            if !preview.isEmpty, (byKey[key]?.examples.count ?? 0) < maxExamples {
                let line = String(preview.prefix(140))
                byKey[key]?.examples.append(action.authorName.map { "\($0): \(line)" } ?? line)
            }
        }

        return order.compactMap { key in
            guard var group = byKey[key] else { return nil }
            group.authors = (authorCounts[key] ?? [:])
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .prefix(maxAuthors)
                .map { Author(name: $0.key, count: $0.value) }
            return group
        }
        .sorted { $0.count > $1.count }
    }
}

/// A retroactive proposal generated by `SweepSuggestionEngine` after scanning
/// recent channel activity. Each suggestion carries a ready-to-apply strategy
/// and schedule; tapping Apply turns it into a `SweepPolicy`.
struct SweepSuggestion: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    let guildID: String
    let guildName: String
    let channelID: String
    let channelName: String
    let strategyKind: SweepStrategyKind
    let title: String
    let rationale: String
    let evidenceCount: Int
    let confidence: Double
    let proposedStrategy: SweepStrategy
    let proposedSchedule: SweepSchedule
    var createdAt: Date = Date()
    /// Historical estimate for ranking. Always read again before approving a rule.
    var projection: SweepRunReport?
}

enum SweepRuntimeState: String, Codable {
    case idle
    case scheduled
    case running
    case paused
    case error

    var displayName: String {
        switch self {
        case .idle: return "Idle"
        case .scheduled: return "Scheduled"
        case .running: return "Running"
        case .paused: return "Paused"
        case .error: return "Error"
        }
    }

    var tone: Color {
        switch self {
        case .idle: return .gray
        case .scheduled: return .blue
        case .running: return .green
        case .paused: return .orange
        case .error: return .red
        }
    }
}

// MARK: - Persistence

struct SweepSnapshot: Codable {
    var schemaVersion: Int = 1
    var policies: [SweepPolicy] = []
    var globalPaused: Bool = false
    var pausedGuildIDs: Set<String>?
    var recentReports: [SweepRunReport] = []
    var suggestions: [SweepSuggestion] = []
    var lastSuggestionScanAt: Date?
    /// "channelID|strategyKind" → when it was dismissed. Optional so older
    /// snapshots still decode.
    var dismissedSuggestions: [String: Date]?
    var observations: [String: SweepObservation]?
    var automaticAnalysis: Bool?
    // Older nodes ignore targeting fields. Never expose v2 rules in the
    // v1 executable array, even if a standby is running an older binary.
    var scopedPolicies: [SweepPolicy]?

    var restoredPolicies: [SweepPolicy] {
        if schemaVersion == 2 {
            return (scopedPolicies ?? []).map { policy in
                var result = policy
                if (try? policy.validate()) == nil { result.needsReview = true }
                return result
            }
        }
        guard schemaVersion == 1 else { return [] }
        return policies.map { policy in
            var result = policy
            result.needsReview = true
            result.nextRunAt = nil
            return result
        }
    }
}
