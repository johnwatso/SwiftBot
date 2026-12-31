import Foundation

struct GatewayBotIdentity: Sendable {
    let id: String?
    let username: String?
    let discriminator: String?
    let avatarHash: String?
}

struct GatewayReadyGuild: Sendable {
    let id: String
    let name: String?
}

struct GatewayReadyEvent: Sendable {
    let identity: GatewayBotIdentity?
    let guilds: [GatewayReadyGuild]
}

struct GatewayGuildCreateEvent: Sendable {
    let guildID: String
    let guildName: String?
    let memberCount: Int?
    let rawMap: [String: DiscordJSON]
}

struct GatewayGuildRoleEvent: Sendable {
    let guildID: String
    let roleID: String
    let role: GuildRole? // Only an explicit delete can produce nil.
}

struct GatewayChannelCreateEvent: Sendable {
    let channelID: String
    let guildID: String?
    let type: Int
    let name: String
}

/// One entry from a member's Discord presence `activities` array.
struct GatewayPresenceActivity: Sendable, Equatable {
    /// Discord activity type. 0 is "Playing", which is the only kind that
    /// reliably indicates a game session.
    static let playingType = 0

    let name: String
    let type: Int
    let applicationID: String?
    let details: String?
    let state: String?
    let startedAt: Date?
    // The rest of the activity, kept for the Rewind presence archive. Games
    // put map/mode/character/rank in `details`, `state` and the asset hover
    // text, which is exactly what a recording or a recap wants to know.
    var endsAt: Date? = nil
    var largeText: String? = nil
    var smallText: String? = nil
    var partyID: String? = nil
    var partySize: Int? = nil
    var partyMax: Int? = nil
    var url: String? = nil
    var platform: String? = nil
    var emoji: String? = nil

    var isPlaying: Bool { type == Self.playingType }
}

struct GatewayPresenceUpdateEvent: Sendable, Equatable {
    let guildID: String
    let userID: String
    /// `online`, `idle`, `dnd`, or `offline`.
    let status: String
    let activities: [GatewayPresenceActivity]
    /// Per-device status (`desktop`, `mobile`, `web` → `online`/`idle`/`dnd`).
    var clientStatus: [String: String] = [:]

    var isOffline: Bool { status.lowercased() == "offline" }

    var playingActivities: [GatewayPresenceActivity] {
        isOffline ? [] : activities.filter(\.isPlaying)
    }
}

struct GatewayGuildDeleteEvent: Sendable {
    let guildID: String
}

struct GatewayMessageCreateEvent: Sendable {
    let rawMap: [String: DiscordJSON]
    let content: String
    let author: [String: DiscordJSON]
    let username: String
    let displayName: String
    let channelID: String
    let userID: String
    let memberRoleIDs: [String]?
    let guildID: String?
    let messageID: String
    let isBot: Bool
    let avatarHash: String?

    init(
        rawMap: [String: DiscordJSON],
        content: String,
        author: [String: DiscordJSON],
        username: String,
        displayName: String,
        channelID: String,
        userID: String,
        memberRoleIDs: [String]? = nil,
        guildID: String?,
        messageID: String,
        isBot: Bool,
        avatarHash: String?
    ) {
        self.rawMap = rawMap
        self.content = content
        self.author = author
        self.username = username
        self.displayName = displayName
        self.channelID = channelID
        self.userID = userID
        self.memberRoleIDs = memberRoleIDs
        self.guildID = guildID
        self.messageID = messageID
        self.isBot = isBot
        self.avatarHash = avatarHash
    }
}

struct GatewayInteractionCreateEvent: Sendable {
    let interactionID: String
    let interactionToken: String
    let interactionType: Int
    let commandName: String?
    let data: [String: DiscordJSON]
    let rawMap: [String: DiscordJSON]
}

struct GatewayMemberJoinEvent: Sendable {
    let guildID: String
    let userID: String
    let rawUsername: String
    let joinedAt: Date?
    /// True when Discord flags the joining user as a bot account.
    var isBot: Bool = false
    /// User avatar hash (used to build the CDN URL for thumbnails). nil when the user has no avatar set.
    var avatarHash: String?
    /// User discriminator (legacy "#1234"). Used as a fallback for the default-avatar URL.
    var discriminator: String?
}

