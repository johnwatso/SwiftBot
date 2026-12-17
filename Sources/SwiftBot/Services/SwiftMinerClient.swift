import Foundation

struct SwiftMinerUserProjection: Codable, Sendable {
    enum State: String, Codable, Sendable {
        case notConfigured
        case active
        case idle
        case blocked
    }

    struct Account: Codable, Sendable {
        let twitchAccountId: String
        let username: String
    }

    struct Campaign: Codable, Sendable {
        let campaignId: String
        let game: String
        let progress: Progress
        let endsAt: Date?
    }

    struct Progress: Codable, Sendable {
        let current: Int
        let required: Int
        let unit: String
        let pct: Int
    }

    struct RecentCampaign: Codable, Sendable {
        let campaignId: String
        let campaignName: String
        let game: String
        let completedAt: Date?
        let claimedDrops: Int
        let totalDrops: Int
    }

    struct Issue: Codable, Sendable {
        let issueId: String
        let type: String
        let campaignId: String?
        let game: String?
        let message: String
        let action: String
    }

    let discordUserId: String
    let state: State
    let account: Account?
    let activeCampaign: Campaign?
    let recentCompletedCampaigns: [RecentCampaign]?
    let issues: [Issue]
    let priorityGames: [String]?
    let personalPriorityGames: [String]?
}

struct SwiftMinerActivationSession: Codable, Sendable {
    let sessionId: String
    let userCode: String
    let verificationUri: String
    let expiresAt: Date
    let intervalSeconds: Int
}

struct SwiftMinerControlResponse: Codable, Sendable {
    let ok: Bool
    let action: String
    let state: String
    let twitchUsername: String?
    let message: String

    enum CodingKeys: String, CodingKey {
        case ok
        case action
        case state
        case twitchUsername = "twitchUsername"
        case message
    }
}

struct SwiftMinerPriorityUpdateResponse: Codable, Sendable {
    let prioritised: Bool
    let accountId: String
    let gameName: String
    let priorityGames: [String]

    enum CodingKeys: String, CodingKey {
        case prioritised
        case accountId = "account_id"
        case gameName = "game_name"
        case priorityGames = "priority_games"
    }
}

enum SwiftMinerClientError: LocalizedError {
    case disabled
    case invalidBaseURL
    case missingAPIKey
    case http(status: Int, code: String?, message: String?)

    var errorDescription: String? {
        switch self {
        case .disabled:
            return "SwiftMiner integration is disabled."
        case .invalidBaseURL:
            return "SwiftMiner base URL is invalid."
        case .missingAPIKey:
            return "SwiftMiner API key is not configured."
        case .http(let status, let code, let message):
            let detail = message ?? code ?? "Request failed."
            return "SwiftMiner returned \(status): \(detail)"
        }
    }
}

struct SwiftMinerClient {
    private let settings: SwiftMinerSettings
    private let session: URLSession
    private let onContact: (@MainActor @Sendable () -> Void)?
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    init(settings: SwiftMinerSettings, session: URLSession, onContact: (@MainActor @Sendable () -> Void)? = nil) {
        self.onContact = onContact
        self.settings = settings
        self.session = session
    }

    func health() async throws -> Bool {
        let data = try await request(path: "/health", method: "GET", requiresAuth: false)
        return !data.isEmpty
    }

    func registerUser(discordUserId: String) async throws {
        struct Body: Encodable { let discordUserId: String }
        _ = try await request(path: "/v1/users", method: "POST", body: Body(discordUserId: discordUserId))
    }

    func projection(discordUserId: String) async throws -> SwiftMinerUserProjection {
        let data = try await request(path: "/v1/discord/users/\(discordUserId)", method: "GET")
        return try decoder.decode(SwiftMinerUserProjection.self, from: data)
    }

    func startActivation(discordUserId: String) async throws -> SwiftMinerActivationSession {
        let data = try await request(path: "/v1/users/\(discordUserId)/activation", method: "POST")
        return try decoder.decode(SwiftMinerActivationSession.self, from: data)
    }

    func registeredUserIds() async throws -> [String] {
        let data = try await request(path: "/v1/users", method: "GET")
        struct User: Decodable {
            let discordId: String
            enum CodingKeys: String, CodingKey { case discordId = "discord_id" }
        }
        struct Response: Decodable { let users: [User] }
        return try JSONDecoder().decode(Response.self, from: data).users.map(\.discordId)
    }

    func ignoreCampaign(discordUserId: String, campaignId: String, scope: String) async throws {
        struct Body: Encodable { let scope: String }
        _ = try await request(
            path: "/v1/users/\(discordUserId)/campaigns/\(campaignId)/ignore",
            method: "POST",
            body: Body(scope: scope)
        )
    }

