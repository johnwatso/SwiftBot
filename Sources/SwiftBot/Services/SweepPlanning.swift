import Foundation
import CryptoKit

/// Both discriminators are required. Losing a value in a draft or mesh snapshot
/// must never turn a restricted match into a wildcard.
struct SweepTarget: Codable, Hashable {
    enum Source: String, Codable { case everyone, bots, author, webhook }
    enum Pattern: String, Codable { case any, prefix, numbered, exact }
    var source: Source
    var sourceID: String?
    var pattern: Pattern = .any
    var value: String?

    var valid: Bool {
        switch source {
        case .author, .webhook:
            guard let sourceID, !sourceID.isEmpty, sourceID.count <= 64,
                  sourceID.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return false }
        case .everyone, .bots:
            guard sourceID == nil else { return false }
        }
        switch pattern {
        case .any: return value == nil
        case .prefix, .numbered:
            guard let value, value.count <= 160 else { return false }
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .exact: return value?.count == 64 && value?.allSatisfy(\.isHexDigit) == true
        }
    }

    func matches(_ message: SweepFetchedMessage) -> Bool {
        guard valid, !message.authorID.isEmpty else { return false }
        switch source {
        case .everyone: break
        case .bots: guard message.isBot else { return false }
        case .author: guard message.webhookID == nil, message.authorID == sourceID else { return false }
        case .webhook: guard message.webhookID == sourceID else { return false }
        }
        switch pattern {
        case .any: return true
        case .prefix: return value.map { message.content.hasPrefix($0) } == true
        case .numbered: return message.numberedSeries == value
        case .exact: return message.duplicateTarget == self
        }
    }
}

extension SweepFetchedMessage {
    private var source: SweepTarget {
        if let webhookID { return SweepTarget(source: .webhook, sourceID: webhookID) }
        return SweepTarget(source: .author, sourceID: authorID)
    }

    var duplicateTarget: SweepTarget? {
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, isBot || text.count >= 15, !hasAttachments, !hasEmbeds,
              !isReply, !isSpecial, !authorID.isEmpty else { return nil }
        var key = source
        key.pattern = .exact
        key.value = SHA256.hash(data: Data(content.utf8)).map { String(format: "%02x", $0) }.joined()
        return key.valid ? key : nil
    }

