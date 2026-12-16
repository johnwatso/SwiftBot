import Foundation

/// Turns a question like "what time does sam usually jump on?" into a short
/// block of facts from SwiftBot's own records, so Apple Intelligence can
/// answer from data instead of guessing. Pure, so it can be tested without a
/// running bot.
enum AIActivityFacts {
    struct Member: Sendable {
        let id: String
        let name: String
        let username: String?
    }

    /// What SwiftBot knows about one member over the window.
    struct MemberRecord: Sendable {
        let member: Member
        var sessions: [VoiceSession] = []
        var messages: Int?
        var gameHistory: [RewindGameSummary] = []
    }

    static let windowDays = 30

    private static let selfWords: Set<String> = ["i", "me", "my", "i'm", "im", "myself"]
    private static let serverWords: Set<String> = ["busiest", "busy", "everyone", "people", "server"]
    private static let gameWords: Set<String> = ["game", "games", "gaming", "played", "play", "plays", "playing"]

    static func words(in text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'_.")).inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'.")) }
            .filter { !$0.isEmpty }
    }

    /// Look for a request about observed behaviour. A single "on", "when"
    /// or "play" also occurs in ordinary advice, commands and game questions.
    static func isActivityQuestion(_ text: String) -> Bool {
        let tokens = words(in: text)
        let terms = Set(tokens)
        let phrase = tokens.joined(separator: " ")
        if ["how do i", "how can i", "how to", "should i", "should we", "can you play",
            "can i play", "recommend", "teach me", "help me", "how do you", "lets play", "let's play"]
            .contains(where: phrase.contains) { return false }
        if !terms.isDisjoint(with: ["vc", "voice", "online", "active", "seen", "busiest"]) { return true }
        if !terms.isDisjoint(with: gameWords) {
            if phrase.contains("to play") || phrase.contains("can we play") { return false }
            if !terms.isDisjoint(with: ["game", "games"]), terms.isDisjoint(with: ["playing", "play", "plays", "played", "favourite", "favorite", "my"]) { return false }
            let signals: Set<String> = [
                "does", "did", "has", "have", "is", "am", "are", "usually", "often",
                "most", "favourite", "favorite", "currently", "now", "my", "played", "what's", "whats"
            ]
            return !terms.isDisjoint(with: signals)
                || phrase.contains("do i play") || phrase.contains("do they play") || phrase.contains("who's playing")
        }
        if !terms.isDisjoint(with: ["messages", "chat", "talk", "busy", "hours", "around", "join", "joined", "joins", "on"]) {
            return !terms.isDisjoint(with: ["when", "time", "times", "usually", "often", "normally", "typically",
                                            "many", "much", "last", "most", "tonight", "now", "today"])
                || (terms.contains("on") && tokens.first == "is" && tokens.last == "on")
        }
        return false
    }

    static func asksAboutSelf(_ text: String) -> Bool {
        words(in: text).contains { selfWords.contains($0) }
    }

    static func asksAboutServer(_ text: String) -> Bool {
        words(in: text).contains { serverWords.contains($0) }
    }

    static func asksAboutGames(_ text: String) -> Bool {
        !Set(words(in: text)).isDisjoint(with: gameWords)
    }

    static func asksAboutCurrentGame(_ text: String) -> Bool {
        let terms = Set(words(in: text))
        return asksAboutGames(text) && !terms.isDisjoint(with: ["playing", "now", "currently"])
            && terms.isDisjoint(with: ["usually", "normally", "most", "often", "was", "were"])
    }

    static func asksForUsualPattern(_ text: String) -> Bool {
        let terms = Set(words(in: text))
        if !terms.isDisjoint(with: ["last", "seen", "did", "joined", "left", "since", "now", "messages", "hours"]) {
            return false
        }
        return !terms.isDisjoint(with: ["usually", "normally", "typically", "often", "when", "time", "times", "busiest"])
    }

