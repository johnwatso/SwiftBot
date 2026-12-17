import CryptoKit
import Foundation

/// Keep the server, Discord destination and delivery cursor together on this Mac.
/// Another SwiftMesh node may have a different Highlighter library.
struct HighlighterSettings: Codable, Equatable {
    var guildID = ""
    var channelID = ""
    var server = "http://127.0.0.1:8797"
    var notify = false
    var quotes = false
    var credit = false
    var syncReplies: Bool?
    var replyServer: String?
    var replyCredit: Bool?
    var nearbyReplies: Bool?

    var replyURL: URL? {
        guard var url = URLComponents(string: (replyServer ?? "http://127.0.0.1:8797")
            .trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host, !host.isEmpty, url.percentEncodedHost == host, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, url.path.isEmpty || url.path == "/",
              url.port.map({ (1...65535).contains($0) }) ?? true,
              url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost"].contains(host)) else { return nil }
        url.path = "/api/v1/swiftbot/replies"
        return url.url
    }

    var configured: Bool { !guildID.isEmpty && !channelID.isEmpty }
    var active: Bool { configured && (notify || quotes || syncReplies == true) }

    // Only the Mac operator can set this address. Highlighter's trusted-network
    // listener accepts private IPv4 addresses. Keep all paths and credentials out.
    var jobsURL: URL? {
        guard let parts = URLComponents(string: server.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "http", let host = parts.host, parts.percentEncodedHost == host,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/", let port = parts.port, (1...65535).contains(port)
        else { return nil }
        let octets = host.split(separator: ".").compactMap { UInt8($0) }
        guard octets.count == 4, octets.map(String.init).joined(separator: ".") == host,
              host == "127.0.0.1" || octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
                || (octets[0] == 192 && octets[1] == 168) || (octets[0] == 100 && (64...127).contains(octets[1]))
        else { return nil }
        return URL(string: "http://\(host):\(port)/api/v1/jobs")
    }

    func command(for guild: String, commandsEnabled: Bool) -> [[String: Any]] {
        guard configured, commandsEnabled, guild == guildID else { return [] }
        var definitions: [[String: Any]] = []
        if quotes { definitions.append(["type": 3, "name": HighlighterQuote.command, "default_member_permissions": "8"]) }
        if syncReplies == true {
            definitions.append(["type": 1, "name": HighlighterReplyBridge.commandName, "default_member_permissions": "8",
                "description": "Check or control Highlighter",
                "options": HighlighterReplyBridge.Action.allCases.map { action in
                    ["type": 1, "name": action.rawValue, "description": action.description] as [String: Any]
                }])
        }
        return definitions
    }

    func allowsControl(in event: GatewayInteractionCreateEvent) -> Bool {
        configured && syncReplies == true && event.rawMap["guild_id"] == .string(guildID)
            && event.rawMap["channel_id"] == .string(channelID)
    }

    func allowsQuote(in event: GatewayInteractionCreateEvent) -> Bool {
        configured && quotes && event.rawMap["guild_id"] == .string(guildID)
            && event.rawMap["channel_id"] == .string(channelID)
    }
}

struct HighlighterJob: Decodable, Sendable {
    struct Counts: Decodable {
        let eliminations, teamWipes, objectives, assists: Int
    }

    let id: UUID
    let type: String
    let state: String
    let completedAt: Date?
    let reelOutcome: String?
    let reelRemovedAt: Date?
    let highlightCounts: Counts?

    var exported: Bool {
        state == "completed" && completedAt != nil && reelRemovedAt == nil
            && (type == "dailyMontage" || (type == "highlightReel" && reelOutcome == "exported"))
    }

    var notification: [String: Any] {
        var embed: [String: Any] = [
            "title": type == "dailyMontage" ? "Highlighter montage ready" : "Highlighter reel ready",
            "footer": ["text": "Highlighter • \(id.uuidString.prefix(8))"]
        ]
        if let completedAt { embed["timestamp"] = completedAt.ISO8601Format() }
        if let counts = highlightCounts {
            embed["description"] = "Eliminations **\(counts.eliminations)** · Team wipes **\(counts.teamWipes)** · Objectives **\(counts.objectives)** · Assists **\(counts.assists)**"
        }
        // A stable nonce also covers an ambiguous Discord timeout on a recent post.
        return ["embeds": [embed], "allowed_mentions": ["parse": [String]()],
                "nonce": String(id.uuidString.replacingOccurrences(of: "-", with: "").prefix(24)), "enforce_nonce": true]
    }

    private static let session = OutboundURLValidator.makeNoRedirectSession(timeoutInterval: 8)

    static func fetch(from settings: HighlighterSettings, using session: URLSession = session) async throws -> [Self] {
        guard let url = settings.jobsURL else { throw URLError(.badURL) }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([Self].self, from: data)
    }
}

struct HighlighterState: Codable, Equatable {
    private static let key = "swiftbot.highlighter.v1"
    private(set) var settings = HighlighterSettings()
    private var since = Date.distantPast
    // Highlighter's API timestamps have second precision. Remember every UUID
    // delivered at the boundary so simultaneous exports survive restarts.
    private var delivered = Set<UUID>()

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key), let state = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        return state
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }

