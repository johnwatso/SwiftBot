import Foundation

enum BotStatus: String {
    case stopped
    case connecting
    case running
    case reconnecting
}

/// Discord displays the same activity in every server. Only substitute
/// aggregate counts, never member, channel, server or message text.
struct DiscordBotPresence {
    static let idle = "Hello! Ping me for help"
    private(set) var currentScene = ""
    private(set) var rotation = 0
    private(set) var voiceCount = 0
    private(set) var messageCount = 0
    private var nextRotation = ContinuousClock.now
    private var lineIndices: [String: Int] = [:]
    private var lastConfig: DiscordStatusSettings?

    private struct Activity {
        var messages: [ContinuousClock.Instant] = []
        var lastJoin: ContinuousClock.Instant?
    }

    private var guilds: [String: Activity] = [:]

    /// Only include voice snapshots received in this gateway session. The
    /// dashboard can still have cached members while fresh guilds arrive.
    mutating func receivedSnapshot(guildID: String) {
        guilds[guildID] = Activity()
    }

    mutating func removeGuild(_ guildID: String) {
        guilds[guildID] = nil
    }

    mutating func recordJoin(_ event: GatewayMemberJoinEvent, now: ContinuousClock.Instant = .now) {
        guard !event.isBot else { return }
        guilds[event.guildID]?.lastJoin = now
    }

    mutating func recordMessage(_ event: GatewayMessageCreateEvent, now: ContinuousClock.Instant = .now) {
        guard let id = event.guildID, !event.isBot, event.rawMap["webhook_id"] == nil else { return }
        // Count ordinary messages and replies, excluding Discord system notices.
        if let type = event.rawMap["type"], type != .int(0), type != .int(19) { return }
        guilds[id]?.messages.append(now)
        // The maximum threshold is 100. Keep one more timestamp for "100+".
        if guilds[id]?.messages.count ?? 0 > 101 {
            guilds[id]?.messages.removeFirst()
        }
    }

    mutating func text(
        voice: [VoiceMemberPresence], botID: String?, knownBots: Set<String>,
        settings: [String: GuildSettings], config: DiscordStatusSettings = .init(),
        now: ContinuousClock.Instant = .now
    ) -> String {
        var messages = 0
        var welcoming = false
        for guild in guilds.values {
            if config.welcomeEnabled, let joined = guild.lastJoin, joined + .seconds(config.welcomeSeconds) > now {
                welcoming = true
            }
            // A busy server must meet the threshold on its own.
            messages = max(messages, guild.messages.count { $0 > now - .seconds(60) })
        }
        var people = Set<String>()
        for member in voice where guilds[member.guildId] != nil {
            guard member.userId != botID, !knownBots.contains(member.userId),
                  settings[member.guildId]?.monitorsVoiceChannel(member.channelId) != false else { continue }
            people.insert(member.userId)
        }
        let inVoice = config.voiceEnabled && people.count >= config.minimumVoice
        let busy = config.chatEnabled && messages >= config.messagesPerMinute
        let scene: String
        switch (welcoming, inVoice, busy) {
        case (true, _, _): scene = "welcome"
        case (_, true, true): scene = "both"
        case (_, true, _): scene = "voice"
        case (_, _, true): scene = "chat"
        default: scene = "idle"
        }

        if config != lastConfig {
            lineIndices.removeAll()
            lastConfig = config
        }
        // A welcome may end before rotation. On its next appearance, advance
        // from the last line shown instead of always repeating the first.
        if scene != currentScene || lineIndices[scene] == nil || now >= nextRotation {
            rotation += 1
            currentScene = scene
            nextRotation = now + .seconds(config.rotationSeconds)
            let count = max(1, config.lines[scene]?.count ?? 0)
            lineIndices[scene] = ((lineIndices[scene] ?? -1) + 1) % count
        }
        voiceCount = people.count
        messageCount = messages
        return config.render(scene, index: lineIndices[scene] ?? 0, voice: people.count, messages: messages)
    }
}

/// Owned by the active gateway. Generation only fills a queue. The gateway
/// remains the sole writer, including when the bot loses its primary role.
@MainActor
final class DynamicStatuses {
    typealias Generator = @Sendable (StatusPrompt) async -> [String]
    private let generate: Generator
    private(set) var task: Task<Void, Never>?
    private var started = ContinuousClock.now
    private var retryAfter: ContinuousClock.Instant?
    private var profile: BotProfile?
    private var period = ""
    private var queues: [String: [String]] = [:]
    private var recent: [String] = []
    private var rotation: Int?
    private var current: String?