    func prioritiseGame(discordUserId: String, accountId: String, gameName: String, gameId: String? = nil) async throws -> SwiftMinerPriorityUpdateResponse {
        struct Body: Encodable {
            let gameId: String?
            let gameName: String
            let placement: String

            enum CodingKeys: String, CodingKey {
                case gameId = "game_id"
                case gameName = "game_name"
                case placement
            }
        }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let encodedAccount = accountId.addingPercentEncoding(withAllowedCharacters: allowed) ?? accountId
        let data = try await request(
            path: "/v1/users/\(discordUserId)/miners/\(encodedAccount)/priorities",
            method: "POST",
            body: Body(gameId: gameId, gameName: gameName, placement: "top")
        )
        return try decoder.decode(SwiftMinerPriorityUpdateResponse.self, from: data)
    }

    /// Replace a miner's personal priority games with the given list (whole-list edit
    /// from the Discord "edit games" modal). Returns the resulting effective list.
    @discardableResult
    func setPriorities(discordUserId: String, accountId: String, games: [String]) async throws -> [String] {
        struct Body: Encodable { let games: [String] }
        struct Response: Decodable {
            let priorityGames: [String]
            enum CodingKeys: String, CodingKey { case priorityGames = "priority_games" }
        }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let encodedAccount = accountId.addingPercentEncoding(withAllowedCharacters: allowed) ?? accountId
        let data = try await request(
            path: "/v1/users/\(discordUserId)/miners/\(encodedAccount)/priorities",
            method: "PUT",
            body: Body(games: games)
        )
        return (try? decoder.decode(Response.self, from: data))?.priorityGames ?? games
    }

    /// Dismiss the "needs linking" warning/DM for a game. Returns whether the
    /// user had any miner the ignore could be applied to.
    @discardableResult
    func ignoreLinkWarning(discordUserId: String, gameName: String) async throws -> Bool {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let encodedGame = gameName.addingPercentEncoding(withAllowedCharacters: allowed) ?? gameName
        let data = try await request(
            path: "/v1/users/\(discordUserId)/link-warnings/\(encodedGame)/ignore",
            method: "POST"
        )
        struct Response: Decodable { let ignored: Bool }
        return (try? decoder.decode(Response.self, from: data))?.ignored ?? true
    }

    @discardableResult
    func pauseLinkWarning(discordUserId: String, gameName: String, days: Int = 7) async throws -> Bool {
        struct Body: Encodable { let days: Int }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        let encodedGame = gameName.addingPercentEncoding(withAllowedCharacters: allowed) ?? gameName
        let data = try await request(
            path: "/v1/users/\(discordUserId)/link-warnings/\(encodedGame)/pause",
            method: "POST",
            body: Body(days: days)
        )
        struct Response: Decodable { let paused: Bool }
        return (try? decoder.decode(Response.self, from: data))?.paused ?? true
    }

    /// Twitch games matching `query`, from SwiftMiner's game directory search.
    func searchGames(query: String) async throws -> [SwiftMinerGameSearchResult] {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        let data = try await request(path: "/v1/games/search?q=\(encoded)", method: "GET")
        return try decoder.decode(SwiftMinerGameSearchResponse.self, from: data).games
    }

    func controlMiner(discordUserId: String, action: String) async throws -> SwiftMinerControlResponse {
        let data = try await request(path: "/v1/users/\(discordUserId)/miner/\(action)", method: "POST")
        return try decoder.decode(SwiftMinerControlResponse.self, from: data)
    }

    private func request<T: Encodable>(
        path: String,
        method: String,
        body: T,
        requiresAuth: Bool = true
    ) async throws -> Data {
        try await request(path: path, method: method, bodyData: try encoder.encode(body), requiresAuth: requiresAuth)
    }

    private func request(
        path: String,
        method: String,
        bodyData: Data? = nil,
        requiresAuth: Bool = true
    ) async throws -> Data {
        guard settings.enabled else { throw SwiftMinerClientError.disabled }
        guard URL(string: settings.normalizedBaseURL) != nil else {
            throw SwiftMinerClientError.invalidBaseURL
        }
        if requiresAuth, settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SwiftMinerClientError.missingAPIKey
        }

        guard let url = URL(string: settings.normalizedBaseURL + "/" + path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) else {
            throw SwiftMinerClientError.invalidBaseURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 10
        if requiresAuth {
            request.setValue("Bot \(settings.apiKey)", forHTTPHeaderField: "Authorization")
        }
        if let bodyData {
            request.httpBody = bodyData
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return data }
        guard (200..<300).contains(http.statusCode) else {
            let envelope = try? JSONDecoder().decode(SwiftMinerErrorEnvelope.self, from: data)
            throw SwiftMinerClientError.http(
                status: http.statusCode,
                code: envelope?.error,
                message: envelope?.message
            )
        }
        if requiresAuth { await onContact?() }
        return data
    }
}

struct SwiftMinerGameSearchResult: Codable, Sendable {
    let id: String
    let name: String
    let boxArtURL: String?
}

private struct SwiftMinerGameSearchResponse: Codable {
    let games: [SwiftMinerGameSearchResult]
}

private struct SwiftMinerErrorEnvelope: Codable {
    let error: String?
    let message: String?
}
