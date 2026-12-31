import Foundation
import os

/// Independent of the cluster lease. Both generations have to remain valid.
final class ManagementGrant: Sendable {
    let guild: String
    let ownerGeneration: UInt64
    let writable: Bool
    let deadline: ContinuousClock.Instant
    private let revoked = OSAllocatedUnfairLock(initialState: false)

    init(guild: String, ownerGeneration: UInt64, writable: Bool = false, now: ContinuousClock.Instant = .now) {
        self.guild = guild
        self.ownerGeneration = ownerGeneration
        self.writable = writable
        deadline = now + .seconds(30 * 60)
    }

    var accessDescription: String { writable ? "Changes allowed" : "Read only" }

    func permits(_ generation: UInt64?, now: ContinuousClock.Instant = .now) -> Bool {
        generation == ownerGeneration && now < deadline && !revoked.withLock { $0 }
    }

    func revoke() { revoked.withLock { $0 = true } }
}

struct ManagementInventory: Codable, Equatable, Sendable {
    struct Role: Codable, Equatable {
        let id: String
        let name: String
        let position: Int
        let managed: Bool
        let permissions: String
        var mentionable: Bool?
        var hoist: Bool?
    }

    struct Overwrite: Codable, Equatable {
        let id: String
        let type: Int
        var allow: String
        var deny: String
    }

    struct Channel: Codable, Equatable {
        let id: String
        let name: String
        let type: Int
        let parent_id: String?
        var permission_overwrites: [Overwrite]
        var position: Int?
    }

    struct Member: Codable, Equatable {
        struct User: Codable, Equatable {
            let id: String
            let username: String
            let bot: Bool?
        }
        let user: User
        var roles: [String]
    }

    let guild: String
    let bot: String
    private(set) var roles: [Role]
    private(set) var channels: [Channel]
    private(set) var members: [Member]?
    var alerts: [VoiceAlert] = []

    // Discord can return the same records in a different order on every read.
    // Sort before planning so both the baseline and the Channel/Member embedded
    // in Change compare consistently. Preserve every entry, bit and position.
    mutating func sortForReview() {
        roles.sort { $0.id < $1.id }
        channels.sort { $0.id < $1.id }
        for index in channels.indices {
            channels[index].permission_overwrites.sort { ($0.type, $0.id) < ($1.type, $1.id) }
        }
        if let indices = members?.indices {
            members?.sort { $0.user.id < $1.user.id }
            for index in indices { members?[index].roles.sort() }
        }
    }

    struct VoiceAlert: Codable, Equatable {
        let id: String
        let name: String
        let enabled: Bool
        let sources: [String]
        let destination: String
    }

    // Only a plain notification with a finite, guild-local list of voice
    // sources. Do not expose message bodies, webhooks or moderation rules.
    func alert(_ rule: Automations.Rule) -> VoiceAlert? {
        guard rule.category == .automation, [.userJoinedVoice, .userLeftVoice, .userMovedVoice].contains(rule.trigger.kind),
              rule.trigger.guildId == nil || rule.trigger.guildId == guild,
              rule.trigger.channelId == nil, rule.conditionGroups?.isEmpty != false,
              rule.filterLogic == .any || (rule.filterLogic == .all && rule.filters.count == 1),
              rule.filters.allSatisfy({ $0.kind == .inChannel && $0.channelIds?.isEmpty == false }),
              rule.steps.count == 1, let step = rule.steps.first, step.kind == .sendMessage,
              step.sendTarget == .specificChannel, let target = step.channelId,
              channels.contains(where: { $0.id == target }) else { return nil }
        let ids = rule.filters.flatMap { $0.channelIds ?? [] }
        guard !ids.isEmpty, ids.allSatisfy({ id in channels.contains { $0.id == id } }) else { return nil }
        return VoiceAlert(id: rule.id, name: rule.name, enabled: rule.enabled, sources: ids, destination: target)
    }

    static func display(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        guard let text = String(data: try encoder.encode(value), encoding: .utf8) else { throw ControlError("Invalid output.") }
        return text
    }

