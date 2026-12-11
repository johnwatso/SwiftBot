import Foundation

struct DiscordMessageRESTClient {
    static let defaultRestBase = URL(string: "https://discord.com/api/v10")!

    let restBase: URL
    private let transport: DiscordRESTTransport

    init(
        session: URLSession,
        restBase: URL = DiscordMessageRESTClient.defaultRestBase,
        limiter: DiscordRateLimiter = .shared
    ) {
        self.restBase = restBase
        self.transport = DiscordRESTTransport(session: session, limiter: limiter)
    }

    func sendMessage(channelId: String, content: String, token: String) async throws {
        let payloadData = try Self.encodeJSONObject(["content": content])
        _ = try await sendMessage(channelId: channelId, payloadData: payloadData, token: token)
    }

    func sendMessageReturningID(channelId: String, content: String, token: String) async throws -> String {
        let payloadData = try Self.encodeJSONObject(["content": content])
        return try await sendMessageReturningID(channelId: channelId, payloadData: payloadData, token: token)
    }

    func sendMessageReturningID(channelId: String, payload: [String: Any], token: String) async throws -> String {
        let payloadData = try Self.encodeJSONObject(payload)
        return try await sendMessageReturningID(channelId: channelId, payloadData: payloadData, token: token)
    }

    func sendMessageReturningID(channelId: String, payloadData: Data, token: String) async throws -> String {
        let response = try await sendMessage(channelId: channelId, payloadData: payloadData, token: token)
        guard let data = response.responseBody.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(DiscordRESTMessageEnvelope.self, from: data) else {
            throw NSError(
                domain: "DiscordService",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to parse Discord message id"]
            )
        }
        return decoded.id
    }

    @discardableResult
    func sendMessage(
        channelId: String,
        payload: [String: Any],
        token: String
    ) async throws -> (statusCode: Int, responseBody: String) {
        let payloadData = try Self.encodeJSONObject(payload)
        return try await sendMessage(channelId: channelId, payloadData: payloadData, token: token)
    }

    @discardableResult
    func sendMessage(
        channelId: String,
        payloadData: Data,
        token: String
    ) async throws -> (statusCode: Int, responseBody: String) {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/messages"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = payloadData

        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(
                domain: "DiscordService",
                code: -1,
                userInfo: [
                    NSLocalizedDescriptionKey: "Invalid response",
                    "statusCode": -1,
                    "responseBody": ""
                ]
            )
        }

        let responseBody = String(data: data, encoding: .utf8) ?? ""

