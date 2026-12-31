import Foundation

extension GuildRole {
    init?(gatewayRole: DiscordJSON) {
        guard case let .object(map) = gatewayRole,
              case let .string(id)? = map["id"], !id.isEmpty,
              case let .string(name)? = map["name"], !name.isEmpty, name != "@everyone" else { return nil }
        let permissions: String?
        switch map["permissions"] {
        case .string(let value)?: permissions = value
        case .int(let value)?: permissions = String(value)
        default: permissions = nil
        }
        self.init(id: id, name: name, permissions: permissions)
    }
}

extension AppModel {
    func parseVoiceChannels(from guildMap: [String: DiscordJSON]) -> [GuildVoiceChannel] {
        guard case let .array(channels)? = guildMap["channels"] else { return [] }

        var result: [GuildVoiceChannel] = []
        for channel in channels {
            guard case let .object(channelMap) = channel,
                  case let .string(channelId)? = channelMap["id"],
                  case let .string(channelName)? = channelMap["name"],
                  case let .int(type)? = channelMap["type"]
            else { continue }

            if type == 2 || type == 13 {
                result.append(GuildVoiceChannel(id: channelId, name: channelName))
            }
        }

        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func parseTextChannels(from guildMap: [String: DiscordJSON]) -> [GuildTextChannel] {
        guard case let .array(channels)? = guildMap["channels"] else { return [] }

        var result: [GuildTextChannel] = []
        for channel in channels {
            guard case let .object(channelMap) = channel,
                  case let .string(channelId)? = channelMap["id"],
                  case let .string(channelName)? = channelMap["name"],
                  case let .int(type)? = channelMap["type"]
            else { continue }

            if type == 0 || type == 5 {
                result.append(GuildTextChannel(id: channelId, name: channelName))
            }
        }

        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func parseRoles(from guildMap: [String: DiscordJSON]) -> [GuildRole] {
        guard case let .array(roles)? = guildMap["roles"] else { return [] }

        return roles.compactMap(GuildRole.init(gatewayRole:))
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func parseChannelTypes(from guildMap: [String: DiscordJSON]) -> [String: Int] {
        guard case let .array(channels)? = guildMap["channels"] else { return [:] }

        var result: [String: Int] = [:]
        for channel in channels {
            guard case let .object(channelMap) = channel,
                  case let .string(channelId)? = channelMap["id"],
                  case let .int(type)? = channelMap["type"]
            else { continue }
            result[channelId] = type
        }
        return result
    }
}