    static func needsMemberResolution(_ text: String) -> Bool {
        isActivityQuestion(text) && (asksAboutGames(text) ||
            !Set(words(in: text)).isDisjoint(with: ["usually", "normally", "typically", "often", "vc", "online", "active", "seen"])
            || text.lowercased().contains("get on") || text.contains("<@") || text.lowercased().contains("in voice"))
    }

    /// "What about Sam?" inherits the topic, never the previous subject.
    /// Only carry it across an immediate follow-up by the same speaker.
    static func topic(for question: String, history: [Message], askerID: String?) -> String? {
        if isActivityQuestion(question) { return question }
        let tokens = words(in: question)
        let continuation = tokens.starts(with: ["what", "about"]) || tokens.starts(with: ["how", "about"]) || tokens.first == "and"
        guard continuation, tokens.count <= 6,
              let previous = history.last(where: { $0.role == .user }),
              previous.userID == (askerID ?? "admin-web"), isActivityQuestion(previous.content) else { return nil }
        return previous.content
    }

    static func usableSessions(_ sessions: [VoiceSession], now: Date) -> [VoiceSession] {
        sessions.filter { ($0.leftAt ?? now).timeIntervalSince($0.joinedAt) >= 120 || $0.leftAt == nil }
    }

    static func memberLabel(_ member: Member) -> String {
        member.username.map { "\(member.name) (@\($0))" } ?? member.name
    }

    /// Members named in the question: <@id> mentions first, then display
    /// names, usernames and first names as whole words. At most `limit`.
    static func mentionedMembers(in text: String, members: [Member], botUserID: String?, limit: Int = 3) -> [Member] {
        var found: [Member] = []
        func add(_ member: Member) {
            guard member.id != botUserID, !found.contains(where: { $0.id == member.id }) else { return }
            found.append(member)
        }
        let byID = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let regex = try? NSRegularExpression(pattern: "<@!?(\\d+)>") {
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                if let idRange = Range(match.range(at: 1), in: text), let member = byID[String(text[idRange])] {
                    add(member)
                }
            }
        }

