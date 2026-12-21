import Foundation

/// Encode on the producing actor. Only immutable JSON crosses to DiscordService.
struct DiscordCommandPayload: Sendable {
    let data: Data

    init(_ definitions: [[String: Any]]) throws {
        guard JSONSerialization.isValidJSONObject(definitions) else { throw CocoaError(.propertyListWriteInvalid) }
        data = try JSONSerialization.data(withJSONObject: definitions)
    }
}

struct DiscordInteractionRESTClient {
    let restBase: URL
    private let transport: DiscordRESTTransport
    private static let webhookSession = OutboundURLValidator.makeNoRedirectSession(timeoutInterval: 15)

    init(session: URLSession, restBase: URL, limiter: DiscordRateLimiter = .shared, writePermit: DiscordWritePermit? = nil) {
        self.restBase = restBase
        self.transport = DiscordRESTTransport(session: session, limiter: limiter, writePermit: writePermit)
    }

    func registerGlobalApplicationCommands(
        applicationID: String,
        commands: DiscordCommandPayload,
        token: String
    ) async throws {
        let trimmedAppID = applicationID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAppID.isEmpty else { return }
        var req = URLRequest(url: restBase.appendingPathComponent("applications/\(trimmedAppID)/commands"))
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = commands.data
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [
                    NSLocalizedDescriptionKey: "Failed to register slash commands",
                    "responseBody": String(data: data, encoding: .utf8) ?? ""
                ]
            )
        }
    }

    func registerGuildApplicationCommands(
        applicationID: String,
        guildID: String,
        commands: DiscordCommandPayload,
        token: String
    ) async throws {
        let trimmedAppID = applicationID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedGuildID = guildID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAppID.isEmpty, !trimmedGuildID.isEmpty else { return }
        var req = URLRequest(url: restBase.appendingPathComponent("applications/\(trimmedAppID)/guilds/\(trimmedGuildID)/commands"))
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        req.httpBody = commands.data
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [
                    NSLocalizedDescriptionKey: "Failed to register guild slash commands",
                    "responseBody": String(data: data, encoding: .utf8) ?? ""
                ]
            )
        }
    }

    func respondToInteraction(
        interactionID: String,
        interactionToken: String,
        payload: [String: Any]
    ) async throws {
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        try await respondToInteraction(
            interactionID: interactionID,
            interactionToken: interactionToken,
            payloadData: payloadData
        )
    }

    func respondToInteraction(
        interactionID: String,
        interactionToken: String,
        payloadData: Data
    ) async throws {
        var req = URLRequest(url: restBase.appendingPathComponent("interactions/\(interactionID)/\(interactionToken)/callback"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = payloadData
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [
                    NSLocalizedDescriptionKey: "Failed to respond to interaction",
                    "responseBody": String(data: data, encoding: .utf8) ?? ""
                ]
            )
        }
    }

    func editOriginalInteractionResponse(
        applicationID: String,
        interactionToken: String,
        payload: [String: Any]
    ) async throws {
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        try await editOriginalInteractionResponse(
            applicationID: applicationID,
            interactionToken: interactionToken,
            payloadData: payloadData
        )
    }

    func editOriginalInteractionResponse(
        applicationID: String,
        interactionToken: String,
        payloadData: Data
    ) async throws {
        var req = URLRequest(url: restBase.appendingPathComponent("webhooks/\(applicationID)/\(interactionToken)/messages/@original"))
        req.httpMethod = "PATCH"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = payloadData
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [
                    NSLocalizedDescriptionKey: "Failed to edit interaction response",
                    "responseBody": String(data: data, encoding: .utf8) ?? ""
                ]
            )
        }
    }

    /// Fetches the message an interaction response produced, so callers can act
    /// on it afterwards — creating a thread on it, for instance. The interaction
    /// response itself returns no body, so the id is only reachable this way.
    /// Returns `nil` if the response has no usable id yet.
    func fetchOriginalInteractionResponse(
        applicationID: String,
        interactionToken: String
    ) async throws -> (messageID: String, channelID: String)? {
        var req = URLRequest(url: restBase.appendingPathComponent("webhooks/\(applicationID)/\(interactionToken)/messages/@original"))
        req.httpMethod = "GET"
        let (data, response) = try await transport.perform(req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(
                domain: "DiscordService",
                code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                userInfo: [
                    NSLocalizedDescriptionKey: "Failed to fetch interaction response",
                    "responseBody": String(data: data, encoding: .utf8) ?? ""
                ]
            )
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let messageID = json["id"] as? String, !messageID.isEmpty,
              let channelID = json["channel_id"] as? String, !channelID.isEmpty else {
            return nil
        }
        return (messageID, channelID)
    }

    func sendWebhook(url: String, content: String) async throws {
        try await deliverWebhook(content: content, session: Self.webhookSession) {
            try OutboundURLValidator.validatePublicHTTPSURL(url, resolveDNS: true)
        }
    }

    // Capture before DNS. External endpoints must never enter Discord's bucket
    // cache or replay loop, even if they return a Discord-shaped 429.
    func deliverWebhook(content: String, session: URLSession, resolve: () throws -> URL) async throws {
        guard let permit = transport.writePermit else { throw CancellationError() }
        let generation = try permit.capture()
        let webhookUrl = try resolve()
        var req = URLRequest(url: webhookUrl)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["content": content])

        let (_, response) = try await permit.send(req, session: session, generation: generation)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "DiscordService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to send webhook"])
        }
    }
}