    init(generate: @escaping Generator = { await $0.generate() }) {
        self.generate = generate
    }

    func reset() {
        task?.cancel()
        task = nil
        profile = nil
        queues.removeAll()
        recent.removeAll()
        current = nil
        rotation = nil
        retryAfter = nil
    }

    func text(for presence: DiscordBotPresence, profile: BotProfile, fallback: String,
              now: ContinuousClock.Instant = .now, date: Date = Date()) -> String {
        guard profile.dynamicStatusEnabled else {
            if self.profile != nil { reset() }
            return fallback
        }
        let scene = presence.currentScene
        let prompt = StatusPrompt(profile: profile, scene: scene, date: date)
        if self.profile != profile || period != prompt.period {
            reset()
            self.profile = profile
            period = prompt.period
        }
        if task != nil, now - started >= .seconds(30) {
            task?.cancel()
            task = nil
            retryAfter = now + .seconds(300)
        }
        if rotation != presence.rotation {
            rotation = presence.rotation
            current = nil
        }
        if current == nil {
            while let candidate = queues[scene]?.first {
                queues[scene]?.removeFirst()
                guard !recent.contains(candidate.lowercased()) else { continue }
                current = candidate
                recent = Array((recent + [candidate.lowercased()]).suffix(12))
                break
            }
        }
        if task == nil, queues[scene, default: []].count <= 1, retryAfter.map({ now >= $0 }) ?? true {
            started = now
            task = Task(priority: .utility) { [weak self, generate] in
                let lines = await generate(prompt)
                guard !Task.isCancelled, let self else { return }
                self.task = nil
                let excluded = Set(self.recent + self.queues[scene, default: []].map { $0.lowercased() })
                let fresh = lines.filter { !excluded.contains($0.lowercased()) }
                self.queues[scene, default: []].append(contentsOf: fresh)
                self.retryAfter = fresh.isEmpty ? now + .seconds(300) : nil
            }
        }
        guard let current else { return fallback }
        return DiscordStatusSettings.renderLine(current, voice: presence.voiceCount, messages: presence.messageCount)
    }
}

struct StatCounter {
    var commandsRun = 0
    var voiceJoins = 0
    var voiceLeaves = 0
    var errors = 0
}

struct ActivityEvent: Identifiable, Hashable, Codable {
    enum Kind: String, Codable {
        case voiceJoin
        case voiceLeave
        case voiceMove
        case command
        case info
        case warning
        case error
    }

    let id: UUID
    let timestamp: Date
    let kind: Kind
    let message: String

    init(id: UUID = UUID(), timestamp: Date, kind: Kind, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.message = message
    }
}

/// A durable security/admin event for the unified Activity Log.
/// Source can be the Admin Web UI (auth, config changes) or the bot itself
/// (moderation actions). Held in memory with a rolling cap on AppModel.
struct AuditLogEntry: Identifiable, Hashable, Codable {
    enum Level: String, Codable, Hashable {
        case info
        case ok
        case warning
        case error
    }

    enum Source: String, Codable, Hashable {
        case webAuth = "Web Auth"
        case webConfig = "Web Config"
        case moderation = "Moderation"
        case bot = "Bot"
    }

    let id: UUID
    let time: Date
    let source: Source
    let actor: String
    let action: String
    let detail: String?
    let level: Level

    init(
        id: UUID = UUID(),
        time: Date = Date(),
        source: Source,
        actor: String,
        action: String,
        detail: String? = nil,
        level: Level = .info
    ) {
        self.id = id
        self.time = time
        self.source = source
        self.actor = actor
        self.action = action
        self.detail = detail
        self.level = level
    }
}

struct CommandLogEntry: Identifiable, Hashable, Codable {
    let id: UUID
    let time: Date
    let user: String
    let server: String
    let command: String
    let channel: String
    let executionRoute: String
    let executionNode: String
    let ok: Bool

    init(
        id: UUID = UUID(),
        time: Date,
        user: String,
        server: String,
        command: String,
        channel: String,
        executionRoute: String,
        executionNode: String,
        ok: Bool
    ) {
        self.id = id
        self.time = time
        self.user = user
        self.server = server
        self.command = command
        self.channel = channel
        self.executionRoute = executionRoute
        self.executionNode = executionNode
        self.ok = ok
    }
}