        let tokens = words(in: text.replacingOccurrences(of: "<@!?\\d+>", with: " ", options: .regularExpression))
            .map { $0.hasSuffix("'s") ? String($0.dropLast(2)) : $0 }
        let tokenSet = Set(tokens)
        let joined = " " + tokens.joined(separator: " ") + " "
        // A first name only counts when one member has it.
        var firstNames: [String: [Member]] = [:]
        for member in members {
            if let first = words(in: member.name).first, first.count >= 3 { firstNames[first, default: []].append(member) }
        }
        for member in members {
            let full = words(in: member.name).joined(separator: " ")
            let username = member.username.map { words(in: $0).joined(separator: " ") } ?? ""
            if (full.count >= 3 && joined.contains(" \(full) ")) || (username.count >= 3 && joined.contains(" \(username) ")) {
                add(member)
            }
        }
        for (first, owners) in firstNames where owners.count == 1 && tokenSet.contains(first) {
            add(owners[0])
        }
        return Array(found.prefix(limit))
    }

    /// The time most of these sessions start around, rounded to 15 minutes,
    /// and the share of sessions that start within 90 minutes of it.
    static func usualStart(of starts: [Date], timeZone: TimeZone) -> (minutes: Int, share: Double)? {
        guard starts.count >= 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let minutes = starts.map { date -> Int in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        // Best 3-hour window, wrapping past midnight.
        var bestStart = 0
        var bestCount = -1
        for hour in 0..<24 {
            let lower = hour * 60
            let count = minutes.filter { (($0 - lower + 1_440) % 1_440) < 180 }.count
            if count > bestCount { bestCount = count; bestStart = lower }
        }
        let inWindow = minutes.compactMap { value -> Int? in
            let offset = (value - bestStart + 1_440) % 1_440
            return offset < 180 ? offset : nil
        }
        let mean = Double(inWindow.reduce(0, +)) / Double(max(1, inWindow.count))
        let rounded = Int((mean / 15).rounded()) * 15
        return ((bestStart + rounded) % 1_440, Double(bestCount) / Double(minutes.count))
    }

    /// Weekdays holding a clear share of sessions ("Fri and Sat"), or nil
    /// when activity is spread through the week.
    static func usualDays(of starts: [Date], timeZone: TimeZone) -> [Int]? {
        guard starts.count >= 4 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var counts: [Int: Int] = [:]
        for date in starts { counts[calendar.component(.weekday, from: date), default: 0] += 1 }
        let top = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(2)
        let share = Double(top.reduce(0) { $0 + $1.value }) / Double(starts.count)
        guard share >= 0.45 else { return nil }
        return top.map(\.key).sorted()
    }

    static func describe(_ record: MemberRecord, now: Date, timeZone: TimeZone, isAsker: Bool) -> String {
        let label = memberLabel(record.member)
        let who = isAsker ? "\(label), the person asking" : label
        var parts: [String] = []
        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US")
        timeFormatter.timeZone = timeZone
        timeFormatter.dateFormat = "h:mm a"
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US")
        dayFormatter.timeZone = timeZone
        dayFormatter.dateFormat = "EEE d MMM 'at' h:mm a"

        let sessions = usableSessions(record.sessions, now: now)
        if sessions.isEmpty {
            parts.append("no voice activity in the last \(windowDays) days")
        } else {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let days = Set(sessions.map { calendar.startOfDay(for: $0.joinedAt) }).count
            let seconds = sessions.reduce(0) { $0 + max(0, Int(($1.leftAt ?? now).timeIntervalSince($1.joinedAt))) }
            parts.append("in voice on \(days) of the last \(windowDays) days, \(sessions.count) sessions, \(hours(seconds)) total")
            func duration(from start: Date, to end: Date) -> Int {
                sessions.reduce(0) { total, session in
                    total + max(0, Int(min(end, session.leftAt ?? now).timeIntervalSince(max(start, session.joinedAt))))
                }
            }
            let week = now.addingTimeInterval(-7 * 86_400)
            let recent = duration(from: week, to: now)
            let previous = duration(from: week.addingTimeInterval(-7 * 86_400), to: week)
            parts.append("\(hours(recent)) in the last 7 days vs \(hours(previous)) in the previous 7")
            let starts = sessions.map(\.joinedAt)
            if let usual = usualStart(of: starts, timeZone: timeZone) {
                let date = calendar.date(bySettingHour: usual.minutes / 60, minute: usual.minutes % 60, second: 0, of: now) ?? now
                let strength = usual.share >= 0.6 ? "usually" : "most often"
                parts.append("\(strength) joins around \(timeFormatter.string(from: date)) (\(Int((usual.share * 100).rounded()))% of sessions start within 90 minutes of that)")
            } else {
                parts.append("too few sessions to say when they usually join")
            }
            if let days = usualDays(of: starts, timeZone: timeZone) {
                let names = days.map { dayFormatter.shortWeekdaySymbols[$0 - 1] }
                parts.append("busiest on \(names.joined(separator: " and "))")
            }
            if let live = sessions.last(where: { $0.leftAt == nil }) {
                parts.append("in voice right now in \(live.channelName.isEmpty ? "a voice channel" : live.channelName) since \(timeFormatter.string(from: live.joinedAt))")
            } else if let last = sessions.max(by: { $0.joinedAt < $1.joinedAt }), let left = last.leftAt {
                parts.append("last joined voice \(dayFormatter.string(from: last.joinedAt))")
                parts.append("last left voice \(dayFormatter.string(from: left))")
            }
            var channels: [String: Int] = [:]
            for session in sessions where !session.channelName.isEmpty {
                channels[session.channelName, default: 0] += max(0, Int((session.leftAt ?? now).timeIntervalSince(session.joinedAt)))
            }
            if let favourite = channels.max(by: { $0.value < $1.value })?.key { parts.append("favourite voice channel \(favourite)") }
        }
        if let messages = record.messages { parts.append("\(messages) messages sent in the last \(windowDays) days") }
        if let favourite = record.gameHistory.first {
            parts.append(
                "most-played recorded game in this server while in voice over the last \(windowDays) days is \(favourite.game), " +
                "\(hours(Int(favourite.seconds))) across \(favourite.sessions) \(favourite.sessions == 1 ? "session" : "sessions")"
            )
        }
        for other in record.gameHistory.dropFirst().prefix(2) {
            parts.append("also played \(other.game) in voice for \(hours(Int(other.seconds)))")
        }
        return "- \(who): " + parts.joined(separator: "; ") + "."
    }

    /// Only guild questions may list other members. Never build a roster
    /// across all connected servers in a DM or the admin preview.
    static func serverVoiceFacts(question: String, sessions: [VoiceSession], now: Date) -> String? {
        let terms = Set(words(in: question))
        guard !terms.isDisjoint(with: ["voice", "vc"]),
              !terms.isDisjoint(with: ["who", "who's", "whos", "many", "anyone"]) else { return nil }
        guard terms.isDisjoint(with: ["yesterday", "today", "week", "weekend"]) else { return nil }
        let ranking = terms.contains("most") || terms.contains("longest")
        guard ranking || terms.isDisjoint(with: ["was", "were", "last", "usually", "often", "joined", "left"]) else { return nil }
        return serverVoiceFacts(ranking: ranking, sessions: sessions, now: now)
    }

    static func serverVoiceFacts(ranking: Bool, sessions: [VoiceSession], now: Date) -> String {
        if ranking {
            var totals: [(name: String, seconds: Int)] = []
            for visits in Dictionary(grouping: sessions, by: \.userId).values {
                guard let last = visits.max(by: { $0.joinedAt < $1.joinedAt }) else { continue }
                var total = 0
                for visit in visits {
                    total += max(0, Int((visit.leftAt ?? now).timeIntervalSince(visit.joinedAt)))
                }
                totals.append((last.username, total))
            }
            totals.sort { left, right in
                if left.seconds == right.seconds { return left.name < right.name }
                return left.seconds > right.seconds
            }
            guard !totals.isEmpty else { return "No recorded voice sessions in the last \(windowDays) days." }
            return "Most recorded voice time over the last \(windowDays) days: " +
                totals.prefix(3).map { "\($0.0) (\(hours($0.1)))" }.joined(separator: ", ")
        }
        let live = sessions.filter { $0.leftAt == nil }.map(\.username).sorted()
        guard !live.isEmpty else { return "No one is currently recorded in voice." }
        let names = live.prefix(12).joined(separator: ", ")
        return "Currently in voice (\(live.count)): \(names)" + (live.count > 12 ? " and \(live.count - 12) others" : "")
    }

    /// Server-wide: the hour and weekday most voice sessions start.
    static func describeServer(_ sessions: [VoiceSession], timeZone: TimeZone) -> String? {
        let starts = sessions.map(\.joinedAt)
        guard let usual = usualStart(of: starts, timeZone: timeZone) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = timeZone
        formatter.dateFormat = "h:mm a"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = calendar.date(bySettingHour: usual.minutes / 60, minute: usual.minutes % 60, second: 0, of: Date()) ?? Date()
        var line = "- The server: \(sessions.count) voice sessions in the last \(windowDays) days; most start around \(formatter.string(from: date))"
        if let days = usualDays(of: starts, timeZone: timeZone) {
            line += ", busiest on \(days.map { formatter.shortWeekdaySymbols[$0 - 1] }.joined(separator: " and "))"
        }
        return line + "."
    }

    static func block(lines: [String], timeZone: TimeZone) -> String {
        guard !lines.isEmpty else { return "" }
        let zone = timeZone.localizedName(for: .generic, locale: Locale(identifier: "en_US")) ?? timeZone.identifier
        return """
        Server activity from SwiftBot's records (last \(windowDays) days, times in \(zone)). \
        Voice records do not establish general online status.
        \(lines.joined(separator: "\n"))
        """
    }

    /// Both lists are ordered by join time. Compare intervals only within
    /// the same guild. Being in voice simultaneously does not imply a chat.
    static func overlap(_ lhs: [VoiceSession], _ rhs: [VoiceSession], now: Date, timeZone: TimeZone) -> String {
        var starts: [Date] = []
        var seconds = 0
        let right = Dictionary(grouping: rhs, by: \.guildId)
        for (guild, left) in Dictionary(grouping: lhs, by: \.guildId) {
            guard let visits = right[guild] else { continue }
            var i = 0, j = 0
            while i < left.count && j < visits.count {
                let start = max(left[i].joinedAt, visits[j].joinedAt)
                let a = left[i].leftAt ?? now, b = visits[j].leftAt ?? now
                let duration = Int(min(a, b).timeIntervalSince(start))
                if duration > 0 {
                    starts.append(start)
                    seconds += duration
                }
                if a <= b { i += 1 }
                if b <= a { j += 1 }
            }
        }
        guard !starts.isEmpty else { return "No recorded time in voice at the same time." }
        var line = "In voice at the same time (any channel): \(hours(seconds)) across \(starts.count) overlaps."
        if let usual = usualStart(of: starts, timeZone: timeZone) {
            let hour = usual.minutes / 60
            let time = String(format: "%d:%02d", hour.isMultiple(of: 12) ? 12 : hour % 12, usual.minutes % 60)
            line += " Overlaps most often start around \(time) \(hour < 12 ? "AM" : "PM")."
        } else {
            line += " Too few overlaps for a usual time."
        }
        return line
    }

    private static func hours(_ seconds: Int) -> String {
        if seconds == 0 { return "0 min" }
        let hours = Double(seconds) / 3_600
        if hours < 1 { return "\(max(1, seconds / 60)) min" }
        return hours < 10 ? String(format: "%.1f h", hours) : "\(Int(hours.rounded())) h"
    }
}