        if http.statusCode == 429 {
            throw NSError(
                domain: "DiscordService",
                code: 429,
                userInfo: [
                    NSLocalizedDescriptionKey: "Rate limited",
                    "statusCode": http.statusCode,
                    "responseBody": responseBody
                ]
            )
        }
        guard (200..<300).contains(http.statusCode) else {
            throw NSError(
                domain: "DiscordService",
                code: http.statusCode,
                userInfo: [
                    NSLocalizedDescriptionKey: "Failed to send message",
                    "statusCode": http.statusCode,
                    "responseBody": responseBody
                ]
            )
        }
        return (http.statusCode, responseBody)
    }

    func editMessage(channelId: String, messageId: String, content: String, token: String) async throws {
        let payloadData = try Self.encodeJSONObject(["content": content])
        try await editMessage(channelId: channelId, messageId: messageId, payloadData: payloadData, token: token)
    }

    func editMessage(channelId: String, messageId: String, payload: [String: Any], token: String) async throws {
        let payloadData = try Self.encodeJSONObject(payload)
        try await editMessage(channelId: channelId, messageId: messageId, payloadData: payloadData, token: token)
    }

    func editMessage(channelId: String, messageId: String, payloadData: Data, token: String) async throws {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/messages/\(messageId)"))
        req.httpMethod = "PATCH"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = payloadData
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to edit message", "responseBody": responseBody]
            )
        }
    }

    private static func encodeJSONObject(_ payload: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: payload)
    }

    func fetchMessage(channelId: String, messageId: String, token: String) async throws -> [String: DiscordJSON] {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/messages/\(messageId)"))
        req.httpMethod = "GET"
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to fetch message", "responseBody": responseBody]
            )
        }
        return try JSONDecoder().decode([String: DiscordJSON].self, from: data)
    }

    func fetchRecentMessages(channelId: String, limit: Int, token: String, before: String? = nil) async throws -> [[String: DiscordJSON]] {
        var components = URLComponents(url: restBase.appendingPathComponent("channels/\(channelId)/messages"), resolvingAgainstBaseURL: false)
        var items = [URLQueryItem(name: "limit", value: String(max(1, min(100, limit))))]
        if let before, !before.isEmpty {
            items.append(URLQueryItem(name: "before", value: before))
        }
        components?.queryItems = items
        guard let url = components?.url else {
            throw NSError(domain: "DiscordService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid messages URL"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to fetch recent messages", "responseBody": responseBody]
            )
        }
        return try JSONDecoder().decode([[String: DiscordJSON]].self, from: data)
    }

    func addReaction(channelId: String, messageId: String, emoji: String, token: String) async throws {
        let encodedEmoji = emoji.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? emoji
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/messages/\(messageId)/reactions/\(encodedEmoji)/@me"))
        req.httpMethod = "PUT"
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "DiscordService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to add reaction"])
        }
    }

    func removeOwnReaction(channelId: String, messageId: String, emoji: String, token: String) async throws {
        let encodedEmoji = emoji.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? emoji
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/messages/\(messageId)/reactions/\(encodedEmoji)/@me"))
        req.httpMethod = "DELETE"
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to remove reaction", "responseBody": responseBody]
            )
        }
    }

    func pinMessage(channelId: String, messageId: String, token: String) async throws {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/pins/\(messageId)"))
        req.httpMethod = "PUT"
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to pin message", "responseBody": responseBody]
            )
        }
    }

    func unpinMessage(channelId: String, messageId: String, token: String) async throws {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/pins/\(messageId)"))
        req.httpMethod = "DELETE"
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to unpin message", "responseBody": responseBody]
            )
        }
    }

    func createThreadFromMessage(channelId: String, messageId: String, name: String, token: String) async throws -> String {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/messages/\(messageId)/threads"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "name": name,
            "auto_archive_duration": 1440
        ])
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to create thread", "responseBody": responseBody]
            )
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["id"] as? String,
              !id.isEmpty else {
            throw NSError(domain: "DiscordService", code: -2, userInfo: [NSLocalizedDescriptionKey: "Failed to parse thread id"])
        }
        return id
    }

    /// Archives or reopens a thread. Archiving collapses it out of the channel
    /// list without destroying anything — Discord reopens it automatically if
    /// someone posts again.
    func setThreadArchived(threadId: String, archived: Bool, token: String) async throws {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(threadId)"))
        req.httpMethod = "PATCH"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["archived": archived])
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to set thread archived state", "responseBody": responseBody]
            )
        }
    }

    @discardableResult
    func sendMessageWithImage(
        channelId: String,
        content: String,
        imageData: Data,
        filename: String,
        token: String
    ) async throws -> String {
        let url = restBase.appendingPathComponent("channels/\(channelId)/messages")
        return try await sendMultipartImage(
            url: url,
            method: "POST",
            content: content,
            imageData: imageData,
            filename: filename,
            token: token
        )
    }

    /// Sends a message whose JSON `payload` (embeds, content, allowed_mentions,
    /// …) references an uploaded file via `attachment://<filename>`. The file is
    /// attached as `files[0]` and registered in the payload's `attachments`.
    @discardableResult
    func sendMessageWithEmbedImage(
        channelId: String,
        payload: [String: Any],
        imageData: Data,
        filename: String,
        token: String
    ) async throws -> String {
        let url = restBase.appendingPathComponent("channels/\(channelId)/messages")
        var merged = payload
        merged["attachments"] = [["id": "0", "filename": filename]]
        return try await sendMultipartPayload(
            url: url,
            method: "POST",
            payload: merged,
            imageData: imageData,
            filename: filename,
            token: token
        )
    }

    func editMessageWithImage(
        channelId: String,
        messageId: String,
        content: String,
        imageData: Data,
        filename: String,
        token: String
    ) async throws {
        let url = restBase.appendingPathComponent("channels/\(channelId)/messages/\(messageId)")
        _ = try await sendMultipartImage(
            url: url,
            method: "PATCH",
            content: content,
            imageData: imageData,
            filename: filename,
            token: token
        )
    }

    func triggerTyping(channelId: String, token: String) async {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/typing"))
        req.httpMethod = "POST"
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        _ = try? await transport.perform(req)
    }

    func deleteMessage(channelId: String, messageId: String, token: String, canSend: (@Sendable () async -> Bool)? = nil) async throws {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/messages/\(messageId)"))
        req.httpMethod = "DELETE"
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.perform(req, canSend: canSend)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to delete message", "responseBody": responseBody]
            )
        }
    }

    /// Fetch a guild's custom emoji as `(name, id, animated)` tuples, so callers
    /// can convert `:name:` shorthand into the `<:name:id>` token bots must use.
    func fetchGuildEmojis(guildId: String, token: String) async throws -> [(name: String, id: String, animated: Bool)] {
        var req = URLRequest(url: restBase.appendingPathComponent("guilds/\(guildId)/emojis"))
        req.httpMethod = "GET"
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to fetch guild emojis", "responseBody": responseBody]
            )
        }
        guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr.compactMap { obj in
            guard let name = obj["name"] as? String, let id = obj["id"] as? String else { return nil }
            return (name, id, (obj["animated"] as? Bool) ?? false)
        }
    }

    struct RankEmoji: Decodable, Sendable {
        struct Creator: Decodable, Sendable { let id: String }
        let id: String
        let name: String?
        let user: Creator?
        let animated: Bool?
        let managed: Bool?
        let available: Bool?
        let roles: [String]?
    }

    func rankEmojiInventory(guildID: String, token: String) async throws -> [RankEmoji] {
        let data = try await rankEmojiRequest(path: "guilds/\(guildID)/emojis", token: token)
        return try JSONDecoder().decode([RankEmoji].self, from: data)
    }

    /// Permission and capacity checks happen before the first create. A retry
    /// re-lists and reuses the bot's existing names; no emojis are ever deleted.
    func installFinalsRankEmojis(guildID: String, images: [String: Data], token: String,
                                 canSend: @escaping @Sendable () async -> Bool) async throws -> [String: String] {
        func failure(_ message: String) -> NSError { NSError(domain: "RankEmojis", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        let guilds = try JSONSerialization.jsonObject(with: await rankEmojiRequest(path: "users/@me/guilds", token: token)) as? [[String: Any]] ?? []
        guard let guild = guilds.first(where: { $0["id"] as? String == guildID }),
              let raw = guild["permissions"] as? String, let permissions = UInt64(raw),
              permissions & (1 << 43) != 0 || permissions & (1 << 3) != 0 else {
            throw failure("SwiftBot needs Create Expressions permission in this server.")
        }
        let identity = try JSONSerialization.jsonObject(with: await rankEmojiRequest(path: "users/@me", token: token)) as? [String: Any]
        guard let botID = identity?["id"] as? String else { throw failure("Could not identify the bot account.") }
        let details = try JSONSerialization.jsonObject(with: await rankEmojiRequest(path: "guilds/\(guildID)", token: token)) as? [String: Any] ?? [:]
        let tier = details["premium_tier"] as? Int ?? 0
        let capacity = [50, 100, 150, 250][min(max(tier, 0), 3)]
        let featureCapacity = (details["features"] as? [String] ?? []).contains("MORE_EMOJI") ? 200 : 0
        let inventory = try await rankEmojiInventory(guildID: guildID, token: token)
        var result: [String: String] = [:]
        for name in images.keys {
            let named = inventory.filter { $0.name == name }
            if let emoji = named.first(where: { $0.user?.id == botID && $0.animated != true && $0.managed != true && $0.available != false && ($0.roles ?? []).isEmpty }) {
                result[name] = "<:\(name):\(emoji.id)>"
            } else if !named.isEmpty {
                throw failure("Emoji \(name) already exists but is not an unrestricted SwiftBot badge. It was left unchanged.")
            }
        }
        let missing = images.keys.filter { result[$0] == nil }.sorted()
        let used = inventory.filter { $0.animated != true }.count
        guard used + missing.count <= max(capacity, featureCapacity) else {
            throw failure("Not enough emoji slots. SwiftBot needs \(missing.count) free static slots; no emojis were removed.")
        }
        for name in missing {
            guard let image = images[name], image.count <= 256 * 1024 else { throw failure("Rank image exceeds Discord's size limit.") }
            let body = try JSONSerialization.data(withJSONObject: ["name": name, "image": "data:image/png;base64," + image.base64EncodedString(), "roles": []])
            // On an ambiguous network failure, stop. A subsequent explicit install
            // re-lists the server rather than blindly repeating the create.
            let data = try await rankEmojiRequest(path: "guilds/\(guildID)/emojis", token: token, body: body, canSend: canSend)
            let created = try JSONDecoder().decode(RankEmoji.self, from: data)
            result[name] = "<:\(name):\(created.id)>"
        }
        return result
    }

    private func rankEmojiRequest(path: String, token: String, body: Data? = nil,
                                  canSend: (@Sendable () async -> Bool)? = nil) async throws -> Data {
        var request = URLRequest(url: restBase.appendingPathComponent(path))
        request.httpMethod = body == nil ? "GET" : "POST"
        request.timeoutInterval = 20
        request.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("SwiftBot rank badge installation", forHTTPHeaderField: "X-Audit-Log-Reason")
        }
        let (data, response) = try await transport.perform(request, canSend: canSend)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let reason = code == 403 ? "Create Expressions permission is missing." : code == 429 ? "Discord rate-limited emoji installation. Try again later; existing badges will be reused." : "Discord could not complete emoji installation (\(code)). Retry to resume missing badges."
            throw NSError(domain: "RankEmojis", code: code, userInfo: [NSLocalizedDescriptionKey: reason])
        }
        return data
    }

    /// Bulk-delete 2–100 messages in a single request. Discord rejects the
    /// whole batch (400) if any message is older than 14 days or a duplicate,
    /// so the caller must pre-filter to recent, unique IDs.
    func bulkDeleteMessages(channelId: String, messageIds: [String], token: String, canSend: (@Sendable () async -> Bool)? = nil) async throws {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/messages/bulk-delete"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["messages": messageIds])
        let (data, response) = try await transport.perform(req, canSend: canSend)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to bulk-delete messages", "responseBody": responseBody]
            )
        }
    }

    func fetchChannel(channelId: String, token: String) async throws -> [String: DiscordJSON] {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)"))
        req.httpMethod = "GET"
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [
                    NSLocalizedDescriptionKey: "Failed to fetch channel",
                    "statusCode": (response as? HTTPURLResponse)?.statusCode ?? -1,
                    "responseBody": responseBody
                ]
            )
        }
        return try JSONDecoder().decode([String: DiscordJSON].self, from: data)
    }

    func createDirectMessageChannel(userId: String, token: String) async throws -> String {
        var req = URLRequest(url: restBase.appendingPathComponent("users/@me/channels"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["recipient_id": userId])

        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "DiscordService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create DM channel"])
        }

        do {
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let channelId = json["id"] as? String else {
                throw NSError(domain: "DiscordService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create DM channel"])
            }
            return channelId
        } catch {
            throw NSError(domain: "DiscordService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create DM channel"])
        }
    }

    private func sendMultipartImage(
        url: URL,
        method: String,
        content: String,
        imageData: Data,
        filename: String,
        token: String
    ) async throws -> String {
        let payload: [String: Any] = [
            "content": content,
            "attachments": [
                [
                    "id": "0",
                    "filename": filename
                ]
            ]
        ]
        return try await sendMultipartPayload(
            url: url,
            method: method,
            payload: payload,
            imageData: imageData,
            filename: filename,
            token: token
        )
    }

    private func sendMultipartPayload(
        url: URL,
        method: String,
        payload: [String: Any],
        imageData: Data,
        filename: String,
        token: String
    ) async throws -> String {
        let boundary = "Boundary-\(UUID().uuidString)"
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 90
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let payloadData = try JSONSerialization.data(withJSONObject: payload)

        var body = Data()
        func appendString(_ value: String) {
            body.append(Data(value.utf8))
        }

        appendString("--\(boundary)\r\n")
        appendString("Content-Disposition: form-data; name=\"payload_json\"\r\n\r\n")
        body.append(payloadData)
        appendString("\r\n")

        appendString("--\(boundary)\r\n")
        appendString("Content-Disposition: form-data; name=\"files[0]\"; filename=\"\(filename)\"\r\n")
        appendString("Content-Type: image/png\r\n\r\n")
        body.append(imageData)
        appendString("\r\n")
        appendString("--\(boundary)--\r\n")

        req.httpBody = body
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to upload image", "responseBody": responseBody]
            )
        }

        if let decoded = try? JSONDecoder().decode(DiscordRESTMessageEnvelope.self, from: data) {
            return decoded.id
        }
        return ""
    }
}

private struct DiscordRESTMessageEnvelope: Decodable {
    let id: String
}