    func read(_ command: String) throws -> String {
        switch command {
        case "roles": return try Self.display(roles)
        case "channels": return try Self.display(channels)
        case "members": return try Self.display(members)
        case "alerts": return try Self.display(alerts)
        case "snapshot": return try Self.display(self)
        default: throw ControlError("Unknown command. Type help.")
        }
    }

    // Never accept a URL, method, arbitrary dictionary or permission grant
    // from a client. Resolve all identifiers against a fresh guild snapshot.
    enum Change: Equatable, Sendable {
        case create(String)
        case rename(Role, String)
        case trim(Role, UInt64)
        case member(Member, Role, Bool)
        case visibility(Channel, Role, Overwrite)
        case connect(Channel, Role, Overwrite)
        case archive(Archive)
        case alert(Automations.Rule, Automations.Rule)

        var detail: String {
            switch self {
            case .create(let name): return "Create \(name) with zero permissions"
            case .rename(let role, let name): return "Rename \(role.name) (\(role.id)) to \(name)"
            case .trim(let role, let mask):
                let removed = (UInt64(role.permissions) ?? 0) & ~mask
                let labels = (0..<64).compactMap { bit -> String? in
                    guard removed & (UInt64(1) << bit) != 0 else { return nil }
                    switch bit {
                    case 0: return "Create Invite"
                    case 17: return "Mention Everyone"
                    case 29: return "Manage Webhooks"
                    case 30: return "Manage Expressions"
                    case 33: return "Manage Events"
                    default: return DiscordPermissionCatalog.all.first { $0.bit == bit }?.name ?? "permission bit \(bit)"
                    }
                }
                return "Remove \(labels.joined(separator: ", ")) from \(role.name) (\(role.id)) · \(role.permissions) → \(mask)"
            case .member(let member, let role, let add):
                return "\(add ? "Assign" : "Remove") \(role.name) (\(role.id)) \(add ? "to" : "from") \(member.user.username) (\(member.user.id))"
            case .visibility(let channel, let role, let overwrite):
                return channel.preview(role, overwrite, permission: .view)
            case .connect(let channel, let role, let overwrite):
                return channel.preview(role, overwrite, permission: .connect)
            case .archive(let archive):
                return archive.detail
            case .alert(let old, let new):
                let sources = new.filters.flatMap { $0.channelIds ?? [] }
                let previous = old.filters.flatMap { $0.channelIds ?? [] }
                return "\(old.name) (\(old.id)) · \(new.enabled ? "sources \(previous) → \(sources)" : "disable voice alert")"
            }
        }
    }