extension AppModel {
    private var chatMembers: [AIActivityFacts.Member] {
        discordMemberOptions.map { AIActivityFacts.Member(id: $0.id, name: $0.displayName, username: $0.username) }
    }

    func makeChatTools(
        question: String, history: [Message], askerID: String?, guildID: String?, preview: Bool = false
    ) -> AIChatTools {
        var enabled: Set<AIChatTools.Kind> = []
        // Listing Discord tools biases the small model toward server stats
        // even on unrelated writing and advice requests. Offer the whole set
        // when a member, server or activity is in scope, then let it choose.
        let words = Set(AIActivityFacts.words(in: question))
        let activityTerms: Set<String> = [
            "voice", "vc", "server", "online", "around", "active", "activity", "messages",
            "joined", "joins", "playing", "played", "playtime", "logged", "together", "busiest"
        ]
        let activityTopic = AIActivityFacts.topic(for: question, history: history, askerID: askerID)
        if settings.aiActivityAnswersEnabled,
           activityTopic != nil || question.contains("<@") || !words.isDisjoint(with: activityTerms)
            || !AIActivityFacts.mentionedMembers(in: question, members: chatMembers, botUserID: botUserId, limit: 1).isEmpty {
            enabled = [.voiceHistory, .currentPresence, .gameHistory, .compareActivity, .serverActivity]
        }
        if settings.wikiBot.isEnabled, settings.wikiBot.answersQuestions,
           activityTopic == nil, !question.contains("<@"),
           !question.contains("://") {
            let sources = orderedEnabledWikiSources()
            let named = WikiGamePresence.match(question, sources: sources, inQuestion: true)
            let game = currentWikiGame(userID: askerID, guildID: guildID)
            let terms: Set<String> = ["wiki", "craft", "drops", "durability", "damage", "dps", "hp", "stats"]
            let gameTerms: Set<String> = ["find", "unlock", "spawn", "recipe", "map", "biome", "quest", "boss", "obtain"]
            if !sources.isEmpty && (named != nil || !words.isDisjoint(with: terms)
                || (game != nil && !words.isDisjoint(with: gameTerms))) {
                enabled.insert(.searchWiki)
            }
        }
        return AIChatTools(enabled: enabled, fallback: { [weak self] in
            guard let self, activityTopic != nil else { return nil }
            if await !self.settings.aiActivityAnswersEnabled, AIActivityFacts.needsMemberResolution(question) {
                return "Activity answers are turned off."
            }
            let lookup = await self.aiActivityLookup(question: question, askerID: askerID, guildID: guildID,
                                                     history: history, preview: preview)
            return lookup.deterministicReply ?? (lookup.context.isEmpty ? nil : lookup.context)
        }, read: { [weak self] query in
            guard let self else { return .init(deterministicReply: "Records unavailable.") }
            if case .searchWiki(let subject) = query {
                return .init(context: await self.chatWikiFacts(subject: subject, question: question, preview: preview, askerID: askerID, guildID: guildID))
            }
            let lookup = await self.aiActivityLookup(question: question, askerID: askerID, guildID: guildID,
                                                     history: history, preview: preview, query: query)
            if lookup.deterministicReply == nil, lookup.context.isEmpty {
                return .init(deterministicReply: "Activity records unavailable.")
            }
            return lookup
        })
    }

