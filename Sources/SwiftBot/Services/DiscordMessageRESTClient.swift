import Foundation

struct DiscordMessageRESTClient {
    static let defaultRestBase = URL(string: "https://discord.com/api/v10")!

    let restBase: URL
    private let transport: DiscordRESTTransport

    init(
        session: URLSession,
        restBase: URL = DiscordMessageRESTClient.defaultRestBase,
        limiter: DiscordRateLimiter = .shared, writePermit: DiscordWritePermit? = nil
    ) {
        self.restBase = restBase
        self.transport = DiscordRESTTransport(session: session, limiter: limiter, writePermit: writePermit)
    }

    // One nonce per logical Create Message, including multipart. All explicit
    // rate-limit retries reuse the encoded request. Keep caller-supplied IDs.
    static func messageWithNonce(_ payload: [String: Any]) -> [String: Any] {
        var result = payload
        if result["nonce"] == nil || result["nonce"] is NSNull {
            result["nonce"] = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24))
        }
        result["enforce_nonce"] = true
        return result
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
        guard let payload = try JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        req.httpBody = try Self.encodeJSONObject(Self.messageWithNonce(payload))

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

    /// Up to 100 of the people who reacted with one emoji ("😂" or "name:id").
    func fetchReactionUsers(channelId: String, messageId: String, emoji: String, isSuper: Bool, token: String) async throws -> [[String: DiscordJSON]] {
        let url = restBase.appendingPathComponent("channels/\(channelId)/messages/\(messageId)/reactions/\(emoji)")
            .appending(queryItems: [URLQueryItem(name: "limit", value: "100"), URLQueryItem(name: "type", value: isSuper ? "1" : "0")])
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to fetch who reacted"]
            )
        }
        return try JSONDecoder().decode([[String: DiscordJSON]].self, from: data)
    }

    func addReaction(channelId: String, messageId: String, emoji: String, token: String) async throws {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/messages/\(messageId)/reactions/\(emoji)/@me"))
        req.httpMethod = "PUT"
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "DiscordService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to add reaction"])
        }
    }

    func removeOwnReaction(channelId: String, messageId: String, emoji: String, token: String) async throws {
        var req = URLRequest(url: restBase.appendingPathComponent("channels/\(channelId)/messages/\(messageId)/reactions/\(emoji)/@me"))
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

    struct GuildEmojiRecord: Decodable, Sendable {
        struct Creator: Decodable, Sendable {
            let id: String
            let username: String?
            let globalName: String?

            enum CodingKeys: String, CodingKey {
                case id, username
                case globalName = "global_name"
            }
        }
        let id: String
        let name: String?
        let animated: Bool?
        let managed: Bool?
        let available: Bool?
        let user: Creator?
    }

    struct GuildSoundboardSoundRecord: Decodable, Sendable {
        let soundID: String
        let name: String
        let volume: Double
        let emojiID: String?
        let emojiName: String?
        let available: Bool?
        let user: GuildEmojiRecord.Creator?

        enum CodingKeys: String, CodingKey {
            case soundID = "sound_id"
            case name, volume
            case emojiID = "emoji_id"
            case emojiName = "emoji_name"
            case available, user
        }
    }

    struct GuildExpressionsInventory: Sendable {
        let emojis: [GuildEmojiRecord]
        let sounds: [GuildSoundboardSoundRecord]
        let staticEmojiLimit: Int
        let animatedEmojiLimit: Int
        let soundboardLimit: Int
        var soundboardAvailable = true
    }

    func fetchGuildExpressionsInventory(guildID: String, token: String) async throws -> GuildExpressionsInventory {
        async let guildDataTask = expressionRequest(method: "GET", path: "guilds/\(guildID)", token: token)
        async let emojisDataTask = expressionRequest(method: "GET", path: "guilds/\(guildID)/emojis", token: token)
        async let soundsDataTask = try? await expressionRequest(method: "GET", path: "guilds/\(guildID)/soundboard-sounds", token: token)

        let guildDetails = (try? JSONSerialization.jsonObject(with: await guildDataTask) as? [String: Any]) ?? [:]
        let tier = min(max(guildDetails["premium_tier"] as? Int ?? 0, 0), 3)
        let features = guildDetails["features"] as? [String] ?? []
        let baseEmojiLimit = [50, 100, 150, 250][tier]
        let emojiLimit = features.contains("MORE_EMOJI") ? max(baseEmojiLimit, 200) : baseEmojiLimit
        let soundboardLimit = [8, 24, 36, 48][tier]

        let emojis = try JSONDecoder().decode([GuildEmojiRecord].self, from: await emojisDataTask)
        // An unreadable inventory is not an empty soundboard. Keep emoji management available.
        struct SoundboardResponse: Decodable { let items: [GuildSoundboardSoundRecord] }
        let sounds = (await soundsDataTask).flatMap { try? JSONDecoder().decode(SoundboardResponse.self, from: $0).items }
        return GuildExpressionsInventory(
            emojis: emojis,
            sounds: sounds ?? [],
            staticEmojiLimit: emojiLimit,
            animatedEmojiLimit: emojiLimit,
            soundboardLimit: soundboardLimit,
            soundboardAvailable: sounds != nil
        )
    }

    func renameGuildEmoji(guildID: String, emojiID: String, name: String, token: String,
                          canSend: @escaping @Sendable () async -> Bool) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["name": name])
        _ = try await expressionRequest(method: "PATCH", path: "guilds/\(guildID)/emojis/\(emojiID)", token: token, body: body, canSend: canSend)
    }

    func deleteGuildEmoji(guildID: String, emojiID: String, token: String,
                          canSend: @escaping @Sendable () async -> Bool) async throws {
        _ = try await expressionRequest(method: "DELETE", path: "guilds/\(guildID)/emojis/\(emojiID)", token: token, canSend: canSend)
    }

    func updateGuildSoundboardSound(guildID: String, soundID: String, name: String, volume: Double, token: String,
                                    canSend: @escaping @Sendable () async -> Bool) async throws {
        let clampedVolume = min(max(volume, 0), 1)
        let body = try JSONSerialization.data(withJSONObject: ["name": name, "volume": clampedVolume])
        _ = try await expressionRequest(method: "PATCH", path: "guilds/\(guildID)/soundboard-sounds/\(soundID)", token: token, body: body, canSend: canSend)
    }

    func deleteGuildSoundboardSound(guildID: String, soundID: String, token: String,
                                    canSend: @escaping @Sendable () async -> Bool) async throws {
        _ = try await expressionRequest(method: "DELETE", path: "guilds/\(guildID)/soundboard-sounds/\(soundID)", token: token, canSend: canSend)
    }

    func downloadExpressionAsset(from urlString: String, maxBytes: Int, session: URLSession? = nil) async throws -> (data: Data, mimeType: String) {
        do {
            return try await ExpressionTransport.discordAsset(urlString, maxBytes: maxBytes, session: session)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw NSError(domain: "Expressions", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Could not download and verify the Discord expression. Refresh and try again."
            ])
        }
    }

    @discardableResult
    func createGuildEmoji(guildID: String, name: String, imageData: Data, mimeType: String, token: String,
                          canSend: @escaping @Sendable () async -> Bool) async throws -> String? {
        let resolvedMime = mimeType.isEmpty ? "image/png" : mimeType
        let dataURI = "data:\(resolvedMime);base64,\(imageData.base64EncodedString())"
        let body = try JSONSerialization.data(withJSONObject: ["name": name, "image": dataURI, "roles": []])
        let data = try await expressionRequest(method: "POST", path: "guilds/\(guildID)/emojis", token: token, body: body, canSend: canSend)
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
        return obj?["id"] as? String
    }

    @discardableResult
    func createGuildSoundboardSound(guildID: String, name: String, soundData: Data, mimeType: String, volume: Double,
                                    emojiID: String?, emojiName: String?, token: String,
                                    canSend: @escaping @Sendable () async -> Bool) async throws -> String? {
        let resolvedMime = mimeType.isEmpty ? "audio/ogg" : mimeType
        let dataURI = "data:\(resolvedMime);base64,\(soundData.base64EncodedString())"
        var payload: [String: Any] = [
            "name": name,
            "sound": dataURI,
            "volume": min(max(volume, 0), 1)
        ]
        if let emojiID, !emojiID.isEmpty {
            payload["emoji_id"] = emojiID
        } else if let emojiName, !emojiName.isEmpty {
            payload["emoji_name"] = emojiName
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await expressionRequest(method: "POST", path: "guilds/\(guildID)/soundboard-sounds", token: token, body: body, canSend: canSend)
        let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
        return obj?["sound_id"] as? String
    }

    // Only expose Discord's validation message for known soundboard fields.
    // Never forward the full response, which can include submitted data.
    private static func soundboardRejection(_ data: Data) -> String {
        let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let fields = body?["errors"] as? [String: Any]
        func detail(_ value: Any?) -> String? {
            guard let text = value as? String, !text.isEmpty, text.utf8.count <= 240,
                  !text.lowercased().contains("base64,") else { return nil }
            return text
        }
        func exceedsDuration(_ error: [String: Any]) -> Bool {
            let code = (error["code"] as? String)?.uppercased() ?? ""
            let message = detail(error["message"])?.lowercased() ?? ""
            return code.hasSuffix("SOUND_TOO_LONG") || code.hasSuffix("DURATION_TOO_LONG")
                || message.contains("sound is too long") || message.contains("audio is too long")
                || message.contains("duration is too long") || message.contains("5.2 seconds")
                || message.contains("5200 ms") || message.contains("5200 milliseconds")
        }
        if let sound = fields?["sound"] as? [String: Any],
           let errors = sound["_errors"] as? [[String: Any]], errors.contains(where: exceedsDuration) {
            return ExpressionVaultStore.soundTooLong
        }
        if let body, exceedsDuration(body) { return ExpressionVaultStore.soundTooLong }
        for (key, label) in [("sound", "Audio"), ("name", "Name"), ("emoji_name", "Emoji"),
                             ("emoji_id", "Emoji"), ("volume", "Volume")] {
            if let field = fields?[key] as? [String: Any],
               let errors = field["_errors"] as? [[String: Any]],
               let reason = detail(errors.first?["message"]) {
                return "Discord rejected the sound (400). \(label) — \(reason)"
            }
        }
        return "Discord rejected the sound (400). " + (detail(body?["message"]) ?? "Check the clip, name and emoji.")
    }

    private func expressionRequest(method: String, path: String, token: String, body: Data? = nil,
                                   canSend: (@Sendable () async -> Bool)? = nil) async throws -> Data {
        var request = URLRequest(url: restBase.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if method != "GET" {
            request.setValue("SwiftBot Expressions manager", forHTTPHeaderField: "X-Audit-Log-Reason")
        }
        let (data, response) = try await transport.perform(request, canSend: canSend)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let message: String
            switch code {
            case 400 where method == "POST" && path.hasSuffix("/soundboard-sounds"):
                message = Self.soundboardRejection(data)
            case 403: message = "SwiftBot is missing Manage Expressions permission in this server."
            case 404: message = "That expression no longer exists on Discord."
            case 429: message = "Discord rate-limited this request. Try again in a moment."
            default: message = "Discord returned an error (\(code))."
            }
            throw NSError(domain: "Expressions", code: code, userInfo: [NSLocalizedDescriptionKey: message])
        }
        return data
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

        let payloadData = try JSONSerialization.data(withJSONObject: method == "POST" ? Self.messageWithNonce(payload) : payload)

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