    mutating func configure(_ next: HighlighterSettings, now: Date = Date()) {
        if !settings.notify || settings.channelID != next.channelID || settings.guildID != next.guildID
            || settings.jobsURL != next.jobsURL {
            since = now
            delivered.removeAll()
        }
        settings = next
    }

    func pending(_ jobs: [HighlighterJob]) -> [HighlighterJob] {
        guard settings.notify, settings.configured else { return [] }
        var seen = Set<UUID>()
        return jobs.filter { job in
            guard job.exported, let date = job.completedAt, date >= since,
                  !delivered.contains(job.id) else { return false }
            return seen.insert(job.id).inserted
        }.sorted {
            ($0.completedAt ?? .distantPast, $0.id.uuidString) < ($1.completedAt ?? .distantPast, $1.id.uuidString)
        }
    }

    mutating func sent(_ job: HighlighterJob) {
        guard let date = job.completedAt, date >= since else { return }
        if date > since {
            delivered.removeAll()
            since = date
        }
        delivered.insert(job.id)
    }
}

extension AppModel {
    @discardableResult
    func configureHighlighter(_ settings: HighlighterSettings, replyKey: String = "") -> Bool {
        if settings.syncReplies == true {
            if !replyKey.isEmpty {
                guard HighlighterReplyBridge.save(replyKey, for: settings) else {
                    highlighterReplyIssue = "Paste a valid pairing key from Highlighter. SwiftBot saves it in the Keychain."
                    return false
                }
            } else if HighlighterReplyBridge.key(for: settings) == nil {
                highlighterReplyIssue = "Pair this Highlighter address and channel before enabling reply sync."
                return false
            }
        }
        let previous = highlighter.settings
        if previous.guildID != settings.guildID || previous.channelID != settings.channelID ||
            previous.replyURL != settings.replyURL || !replyKey.isEmpty {
            highlighterLastReplySync = nil
        }
        highlighter.configure(settings)
        highlighter.save()
        highlighterChecked = false
        highlighterIssue = nil
        highlighterReplyIssue = nil
        if previous.quotes != settings.quotes || previous.syncReplies != settings.syncReplies ||
            ((settings.quotes || settings.syncReplies == true) && previous.guildID != settings.guildID) {
            lastSlashGuildRegistrationAt[previous.guildID] = nil
            lastSlashGuildRegistrationAt[settings.guildID] = nil
            if status == .running && shouldProcessPrimaryGatewayActions {
                Task { await registerSlashCommandsIfNeeded() }
            }
        }
        return true
    }

    func checkHighlighterReels() async {
        async let replies: Void = checkHighlighterReplies()
        await checkHighlighterAnnouncements()
        await replies
    }

