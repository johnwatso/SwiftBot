import Foundation

struct DiscordIdentityRESTClient: Sendable {
    struct UserIdentity: Sendable, Equatable {
        let id: String
        let username: String
        let globalName: String?
        let avatarHash: String?

        var displayName: String {
            let cleaned = globalName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return cleaned.isEmpty ? username : cleaned
        }
    }

    static let defaultRestBase = URL(string: "https://discord.com/api/v10")!

    let restBase: URL
    private let transport: DiscordRESTTransport
    /// Probe/validation calls use the short-timeout session but share the same
    /// bucket bookkeeping, so a token check still learns from its headers.
    private let identityTransport: DiscordRESTTransport

    init(
        session: URLSession,
        identitySession: URLSession,
        restBase: URL = DiscordIdentityRESTClient.defaultRestBase,
        limiter: DiscordRateLimiter = .shared, writePermit: DiscordWritePermit? = nil
    ) {
        self.restBase = restBase
        self.transport = DiscordRESTTransport(session: session, limiter: limiter, writePermit: writePermit)
        self.identityTransport = DiscordRESTTransport(session: identitySession, limiter: limiter)
    }

    func validateBotTokenRich(_ token: String) async -> DiscordService.TokenValidationResult {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return DiscordService.TokenValidationResult(
                isValid: false,
                userId: nil,
                username: nil,
                discriminator: nil,
                avatarURL: nil,
                errorCategory: .invalidToken,
                errorMessage: "Token is empty."
            )
        }

        var req = URLRequest(url: restBase.appendingPathComponent("users/@me"))
        req.httpMethod = "GET"
        req.setValue("Bot \(trimmed)", forHTTPHeaderField: "Authorization")

        do {
            let (data, response) = try await identityTransport.perform(req)
            guard let http = response as? HTTPURLResponse else {
                return .failure(.networkFailure)
            }

            switch http.statusCode {
            case 200..<300:
                let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let userId = json?["id"] as? String
                let username = json?["username"] as? String
                let discriminator = json?["discriminator"] as? String
                let avatarHash = json?["avatar"] as? String
                let avatarURL: URL?
                if let userId, let avatarHash, !avatarHash.isEmpty {
                    avatarURL = URL(string: "https://cdn.discordapp.com/avatars/\(userId)/\(avatarHash).png")
                } else {
                    avatarURL = nil
                }
                return DiscordService.TokenValidationResult(
                    isValid: true,
                    userId: userId,
                    username: username,
                    discriminator: discriminator,
                    avatarURL: avatarURL,
                    errorCategory: nil,
                    errorMessage: "Valid token"
                )
            case 401:
                return .failure(.invalidToken)
            case 429:
                return .failure(.rateLimited)
            default:
                return .failure(.serverError(http.statusCode))
            }
        } catch {
            return .failure(.networkFailure)
        }
    }

    func validateBotToken(_ token: String) async -> (isValid: Bool, message: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (false, "Token is empty.")
        }

        var req = URLRequest(url: restBase.appendingPathComponent("users/@me"))
        req.httpMethod = "GET"
        req.setValue("Bot \(trimmed)", forHTTPHeaderField: "Authorization")

        do {
            let (data, response) = try await transport.perform(req)
            guard let http = response as? HTTPURLResponse else {
                return (false, "Discord returned an invalid response.")
            }
            if (200..<300).contains(http.statusCode) {
                return (true, "Valid token")
            }
            if http.statusCode == 401 {
                return (false, "Unauthorized (401). Token is invalid or revoked.")
            }
            let body = String(data: data, encoding: .utf8) ?? ""
            if body.isEmpty {
                return (false, "Discord API returned HTTP \(http.statusCode).")
            }
            return (false, "Discord API returned HTTP \(http.statusCode): \(body)")
        } catch {
            return (false, "Token validation request failed: \(error.localizedDescription)")
        }
    }

    func resolveClientID(token: String) async -> String? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var req = URLRequest(url: restBase.appendingPathComponent("oauth2/applications/@me"))
        req.httpMethod = "GET"
        req.setValue("Bot \(trimmed)", forHTTPHeaderField: "Authorization")

        do {
            let (data, response) = try await identityTransport.perform(req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let appID = json["id"] as? String else {
                return nil
            }
            return appID
        } catch {
            return nil
        }
    }

    func restHealthProbe(token: String) async -> (isOK: Bool, httpStatus: Int?, rateLimitRemaining: Int?) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (false, nil, nil) }
        var req = URLRequest(url: restBase.appendingPathComponent("users/@me"))
        req.setValue("Bot \(trimmed)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 10
        do {
            let (_, response) = try await identityTransport.perform(req, reserveSlot: false)
            guard let http = response as? HTTPURLResponse else { return (false, nil, nil) }
            let remaining = (http.value(forHTTPHeaderField: "X-RateLimit-Remaining"))
                .flatMap { Int($0) }
            return (http.statusCode == 200, http.statusCode, remaining)
        } catch {
            return (false, nil, nil)
        }
    }

    func fetchBotGuilds(token: String) async -> [String]? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var req = URLRequest(url: restBase.appendingPathComponent("users/@me/guilds"))
        req.httpMethod = "GET"
        req.setValue("Bot \(trimmed)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 10

        do {
            let (data, response) = try await identityTransport.perform(req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            struct Guild: Decodable { let id: String }
            return try JSONDecoder().decode([Guild].self, from: data).map(\.id)
        } catch {
            return nil
        }
    }

    /// Resolves one Discord account directly from the REST API. Gateway caches
    /// are intentionally opportunistic, so a registered SwiftMiner user may
    /// have a known name but no avatar hash after SwiftBot restarts.
    func fetchUser(userID: String, token: String) async -> UserIdentity? {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUserID = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty, !trimmedUserID.isEmpty else { return nil }

        var request = URLRequest(
            url: restBase
                .appendingPathComponent("users")
                .appendingPathComponent(trimmedUserID)
        )
        request.httpMethod = "GET"
        request.setValue("Bot \(trimmedToken)", forHTTPHeaderField: "Authorization")
        // SwiftMiner's companion lookup has a five-second budget. Keep this
        // request inside it so a failed Discord lookup can fall back cleanly.
        request.timeoutInterval = 4

        struct Payload: Decodable {
            let id: String
            let username: String
            let globalName: String?
            let avatar: String?

            enum CodingKeys: String, CodingKey {
                case id
                case username
                case globalName = "global_name"
                case avatar
            }
        }

        do {
            let (data, response) = try await transport.perform(request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
                return nil
            }
            return UserIdentity(
                id: payload.id,
                username: payload.username,
                globalName: payload.globalName,
                avatarHash: payload.avatar?.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } catch {
            return nil
        }
    }
}
