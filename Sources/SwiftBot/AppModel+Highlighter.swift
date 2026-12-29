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

    // Highlighter’s trusted-network listener accepts private IPv4 addresses.
    // Keep all paths and credentials out.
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

    var controlConfigured: Bool { configured && syncReplies == true }

    func command(for guild: String, commandsEnabled: Bool, controlEnabled: Bool = true) -> [[String: Any]] {
        guard configured, commandsEnabled, guild == guildID else { return [] }
        var definitions: [[String: Any]] = []
        if quotes { definitions.append(["type": 3, "name": HighlighterQuote.command, "default_member_permissions": "8"]) }
        if controlConfigured && controlEnabled { definitions.append(HighlighterReplyBridge.slashCommandDefinition) }
        return definitions
    }

    func allowsControl(in event: GatewayInteractionCreateEvent) -> Bool {
        controlConfigured && event.rawMap["guild_id"] == .string(guildID)
    }

    func allowsQuote(in event: GatewayInteractionCreateEvent) -> Bool {
        configured && quotes && event.rawMap["guild_id"] == .string(guildID)
            && event.rawMap["channel_id"] == .string(channelID)
    }
}

/// Keep addresses, server response bodies and pairing credentials out of diagnostics.
enum HighlighterIssue: Error, Equatable {
    case http(Int), timeout, unreachable, invalidResponse, delivery

    init(_ error: Error) {
        if let issue = error as? Self {
            self = issue
        } else if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut: self = .timeout
            case .badServerResponse, .cannotParseResponse: self = .invalidResponse
            default: self = .unreachable
            }
        } else {
            self = .invalidResponse
        }
    }

    func message(replies: Bool = false) -> String {
        let service = replies ? "Highlighter reply sync" : "Highlighter reel check"
        switch self {
        case .http(401) where replies:
            return "Highlighter rejected the pairing key. Pair this Discord channel again in Highlighter settings."
        case .http(403):
            return "\(service) was refused (HTTP 403). Check Highlighter’s network access."
        case .http(let code):
            return "\(service) failed (HTTP \(code)). Check Highlighter’s Activity page."
        case .timeout:
            return "\(service) timed out. Check whether Highlighter is busy or the network is slow."
        case .unreachable:
            return "\(service) couldn’t reach the server. Check the address and network connection."
        case .invalidResponse:
            return "\(service) received an unexpected response. Check the address and Highlighter version."
        case .delivery:
            return "Discord delivery failed. Check Send Messages and Embed Links. SwiftBot will retry."
        }
    }
}