struct GatewayMemberLeaveEvent: Sendable {
    let guildID: String
    let userID: String
    let username: String
}

struct GatewayVoiceStateUpdateEvent: Sendable {
    let rawMap: [String: DiscordJSON]
    let guildID: String
    let userID: String
    let channelID: String?
}

struct GatewayVoiceServerUpdateEvent: Sendable {
    let guildID: String
    let token: String
    let endpoint: String?
}

actor GatewayEventDispatcher {
    typealias EventRecorder = @Sendable (String) async -> Void
    typealias MessageCreateHandler = @Sendable (GatewayMessageCreateEvent) async -> Void
    typealias PayloadHandler = @Sendable (DiscordJSON?) async -> Void
    typealias RawEventHandler = @Sendable (String, DiscordJSON?) async -> Void
    typealias VoiceStateUpdateHandler = @Sendable (GatewayVoiceStateUpdateEvent) async -> Void
    typealias VoiceServerUpdateHandler = @Sendable (GatewayVoiceServerUpdateEvent) async -> Void
    typealias ReadyHandler = @Sendable (GatewayReadyEvent, Bool) async -> Void
    typealias GuildCreateHandler = @Sendable (GatewayGuildCreateEvent) async -> Void
    typealias GuildRoleHandler = @Sendable (GatewayGuildRoleEvent) async -> Void
    typealias ChannelCreateHandler = @Sendable (GatewayChannelCreateEvent) async -> Void
    typealias GuildDeleteHandler = @Sendable (GatewayGuildDeleteEvent) async -> Void
    typealias InteractionCreateHandler = @Sendable (GatewayInteractionCreateEvent) async -> Void
    typealias MemberJoinHandler = @Sendable (GatewayMemberJoinEvent) async -> Void
    typealias MemberLeaveHandler = @Sendable (GatewayMemberLeaveEvent) async -> Void
    typealias PresenceUpdateHandler = @Sendable (GatewayPresenceUpdateEvent) async -> Void

    private let onEventReceived: EventRecorder
    private let onMessageCreate: MessageCreateHandler
    private let onMessageReactionAdd: PayloadHandler
    private let onInteractionCreate: InteractionCreateHandler
    private let onVoiceStateUpdate: VoiceStateUpdateHandler
    private let onVoiceServerUpdate: VoiceServerUpdateHandler
    private let onReady: ReadyHandler
    private let onGuildUpdate: GuildCreateHandler?
    private let onGuildRoleChange: GuildRoleHandler?
    private let onGuildCreate: GuildCreateHandler
    private let onChannelCreate: ChannelCreateHandler
    private let onMemberJoin: MemberJoinHandler
    private let onMemberLeave: MemberLeaveHandler
    private let onGuildDelete: GuildDeleteHandler
    private let onPresenceUpdate: PresenceUpdateHandler
    /// Every primary-processed dispatch with its raw payload, for the Rewind
    /// server journal. Runs before the typed handlers.
    private let onRawEvent: RawEventHandler?

    init(
        onEventReceived: @escaping EventRecorder,
        onMessageCreate: @escaping MessageCreateHandler,
        onMessageReactionAdd: @escaping PayloadHandler,
        onInteractionCreate: @escaping InteractionCreateHandler,
        onVoiceStateUpdate: @escaping VoiceStateUpdateHandler,
        onVoiceServerUpdate: @escaping VoiceServerUpdateHandler,
        onReady: @escaping ReadyHandler,
        onGuildCreate: @escaping GuildCreateHandler,
        onChannelCreate: @escaping ChannelCreateHandler,
        onMemberJoin: @escaping MemberJoinHandler,
        onMemberLeave: @escaping MemberLeaveHandler,
        onGuildDelete: @escaping GuildDeleteHandler,
        onPresenceUpdate: @escaping PresenceUpdateHandler,
        onRawEvent: RawEventHandler? = nil,
        onGuildUpdate: GuildCreateHandler? = nil,
        onGuildRoleChange: GuildRoleHandler? = nil
    ) {
        self.onEventReceived = onEventReceived
        self.onMessageCreate = onMessageCreate
        self.onMessageReactionAdd = onMessageReactionAdd
        self.onInteractionCreate = onInteractionCreate
        self.onVoiceStateUpdate = onVoiceStateUpdate
        self.onVoiceServerUpdate = onVoiceServerUpdate
        self.onReady = onReady
        self.onGuildCreate = onGuildCreate
        self.onGuildUpdate = onGuildUpdate
        self.onGuildRoleChange = onGuildRoleChange
        self.onChannelCreate = onChannelCreate
        self.onMemberJoin = onMemberJoin
        self.onMemberLeave = onMemberLeave
        self.onGuildDelete = onGuildDelete
        self.onPresenceUpdate = onPresenceUpdate
        self.onRawEvent = onRawEvent
    }

    func dispatch(_ payload: GatewayPayload, shouldProcessPrimaryGatewayActions: Bool) async {
        guard payload.op == 0, let eventName = payload.t else { return }

        await onEventReceived(eventName)
        if shouldProcessPrimaryGatewayActions, let onRawEvent {
            await onRawEvent(eventName, payload.d)
        }

        switch eventName {
        case "MESSAGE_CREATE":
            guard shouldProcessPrimaryGatewayActions else { return }
            guard let messageCreateEvent = parseMessageCreateEvent(from: payload.d) else { return }
            await onMessageCreate(messageCreateEvent)
        case "MESSAGE_REACTION_ADD":
            guard shouldProcessPrimaryGatewayActions else { return }
            await onMessageReactionAdd(payload.d)
        case "INTERACTION_CREATE":
            guard shouldProcessPrimaryGatewayActions else { return }
            guard let interactionCreateEvent = parseInteractionCreateEvent(from: payload.d) else { return }
            await onInteractionCreate(interactionCreateEvent)
        case "VOICE_STATE_UPDATE":
            guard let voiceStateUpdateEvent = parseVoiceStateUpdateEvent(from: payload.d) else { return }
            await onVoiceStateUpdate(voiceStateUpdateEvent)
        case "VOICE_SERVER_UPDATE":
            guard let voiceServerUpdateEvent = parseVoiceServerUpdateEvent(from: payload.d) else { return }
            await onVoiceServerUpdate(voiceServerUpdateEvent)
        case "READY":
            guard let readyEvent = parseReadyEvent(from: payload.d) else { return }
            await onReady(readyEvent, shouldProcessPrimaryGatewayActions)
        case "GUILD_CREATE":
            guard let guildCreateEvent = parseGuildCreateEvent(from: payload.d) else { return }
            await onGuildCreate(guildCreateEvent)
        case "GUILD_UPDATE":
            guard let event = parseGuildCreateEvent(from: payload.d) else { return }
            await onGuildUpdate?(event)
        case "GUILD_ROLE_CREATE", "GUILD_ROLE_UPDATE", "GUILD_ROLE_DELETE":
            guard case let .object(map)? = payload.d, let guild = stringValue(for: "guild_id", in: map) else { return }
            if eventName == "GUILD_ROLE_DELETE" {
                guard let id = stringValue(for: "role_id", in: map), id != guild else { return }
                await onGuildRoleChange?(.init(guildID: guild, roleID: id, role: nil))
            } else if let raw = map["role"], let role = GuildRole(gatewayRole: raw), role.id != guild {
                await onGuildRoleChange?(.init(guildID: guild, roleID: role.id, role: role))
            }
        case "CHANNEL_CREATE":
            guard let channelCreateEvent = parseChannelCreateEvent(from: payload.d) else { return }
            await onChannelCreate(channelCreateEvent)
        case "GUILD_MEMBER_ADD":
            guard shouldProcessPrimaryGatewayActions else { return }
            guard let memberJoinEvent = parseMemberJoinEvent(from: payload.d) else { return }
            await onMemberJoin(memberJoinEvent)
        case "GUILD_MEMBER_REMOVE":
            guard shouldProcessPrimaryGatewayActions else { return }
            guard let memberLeaveEvent = parseMemberLeaveEvent(from: payload.d) else { return }
            await onMemberLeave(memberLeaveEvent)
        case "PRESENCE_UPDATE":
            guard shouldProcessPrimaryGatewayActions else { return }
            guard let presenceUpdateEvent = parsePresenceUpdateEvent(from: payload.d) else { return }
            await onPresenceUpdate(presenceUpdateEvent)
        case "GUILD_DELETE":
            guard let guildDeleteEvent = parseGuildDeleteEvent(from: payload.d) else { return }
            await onGuildDelete(guildDeleteEvent)
        default:
            break
        }
    }

    private func parseReadyEvent(from raw: DiscordJSON?) -> GatewayReadyEvent? {
        guard case let .object(map)? = raw,
              case let .array(guilds)? = map["guilds"] else { return nil }

        let identity: GatewayBotIdentity?
        if case let .object(user)? = map["user"] {
            let discriminator: String?
            if case let .string(value)? = user["discriminator"] {
                discriminator = value == "0" ? nil : value
            } else {
                discriminator = nil
            }

            identity = GatewayBotIdentity(
                id: stringValue(for: "id", in: user),
                username: stringValue(for: "username", in: user),
                discriminator: discriminator,
                avatarHash: stringValue(for: "avatar", in: user)
            )
        } else {
            identity = nil
        }

        let readyGuilds = guilds.compactMap { guild -> GatewayReadyGuild? in
            guard case let .object(guildMap) = guild,
                  let guildID = stringValue(for: "id", in: guildMap) else {
                return nil
            }
            return GatewayReadyGuild(id: guildID, name: stringValue(for: "name", in: guildMap))
        }

        return GatewayReadyEvent(identity: identity, guilds: readyGuilds)
    }

    private func parseGuildCreateEvent(from raw: DiscordJSON?) -> GatewayGuildCreateEvent? {
        guard case let .object(map)? = raw,
              let guildID = stringValue(for: "id", in: map) else { return nil }

        let memberCount: Int?
        if case let .int(count)? = map["member_count"] {
            memberCount = count
        } else {
            memberCount = nil
        }

        return GatewayGuildCreateEvent(
            guildID: guildID,
            guildName: stringValue(for: "name", in: map),
            memberCount: memberCount,
            rawMap: map
        )
    }

    private func parseChannelCreateEvent(from raw: DiscordJSON?) -> GatewayChannelCreateEvent? {
        guard case let .object(map)? = raw,
              let channelID = stringValue(for: "id", in: map),
              case let .int(type)? = map["type"] else { return nil }

        let defaultName: String
        switch type {
        case 1:
            defaultName = "Direct Message"
        case 3:
            defaultName = "Group DM"
        default:
            defaultName = "Channel"
        }

        return GatewayChannelCreateEvent(
            channelID: channelID,
            guildID: stringValue(for: "guild_id", in: map),
            type: type,
            name: stringValue(for: "name", in: map) ?? defaultName
        )
    }

    private func parseGuildDeleteEvent(from raw: DiscordJSON?) -> GatewayGuildDeleteEvent? {
        guard case let .object(map)? = raw,
              let guildID = stringValue(for: "id", in: map) else { return nil }
        return GatewayGuildDeleteEvent(guildID: guildID)
    }

    private func parseInteractionCreateEvent(from raw: DiscordJSON?) -> GatewayInteractionCreateEvent? {
        guard case let .object(map)? = raw,
              let interactionID = stringValue(for: "id", in: map),
              let interactionToken = stringValue(for: "token", in: map),
              case let .int(kind)? = map["type"],
              // 2 command, 3 component, 4 autocomplete (Lookup suggestions), 5 modal submit.
              // Modal submits carry `custom_id`/`components` but no `data.name`.
              kind == 2 || kind == 3 || kind == 4 || kind == 5,
              case let .object(data)? = map["data"] else {
            return nil
        }

        return GatewayInteractionCreateEvent(
            interactionID: interactionID,
            interactionToken: interactionToken,
            interactionType: kind,
            commandName: stringValue(for: "name", in: data),
            data: data,
            rawMap: map
        )
    }

    private func parseMessageCreateEvent(from raw: DiscordJSON?) -> GatewayMessageCreateEvent? {
        guard case let .object(map)? = raw,
              case let .string(content)? = map["content"],
              case let .object(author)? = map["author"],
              let username = stringValue(for: "username", in: author),
              let channelID = stringValue(for: "channel_id", in: map) else {
            return nil
        }

        let userID = stringValue(for: "id", in: author) ?? "unknown-user"
        let messageID = stringValue(for: "id", in: map) ?? UUID().uuidString
        let isBot = author["bot"] == .bool(true)
        let displayName = messageDisplayName(from: map, author: author, fallback: username)

        return GatewayMessageCreateEvent(
            rawMap: map,
            content: content,
            author: author,
            username: username,
            displayName: displayName,
            channelID: channelID,
            userID: userID,
            memberRoleIDs: memberRoleIDs(from: map),
            guildID: stringValue(for: "guild_id", in: map),
            messageID: messageID,
            isBot: isBot,
            avatarHash: stringValue(for: "avatar", in: author)
        )
    }

    private func memberRoleIDs(from map: [String: DiscordJSON]) -> [String]? {
        guard case let .object(member)? = map["member"],
              case let .array(rawRoles)? = member["roles"] else {
            return nil
        }

        return rawRoles.compactMap { role in
            guard case let .string(id) = role, !id.isEmpty else { return nil }
            return id
        }
    }

    private func messageDisplayName(
        from map: [String: DiscordJSON],
        author: [String: DiscordJSON],
        fallback: String
    ) -> String {
        if case let .object(member)? = map["member"],
           let nick = nonEmptyStringValue(for: "nick", in: member) {
            return nick
        }
        if let globalName = nonEmptyStringValue(for: "global_name", in: author) {
            return globalName
        }
        return fallback
    }

    private func parseMemberJoinEvent(from raw: DiscordJSON?) -> GatewayMemberJoinEvent? {
        guard case let .object(map)? = raw,
              case let .object(user)? = map["user"],
              let userID = stringValue(for: "id", in: user),
              let guildID = stringValue(for: "guild_id", in: map) else {
            return nil
        }

        let rawUsername = stringValue(for: "global_name", in: user)
            ?? stringValue(for: "username", in: user)
            ?? "Unknown"

        let joinedAt: Date?
        if let dateStr = stringValue(for: "joined_at", in: map) {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            joinedAt = formatter.date(from: dateStr) ?? ISO8601DateFormatter().date(from: dateStr)
        } else {
            joinedAt = nil
        }

        let isBot: Bool
        if case let .bool(flag)? = user["bot"] {
            isBot = flag
        } else {
            isBot = false
        }

        let avatarHash = stringValue(for: "avatar", in: user)
        let discriminator = stringValue(for: "discriminator", in: user)

        return GatewayMemberJoinEvent(
            guildID: guildID,
            userID: userID,
            rawUsername: rawUsername,
            joinedAt: joinedAt,
            isBot: isBot,
            avatarHash: avatarHash,
            discriminator: discriminator
        )
    }

    private func parseMemberLeaveEvent(from raw: DiscordJSON?) -> GatewayMemberLeaveEvent? {
        guard case let .object(map)? = raw,
              case let .object(user)? = map["user"],
              let userID = stringValue(for: "id", in: user),
              let guildID = stringValue(for: "guild_id", in: map) else {
            return nil
        }

        let username = stringValue(for: "global_name", in: user)
            ?? stringValue(for: "username", in: user)
            ?? "Unknown"

        return GatewayMemberLeaveEvent(
            guildID: guildID,
            userID: userID,
            username: username
        )
    }

    private func parseVoiceStateUpdateEvent(from raw: DiscordJSON?) -> GatewayVoiceStateUpdateEvent? {
        guard case let .object(map)? = raw,
              let userID = stringValue(for: "user_id", in: map),
              let guildID = stringValue(for: "guild_id", in: map) else {
            return nil
        }

        return GatewayVoiceStateUpdateEvent(
            rawMap: map,
            guildID: guildID,
            userID: userID,
            channelID: stringValue(for: "channel_id", in: map)
        )
    }

    private func parseVoiceServerUpdateEvent(from raw: DiscordJSON?) -> GatewayVoiceServerUpdateEvent? {
        guard case let .object(map)? = raw,
              let guildID = stringValue(for: "guild_id", in: map),
              let token = stringValue(for: "token", in: map) else {
            return nil
        }
        let endpoint = stringValue(for: "endpoint", in: map)
        return GatewayVoiceServerUpdateEvent(guildID: guildID, token: token, endpoint: endpoint)
    }

    private func parsePresenceUpdateEvent(from raw: DiscordJSON?) -> GatewayPresenceUpdateEvent? {
        guard case let .object(map)? = raw,
              let guildID = stringValue(for: "guild_id", in: map) else {
            return nil
        }
        return Self.parsePresence(map, guildID: guildID)
    }

    /// Shared by `PRESENCE_UPDATE` and the `presences` array in `GUILD_CREATE`,
    /// which carries no `guild_id` of its own.
    static func parsePresence(_ map: [String: DiscordJSON], guildID: String) -> GatewayPresenceUpdateEvent? {
        guard case let .object(user)? = map["user"],
              case let .string(userID)? = user["id"] else {
            return nil
        }

        func string(_ key: String, _ map: [String: DiscordJSON]) -> String? {
            guard case let .string(value)? = map[key] else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        func number(_ value: DiscordJSON?) -> Double? {
            switch value {
            case let .int(number)?: return Double(number)
            case let .double(number)?: return number
            default: return nil
            }
        }

        var activities: [GatewayPresenceActivity] = []
        if case let .array(rawActivities)? = map["activities"] {
            for entry in rawActivities {
                guard case let .object(activity) = entry,
                      let name = string("name", activity),
                      let type = number(activity["type"]).map(Int.init) else { continue }

                // `timestamps.start`/`end` are milliseconds since epoch when present.
                var startedAt: Date?
                var endsAt: Date?
                if case let .object(timestamps)? = activity["timestamps"] {
                    startedAt = number(timestamps["start"]).map { Date(timeIntervalSince1970: $0 / 1000) }
                    endsAt = number(timestamps["end"]).map { Date(timeIntervalSince1970: $0 / 1000) }
                }

                var parsed = GatewayPresenceActivity(
                    name: name,
                    type: type,
                    applicationID: string("application_id", activity),
                    details: string("details", activity),
                    state: string("state", activity),
                    startedAt: startedAt
                )
                parsed.endsAt = endsAt
                if case let .object(assets)? = activity["assets"] {
                    parsed.largeText = string("large_text", assets)
                    parsed.smallText = string("small_text", assets)
                }
                if case let .object(party)? = activity["party"] {
                    parsed.partyID = string("id", party)
                    if case let .array(size)? = party["size"], size.count == 2 {
                        parsed.partySize = number(size[0]).map(Int.init)
                        parsed.partyMax = number(size[1]).map(Int.init)
                    }
                }
                parsed.url = string("url", activity)
                parsed.platform = string("platform", activity)
                if case let .object(emoji)? = activity["emoji"] {
                    parsed.emoji = string("name", emoji)
                }
                activities.append(parsed)
            }
        }

        var clientStatus: [String: String] = [:]
        if case let .object(devices)? = map["client_status"] {
            for (device, value) in devices {
                if case let .string(status) = value { clientStatus[device] = status }
            }
        }

        var event = GatewayPresenceUpdateEvent(
            guildID: guildID,
            userID: userID,
            status: string("status", map) ?? "online",
            activities: activities
        )
        event.clientStatus = clientStatus
        return event
    }

    private func stringValue(for key: String, in map: [String: DiscordJSON]) -> String? {
        if case let .string(value)? = map[key] {
            return value
        }
        return nil
    }

    private func nonEmptyStringValue(for key: String, in map: [String: DiscordJSON]) -> String? {
        guard let value = stringValue(for: key, in: map) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