struct VoiceMemberPresence: Identifiable, Hashable, Codable {
    let id: String
    let userId: String
    let username: String
    let guildId: String
    let channelId: String
    let channelName: String
    let joinedAt: Date
}

struct VoiceEventLogEntry: Identifiable, Hashable, Codable {
    let id: UUID
    let time: Date
    let description: String

    init(id: UUID = UUID(), time: Date, description: String) {
        self.id = id
        self.time = time
        self.description = description
    }
}

struct FinalsWikiLookupResult: Codable, Hashable {
    let title: String
    let extract: String
    let url: String
    let imageURL: String?
    let pageType: String?
    let fields: [WikiResultField]
    let weaponStats: FinalsWeaponStats?

    init(
        title: String,
        extract: String,
        url: String,
        imageURL: String? = nil,
        pageType: String? = nil,
        fields: [WikiResultField] = [],
        weaponStats: FinalsWeaponStats? = nil
    ) {
        self.title = title
        self.extract = extract
        self.url = url
        self.imageURL = imageURL
        self.pageType = pageType
        self.fields = fields
        self.weaponStats = weaponStats
    }

    private enum CodingKeys: String, CodingKey {
        case title
        case extract
        case url
        case imageURL
        case pageType
        case fields
        case weaponStats
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        extract = try container.decodeIfPresent(String.self, forKey: .extract) ?? ""
        url = try container.decode(String.self, forKey: .url)
        imageURL = try container.decodeIfPresent(String.self, forKey: .imageURL)
        pageType = try container.decodeIfPresent(String.self, forKey: .pageType)
        fields = try container.decodeIfPresent([WikiResultField].self, forKey: .fields) ?? []
        weaponStats = try container.decodeIfPresent(FinalsWeaponStats.self, forKey: .weaponStats)
    }
}

struct WikiResultField: Codable, Hashable {
    let name: String
    let value: String
    let inline: Bool

    init(name: String, value: String, inline: Bool = true) {
        self.name = name
        self.value = value
        self.inline = inline
    }
}

struct FinalsWeaponStats: Codable, Hashable {
    let type: String?
    let bodyDamage: String?
    let headshotDamage: String?
    let fireRate: String?
    let dropoffStart: String?
    let dropoffEnd: String?
    let minimumDamage: String?
    let magazineSize: String?
    let shortReload: String?
    let longReload: String?
    let version: String?
    let notes: String?

    init(
        type: String?,
        bodyDamage: String?,
        headshotDamage: String?,
        fireRate: String?,
        dropoffStart: String?,
        dropoffEnd: String?,
        minimumDamage: String?,
        magazineSize: String?,
        shortReload: String?,
        longReload: String?,
        version: String? = nil,
        notes: String? = nil
    ) {
        self.type = type
        self.bodyDamage = bodyDamage
        self.headshotDamage = headshotDamage
        self.fireRate = fireRate
        self.dropoffStart = dropoffStart
        self.dropoffEnd = dropoffEnd
        self.minimumDamage = minimumDamage
        self.magazineSize = magazineSize
        self.shortReload = shortReload
        self.longReload = longReload
        self.version = version
        self.notes = notes
    }
}

struct GuildVoiceChannel: Identifiable, Hashable, Codable {
    let id: String
    let name: String
}

struct GuildTextChannel: Identifiable, Hashable, Codable {
    let id: String
    let name: String
}

struct GuildRole: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let permissions: String?
}

struct AutomationLogEntry: Identifiable, Hashable, Codable {
    let id: UUID
    let ruleId: String
    let ruleName: String
    let timestamp: Date
    let eventKind: String
    let triggerUser: String
    let stepsCount: Int
    let status: String

    init(
        id: UUID = UUID(),
        ruleId: String,
        ruleName: String,
        timestamp: Date = Date(),
        eventKind: String,
        triggerUser: String,
        stepsCount: Int,
        status: String
    ) {
        self.id = id
        self.ruleId = ruleId
        self.ruleName = ruleName
        self.timestamp = timestamp
        self.eventKind = eventKind
        self.triggerUser = triggerUser
        self.stepsCount = stepsCount
        self.status = status
    }
}