/// Retry a transient read once before changing connection state. Never replay
/// a reply upload, control command or Discord post.
private func highlighterRead(_ request: URLRequest, using session: URLSession) async throws -> Data {
    for attempt in 0...1 {
        try Task.checkCancellation()
        do {
            let (data, response) = try await session.data(for: request)
            guard let code = (response as? HTTPURLResponse)?.statusCode else { throw HighlighterIssue.invalidResponse }
            if code == 200 { return data }
            guard attempt == 0, [408, 500, 502, 503, 504].contains(code) else {
                throw HighlighterIssue.http(code)
            }
        } catch let error as URLError where attempt == 0 && [
            .timedOut, .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet,
            .dnsLookupFailed, .cannotFindHost
        ].contains(error.code) {
            // Give a waking Mac or interrupted connection a moment to recover.
        }
        try await Task.sleep(for: .seconds(1))
    }
    throw URLError(.badServerResponse)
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

    fileprivate static let session = OutboundURLValidator.makeNoRedirectSession(timeoutInterval: 8)

    static func fetch(from settings: HighlighterSettings, using session: URLSession = session) async throws -> [Self] {
        guard let url = settings.jobsURL else { throw URLError(.badURL) }
        let data = try await highlighterRead(URLRequest(url: url), using: session)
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
    func configureHighlighter(_ settings: HighlighterSettings, replyKey: String = "", defaults: UserDefaults = .standard) -> Bool {
        if !replyKey.isEmpty {
            guard HighlighterReplyBridge.save(replyKey, for: settings) else {
                highlighterReplyIssue = "Paste a valid pairing key from Highlighter. SwiftBot saves it in the Keychain."
                return false
            }
        } else if settings.syncReplies == true && HighlighterReplyBridge.key(for: settings) == nil {
            highlighterReplyIssue = "Pair this Highlighter address and channel before enabling reply sync."
            return false
        }
        let previous = highlighter.settings
        let pairingChanged = previous.guildID != settings.guildID || previous.channelID != settings.channelID ||
            previous.replyURL != settings.replyURL || !replyKey.isEmpty
        if pairingChanged {
            highlighterLastReplySync = nil
        }
        highlighter.configure(settings)
        highlighter.save(to: defaults)
        // Changing quote credit or reply options doesn't invalidate an answered check.
        if pairingChanged || previous.jobsURL != settings.jobsURL || previous.notify != settings.notify ||
            (previous.syncReplies == true) != (settings.syncReplies == true) || !settings.active {
            highlighterLastContact = nil
            highlighterNextCheck = .distantPast
            highlighterIssue = nil
            highlighterReplyIssue = nil
        }
        if previous != settings || pairingChanged { configureHighlighterMonitoring() }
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

    /// Start with Discord readiness, independent of long recording scans. Wait for any
    /// in-flight delivery to settle before the next monitor reads the delivery cursor.
    func configureHighlighterMonitoring() {
        let previous = highlighterMonitorTask
        previous?.cancel()
        highlighterMonitorTask = nil
        guard mediaMonitorTask != nil, status == .running, highlighter.settings.active else { return }
        highlighterMonitorTask = Task { [weak self] in
            await previous?.value
            while !Task.isCancelled, let interval = await self?.checkHighlighterReels() {
                try? await Task.sleep(for: interval)
            }
        }
    }

    @discardableResult
    func checkHighlighterReels() async -> Duration {
        let config = highlighter.settings
        if config.notify || config.syncReplies == true {
            // Discord can reach Running before the first guild snapshot arrives.
            guard availableTextChannelsByServer[config.guildID] != nil else { return .seconds(5) }
            async let replies: Void = checkHighlighterReplies()
            await checkHighlighterAnnouncements()
            await replies
        } else {
            await confirmHighlighterDaily()
        }
        return .seconds(60)
    }

    var highlighterStatus: IntegrationConnectionStatus {
        let config = highlighter.settings
        guard config.configured else { return .notConfigured }
        guard config.active else { return .disabled }
        guard status == .running, shouldProcessPrimaryGatewayActions else { return .notConnected }
        guard availableTextChannelsByServer[config.guildID]?.contains(where: { $0.id == config.channelID }) == true,
              !(config.quotes || config.syncReplies == true) || (settings.commandsEnabled && settings.slashCommandsEnabled)
        else { return .setupRequired }
        if let highlighterIssue { return highlighterIssue == .delivery ? .setupRequired : .connectionFailed }
        // Highlighter can answer while Discord permissions still stop reply sync.
        if config.syncReplies == true, highlighterReplyIssue != nil { return highlighterLastContact == nil ? .connectionFailed : .setupRequired }
        return highlighterLastContact == nil ? .enabled : .connected
    }

    /// A draft check is read-only. Only the saved reel endpoint can confirm the
    /// running integration, and a jobs response can't clear a Discord delivery issue.
    func probeHighlighterJobs(_ draft: HighlighterSettings, using session: URLSession = HighlighterJob.session) async throws -> Int {
        let saved = highlighter.settings
        let jobs = try await HighlighterJob.fetch(from: draft, using: session)
        if !Task.isCancelled, status == .running, shouldProcessPrimaryGatewayActions,
           saved == highlighter.settings, saved.active, saved.jobsURL == draft.jobsURL,
           saved.notify || saved.syncReplies != true {
            let now = Date()
            highlighterLastContact = now
            if highlighterIssue != .delivery { highlighterIssue = nil }
            if !saved.notify { highlighterNextCheck = now.addingTimeInterval(86_400) }
        }
        return jobs.filter(\.exported).count
    }

    /// Announcements and reply sync contact Highlighter about once a minute.
    /// Quote export never does, so confirm the connection once a day, or an hour
    /// after a failed check. Quotes still work without Highlighter, so a failed
    /// check is not an issue.
    func confirmHighlighterDaily(now: Date = Date(), using session: URLSession = HighlighterJob.session) async {
        let snapshot = highlighter.settings
        guard status == .running, shouldProcessPrimaryGatewayActions, snapshot.configured,
              snapshot.quotes, !snapshot.notify, snapshot.syncReplies != true,
              now >= highlighterNextCheck else { return }
        let answered = (try? await HighlighterJob.fetch(from: snapshot, using: session)) != nil
        guard !Task.isCancelled, snapshot == highlighter.settings, status == .running, shouldProcessPrimaryGatewayActions else { return }
        highlighterNextCheck = now.addingTimeInterval(answered ? 86_400 : 3_600)
        if answered || highlighterLastContact != nil { highlighterLastContact = answered ? now : nil }
    }

    func checkHighlighterAnnouncements(using session: URLSession = HighlighterJob.session) async {
        let snapshot = highlighter.settings
        func canPost() -> Bool {
            !Task.isCancelled && status == .running && shouldProcessPrimaryGatewayActions
                && snapshot == highlighter.settings && snapshot.notify && snapshot.configured
                && availableTextChannelsByServer[snapshot.guildID]?.contains { $0.id == snapshot.channelID } == true
        }
        guard canPost() else { return }
        do {
            let jobs = try await HighlighterJob.fetch(from: snapshot, using: session)
            guard canPost() else { return }
            highlighterLastContact = Date()
            for job in highlighter.pending(jobs).prefix(5) {
                guard canPost() else { return }
                let posted = await sendPayload(channelId: snapshot.channelID, payload: job.notification, action: "highlighterReel")
                guard snapshot == highlighter.settings else { return }
                guard posted else {
                    highlighterIssue = .delivery
                    return
                }
                highlighter.sent(job)
                highlighter.save()
            }
            highlighterIssue = nil
        } catch {
            if canPost() { highlighterIssue = HighlighterIssue(error) }
        }
    }

    func checkHighlighterReplies(using session: URLSession = HighlighterReplyBridge.session) async {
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
            let postIDs = try await HighlighterReplyBridge.targets(settings: snapshot, key: key, using: session)
            guard eligible(), HighlighterReplyBridge.key(for: snapshot) == key else { return }
            highlighterLastContact = Date()
            var messages: [[String: DiscordJSON]] = []
            if !postIDs.isEmpty {
                do {
                    messages = try await messageRESTClient.fetchRecentMessages(channelId: snapshot.channelID, limit: 100, token: settings.token)
                } catch {
                    guard eligible(), HighlighterReplyBridge.key(for: snapshot) == key else { return }
                    highlighterReplyIssue = "SwiftBot couldn’t read recent Discord messages. Check channel permissions. SwiftBot will retry."
                    return
                }
                guard eligible(), HighlighterReplyBridge.key(for: snapshot) == key else { return }
                guard !messages.isEmpty else {
                    highlighterReplyIssue = "SwiftBot couldn’t read this channel. Check View Channel and Read Message History."
                    return
                }
            }
            let scan = HighlighterReplyBridge.scan(messages, postIDs: postIDs, settings: snapshot)
            try await HighlighterReplyBridge.send(scan, settings: snapshot, key: key, using: session)
            if eligible(), HighlighterReplyBridge.key(for: snapshot) == key {
                highlighterLastReplySync = Date()
                highlighterReplyIssue = scan.unreadableReplies
                    ? "Some replies had no readable text. Check SwiftBot’s Message Content intent."
                    : nil
            }
        } catch {
            if eligible(), HighlighterReplyBridge.key(for: snapshot) == key {
                // The reel check reports its own contact.
                if !snapshot.notify { highlighterLastContact = nil }
                highlighterReplyIssue = HighlighterIssue(error).message(replies: true)
            }
        }
    }
}

enum HighlighterReplyBridge {
    private static let account = "highlighter-reply-key"
    fileprivate static let session = OutboundURLValidator.makeNoRedirectSession(timeoutInterval: 8)
    private static let controlSession = OutboundURLValidator.makeNoRedirectSession(timeoutInterval: 30)
    static let commandName = "highlighter"

    // Shared by the WebUI catalogue and the paired guild's Discord registration.
    static var slashCommandDefinition: [String: Any] {
        ["type": 1, "name": commandName, "default_member_permissions": "8",
         "description": "Check or control Highlighter",
         "options": Action.slashActions.map { action in
             ["type": 1, "name": action.rawValue, "description": action.description, "options": action.options] as [String: Any]
         }]
    }

    enum Action: String, CaseIterable {
        case menu, status, scan, targets, recordings, coach, sample, reel, job, post, delivery, estimate, approve, decline, catalog, shareReview, compare, coachingVideo

        static var slashActions: [Self] { allCases.filter { ![.approve, .decline, .catalog, .shareReview, .compare, .coachingVideo].contains($0) } }
        var description: String {
            switch self {
            case .menu: "Open the Highlighter action menu"
            case .status: "Show the server and job queue status"
            case .scan: "Scan Highlighter’s watched folders"
            case .targets: "List the parent and connected task servers"
            case .recordings: "Find analyzed recordings for coaching"
            case .coach: "Choose Apple or Codex coaching and a narrated video or report"
            case .sample: "Render an on-device review of a short clip"
            case .reel: "Build a reel from a date range or completed session"
            case .job: "Inspect a coaching or reel job"
            case .post: "Choose a finished highlight, reel or coaching review to post"
            case .delivery: "Inspect a Discord delivery"
            case .estimate: "Estimate external coaching usage without contacting the model"
            case .approve: "Approve the selected external coaching estimate"
            case .decline: "Decline the selected estimate"
            case .catalog: "List available work"
            case .shareReview: "Confirm posting a coaching review"
            case .compare: "Estimate a visual clip comparison"
            case .coachingVideo: "Render a narrated coaching video"
            }
        }
        var options: [[String: Any]] {
            func option(_ name: String, _ description: String, required: Bool = false) -> [String: Any] {
                ["type": 3, "name": name, "description": description, "required": required]
            }
            let server = option("server", "Parent or name of a paired child server")
            let dates = [option("day", "First recording date YYYY-MM-DD"), option("through", "Last recording date YYYY-MM-DD"), option("timezone", "IANA time zone, for example Pacific/Auckland")]
            switch self {
            case .menu, .targets: return []
            case .status, .scan: return [server]
            case .recordings: return dates + [server]
            case .coach:
                var engine = option("engine", "Coaching analysis engine")
                engine["choices"] = [["name": "Apple on-device", "value": "apple"], ["name": "Codex", "value": "codex"]]
                var output = option("output", "Coaching deliverable")
                output["choices"] = [["name": "Review and narrated video", "value": "video"], ["name": "Review only", "value": "review"]]
                return dates + [engine, output, option("model", "Optional Codex model ID"), server]
            case .sample: return [option("start", "Start time in seconds", required: true), option("end", "End time in seconds", required: true), server]
            case .reel:
                var cadence = option("cadence", "Choose a reel period")
                cadence["choices"] = HighlighterReplyBridge.periods.map { ["name": $0.label, "value": $0.value] }
                return dates + [cadence, server]
            case .job, .post: return dates + [server]
            case .delivery: return dates
            case .estimate: return dates + [option("model", "Optional Codex model ID"), ["type": 5, "name": "visual", "description": "Include three stills from a completed clip review", "required": false], server]
            case .approve, .decline, .catalog, .shareReview, .compare, .coachingVideo: return []
            }
        }
    }

    struct Selection: Encodable {
        struct Range: Encodable { let start: Double; let end: Double }
        var targetID: UUID?
        var recordingIDs: [UUID]?
        var day: String?
        var throughDay: String?
        var timeZone: String?
        var cadence: String?
        var jobID: UUID?
        var deliveryID: String?
        var confirm: Bool?
        var reviewIDs: [UUID]?
        var quoteID: UUID?
        var model: String?
        var range: Range?
        var visual: Bool?
        var catalog: String?
        var page: Int?
        var engine: String?
        var renderVideo: Bool?
    }

    struct TaskReply: Decodable {
        struct Target: Decodable { let id: UUID?; let name: String }
        struct Recording: Decodable {
            let id: UUID; let title: String; let player: String; let recordedAt: Date?
        }
        struct Job: Decodable {
            let id: UUID; let type: String; let state: String; let progress: Double; let error: String?
            let title: String?; let player: String?; let recordedAt: Date?; let publishable: Bool?; let visualReview: Bool?
            let recordingID: UUID?; let localReviewID: UUID?; let canRenderVideo: Bool?
            var kind: String {
                switch type {
                case "coachingReview": "Coaching review"
                case "coachingExternal": "Codex coaching"
                case "coachingVideo": "Coaching video"
                case "dailyMontage": "Reel"
                case "highlightReel": "Highlight"
                default: "Task"
                }
            }
            var name: String { title.flatMap { $0.isEmpty ? nil : $0 } ?? kind }
            var isReview: Bool { type == "coachingReview" || type == "coachingExternal" }
        }
        struct Estimate: Decodable { let quoteID: UUID; let estimatedInputTokens: Int; let estimatedOutputTokens: Int; let cliAvailable: Bool; let visualFrameCount: Int?; let recordingID: UUID?; let notesIncluded: Int?; let renderVideo: Bool? }
        let message: String?
        let reason: String?
        let targets: [Target]?
        let recordings: [Recording]?
        let jobs: [Job]?
        let reviewSummary: String?
        let deliveryID: String?
        let deliveryState: String?
        let estimate: Estimate?
        let nextPage: Int?
        let reviewPost: ReviewPost?
        struct ReviewPost: Decodable {
            let title: String
            let body: String
        }
    }

    static func controlRequest(_ action: Action, settings: HighlighterSettings, key: String, selection: Selection? = nil) throws -> URLRequest {
        struct Body: Encodable { let action: String; let guildID: String; let channelID: String; let selection: Selection? }
        guard settings.configured, validKey(key), let base = settings.replyURL else { throw URLError(.badURL) }
        var request = URLRequest(url: base.deletingLastPathComponent().appendingPathComponent("control"))
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Body(action: action.rawValue, guildID: settings.guildID, channelID: settings.channelID, selection: selection))
        return request
    }

    static func task(_ action: Action, settings: HighlighterSettings, key: String, selection: Selection? = nil, using session: URLSession? = nil) async throws -> (accepted: Bool, reply: TaskReply?, message: String) {
        let (data, response) = try await (session ?? controlSession).data(for: controlRequest(action, settings: settings, key: key, selection: selection))
        guard let http = response as? HTTPURLResponse, data.count <= 64 * 1024 else { throw URLError(.badServerResponse) }
        if http.statusCode == 401 { return (false, nil, "Highlighter rejected the pairing. Replace the key in SwiftBot’s Highlighter integration.") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let reply = try decoder.decode(TaskReply.self, from: data)
        if http.statusCode == 200, let message = reply.message { return (true, reply, String(message.prefix(500))) }
        if let reason = reply.reason { return (false, nil, String(reason.prefix(500))) }
        if http.statusCode == 404 { return (false, nil, "Update Highlighter to a version that supports this Discord command.") }
        throw URLError(.badServerResponse)
    }

    static func control(_ action: Action, settings: HighlighterSettings, key: String) async throws -> (accepted: Bool, message: String) {
        let result = try await task(action, settings: settings, key: key)
        return (result.accepted, result.message)
    }

    static let taskPrefix = "hl-task:"
    static func taskButton(_ action: Action, target: UUID?, id: UUID, label: String, style: Int = 2) -> [String: Any] {
        ["type": 2, "style": style, "label": label, "custom_id": "\(taskPrefix)\(action.rawValue):\(target?.uuidString ?? "local"):\(id.uuidString)"]
    }
    static func parseTaskButton(_ value: String) -> (Action, Selection)? {
        let parts = value.split(separator: ":")
        guard parts.count == 4, parts[0] == "hl-task", let action = Action(rawValue: String(parts[1])),
              [.job, .post, .shareReview, .estimate, .compare, .approve, .decline, .delivery, .coachingVideo].contains(action),
              let id = UUID(uuidString: String(parts[3])) else { return nil }
        let target = parts[2] == "local" ? nil : UUID(uuidString: String(parts[2]))
        guard target != nil || parts[2] == "local" else { return nil }
        var selection = Selection(targetID: target)
        if action == .approve || action == .decline { selection.quoteID = id }
        else if action == .estimate || action == .compare {
            selection.reviewIDs = [id]
            selection.visual = action == .compare
        } else { selection.jobID = id }
        if action == .post || action == .approve || action == .shareReview || action == .coachingVideo { selection.confirm = true }
        return (action == .compare ? .estimate : action, selection)
    }

    static func payload(message: String, reply: TaskReply?, target: UUID?, selection: Selection, channelID: String? = nil, webURL: URL? = nil) -> [String: Any] {
        var lines = [message]
        // Highlighter 1.0.27 and earlier ignore the engine and queue an Apple review.
        if selection.engine == "codex", reply?.estimate == nil, reply?.jobs?.isEmpty == false {
            lines.append("This Highlighter version doesn’t support Codex coaching, so it started an Apple review. Update Highlighter to use Codex or narrated video.")
        }
        var rows: [[String: Any]] = []
        for item in reply?.targets ?? [] { lines.append("• \(item.name)") }
        for recording in reply?.recordings?.prefix(12) ?? [] { lines.append("• \(recording.title.prefix(100)) · \(recording.player)") }
        for (index, job) in (reply?.jobs?.prefix(5) ?? []).enumerated() {
            let percent = Int(max(0, min(1, job.progress)) * 100)
            lines.append("**\(job.name.prefix(100))** · \(job.kind) · \(job.state.capitalized)\(job.state == "queued" || job.state == "running" ? " \(percent)%" : "")")
            if let error = job.error { lines.append(String(error.prefix(180))) }
            var buttons: [[String: Any]] = []
            if job.state == "queued" || job.state == "running" {
                buttons.append(taskButton(.job, target: target, id: job.id, label: "Refresh \(job.kind.lowercased()) \(index + 1)"))
            }
            if job.state == "completed" {
                let canPost = job.publishable ?? (target == nil && ["dailyMontage", "highlightReel"].contains(job.type))
                if canPost {
                    buttons.append(taskButton(job.isReview ? .shareReview : .post, target: target, id: job.id,
                                              label: job.isReview ? "Confirm post report" : job.type == "coachingVideo" ? "Confirm post video" : "Confirm post reel", style: 3))
                }
                if job.canRenderVideo == true, !(reply?.jobs ?? []).contains(where: { $0.type == "coachingVideo" && ($0.state == "queued" || $0.state == "running" || $0.state == "completed") }) {
                    buttons.append(taskButton(.coachingVideo, target: target, id: job.id, label: "Build narrated video", style: 1))
                }
                if job.type == "coachingReview" {
                    buttons.append(taskButton(job.visualReview == true ? .compare : .estimate, target: target, id: job.id,
                                              label: job.visualReview == true ? "Compare with Codex" : "Estimate Codex review"))
                }
                if target == nil, let webURL, let url = previewURL(for: job, base: webURL) {
                    buttons.append(["type": 2, "style": 5, "label": "Open in Highlighter", "url": url.absoluteString])
                }
            }
            if !buttons.isEmpty { rows.append(["type": 1, "components": buttons]) }
        }
        if reply?.reviewPost == nil, let summary = reply?.reviewSummary { lines.append(summary) }
        if (reply?.jobs ?? []).contains(where: { $0.state == "completed" && $0.publishable == true }), let channelID {
            lines.append("Confirm to share in <#\(channelID)>.")
        }
        if let estimate = reply?.estimate {
            lines.append("Approx. \(estimate.estimatedInputTokens) input + \(estimate.estimatedOutputTokens) output tokens. Subscription percentage unavailable.")
            if let count = estimate.visualFrameCount {
                lines.append("Approval sends \(count) gameplay stills and their HUD evidence.")
            } else if estimate.recordingID != nil {
                lines.append("Approval sends saved HUD text and coaching context" + ((estimate.notesIncluded ?? 0) > 0 ? ", including \(estimate.notesIncluded ?? 0) saved match notes." : "."))
                if estimate.renderVideo == true { lines.append("The narrated video renders locally after the review.") }
            } else { lines.append("Approval sends text evidence.") }
            var buttons: [[String: Any]] = []
            if estimate.cliAvailable { buttons.append(taskButton(.approve, target: target, id: estimate.quoteID, label: "Approve usage", style: 3)) }
            else { lines.append("Codex CLI is unavailable on the selected Mac.") }
            buttons.append(taskButton(.decline, target: target, id: estimate.quoteID, label: "Decline", style: 4))
            rows.append(["type": 1, "components": buttons])
        }
        if reply?.deliveryState == "queued" || reply?.deliveryState == "sending", let job = selection.jobID {
            rows.append(["type": 1, "components": [taskButton(.delivery, target: nil, id: job, label: "Check delivery")]])
        }
        return ["content": String(lines.joined(separator: "\n").prefix(1950)), "allowed_mentions": ["parse": [String]()],
                "components": Array(rows.prefix(5)), "embeds": reply?.reviewPost.map { [reviewEmbed($0)] } ?? []]
    }

    static func previewURL(for job: TaskReply.Job, base: URL) -> URL? {
        guard base.scheme == "https", var url = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        url.path = "/"
        switch job.type {
        case "dailyMontage": url.fragment = "daily-reels?reel=\(job.id.uuidString)"
        case "highlightReel":
            guard let recording = job.recordingID else { return nil }
            url.fragment = "highlights?recording=\(recording.uuidString)"
        case "coachingReview", "coachingExternal", "coachingVideo": url.fragment = "coach?review=\((job.localReviewID ?? job.id).uuidString)"
        default: return nil
        }
        return url.url
    }

    static func reviewEmbed(_ review: TaskReply.ReviewPost) -> [String: Any] {
        ["title": String(review.title.prefix(256)), "description": String(review.body.prefix(3_800)),
         "color": 0xe7242d, "footer": ["text": "Highlighter · Coaching"]]
    }

    static func reviewMessage(_ review: TaskReply.ReviewPost, id: UUID) -> [String: Any] {
        ["embeds": [reviewEmbed(review)], "allowed_mentions": ["parse": [String]()],
         "nonce": String(id.uuidString.replacingOccurrences(of: "-", with: "").prefix(24)), "enforce_nonce": true]
    }

    struct MenuOption {
        let label: String
        let value: String
        let detail: String
        init(_ label: String, _ value: String, _ detail: String = "") {
            self.label = label; self.value = value; self.detail = detail
        }
        var dictionary: [String: Any] {
            var result: [String: Any] = ["label": String(label.prefix(100)), "value": value]
            if !detail.isEmpty { result["description"] = String(detail.prefix(100)) }
            return result
        }
    }

    static let periods = [MenuOption("Daily session", "daily", "Latest completed session"),
                          MenuOption("Weekly highlights", "weekly"), MenuOption("Monthly highlights", "monthly"),
                          MenuOption("Ranked season", "rankedSeason")]
    static let operations = [MenuOption("Browse recordings", "recordings", "Choose a recording to review or share"),
                             MenuOption("Coaching review", "coach", "Choose Apple or Codex, report or video"),
                             MenuOption("Build a reel", "reel", "Choose a highlight period"),
                             MenuOption("Post to Discord", "post", "Choose a finished highlight, reel or review"),
                             MenuOption("Activity", "job", "See progress or open a completed review"),
                             MenuOption("Estimate external coaching", "estimate", "Review the usage estimate before approval"),
                             MenuOption("Check Discord delivery", "delivery"), MenuOption("Scan recordings", "scan"),
                             MenuOption("Server status", "status")]

    static let coachingModes = [
        MenuOption("Apple · Review + video", "apple-video", "Local visual review and narrated MP4"),
        MenuOption("Codex · Review + video", "codex-video", "Approved HUD-text analysis and local narrated MP4"),
        MenuOption("Apple · Review only", "apple-review", "Local visual coaching report"),
        MenuOption("Codex · Review only", "codex-review", "Approved HUD-text coaching report")
    ]

    /// Keep an engine or output already chosen in the slash command.
    static func coachingModes(for selection: Selection) -> [MenuOption] {
        coachingModes.filter { mode in
            (selection.engine.map { mode.value.hasPrefix($0 + "-") } ?? true)
                && (selection.renderVideo.map { mode.value.hasSuffix($0 ? "-video" : "-review") } ?? true)
        }
    }

    struct Picker {
        enum Stage: String { case operation, target, items, period, recordingAction, coachingMode }
        var action: Action
        var selection: Selection
        var stage: Stage
        var targetChosen = false
        let owner: String
        let settings: HighlighterSettings
        let expires: Date
        var allowedValues = Set<String>()
        var multiple = false
        var nextPage: Int?
    }

    static let menuPrefix = "hl-menu:"
    static func menuPayload(id: UUID, message: String, options: [MenuOption], multiple: Bool, page: Int = 0, nextPage: Int? = nil) -> [String: Any] {
        let visible = Array(options.prefix(20))
        var rows: [[String: Any]] = []
        if !visible.isEmpty {
            rows.append(["type": 1, "components": [[
                "type": 3, "custom_id": "\(menuPrefix)select:\(id.uuidString)",
                "placeholder": multiple ? "Select one or more" : "Choose an option",
                "min_values": 1, "max_values": multiple ? min(5, visible.count) : 1,
                "options": visible.map(\.dictionary)
            ]]])
        }
        var navigation: [[String: Any]] = []
        if page > 0 { navigation.append(["type": 2, "style": 2, "label": "Previous", "custom_id": "\(menuPrefix)previous:\(id.uuidString)"]) }
        if nextPage != nil { navigation.append(["type": 2, "style": 2, "label": "Next", "custom_id": "\(menuPrefix)next:\(id.uuidString)"]) }
        if !navigation.isEmpty { rows.append(["type": 1, "components": navigation]) }
        return ["content": String(message.prefix(1950)), "components": rows, "embeds": [], "allowed_mentions": ["parse": [String]()]]
    }

    static func recordingOption(_ recording: TaskReply.Recording) -> MenuOption {
        MenuOption(recording.title, recording.id.uuidString, detail(player: recording.player, date: recording.recordedAt))
    }

    static func jobOption(_ job: TaskReply.Job) -> MenuOption {
        MenuOption(job.name, job.id.uuidString, [job.kind, job.state.capitalized, detail(player: job.player, date: job.recordedAt)]
            .filter { !$0.isEmpty }.joined(separator: " · "))
    }

    private static func detail(player: String?, date: Date?) -> String {
        [player, date?.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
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
        let data = try await highlighterRead(request(settings: settings, key: key, method: "GET"), using: session)
        guard data.count <= 8_192 else { throw URLError(.badServerResponse) }
        let ids = try JSONDecoder().decode(Targets.self, from: data).postIDs
        guard ids.count <= 40, ids.allSatisfy({ UInt64($0) != nil }) else { throw URLError(.cannotParseResponse) }
        return ids
    }

    static func send(_ scan: Scan, settings: HighlighterSettings, key: String, using session: URLSession = session) async throws {
        var request = try request(settings: settings, key: key, method: "PUT")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(scan)
        let (_, response) = try await session.data(for: request)
        guard let code = (response as? HTTPURLResponse)?.statusCode else { throw HighlighterIssue.invalidResponse }
        guard code == 204 else { throw HighlighterIssue.http(code) }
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
            if message["content"] == nil || message["content"] == .string("") {
                // A visible attachment, sticker or poll can legitimately have no caption.
                let hasMedia = ["attachments", "sticker_items", "embeds", "components"].contains { field in
                    if case let .array(items) = message[field] { return !items.isEmpty }
                    return false
                }
                if case .object = message["poll"] { continue }
                if !hasMedia { unreadable = true }
                continue
            }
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
    private func highlighterCommandPayload(_ action: HighlighterReplyBridge.Action, selection: HighlighterReplyBridge.Selection,
                                           config: HighlighterSettings, key: String) async throws -> [String: Any] {
        guard shouldProcessPrimaryGatewayActions, config == highlighter.settings, HighlighterReplyBridge.key(for: config) == key else {
            throw URLError(.cancelled)
        }
        let requested: HighlighterReplyBridge.Action = action == .post && selection.confirm != true ? .job : action
        let result = try await HighlighterReplyBridge.task(requested, settings: config, key: key, selection: selection, using: highlighterControlSession)
        if requested == .shareReview, result.accepted, let review = result.reply?.reviewPost,
           let id = selection.jobID, selection.confirm == true {
            guard shouldProcessPrimaryGatewayActions, config == highlighter.settings,
                  HighlighterReplyBridge.key(for: config) == key else { throw URLError(.cancelled) }
            let sent = await sendPayload(channelId: config.channelID,
                                         payload: HighlighterReplyBridge.reviewMessage(review, id: id),
                                         action: "sendMessage(highlighter-coaching)")
            return ["content": sent ? "Coaching review posted in <#\(config.channelID)>." :
                        "Couldn’t post the coaching review. Check SwiftBot’s Send Messages and Embed Links permissions.",
                    "components": [], "embeds": [], "allowed_mentions": ["parse": [String]()]]
        }
        return HighlighterReplyBridge.payload(message: result.message, reply: result.reply, target: selection.targetID,
                                              selection: selection, channelID: config.channelID, webURL: config.replyURL)
    }

    private func saveHighlighterMenu(_ input: HighlighterReplyBridge.Picker, options: [HighlighterReplyBridge.MenuOption],
                                     message: String, multiple: Bool = false, next: Int? = nil) -> [String: Any] {
        let now = Date()
        highlighterPickers = highlighterPickers.filter { $0.value.expires > now }
        if highlighterPickers.count >= 128, let oldest = highlighterPickers.min(by: { $0.value.expires < $1.value.expires })?.key {
            highlighterPickers.removeValue(forKey: oldest)
        }
        let id = UUID()
        let visible = Array(options.prefix(20))
        var picker = input
        picker.allowedValues = Set(visible.map(\.value))
        picker.multiple = multiple
        picker.nextPage = next
        highlighterPickers[id] = picker
        return HighlighterReplyBridge.menuPayload(id: id, message: message, options: visible, multiple: multiple,
                                                    page: picker.selection.page ?? 0, nextPage: next)
    }

    private func showHighlighterMenu(_ input: HighlighterReplyBridge.Picker, key: String) async throws -> [String: Any] {
        var picker = input
        let config = picker.settings
        guard shouldProcessPrimaryGatewayActions, config == highlighter.settings, HighlighterReplyBridge.key(for: config) == key else {
            throw URLError(.cancelled)
        }
        if picker.stage == .operation {
            return saveHighlighterMenu(picker, options: HighlighterReplyBridge.operations, message: "What would you like to do in Highlighter?")
        }
        if !picker.targetChosen {
            if picker.action == .delivery { picker.targetChosen = true }
            else {
                let result = try await HighlighterReplyBridge.task(.targets, settings: config, key: key, using: highlighterControlSession)
                guard shouldProcessPrimaryGatewayActions, config == highlighter.settings, HighlighterReplyBridge.key(for: config) == key else {
                    throw URLError(.cancelled)
                }
                guard result.accepted, let targets = result.reply?.targets else {
                    return HighlighterReplyBridge.payload(message: result.message, reply: nil, target: nil, selection: picker.selection)
                }
                if targets.count > 1 || picker.action == .targets {
                    picker.stage = .target
                    return saveHighlighterMenu(picker, options: targets.map {
                        .init($0.name, $0.id?.uuidString ?? "local", $0.id == nil ? "Parent or local library" : "Connected child library")
                    }, message: "Which Highlighter server should handle this?")
                }
                guard let target = targets.first else { throw URLError(.badServerResponse) }
                picker.selection.targetID = target.id
                picker.targetChosen = true
            }
        }
        if picker.action == .coach, picker.selection.engine == nil || picker.selection.renderVideo == nil {
            picker.stage = .coachingMode
            return saveHighlighterMenu(picker, options: HighlighterReplyBridge.coachingModes(for: picker.selection),
                message: "Choose your coaching engine and output. Codex estimates usage before starting. Narration is generated locally.")
        }
        switch picker.action {
        case .menu, .targets:
            picker.action = .menu
            picker.stage = .operation
            return saveHighlighterMenu(picker, options: HighlighterReplyBridge.operations, message: "What would you like to do on the selected server?")
        case .reel:
            if picker.selection.cadence == nil, picker.selection.day == nil {
                picker.stage = .period
                return saveHighlighterMenu(picker, options: HighlighterReplyBridge.periods, message: "Choose the period for your reel.")
            }
            return try await highlighterCommandPayload(.reel, selection: picker.selection, config: config, key: key)
        case .recordings, .coach, .sample, .job, .post, .delivery, .estimate:
            picker.stage = .items
            let recordings = [.recordings, .coach, .sample].contains(picker.action)
            if !recordings {
                picker.selection.catalog = switch picker.action {
                case .post: "posts"
                case .delivery: "reels"
                case .estimate: "localReviews"
                default: "activity"
                }
            }
            let result = try await HighlighterReplyBridge.task(recordings ? .recordings : .catalog, settings: config, key: key, selection: picker.selection, using: highlighterControlSession)
            guard result.accepted, let reply = result.reply else {
                return HighlighterReplyBridge.payload(message: result.message, reply: nil, target: picker.selection.targetID, selection: picker.selection)
            }
            let options = recordings ? (reply.recordings ?? []).map(HighlighterReplyBridge.recordingOption) :
                (reply.jobs ?? []).map(HighlighterReplyBridge.jobOption)
            let instruction = switch picker.action {
            case .recordings: "Choose a recording to review or share."
            case .coach: picker.selection.engine == "codex" ? "Choose a recording for the Codex coaching estimate." : "Choose recordings for the Apple coaching review."
            case .sample: "Choose the recording for your clip preview."
            case .post: "Choose a finished highlight, reel or coaching review to preview before posting."
            case .delivery: "Choose a reel to check its Discord delivery."
            case .estimate: "Choose completed coaching reviews to estimate external model usage."
            default: "Choose a task to see its progress or results."
            }
            let multiple = (picker.action == .coach && picker.selection.engine != "codex") || (picker.action == .estimate && picker.selection.visual != true)
            return saveHighlighterMenu(picker, options: options, message: result.message + "\n" + (options.isEmpty ? "No matching items are available on this page." : instruction),
                                       multiple: multiple, next: reply.nextPage)
        default:
            return try await highlighterCommandPayload(picker.action, selection: picker.selection, config: config, key: key)
        }
    }

    private func advanceHighlighterMenu(_ input: HighlighterReplyBridge.Picker, values: [String], key: String) async throws -> [String: Any] {
        var picker = input
        picker.selection.page = nil
        switch picker.stage {
        case .operation:
            guard let value = values.first, let action = HighlighterReplyBridge.Action(rawValue: value) else { throw URLError(.badURL) }
            picker.action = action
            picker.stage = .target
            if action == .delivery { picker.selection.targetID = nil; picker.targetChosen = true }
            return try await showHighlighterMenu(picker, key: key)
        case .target:
            guard let value = values.first else { throw URLError(.badURL) }
            picker.selection.targetID = value == "local" ? nil : UUID(uuidString: value)
            picker.targetChosen = true
            picker.stage = .items
            return try await showHighlighterMenu(picker, key: key)
        case .period:
            picker.selection.cadence = values.first
            return try await highlighterCommandPayload(.reel, selection: picker.selection, config: picker.settings, key: key)
        case .coachingMode:
            guard let value = values.first, HighlighterReplyBridge.coachingModes.contains(where: { $0.value == value }) else {
                throw URLError(.badURL)
            }
            picker.selection.engine = value.hasPrefix("codex") ? "codex" : "apple"
            picker.selection.renderVideo = value.hasSuffix("-video")
            if picker.selection.recordingIDs?.isEmpty == false {
                return try await highlighterCommandPayload(.coach, selection: picker.selection, config: picker.settings, key: key)
            }
            picker.stage = .items
            return try await showHighlighterMenu(picker, key: key)
        case .recordingAction:
            if values.first == "coach" {
                picker.action = .coach
                return try await showHighlighterMenu(picker, key: key)
            }
            picker.action = .post
            picker.stage = .items
            return try await showHighlighterMenu(picker, key: key)
        case .items:
            let ids = values.compactMap(UUID.init(uuidString:))
            guard !ids.isEmpty, ids.count == values.count else { throw URLError(.badURL) }
            let action: HighlighterReplyBridge.Action
            switch picker.action {
            case .recordings:
                picker.selection.recordingIDs = ids
                picker.stage = .recordingAction
                return saveHighlighterMenu(picker, options: [.init("Start coaching review", "coach", "Choose Apple or Codex, report or video"),
                                                            .init("Choose something to post", "post", "Finished highlights or reviews of this recording")],
                                           message: "What would you like to do with this recording?")
            case .coach, .sample:
                picker.selection.recordingIDs = ids
                action = picker.action
            case .estimate:
                picker.selection.reviewIDs = ids
                action = .estimate
            case .post, .job, .delivery:
                picker.selection.jobID = ids.first
                action = picker.action
            default: throw URLError(.badURL)
            }
            return try await highlighterCommandPayload(action, selection: picker.selection, config: picker.settings, key: key)
        }
    }

    func handleHighlighterControl(_ event: GatewayInteractionCreateEvent) async {
        let config = highlighter.settings
        func respond(_ response: [String: Any]) async throws {
            let data = try JSONSerialization.data(withJSONObject: response)
            try await service.respondToInteraction(interactionID: event.interactionID,
                                                   interactionToken: event.interactionToken, payloadData: data)
        }
        func reject(_ message: String) async throws {
            try await respond(["type": 4, "data": ["flags": 64, "content": message]])
        }
        do {
            guard shouldProcessPrimaryGatewayActions else { return }
            guard settings.commandsEnabled, settings.slashCommandsEnabled else {
                try await reject("Slash commands are disabled in SwiftBot’s settings.")
                return
            }
            guard isCommandEnabled(name: HighlighterReplyBridge.commandName, surface: "slash") else {
                try await reject("The /highlighter command is disabled in SwiftBot’s Commands settings.")
                return
            }
            guard config.controlConfigured else {
                try await reject("Enable Highlighter reply sync and commands in SwiftBot’s Integrations settings.")
                return
            }
            guard config.allowsControl(in: event) else {
                try await reject("Highlighter commands are available in the paired Discord server.")
                return
            }
            guard hasAdministratorPermission(raw: event.rawMap) else {
                try await reject("Highlighter commands require the Discord Administrator permission.")
                return
            }
            guard let key = HighlighterReplyBridge.key(for: config) else {
                try await reject("Pair Highlighter in SwiftBot’s Integrations settings first.")
                return
            }
            guard let appID = botUserId else { return }

            let component = event.interactionType == 3
            let customID = slashCustomID(in: event.data)
            let owner = authorId(from: interactionContext(from: event.rawMap).rawLikeMessage) ?? ""
            let failure: [String: Any] = ["content": "Highlighter couldn’t complete the request. Check the selected server and its Activity page, then try again.", "components": [], "allowed_mentions": ["parse": [String]()]]
            if component, customID.hasPrefix(HighlighterReplyBridge.menuPrefix) {
                let parts = customID.split(separator: ":")
                guard parts.count == 3, let id = UUID(uuidString: String(parts[2])), var picker = highlighterPickers[id],
                      picker.owner == owner, picker.settings == config, picker.expires > Date() else {
                    try await reject("This menu has expired. Open /highlighter menu again.")
                    return
                }
                let intent = parts[1]
                let values = slashComponentValues(in: event.data)
                if intent == "select" {
                    guard !values.isEmpty, Set(values).count == values.count, values.count <= (picker.multiple ? 5 : 1),
                          Set(values).isSubset(of: picker.allowedValues) else {
                        try await reject("Choose an available option in the Highlighter menu.")
                        return
                    }
                } else if intent == "next", let next = picker.nextPage {
                    picker.selection.page = next
                } else if intent == "previous", let page = picker.selection.page, page > 0 {
                    picker.selection.page = page - 1
                } else {
                    try await reject("That page is unavailable.")
                    return
                }
                highlighterPickers.removeValue(forKey: id)
                try await respond(["type": 6])
                guard shouldProcessPrimaryGatewayActions, config == highlighter.settings, HighlighterReplyBridge.key(for: config) == key else { return }
                let payload: [String: Any]
                do {
                    payload = try await (intent == "select" ? advanceHighlighterMenu(picker, values: values, key: key) :
                                                                     showHighlighterMenu(picker, key: key))
                } catch { payload = failure }
                guard shouldProcessPrimaryGatewayActions, config == highlighter.settings else { return }
                try await service.editOriginalInteractionResponse(applicationID: appID, interactionToken: event.interactionToken,
                    payloadData: JSONSerialization.data(withJSONObject: payload))
                return
            }

            let action: HighlighterReplyBridge.Action
            var selection = HighlighterReplyBridge.Selection()
            var requestedServer: String?
            if component {
                guard let parsed = HighlighterReplyBridge.parseTaskButton(customID) else { return }
                (action, selection) = parsed
            } else {
                guard case let .array(options)? = event.data["options"], case let .object(option)? = options.first,
                      case let .string(name)? = option["name"], let parsed = HighlighterReplyBridge.Action(rawValue: name),
                      HighlighterReplyBridge.Action.slashActions.contains(parsed) else { return }
                action = parsed
                var values: [String: String] = [:]
                if case let .array(fields)? = option["options"] {
                    for case let .object(field) in fields {
                        guard case let .string(name)? = field["name"] else { continue }
                        if case let .string(value)? = field["value"] { values[name] = value }
                        if name == "visual", case let .bool(value)? = field["value"] { selection.visual = value }
                    }
                }
                requestedServer = values["server"]
                selection.day = values["day"]; selection.throughDay = values["through"]; selection.timeZone = values["timezone"]
                selection.cadence = values["cadence"]; selection.model = values["model"]
                selection.engine = values["engine"]
                selection.renderVideo = values["output"].map { $0 == "video" }
                func identifiers(_ value: String?) -> [UUID]? {
                    guard let value else { return nil }
                    let parts = value.split(separator: ",", omittingEmptySubsequences: false)
                    let ids = parts.compactMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespaces)) }
                    return ids.count == parts.count && !ids.isEmpty ? ids : nil
                }
                selection.recordingIDs = identifiers(values["recordings"])
                selection.reviewIDs = identifiers(values["reviews"])
                if action == .sample {
                    guard let start = values["start"].flatMap(Double.init), let end = values["end"].flatMap(Double.init),
                          start.isFinite, end.isFinite, start >= 0, (2...20).contains(end - start) else {
                        try await reject("Choose a clip range of 2–20 seconds.")
                        return
                    }
                    if let recording = values["recording"].flatMap(UUID.init(uuidString:)) { selection.recordingIDs = [recording] }
                    selection.range = .init(start: start, end: end)
                }
                if action == .delivery { selection.deliveryID = values["id"] }
                else { selection.jobID = values["id"].flatMap(UUID.init(uuidString:)) }
            }
            if component { try await respond(["type": 6]) }
            else { try await respond(["type": 5, "data": ["flags": 64]]) }
            guard shouldProcessPrimaryGatewayActions, config == highlighter.settings else { return }
            let payload: [String: Any]
            do {
                if let requestedServer, !["parent", "local", "this server"].contains(requestedServer.lowercased()) {
                    let list = try await HighlighterReplyBridge.task(.targets, settings: config, key: key, using: highlighterControlSession)
                    let matches = list.reply?.targets?.filter { $0.name.caseInsensitiveCompare(requestedServer) == .orderedSame || $0.id?.uuidString.caseInsensitiveCompare(requestedServer) == .orderedSame } ?? []
                    guard matches.count == 1 else { throw URLError(.badURL) }
                    selection.targetID = matches.first?.id
                }
                guard shouldProcessPrimaryGatewayActions, config == highlighter.settings, HighlighterReplyBridge.key(for: config) == key else { return }
                let direct = component || selection.jobID != nil || selection.deliveryID != nil || selection.recordingIDs != nil || selection.reviewIDs != nil
                if direct {
                    payload = try await highlighterCommandPayload(action, selection: selection, config: config, key: key)
                } else {
                    guard !owner.isEmpty, owner != "unknown-user" else { throw URLError(.badServerResponse) }
                    let picker = HighlighterReplyBridge.Picker(action: action, selection: selection,
                        stage: action == .menu ? .operation : .target, targetChosen: requestedServer != nil,
                        owner: owner, settings: config, expires: Date().addingTimeInterval(900))
                    payload = try await showHighlighterMenu(picker, key: key)
                }
            } catch { payload = failure }
            guard shouldProcessPrimaryGatewayActions, config == highlighter.settings else { return }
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