    private func checkHighlighterAnnouncements() async {
        let snapshot = highlighter.settings
        func canPost() -> Bool {
            !Task.isCancelled && status == .running && shouldProcessPrimaryGatewayActions
                && snapshot == highlighter.settings && snapshot.notify && snapshot.configured
                && availableTextChannelsByServer[snapshot.guildID]?.contains { $0.id == snapshot.channelID } == true
        }
        guard canPost() else { return }
        do {
            let jobs = try await HighlighterJob.fetch(from: snapshot)
            guard canPost() else { return }
            highlighterChecked = true
            highlighterIssue = nil
            for job in highlighter.pending(jobs).prefix(5) {
                guard canPost() else { return }
                let posted = await sendPayload(channelId: snapshot.channelID, payload: job.notification, action: "highlighterReel")
                guard snapshot == highlighter.settings else { return }
                guard posted else {
                    highlighterIssue = "Discord delivery failed. Check Send Messages and Embed Links. SwiftBot will retry."
                    return
                }
                highlighter.sent(job)
                highlighter.save()
            }
        } catch {
            if canPost() { highlighterIssue = "Couldn’t read jobs. Check the server address and Highlighter’s network access." }
        }
    }
    private func checkHighlighterReplies() async {
        let snapshot = highlighter.settings
        func eligible() -> Bool {
            !Task.isCancelled && status == .running && shouldProcessPrimaryGatewayActions &&
                snapshot == highlighter.settings && snapshot.syncReplies == true && snapshot.configured &&
                availableTextChannelsByServer[snapshot.guildID]?.contains { $0.id == snapshot.channelID } == true
        }
        guard eligible() else { return }
        guard let key = HighlighterReplyBridge.key(for: snapshot) else {
            highlighterReplyIssue = "Renew the reply pairing key in Highlighter."
            return
        }
        do {
            let postIDs = try await HighlighterReplyBridge.targets(settings: snapshot, key: key)
            guard eligible() else { return }
            var messages: [[String: DiscordJSON]] = []
            if !postIDs.isEmpty {
                messages = try await messageRESTClient.fetchRecentMessages(channelId: snapshot.channelID, limit: 100, token: settings.token)
                guard eligible() else { return }
                guard !messages.isEmpty else {
                    highlighterReplyIssue = "SwiftBot couldn’t read this channel. Check View Channel and Read Message History."
                    return
                }
            }
            guard eligible(), HighlighterReplyBridge.key(for: snapshot) == key else { return }
            let scan = HighlighterReplyBridge.scan(messages, postIDs: postIDs, settings: snapshot)
            try await HighlighterReplyBridge.send(scan, settings: snapshot, key: key)
            if eligible(), HighlighterReplyBridge.key(for: snapshot) == key {
                highlighterLastReplySync = Date()
                highlighterReplyIssue = scan.unreadableReplies
                    ? "Some replies had no readable text. Check SwiftBot’s Message Content intent."
                    : nil
            }
        } catch {
            if eligible(), HighlighterReplyBridge.key(for: snapshot) == key {
                highlighterReplyIssue = "Reply sync failed. Check status in Configure, then verify the reply address and pairing key on the Mac."
            }
        }
    }
}

enum HighlighterReplyBridge {
    private static let account = "highlighter-reply-key"
    private static let session = OutboundURLValidator.makeNoRedirectSession(timeoutInterval: 8)
    private static let controlSession = OutboundURLValidator.makeNoRedirectSession(timeoutInterval: 30)
    static let commandName = "highlighter"

    enum Action: String, CaseIterable {
        case status, scan, reel

        var description: String {
            switch self {
            case .status: "Show the server and job queue status"
            case .scan: "Scan Highlighter’s watched folders"
            case .reel: "Build a reel for the latest finished session"
            }
        }
    }