    private func chatWikiFacts(subject: String, question: String, preview: Bool, askerID: String?, guildID: String?) async -> String {
        guard settings.wikiBot.isEnabled, settings.wikiBot.answersQuestions,
              question.localizedCaseInsensitiveContains(subject), !subject.contains("@"),
              !subject.contains("/"), subject.split(whereSeparator: \.isWhitespace).count <= 4 else {
            return "No matching wiki subject."
        }
        let sources = orderedEnabledWikiSources()
        guard let source = WikiGamePresence.match(question, sources: sources, inQuestion: true)
            ?? currentWikiGame(userID: askerID, guildID: guildID) ?? sources.first else { return "No matching wiki." }
        if !preview {
            let live = await proactiveWikiContext(for: question, subject: subject, source: source)
            if !live.isEmpty { return live }
        }
        let entries = await wikiContextCache.contextEntries(for: subject, sources: [source.name])
        return entries.isEmpty ? "No matching wiki entry." : renderWikiContext(entries: entries)
    }

    /// A typed call chooses the read. Only use the older topic detector when
    /// recovering from a model that skipped tools.
    func aiActivityLookup(
        question: String, askerID: String?, guildID: String?, history: [Message] = [],
        preview: Bool = false, query: AIChatTools.Query? = nil
    ) async -> AIChatLookup {
        let inferred = AIActivityFacts.topic(for: question, history: history, askerID: askerID)
        guard query != nil || inferred != nil else { return .init() }
        guard settings.aiActivityAnswersEnabled else { return .init() }
        let topic = inferred ?? question
        let members = chatMembers
        func named(_ text: String) -> [AIActivityFacts.Member] {
            AIActivityFacts.mentionedMembers(in: text, members: members, botUserID: botUserId)
        }
        var targets = named(question)
        let terms = Set(AIActivityFacts.words(in: question))
        let previous = history.last { $0.role == .user }
        if targets.isEmpty, !terms.isDisjoint(with: ["he", "she", "they", "their", "his", "her", "him", "them"]),
           let previous, previous.userID == (askerID ?? "admin-web") {
            let prior = named(previous.content)
            if prior.count == 1 { targets = prior }
        }
        if let askerID, AIActivityFacts.asksAboutSelf(question), !targets.contains(where: { $0.id == askerID }) {
            targets.insert(members.first { $0.id == askerID } ?? .init(id: askerID, name: "You", username: nil), at: 0)
        }
        let unresolved = AIChatLookup(deterministicReply: "I couldn’t match that member. Please @mention them so I can check recorded activity.")
        var requested: [String] = []
        var metric: String?
        switch query {
        case .voiceHistory(let name), .currentPresence(let name), .gameHistory(let name): requested = [name]
        case .compareActivity(let first, let second): requested = [first, second]
        case .serverActivity(let value): metric = value
        case .searchWiki: return .init()
        case nil: break
        }
        if !requested.isEmpty {
            var selected: [AIActivityFacts.Member] = []
            for name in requested {
                let matches = named(name)
                let resolved: AIActivityFacts.Member?
                if ["me", "i", "myself"].contains(name.lowercased()) {
                    resolved = targets.first { $0.id == askerID }
                } else if matches.count == 1 {
                    resolved = targets.first { $0.id == matches[0].id }
                } else if matches.isEmpty, targets.count == 1,
                          ["he", "she", "they", "him", "her", "them"].contains(name.lowercased()) {
                    resolved = targets.first
                } else {
                    resolved = targets.first { $0.id == name && question.contains("<@") }
                }
                guard let resolved, !selected.contains(where: { $0.id == resolved.id }) else { return unresolved }
                selected.append(resolved)
            }
            targets = selected
        } else if metric != nil {
            targets = []
        } else if targets.isEmpty, topic != question, !question.contains("<@") {
            return .init()
        }
        if query == nil, targets.isEmpty, !AIActivityFacts.asksAboutServer(question),
           terms.isDisjoint(with: ["who", "who's", "whos", "many", "anyone"]) {
            return AIActivityFacts.needsMemberResolution(question) ? unresolved : .init()
        }
        var guildID = guildID
        if guildID == nil, !preview, targets.isEmpty || targets.contains(where: { $0.id != askerID }) {
            guard let askerID, connectedServers.count == 1, let guild = connectedServers.keys.first,
                  await guildMemberRoleIDs(guildID: guild, userID: askerID) != nil else {
                return .init(deterministicReply: "Ask in the relevant server so I can check its activity.")
            }
            guildID = guild
        }
        if guildID == nil, let metric, metric != "busyTimes" {
            return .init(deterministicReply: "Ask in a server to check its voice members.")
        }
        let zoneID = askerID.flatMap { settings.userTimezones[$0] }
        let timeZone = zoneID.flatMap(TimeZone.init(identifier:)) ?? .current
        let now = Date()
        let since = now.addingTimeInterval(-Double(AIActivityFacts.windowDays) * 86_400)
        let guildIDs = guildID.map { [$0] } ?? Array(connectedServers.keys)

        var lines: [String] = []
        var missing: [String] = []
        let games = query.map { $0.kind == .gameHistory } ?? AIActivityFacts.asksAboutGames(topic)
        let currentGame = query.map { $0.kind == .currentPresence } ?? AIActivityFacts.asksAboutCurrentGame(topic)
        var visits: [[VoiceSession]] = []
        for member in targets {
            let label = AIActivityFacts.memberLabel(member)
            var record = AIActivityFacts.MemberRecord(member: member)
            if currentGame {
                var playing = gameSessionTracker.activeGames(for: member.id, guildID: guildID)
                if settings.rewind.isEnabled, let guildID {
                    playing += await rewindActivityStore.activePlayingGames(userID: member.id, guildID: guildID)
                }
                let titles = Array(Set(playing)).sorted()
                if query != nil {
                    let sessions = await voiceSessionStore.sessions(userId: member.id, guildId: guildID, since: since)
                    let live = sessions.contains { $0.leftAt == nil }
                    lines.append("\(label) \(live ? "is in voice" : "is not recorded in voice") right now.")
                }
                if titles.isEmpty {
                    missing.append("I can’t see a current game for \(label).")
                } else {
                    lines.append("- \(label) is playing \(titles.joined(separator: ", ")) right now.")
                }
                continue
            }
            if games {
                guard settings.rewind.isEnabled else {
                    return .init(deterministicReply: "Game history requires Rewind. It only records games while someone is in voice.")
                }
                var totals: [String: (sessions: Int, seconds: TimeInterval)] = [:]
                for id in guildIDs {
                    for summary in await rewindActivityStore.gameSummaries(userID: member.id, guildID: id, from: since, to: now) {
                        let current = totals[summary.game] ?? (sessions: 0, seconds: 0)
                        totals[summary.game] = (current.sessions + summary.sessions, current.seconds + summary.seconds)
                    }
                }
                record.gameHistory = totals.map { game, total in
                    RewindGameSummary(game: game, sessions: total.sessions, seconds: total.seconds)
                }.sorted { lhs, rhs in
                    lhs.seconds == rhs.seconds ? lhs.game.localizedCaseInsensitiveCompare(rhs.game) == .orderedAscending : lhs.seconds > rhs.seconds
                }
                if record.gameHistory.isEmpty {
                    missing.append("I don’t have recorded in-voice game activity for \(label) in the last \(AIActivityFacts.windowDays) days.")
                    continue
                }
            }
            record.sessions = await voiceSessionStore.sessions(userId: member.id, guildId: guildID, since: since)
            if !games, settings.rewind.isEnabled {
                var total = 0
                for id in guildIDs {
                    total += await rewindStore.userRangeSummary(guildID: id, userID: member.id, start: since, end: now, excludingUsers: []).messages
                }
                record.messages = total
            }
            let sessions = AIActivityFacts.usableSessions(record.sessions, now: now)
            visits.append(sessions)
            if query?.kind != .compareActivity, !games, AIActivityFacts.asksForUsualPattern(topic), sessions.count < 3 {
                missing.append(sessions.isEmpty
                    ? "I don’t have recorded voice activity for \(label) in the last \(AIActivityFacts.windowDays) days."
                    : "I need at least three recorded voice sessions for \(label) before I can say when they usually get on.")
                continue
            }
            lines.append(AIActivityFacts.describe(record, now: now, timeZone: timeZone, isAsker: member.id == askerID))
        }
        if visits.count == 2, query?.kind == .compareActivity || (query == nil && terms.contains("together")) {
            lines.insert(AIActivityFacts.overlap(visits[0], visits[1], now: now, timeZone: timeZone), at: 0)
        }
        if lines.isEmpty, !missing.isEmpty { return .init(deterministicReply: missing.joined(separator: " ")) }
        lines += missing
        let serverQuestion = metric != nil || AIActivityFacts.asksAboutServer(question)
        let asksWho = !Set(AIActivityFacts.words(in: question)).isDisjoint(with: ["who", "who's", "whos", "many", "anyone"])
        if targets.isEmpty, !games, serverQuestion || (guildID != nil && asksWho) {
            let sessions = await voiceSessionStore.sessions(guildId: guildID, since: since)
            let usableSessions = AIActivityFacts.usableSessions(sessions, now: now).filter {
                $0.userId != botUserId && !knownBotUserIds.contains($0.userId)
            }
            if let metric, metric != "busyTimes" {
                lines.append(AIActivityFacts.serverVoiceFacts(ranking: metric == "mostVoiceTime", sessions: usableSessions, now: now))
            } else if metric == nil, guildID != nil, let facts = AIActivityFacts.serverVoiceFacts(question: question, sessions: usableSessions, now: now) {
                lines.append(facts)
            } else if serverQuestion {
                if usableSessions.count < 3 {
                    return .init(deterministicReply: usableSessions.isEmpty
                        ? "I don’t have recorded voice activity for this server in the last \(AIActivityFacts.windowDays) days."
                        : "I need at least three recorded voice sessions before I can say when this server is usually busiest.")
                } else if let line = AIActivityFacts.describeServer(usableSessions, timeZone: timeZone) {
                    lines.append(line)
                }
            }
        }
        if lines.isEmpty, targets.isEmpty, AIActivityFacts.needsMemberResolution(question) {
            return unresolved
        }
        let context = AIActivityFacts.block(lines: lines, timeZone: timeZone)
        return .init(context: context)
    }
}