    /// Only the final integer may vary. Preserve the full literal stem,
    /// including project, branch, separators and any preceding digits.
    var numberedSeries: String? {
        guard isBot, !hasEmbeds, !hasAttachments, !isSpecial, !isReply,
              let last = content.last, last.isASCII && last.isNumber else { return nil }
        let stem = String(content.reversed().drop(while: { $0.isASCII && $0.isNumber }).reversed())
        guard (8...160).contains(stem.count), !stem.contains("\n"),
              stem.range(of: #"(?i)\b(build|status|heartbeat|job|deploy|deployment|check)\b"#, options: .regularExpression) != nil,
              stem.range(of: #"(?i)\b(release|driver|version|patch|announcement|changelog)\b"#, options: .regularExpression) == nil,
              let separator = stem.last, " #:-".contains(separator) else { return nil }
        return stem
    }

    var seriesTarget: SweepTarget? {
        guard let stem = numberedSeries else { return nil }
        var key = source
        key.pattern = .numbered
        key.value = stem
        return key.valid ? key : nil
    }
}

enum SweepPlanner {
    static let window = 300

    /// One decision per message. A protected item never justifies deleting
    /// another item. For composed tasks the first terminal decision wins.
    static func plan(_ policy: SweepPolicy, messages: [SweepFetchedMessage], now: Date,
                     announcements: Set<String> = []) -> [SweepAction] {
        guard (try? policy.validate()) != nil else { return [] }
        let ordered = messages.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            if $0.id.count != $1.id.count { return $0.id.count > $1.id.count }
            return $0.id > $1.id
        }.prefix(window)
        let protectedIDs = announcements.union([policy.notice?.pinnedMessageID, policy.weeklyMVP?.pinnedMessageID].compactMap { $0 })
        let parents = Set(ordered.compactMap(\.replyToID))
        var counts = Array(repeating: 0, count: policy.strategies.count)
        var seen = Array(repeating: Set<SweepTarget>(), count: policy.strategies.count)
        var remaining = policy.safety.maxMessagesPerRun
        var visited = Set<String>()
        return ordered.compactMap { m in
            guard visited.insert(m.id).inserted else { return nil }
            func action(_ kind: SweepActionKind, _ reason: String) -> SweepAction {
                .from(m, kind: kind, reason: reason)
            }
            func remove(_ reason: String) -> SweepAction {
                guard remaining > 0 else { return action(.deferred, "Per-run limit reached") }
                remaining -= 1
                return action(.delete, reason)
            }
            let age = now.timeIntervalSince(m.createdAt)
            var retained: String?
            for (i, s) in policy.strategies.enumerated() {
                guard s.target?.matches(m) == true, !s.fromBotsOnly || m.isBot,
                      ![.reduceNoise, .quietChannel].contains(s.kind) || m.isBot else { continue }
                if protectedIDs.contains(m.id) { return action(.skip, "SwiftBot announcement") }
                if m.isPinned { return action(.skip, "Pinned") }
                if m.hasReactions { return action(.skip, "Has reactions") }
                if m.hasAttachments { return action(.skip, "Has attachments") }
                if m.isReply || parents.contains(m.id) { return action(.skip, "Part of a conversation") }
                if m.isSpecial || m.hasEmbeds || m.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return action(.skip, "Rich, system or unavailable content")
                }
                if age < TimeInterval(policy.safety.minMessageAgeMinutes * 60) { return action(.skip, "Below minimum age") }
                let expired = age >= TimeInterval(s.ageHours * 3600)
                switch s.kind {
                case .compact:
                    if expired { return remove("At least \(s.ageHours) hours old") }
                    retained = "Within retention period"
                case .clearAll: return remove("Temporary channel clear")
                case .keepLatest:
                    counts[i] += 1
                    if counts[i] <= s.keepCount { return action(.keep, "Newest \(s.keepCount) matching posts") }
                    return remove("Superseded by a newer matching post")
                case .deduplicate, .reduceNoise:
                    if let key = m.duplicateTarget {
                        if !seen[i].insert(key).inserted { return remove("Exact repeat from the same source") }
                        retained = "Newest or unique copy"
                    } else { retained = "Short conversation" }
                    if s.kind == .reduceNoise && expired { return remove("Bot post at least \(s.ageHours) hours old") }
                case .summarise: return action(.summarise, "On-device digest")
                case .quietChannel: return action(.quiet, "Bot activity")
                case .archive: return action(.keep, "Thread archiving unavailable")
                }
            }
            if let retained { return action(.keep, retained) }
            return action(.outside, "Outside the selected source or pattern")
        }
    }
}

struct SweepObservation: Codable, Hashable {
    var guildID: String
    var channelName: String
    var checkedAt: Date
    var scanned: Int
    var bots: Int
    var webhooks: Int
    var engaged: Int
    var rich: Int
    var oldest: Date?
    var newest: Date?
    var error: String?
    var overlap: Int?
    var context: String?

    /// Descriptive only. Context never grants permission to match a message.
    static func context(for messages: [SweepFetchedMessage]) -> String? {
        guard messages.count >= 10 else { return nil }
        var totals: [String: Int] = [:]
        for m in messages {
            let text = (m.content + " " + (m.embedTitle ?? "")).lowercased()
            if m.isBot {
                if ["driver", "release", "changelog", "patch notes", "version "].contains(where: text.contains) {
                    totals["Software announcements", default: 0] += 1
                } else if ["joined", "left", "disconnected", "logged in"].contains(where: text.contains) {
                    totals["Activity log", default: 0] += 1
                } else if m.numberedSeries != nil || text.contains("status") {
                    totals["Status updates", default: 0] += 1
                }
            } else if text.hasPrefix("!") || text.hasPrefix("/") {
                totals["Command activity", default: 0] += 1
            }
        }
        return totals.keys.sorted().first { totals[$0, default: 0] * 2 >= messages.count }
    }

}