    static func controlRequest(_ action: Action, settings: HighlighterSettings, key: String) throws -> URLRequest {
        guard settings.configured, validKey(key), let base = settings.replyURL else { throw URLError(.badURL) }
        var request = URLRequest(url: base.deletingLastPathComponent().appendingPathComponent("control"))
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["action": action.rawValue, "guildID": settings.guildID,
                                                     "channelID": settings.channelID])
        return request
    }

    static func control(_ action: Action, settings: HighlighterSettings, key: String) async throws -> (accepted: Bool, message: String) {
        struct Reply: Decodable { let message: String?; let reason: String? }
        let (data, response) = try await controlSession.data(for: controlRequest(action, settings: settings, key: key))
        guard let http = response as? HTTPURLResponse, data.count <= 8192 else { throw URLError(.badServerResponse) }
        if http.statusCode == 401 { return (false, "Highlighter rejected the pairing. Replace the key in SwiftBot’s Highlighter integration.") }
        if http.statusCode == 404 { return (false, "Update Highlighter to a version that supports Discord commands.") }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        if http.statusCode == 200, let message = reply.message { return (true, String(message.prefix(350))) }
        if http.statusCode == 409, let reason = reply.reason { return (false, String(reason.prefix(350))) }
        throw URLError(.badServerResponse)
    }

    struct Reply: Encodable {
        let id: String
        let postID: String
        let text: String
        let author: String?
        let reactions: [HighlighterQuote.Reaction]
        let relation: String
        let username: String?
        let userID: String?
        let avatarHash: String?
    }

    struct Scan: Encodable {
        let guildID: String
        let channelID: String
        let postIDs: [String]
        let oldestSeenID: String?
        let unreadableReplies: Bool
        let replies: [Reply]
    }

    private struct Pairing: Codable {
        let address: URL
        let guildID: String
        let channelID: String
        let key: String
    }

    static func validKey(_ key: String) -> Bool {
        key.range(of: #"^hl_bot_[a-f0-9]{64}$"#, options: .regularExpression) != nil
    }

    static func key(for settings: HighlighterSettings) -> String? {
        guard let saved = KeychainHelper.load(account: account),
              let pairing = try? JSONDecoder().decode(Pairing.self, from: Data(saved.utf8)),
              pairing.address == settings.replyURL, pairing.guildID == settings.guildID,
              pairing.channelID == settings.channelID, validKey(pairing.key) else { return nil }
        return pairing.key
    }

    static func save(_ key: String, for settings: HighlighterSettings) -> Bool {
        guard validKey(key), settings.configured, let address = settings.replyURL,
              let bytes = try? JSONEncoder().encode(Pairing(address: address, guildID: settings.guildID,
                                                            channelID: settings.channelID, key: key)) else { return false }
        return KeychainHelper.update(bytes, account: account)
    }

    private static func request(settings: HighlighterSettings, key: String, method: String) throws -> URLRequest {
        guard validKey(key), let address = settings.replyURL,
              var url = URLComponents(url: address, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        if method == "GET" {
            url.queryItems = [.init(name: "guildID", value: settings.guildID), .init(name: "channelID", value: settings.channelID)]
        }
        guard let destination = url.url else { throw URLError(.badURL) }
        var request = URLRequest(url: destination)
        request.httpMethod = method
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        return request
    }

    static func targets(settings: HighlighterSettings, key: String, using session: URLSession = session) async throws -> [String] {
        struct Targets: Decodable { let postIDs: [String] }
        let (data, response) = try await session.data(for: request(settings: settings, key: key, method: "GET"))
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 8_192 else { throw URLError(.badServerResponse) }
        let ids = try JSONDecoder().decode(Targets.self, from: data).postIDs
        guard ids.count <= 40, ids.allSatisfy({ UInt64($0) != nil }) else { throw URLError(.cannotParseResponse) }
        return ids
    }

    static func send(_ scan: Scan, settings: HighlighterSettings, key: String, using session: URLSession = session) async throws {
        var request = try request(settings: settings, key: key, method: "PUT")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(scan)
        let (_, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 204 else { throw URLError(.badServerResponse) }
    }

    static func scan(_ messages: [[String: DiscordJSON]], postIDs: [String], settings: HighlighterSettings) -> Scan {
        let targets = Set(postIDs)
        var quoteSettings = settings
        quoteSettings.credit = settings.replyCredit == true
        var found: [Reply] = []
        var unreadable = false
        let orderedPosts = postIDs.compactMap(UInt64.init).sorted(by: >)
        for message in messages {
            guard message["channel_id"] == .string(settings.channelID),
                  case let .string(id)? = message["id"], let idValue = UInt64(id),
                  case let .object(user)? = message["author"], user["bot"] != .bool(true), message["webhook_id"] == nil else { continue }
            let post: String
            let relation: String
            if message["type"] == .int(19),
               case let .object(reference)? = message["message_reference"],
               reference["type"] == nil || reference["type"] == .int(0),
               reference["channel_id"] == .string(settings.channelID),
               reference["guild_id"] == nil || reference["guild_id"] == .string(settings.guildID),
               case let .string(parent)? = reference["message_id"], targets.contains(parent),
               let parentValue = UInt64(parent), idValue > parentValue {
                post = parent
                relation = "direct"
            } else if settings.nearbyReplies == true, message["type"] == .int(0),
                      message["message_reference"] == nil,
                      let recent = orderedPosts.first(where: { $0 < idValue && (idValue >> 22) - ($0 >> 22) <= 180_000 }) {
                post = String(recent)
                relation = "nearby"
            } else { continue }
            if message["content"] == nil || message["content"] == .string("") { unreadable = true; continue }
            guard let quote = HighlighterQuote(message: message, id: id, settings: quoteSettings, time: 0) else { continue }
            var name = quote.author
            var username: String?
            var userID: String?
            var avatarHash: String?
            if settings.replyCredit == true {
                if case let .object(member)? = message["member"], case let .string(nick)? = member["nick"] {
                    let cleaned = HighlighterQuote.clean(nick, limit: 24)
                    if !cleaned.isEmpty { name = cleaned }
                }
                if case let .string(value)? = user["username"] { username = value }
                if case let .string(value)? = user["id"] { userID = value }
                if case let .string(avatar)? = user["avatar"] { avatarHash = avatar }
            }
            found.append(.init(id: id, postID: post, text: quote.text, author: name, reactions: quote.reactions,
                               relation: relation, username: username, userID: userID, avatarHash: avatarHash))
        }
        found.sort { (UInt64($0.id) ?? 0) > (UInt64($1.id) ?? 0) }
        let replies = Array(found.prefix(40))
        let oldest = messages.compactMap { message -> UInt64? in
            guard case let .string(id)? = message["id"] else { return nil }
            return UInt64(id)
        }.min()
        let floor = found.count > 40 ? replies.last?.id : messages.count >= 100 ? oldest.map(String.init) : nil
        return .init(guildID: settings.guildID, channelID: settings.channelID, postIDs: postIDs, oldestSeenID: floor,
                     unreadableReplies: unreadable, replies: replies)
    }
}

/// Matches Highlighter's MontageComment. Time is in the original recording,
/// before trimming or speed changes. Never export individual reactor identities.
struct HighlighterQuote: Encodable, Equatable {
    static let command = "Export to Highlighter"
    static let modalPrefix = "highlighter:"

    struct Reaction: Encodable, Equatable {
        let symbol: String
        let count: Int
    }

    let time: Double
    let text: String
    let author: String?
    let reactions: [Reaction]

    fileprivate static func clean(_ raw: String, limit: Int) -> String {
        let plain = raw.replacingOccurrences(
            of: #"(?i)<(?:[@#/]|a?:)[^>]+>|@(?:everyone|here)\b|<?(?:https?://|www\.|discord\.gg/)\S+"#,
            with: " ", options: .regularExpression
        ).replacingOccurrences(of: "`", with: "ˋ")
        let joined = plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var result = ""
        for character in joined {
            guard result.count < limit, result.utf16.count + String(character).utf16.count <= 180 else { break }
            result.append(character)
        }
        return result
    }

    init?(message: [String: DiscordJSON], id: String, settings: HighlighterSettings, time: Double) {
        guard time.isFinite, time >= 0, UInt64(id) != nil,
              message["id"] == .string(id), message["channel_id"] == .string(settings.channelID),
              case let .object(user)? = message["author"], user["bot"] != .bool(true),
              message["webhook_id"] == nil, case let .string(raw)? = message["content"] else { return nil }
        let quote = Self.clean(raw, limit: 66)
        guard !quote.isEmpty else { return nil }
        self.time = time
        text = quote
        var displayName: String?
        if settings.credit {
            if case let .string(name)? = user["global_name"] {
                displayName = Self.clean(name, limit: 24)
            } else if case let .string(name)? = user["username"] {
                displayName = Self.clean(name, limit: 24)
            }
        }
        author = displayName?.isEmpty == false ? displayName : nil
        var totals: [Reaction] = []
        if case let .array(values)? = message["reactions"] {
            for case let .object(value) in values {
                guard case let .int(count)? = value["count"], (1...9_999).contains(count),
                      case let .object(emoji)? = value["emoji"], case let .string(name)? = emoji["name"],
                      emoji["id"] == nil || emoji["id"] == .null,
                      (1...3).contains(name.count), name.utf16.count <= 40 else { continue }
                totals.append(Reaction(symbol: name, count: count))
            }
        }
        totals.sort { $0.count == $1.count ? $0.symbol < $1.symbol : $0.count > $1.count }
        reactions = Array(totals.prefix(3))
    }

    // Only an ID and a digest cross the review step. Re-read the selected
    // message on submission so edits invalidate approval and reactions refresh.
    func modalID(for id: String) -> String {
        let digest = SHA256.hash(data: Data("\(author ?? "")\n\(text)".utf8))
        return Self.modalPrefix + id + ":" + Data(digest).base64EncodedString()
    }

    static func review(_ event: GatewayInteractionCreateEvent, settings: HighlighterSettings) -> [String: Any]? {
        guard settings.allowsQuote(in: event), case let .string(id)? = event.data["target_id"],
              case let .object(resolved)? = event.data["resolved"],
              case let .object(messages)? = resolved["messages"],
              case let .object(message)? = messages[id],
              let quote = Self(message: message, id: id, settings: settings, time: 0) else { return nil }
        let preview = [quote.author, quote.text].compactMap { $0 }.joined(separator: " — ")
        let components: [[String: Any]] = [
            ["type": 10, "content": "Review this quote for the reel\n```\n\(preview)\n```"],
            ["type": 18, "label": "Time in the original recording (seconds)",
             "description": "Submit to get private JSON with the latest reaction counts.",
             "component": ["type": 4, "style": 1, "custom_id": "seconds", "placeholder": "42.5",
                           "required": true, "max_length": 12] as [String: Any]]
        ]
        return ["type": 9, "data": ["custom_id": quote.modalID(for: id), "title": command, "components": components]]
    }

    static func submission(_ data: [String: DiscordJSON]) -> (id: String, modal: String, time: Double)? {
        guard case let .string(modal)? = data["custom_id"], modal.hasPrefix(modalPrefix),
              let id = modal.dropFirst(modalPrefix.count).split(separator: ":").first,
              UInt64(id) != nil, case let .array(rows)? = data["components"] else { return nil }
        for case let .object(row) in rows {
            guard case let .object(input)? = row["component"], input["custom_id"] == .string("seconds"),
                  case let .string(raw)? = input["value"], let time = Double(raw.trimmingCharacters(in: .whitespaces)),
                  time.isFinite, time >= 0 else { continue }
            return (String(id), modal, time)
        }
        return nil
    }

    func exportContent(guild: String, channel: String, id: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = String(decoding: try encoder.encode(self), as: UTF8.self)
            .replacingOccurrences(of: "`", with: #"\u0060"#)
        return "Copy this into the clip’s `comments` array. [Source message](https://discord.com/channels/\(guild)/\(channel)/\(id))\n```json\n\(json)\n```"
    }
}

extension AppModel {
    func handleHighlighterControl(_ event: GatewayInteractionCreateEvent) async {
        let config = highlighter.settings
        func respond(_ response: [String: Any]) async throws {
            let data = try JSONSerialization.data(withJSONObject: response)
            try await service.respondToInteraction(interactionID: event.interactionID,
                                                   interactionToken: event.interactionToken, payloadData: data)
        }
        do {
            guard shouldProcessPrimaryGatewayActions, settings.commandsEnabled, settings.slashCommandsEnabled,
                  config.allowsControl(in: event), hasAdministratorPermission(raw: event.rawMap) else {
                try await respond(["type": 4, "data": ["flags": 64,
                    "content": "Only administrators can control Highlighter from its paired channel."]])
                return
            }
            guard let key = HighlighterReplyBridge.key(for: config) else {
                try await respond(["type": 4, "data": ["flags": 64,
                    "content": "Pair Highlighter in SwiftBot’s Integrations settings first."]])
                return
            }
            guard case let .array(options)? = event.data["options"],
                  case let .object(option)? = options.first,
                  case let .string(name)? = option["name"],
                  let action = HighlighterReplyBridge.Action(rawValue: name), let appID = botUserId else { return }
            try await respond(["type": 5, "data": ["flags": 64]])
            guard shouldProcessPrimaryGatewayActions, config == highlighter.settings else { return }
            let content: String
            do { content = try await HighlighterReplyBridge.control(action, settings: config, key: key).message }
            catch { content = "Highlighter couldn’t complete the request. Check the paired server and its Activity page." }
            guard shouldProcessPrimaryGatewayActions else { return }
            let payload: [String: Any] = ["content": content, "allowed_mentions": ["parse": [String]()]]
            try await service.editOriginalInteractionResponse(applicationID: appID, interactionToken: event.interactionToken,
                                                              payloadData: JSONSerialization.data(withJSONObject: payload))
        } catch {
            logs.append("Highlighter couldn’t complete the private Discord command response.")
        }
    }

    func handleHighlighterQuote(_ event: GatewayInteractionCreateEvent) async {
        let config = highlighter.settings
        func allowed() -> Bool {
            shouldProcessPrimaryGatewayActions && settings.commandsEnabled && settings.slashCommandsEnabled
                && config == highlighter.settings && config.allowsQuote(in: event)
                && hasAdministratorPermission(raw: event.rawMap)
        }
        func respond(_ payload: [String: Any]) async throws {
            let data = try JSONSerialization.data(withJSONObject: payload)
            try await service.respondToInteraction(interactionID: event.interactionID,
                                                   interactionToken: event.interactionToken, payloadData: data)
        }
        func reject(_ reason: String) async throws {
            try await respond(["type": 4, "data": ["flags": 64, "content": reason]])
        }
        do {
            guard allowed() else {
                try await reject("Only administrators can export quotes in the configured Highlighter channel.")
                return
            }
            if event.interactionType == 2 {
                guard let modal = HighlighterQuote.review(event, settings: config) else {
                    try await reject("Choose a member’s text message with something left after removing links and mentions.")
                    return
                }
                try await respond(modal)
                return
            }
            guard let submitted = HighlighterQuote.submission(event.data), let appID = botUserId else {
                try await reject("Enter a time in seconds, such as 42.5. Select the message to try again.")
                return
            }
            try await respond(["type": 5, "data": ["flags": 64]])
            let message = await fetchMessage(channelId: config.channelID, messageId: submitted.id)
            var content = "The message changed or is unavailable. Check Read Message History and select it again."
            if allowed(), let message,
               let quote = HighlighterQuote(message: message, id: submitted.id, settings: config, time: submitted.time),
               quote.modalID(for: submitted.id) == submitted.modal {
                content = try quote.exportContent(guild: config.guildID, channel: config.channelID, id: submitted.id)
            }
            guard shouldProcessPrimaryGatewayActions else { return }
            let payload: [String: Any] = ["content": content, "allowed_mentions": ["parse": [String]()]]
            try await service.editOriginalInteractionResponse(applicationID: appID, interactionToken: event.interactionToken,
                                                              payloadData: JSONSerialization.data(withJSONObject: payload))
        } catch {
            logs.append("Highlighter couldn’t complete the private Discord response.")
        }
    }
}