    func plan(_ words: [String], rules: [Automations.Rule]) throws -> Change {
        let invalid = ControlError("Invalid command or target. Use help and check the current snapshot.")
        guard words.count >= 3 else { throw invalid }
        let id = words[2]
        if words[0] == "alert", let old = rules.first(where: { $0.id == id }),
           let alert = alert(old), old.enabled {
            var new = old
            if words[1] == "disable", words.count == 3 {
                new.enabled = false
            } else if words[1] == "exclude", words.count == 4, alert.sources.contains(words[3]) {
                for index in new.filters.indices { new.filters[index].channelIds?.removeAll { $0 == words[3] } }
                new.filters.removeAll { $0.channelIds?.isEmpty == true }
                guard !new.filters.isEmpty else { throw ControlError("That is the last source. Disable the alert instead.") }
            } else { throw invalid }
            return .alert(old, new)
        }
        func name(_ start: Int) throws -> String {
            let value = words.dropFirst(start).joined(separator: " ")
            guard (1...100).contains(value.count), value == value.trimmingCharacters(in: .whitespacesAndNewlines),
                  value.rangeOfCharacter(from: .controlCharacters) == nil, !value.hasPrefix("@"),
                  !roles.contains(where: { $0.name.caseInsensitiveCompare(value) == .orderedSame }) else { throw invalid }
            return value
        }
        if words[0] == "role" && words[1] == "create" { return .create(try name(2)) }
        guard words.count >= 4 else { throw invalid }
        let roleID = ["member", "category"].contains(words[0]) ? words[3] : id
        guard let role = roles.first(where: { $0.id == roleID }), !role.managed,
              let bits = UInt64(role.permissions), bits & DiscordPermissionCatalog.administrator == 0 else {
            throw ControlError("Unknown, managed and administrator roles are protected.")
        }
        if let permission = ChannelPermission(rawValue: words[0]), words.count == 4,
           let channel = channels.first(where: { $0.id == words[1] && [0, 2, 5, 13, 15, 16].contains($0.type) }) {
            if permission == .connect && (!channel.isVoice || roleID == guild) {
                throw ControlError("Connect requires a voice or stage channel and an ordinary role.")
            }
            let old = channel.permission_overwrites.first { $0.type == 0 && $0.id == roleID }
            guard var allow = UInt64(old?.allow ?? "0"), var deny = UInt64(old?.deny ?? "0") else { throw invalid }
            allow &= ~permission.bit
            deny &= ~permission.bit
            switch words[3] {
            case permission.enable where roleID != guild: allow |= permission.bit
            case permission.disable: deny |= permission.bit
            case "inherit" where roleID != guild: break
            default: throw invalid
            }
            let next = Overwrite(id: roleID, type: 0, allow: String(allow), deny: String(deny))
            guard next != old, old != nil || words[3] != "inherit" else { throw invalid }
            return permission == .connect ? .connect(channel, role, next) : .visibility(channel, role, next)
        }
        guard roleID != guild else { throw ControlError("The default role is protected.") }
        if words[0] == "category", words[1] == "archive", words.count == 4 {
            return .archive(try Archive(in: self, categoryID: id, reader: role))
        }
        if words[0] == "role" {
            if words[1] == "rename" { return .rename(role, try name(3)) }
            if words[1] == "trim", words.count == 4, let mask = UInt64(words[3]), bits & mask != 0 {
                return .trim(role, bits & ~mask)
            }
        }
        if words[0] == "member", words.count == 4, ["add", "remove"].contains(words[1]),
           let member = members?.first(where: { $0.user.id == id && $0.user.bot != true && $0.user.id != bot }) {
            let add = words[1] == "add"
            guard member.roles.contains(roleID) != add else {
                throw ControlError(add ? "Member already has this role." : "Member does not have this role.")
            }
            // Revoking an ordinary role can also revoke a channel's Create Invite
            // grant. Never grant it on assignment or permit elevated server roles.
            let channelBits = Self.memberBits | (add ? 0 : 1)
            guard bits & ~Self.memberBits == 0 else {
                throw ControlError("Role grants protected server permissions.")
            }
            for channel in channels {
                for entry in channel.permission_overwrites where entry.type == 0 && entry.id == roleID {
                    guard let grant = UInt64(entry.allow), grant & ~channelBits == 0 else {
                        throw ControlError("Role grants protected channel permissions in channel \(channel.id).")
                    }
                }
            }
            return .member(member, role, add)
        }
        throw invalid
    }

    private static let memberBits: UInt64 = [6, 9, 10, 11, 14, 15, 16, 18, 20, 21, 25, 26, 31, 32, 35, 36, 37, 38, 39, 42, 45, 46, 49, 50]
        .reduce(0) { $0 | 1 << $1 }
}

extension ManagementInventory {
    /// A fixed policy, never caller-supplied masks or a list of arbitrary channels.
    struct Archive: Equatable, Sendable {
        let everyone: Role
        let category: Channel
        let children: [Channel]
        let reader: Role
        let overwrites: [Overwrite]

        // View, invitations and channel administration. Messages, reactions,
        // pins, threads (including replies), voice messages, polls and apps.
        private static let denied: UInt64 = [
            10, 0, 4, 28, 29,
            11, 12, 6, 13, 51, 34, 35, 36, 38, 46, 49, 31, 39, 50
        ].reduce(0) { $0 | 1 << $1 }