enum SweepSuggestionEngine {
    static func analyse(guildID: String, guildName: String, channelID: String,
                        channelName: String, messages: [SweepFetchedMessage],
                        now referenceDate: Date? = nil, covered: Set<String> = [], announcements: Set<String> = []) -> [SweepSuggestion] {
        guard messages.count >= 10 else { return [] }
        // Standalone analysis of a historical sample uses the first time
        // all its messages have aged in. Live scans pass the observation time.
        let now = referenceDate ?? (messages.map(\.createdAt).max() ?? Date()).addingTimeInterval(300)
        var groups: [SweepTarget: [SweepFetchedMessage]] = [:]
        for m in messages {
            if let key = m.duplicateTarget { groups[key, default: []].append(m) }
            if let key = m.seriesTarget { groups[key, default: []].append(m) }
        }
        var proposals: [SweepSuggestion] = []
        for (key, group) in groups where group.count >= 9 {
            guard let sample = group.first else { continue }
            let exact = key.pattern == .exact
            guard exact || Set(group.map(\.content)).count >= 4 else { continue }
            let strategy = SweepStrategy(kind: exact ? .deduplicate : .keepLatest, fromBotsOnly: sample.isBot, target: key)
            let name = sample.authorName.isEmpty ? "one source" : sample.authorName
            let title = exact ? "Remove exact repeats from \(name)" : "Keep the latest \(name) update"
            let policy = SweepPolicy(name: title, guildID: guildID, guildName: guildName, channelID: channelID,
                                     channelName: channelName, strategies: [strategy], schedule: .daily(hour: 4),
                                     safety: SweepSafetyRails(dryRunOnly: true))
            let plan = SweepPlanner.plan(policy, messages: messages, now: now, announcements: announcements)
            let ids = Set(plan.filter { $0.kind == .delete }.map(\.messageID))
            guard ids.count >= 8, ids.isDisjoint(with: covered) else { continue }
            let rationale = exact
                ? "\(group.count) identical posts from \(name). Keep the newest copy of this exact text. Other messages stay."
                : "\(group.count) numbered updates from \(name) differ only in their final number. Keep the newest if this is a rolling status feed."
            let report = SweepRunReport(policyID: policy.id, policyName: title, startedAt: now, durationMS: 0,
                                        scanned: plan.count, matched: ids.count, executed: 0,
                                        suppressed: plan.filter { $0.kind == .skip }.count, dryRun: true, actions: [],
                                        error: nil, groups: SweepActionGroup.summarise(plan)).withoutMessageText
            proposals.append(SweepSuggestion(guildID: guildID, guildName: guildName, channelID: channelID,
                                             channelName: channelName, strategyKind: strategy.kind, title: title, rationale: rationale,
                                             evidenceCount: group.count, confidence: exact ? (sample.isBot ? 0.98 : 0.72) : 0.84,
                                             proposedStrategy: strategy, proposedSchedule: policy.schedule, createdAt: now, projection: report))
        }
        return Array(proposals.sorted {
            if $0.confidence != $1.confidence { return $0.confidence > $1.confidence }
            if $0.projection?.matched != $1.projection?.matched { return ($0.projection?.matched ?? 0) > ($1.projection?.matched ?? 0) }
            return $0.dismissalKey < $1.dismissalKey
        }.prefix(1))
    }
}

extension SweepSuggestion {
    var dismissalKey: String {
        let target = proposedStrategy.target
        return [channelID, strategyKind.rawValue, target?.sourceID ?? "", target?.value ?? ""].joined(separator: "|")
    }
}
