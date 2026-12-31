import Foundation

/// No public raw REST primitive. Only typed changes prepared from the scoped
/// Discord inventory reach these routes. Never return tokens or response bodies.
struct ManagementDiscordClient: Sendable {
    private let grant: ManagementGrant
    private let bot: String
    private let token: String
    private let transport: DiscordRESTTransport

    init(grant: ManagementGrant, bot: String, token: String, session: URLSession, permit: DiscordWritePermit) {
        self.grant = grant
        self.bot = bot
        self.token = token
        transport = DiscordRESTTransport(session: session, limiter: .shared, writePermit: permit, additionalCheck: {
            grant.permits(try? permit.capture())
        })
    }

    private func request(_ method: String, path: String, params: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        var url = DiscordGuildRESTClient.defaultRestBase.appendingPathComponent(path)
        if !params.isEmpty { url.append(queryItems: params) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = method
        request.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        if method != "GET" {
            request.setValue("SwiftBot%20temporary%20management", forHTTPHeaderField: "X-Audit-Log-Reason")
        }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await transport.perform(request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 403, method != "GET", path.contains("/roles/") {
                throw ControlError("Discord denied the change (HTTP 403). Check Manage Roles and whether SwiftBot’s highest role is above the target role.")
            }
            if status == 403, path.contains("/permissions/") {
                throw ControlError("Discord denied the channel override (HTTP 403). Check Manage Roles and SwiftBot’s permissions in this channel.")
            }
            throw ControlError("Discord returned HTTP \(status). Check the live state before retrying.")
        }
        return data
    }

    func snapshot(includeMembers: Bool) async throws -> ManagementInventory {
        typealias Inventory = ManagementInventory
        let prefix = "guilds/\(grant.guild)"
        let decoder = JSONDecoder()
        let roles = try decoder.decode([Inventory.Role].self, from: await request("GET", path: "\(prefix)/roles"))
        let channels = try decoder.decode([Inventory.Channel].self, from: await request("GET", path: "\(prefix)/channels"))
        guard roles.contains(where: { $0.id == grant.guild }) else { throw ControlError("Incomplete server data.") }
        var members: [Inventory.Member] = []
        if includeMembers {
            repeat {
                var params = [URLQueryItem(name: "limit", value: "1000")]
                if let last = members.last { params.append(URLQueryItem(name: "after", value: last.user.id)) }
                let page = try decoder.decode([Inventory.Member].self, from: await request("GET", path: "\(prefix)/members", params: params))
                members.append(contentsOf: page)
                if page.count < 1_000 { break }
                guard members.count < 20_000 else { throw ControlError("Member snapshot limit reached. Use roles or channels instead.") }
            } while true
        }
        return Inventory(guild: grant.guild, bot: bot, roles: roles, channels: channels, members: includeMembers ? members : nil)
    }

    /// Recheck on preview and apply. A bot's own roles can change even when
    /// the role definitions and positions returned by Discord are unchanged.
    func checkRoleAuthority(for change: ManagementInventory.Change, in snapshot: ManagementInventory) async throws {
        let target: ManagementInventory.Role?
        switch change {
        case .member(_, let role, _), .rename(let role, _), .trim(let role, _): target = role
        case .create, .archive: target = nil
        case .visibility, .connect, .alert: return
        }
        let member: ManagementInventory.Member
        if let current = snapshot.members?.first(where: { $0.user.id == bot }) {
            member = current
        } else {
            let data = try await request("GET", path: "guilds/\(grant.guild)/members/\(bot)")
            member = try JSONDecoder().decode(ManagementInventory.Member.self, from: data)
        }
        guard member.user.id == bot, snapshot.guild == grant.guild else { throw ControlError.closed }
        let held = snapshot.roles.filter { $0.id == grant.guild || member.roles.contains($0.id) }
        let permissions = held.reduce(UInt64(0)) { $0 | (UInt64($1.permissions) ?? 0) }
        if case .archive = change {
            // This policy removes all bot-specific access and denies channel
            // management. Only an administrator can still inspect every child.
            guard permissions & DiscordPermissionCatalog.administrator != 0 else {
                throw ControlError("SwiftBot needs Administrator to retain access and verify all channels after archiving.")
            }
            return
        }
        guard permissions & (DiscordPermissionCatalog.administrator | (1 << 28)) != 0 else {
            throw ControlError("SwiftBot needs Manage Roles on this server.")
        }
        // At an equal position Discord puts the older (smaller) snowflake higher.
        if let target, !held.contains(where: { role in
            if role.position != target.position { return role.position > target.position }
            guard let lhs = UInt64(role.id), let rhs = UInt64(target.id) else { return false }
            return lhs < rhs
        }) {
            throw ControlError("SwiftBot’s highest role must be above the target role (\(target.id)). Check the saved Discord role order.")
        }
    }

    func apply(_ change: ManagementInventory.Change) async throws {
        guard grant.writable else { throw ControlError("This session is read-only.") }
        let prefix = "guilds/\(grant.guild)"
        let encoder = JSONEncoder()
        switch change {
        case .create(let name):
            _ = try await request("POST", path: "\(prefix)/roles", body: encoder.encode(["name": name, "permissions": "0"]))
        case .rename(let role, let name):
            _ = try await request("PATCH", path: "\(prefix)/roles/\(role.id)", body: encoder.encode(["name": name]))
        case .trim(let role, let bits):
            _ = try await request("PATCH", path: "\(prefix)/roles/\(role.id)", body: encoder.encode(["permissions": String(bits)]))
        case .member(let person, let role, let add):
            _ = try await request(add ? "PUT" : "DELETE", path: "\(prefix)/members/\(person.user.id)/roles/\(role.id)")
        case .visibility(let channel, let role, let overwrite), .connect(let channel, let role, let overwrite):
            struct Body: Encodable {
                let allow: String
                let deny: String
                let type = 0
            }
            let body = Body(allow: overwrite.allow, deny: overwrite.deny)
            _ = try await request("PUT", path: "channels/\(channel.id)/permissions/\(role.id)", body: encoder.encode(body))
        case .archive(let archive):
            try await applyArchive(archive)
        case .alert:
            throw ControlError("Voice alerts are local changes.")
        }
    }

    private func applyArchive(_ archive: ManagementInventory.Archive) async throws {
        guard archive.everyone.id == grant.guild else { throw ControlError.closed }
        let body = try JSONEncoder().encode(["permission_overwrites": archive.overwrites])
        var completed = Set<String>()
        var attempted = false
        do {
            while true {
                var live = try await snapshot(includeMembers: false)
                live.sortForReview()
                try await checkRoleAuthority(for: .archive(archive), in: live)
                let remaining = try archive.pending(in: live, completed: completed)
                guard let target = remaining.first else { return }
                // Record both automatic propagation and explicit writes. Never
                // retry a PATCH if the next read fails to confirm its result.
                completed = Set(([archive.category] + archive.children).map(\.id))
                    .subtracting(remaining.dropFirst().map(\.id))
                attempted = true
                _ = try await request("PATCH", path: "channels/\(target.id)", body: body)
            }
        } catch where attempted {
            let reason = (error as? ControlError)?.message ?? "Could not confirm the Discord response."
            throw ControlError("Archive may be partially applied. Inspect channels before a new preview. \(reason)")
        }
    }
}