        fileprivate init(in inventory: ManagementInventory, categoryID: String, reader: Role) throws {
            guard let category = inventory.channels.first(where: { $0.id == categoryID && $0.type == 4 }) else {
                throw ControlError("Choose a category from this server.")
            }
            let children = inventory.channels.filter { $0.parent_id == categoryID }
            guard !children.isEmpty, children.allSatisfy({ $0.type == 0 || $0.type == 5 }) else {
                throw ControlError("Archive requires a nonempty category containing only text or announcement channels.")
            }
            guard let everyone = inventory.roles.first(where: { $0.id == inventory.guild }),
                  let bits = UInt64(everyone.permissions), bits & DiscordPermissionCatalog.administrator == 0 else {
                throw ControlError("Cannot restrict this category while @everyone has Administrator or its permissions are unknown.")
            }
            self.everyone = everyone
            self.category = category
            self.children = children
            self.reader = reader
            overwrites = [
                Overwrite(id: inventory.guild, type: 0, allow: "0", deny: String(Self.denied)),
                Overwrite(id: reader.id, type: 0, allow: String((1 << 10) | (1 << 16)), deny: "0")
            ].sorted { $0.id < $1.id }
            guard ([category] + children).contains(where: { $0.permission_overwrites != overwrites }) else {
                throw ControlError("The category and all its channels already match this read-only archive.")
            }
        }

        var detail: String {
            "Archive \(category.name) (\(category.id)) and sync \(children.count) channels. "
                + "Only \(reader.name) (\(reader.id)) gets read-only access to existing history. Owner and administrators retain full access. "
                + "Replace all role and individual overrides, including custom channel exceptions."
        }

        var previewLines: [String] {
            [detail] + ([category] + children).map { channel in
                let previous = channel.permission_overwrites
                let action: String
                if previous == overwrites {
                    action = "already matches"
                } else if previous == category.permission_overwrites {
                    action = "update"
                } else {
                    action = "replace custom rules"
                }
                let targets = previous.map { "\($0.type == 0 ? "role" : "member") \($0.id)" }.joined(separator: ", ")
                return "\(channel.name) (\(channel.id)) · \(action) [\(targets)]"
            }
        }

        /// Discord propagates category edits to synced channels. Accept that
        /// result, but never overwrite a moved, newly added or edited child.
        func pending(in live: ManagementInventory, completed: Set<String>) throws -> [Channel] {
            let stale = ControlError("Archive targets or permissions changed. Check the current channels and preview again.")
            let current = live.channels.filter { $0.parent_id == category.id }
            guard live.guild == everyone.id, live.roles.contains(everyone), live.roles.contains(reader),
                  let parent = live.channels.first(where: { $0.id == category.id }),
                  current.count == children.count else { throw stale }
            var remaining: [Channel] = []
            for (original, actual) in zip([category] + children, [parent] + current) {
                var expected = original
                expected.permission_overwrites = overwrites
                if actual == expected { continue }
                guard original == actual, !completed.contains(original.id) else { throw stale }
                remaining.append(original)
            }
            return remaining
        }
    }
}

private enum ChannelPermission: String {
    case view = "visibility"
    case connect

    var bit: UInt64 { self == .view ? 1 << 10 : 1 << 20 }
    var enable: String { self == .view ? "show" : "allow" }
    var disable: String { self == .view ? "hide" : "deny" }
    var title: String { self == .view ? "View Channel" : "Connect" }
}

private extension ManagementInventory.Channel {
    var isVoice: Bool { type == 2 || type == 13 }

    func preview(_ role: ManagementInventory.Role, _ next: ManagementInventory.Overwrite, permission: ChannelPermission) -> String {
        let old = permission_overwrites.first { $0.id == role.id && $0.type == 0 }
        let enabled = (UInt64(next.allow) ?? 0) & permission.bit != 0
        let action = enabled ? "Allow" : (UInt64(next.deny) ?? 0) & permission.bit != 0 ? "Deny" : "Inherit"
        var text = "\(action) \(permission.title) for \(role.name) (\(role.id)) in \(name) (\(id)). "
            + "Allow \(old?.allow ?? "0") → \(next.allow), deny \(old?.deny ?? "0") → \(next.deny)"
        if isVoice && enabled {
            text += permission == .view
                ? ". Joining also requires Connect. Review with connect \(id) \(role.id) allow"
                : ". Members also need View Channel to join."
        }
        return text
    }
}
