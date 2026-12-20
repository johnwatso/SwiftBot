import Foundation
import OSLog

actor DiscordGatewayConnection {
    struct ReconnectDiagnostic: Sendable, Equatable {
        let at: Date
        let generation: Int
        let delaySeconds: Int
        let closeCode: Int?
        let reason: String
    }

    protocol Socket: AnyObject, Sendable {
        var closeCode: URLSessionWebSocketTask.CloseCode { get }
        func resume()
        func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
        func receive() async throws -> URLSessionWebSocketTask.Message
        func send(_ message: URLSessionWebSocketTask.Message) async throws
    }

    struct Dependencies {
        var socketFactory: @Sendable (URLSession, URL) async -> any Socket = { session, url in
            URLSessionGatewaySocket(task: session.webSocketTask(with: url))
        }
        var decodePayload: @Sendable (String) -> GatewayPayload? = { text in
            try? JSONDecoder().decode(GatewayPayload.self, from: Data(text.utf8))
        }
        var encodeJSON: @Sendable ([String: Any]) throws -> Data = { dictionary in
            try JSONSerialization.data(withJSONObject: dictionary)
        }
        var dateProvider: @Sendable () -> Date = { Date() }
        var sleep: @Sendable (UInt64) async -> Void = { nanoseconds in
            try? await Task.sleep(nanoseconds: nanoseconds)
        }
        /// A small random spread keeps multiple bots from reconnecting in
        /// lockstep after a shared gateway or network interruption.
        var reconnectJitter: @Sendable (Int) -> Int = { baseDelaySeconds in
            Int.random(in: 0...max(1, baseDelaySeconds / 4))
        }
        /// Discord's remaining IDENTIFY budget. Nil when it can't be read.
        var sessionStartLimit: @Sendable (URLSession, String) async -> SessionStartLimit? = { session, token in
            await DiscordGatewayConnection.fetchSessionStartLimit(session: session, token: token)
        }
    }

    /// `session_start_limit` from `GET /gateway/bot`. Discord counts it per bot
    /// token, so it includes IDENTIFY calls made by any other Mac using the token.
    struct SessionStartLimit: Sendable, Equatable {
        let remaining: Int
        let resetAfterSeconds: Int

        init(remaining: Int, resetAfterSeconds: Int) {
            self.remaining = remaining
            self.resetAfterSeconds = resetAfterSeconds
        }

        init?(gatewayBotResponse data: Data) {
            struct Response: Decodable {
                struct Limit: Decodable {
                    let remaining: Int
                    let reset_after: Int
                }
                let session_start_limit: Limit
            }
            guard let limit = (try? JSONDecoder().decode(Response.self, from: data))?.session_start_limit else {
                return nil
            }
            remaining = limit.remaining
            resetAfterSeconds = max(1, (limit.reset_after + 999) / 1000)
        }
    }

    /// Exceeding the IDENTIFY limit ends every session and resets the bot token.
    /// Staying offline until the limit resets is the safer failure.
    private static let sessionStartReserve = 20

    private static let logger = Logger(subsystem: "com.swiftbot", category: "discord.gateway")

    private let session: URLSession
    private let gatewayURL: URL
    private let dependencies: Dependencies

    /// Codes for a socket that ended cleanly: 1000 is a normal close, and 1001
    /// ("going away") is what Discord sends whenever it cycles a gateway host.
    /// Neither says anything is wrong with this bot.
    private static let cleanCloseCodes: Set<Int> = [1000, 1001]

    private var socket: (any Socket)?
    private var heartbeatTask: Task<Void, Never>?
    private var heartbeatSentAt: Date?
    private var awaitingScheduledHeartbeatAck = false
    private var dispatchQueue: AsyncStream<GatewayPayload>.Continuation?
    private var dispatchTask: Task<Void, Never>?
    private var receiveTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var heartbeatInterval: UInt64 = 41_250_000_000
    private var sequence: Int?
    private var sessionId: String?
    private var botToken: String?
    private var reconnectAttempts = 0
    private var userInitiatedDisconnect = false
    private var connectionGeneration = 0
    private var presenceReady = false
    private var lastPresenceText = DiscordBotPresence.idle
    private var initialStatus: @Sendable () async -> String = { DiscordBotPresence.idle }
    /// Set only for a replacement socket that can preserve the prior Discord
    /// session. A successful RESUME keeps the bot's voice state intact, so
    /// users do not see a leave/join notification during a brief WS drop.
    private var resumeOnHelloGeneration: Int?

    private var onPayload: (@Sendable (GatewayPayload) async -> Void)?
    private var onConnectionState: ((BotStatus) async -> Void)?
    private var onHeartbeatLatency: ((Int) async -> Void)?
    private var onGatewayClose: ((Int) async -> Void)?
    private var onReconnectDiagnostic: ((ReconnectDiagnostic) async -> Void)?

    init(
        session: URLSession,
        gatewayURL: URL,
        dependencies: Dependencies = Dependencies()
    ) {
        self.session = session
        self.gatewayURL = gatewayURL
        self.dependencies = dependencies
    }

    func setOnPayload(_ handler: @escaping @Sendable (GatewayPayload) async -> Void) {
        onPayload = handler
    }

    func setOnConnectionState(_ handler: @escaping (BotStatus) async -> Void) {
        onConnectionState = handler
    }

    func setOnHeartbeatLatency(_ handler: @escaping (Int) async -> Void) {
        onHeartbeatLatency = handler
    }

    func setOnGatewayClose(_ handler: @escaping (Int) async -> Void) {
        onGatewayClose = handler
    }

    func setOnReconnectDiagnostic(_ handler: @escaping (ReconnectDiagnostic) async -> Void) {
        onReconnectDiagnostic = handler
    }

    func connect(token: String, initialStatus: @escaping @Sendable () async -> String = { DiscordBotPresence.idle }) async {
        let normalizedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedToken.isEmpty else {
            await onConnectionState?(.stopped)
            return
        }

        receiveTask?.cancel()
        await stopDispatching()
        let (events, continuation) = AsyncStream.makeStream(of: GatewayPayload.self, bufferingPolicy: .bufferingOldest(512))
        dispatchQueue = continuation
        dispatchTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { break }
                await self?.onPayload?(event)
            }
        }
        self.initialStatus = initialStatus
        userInitiatedDisconnect = false
        reconnectTask?.cancel()
        _ = await reconnectTask?.value
        reconnectTask = nil
        reconnectAttempts = 0
        botToken = normalizedToken
        sequence = nil
        sessionId = nil
        resumeOnHelloGeneration = nil
        Self.logger.info("Gateway connect initiated (pid \(ProcessInfo.processInfo.processIdentifier))")
        await openGatewayConnection(token: normalizedToken, isReconnect: false)
    }

    private func stopDispatching() async {
        dispatchQueue?.finish()
        dispatchQueue = nil
        let previous = dispatchTask
        dispatchTask = nil
        previous?.cancel()
        await previous?.value
    }

    func disconnect() async {
        Self.logger.info("Gateway disconnect requested (user-initiated)")
        userInitiatedDisconnect = true
        presenceReady = false
        await stopDispatching()
        reconnectTask?.cancel()
        _ = await reconnectTask?.value
        reconnectTask = nil
        heartbeatTask?.cancel()
        _ = await heartbeatTask?.value
        heartbeatTask = nil
        receiveTask?.cancel()
        _ = await receiveTask?.value
        receiveTask = nil
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        botToken = nil
        sequence = nil
        sessionId = nil
        resumeOnHelloGeneration = nil
        await onConnectionState?(.stopped)
    }

    /// Send Voice State Update (op 4) to join or leave a voice channel.
    /// Pass `channelID: nil` to leave the current voice channel.
    func sendVoiceStateUpdate(guildID: String, channelID: String?, selfMute: Bool = false, selfDeaf: Bool = true,
                              canWrite: @Sendable () -> Bool) async -> Bool {
        let payload: [String: Any] = [
            "op": 4,
            "d": [
                "guild_id": guildID,
                "channel_id": channelID as Any? ?? NSNull(),
                "self_mute": selfMute,
                "self_deaf": selfDeaf
            ]
        ]
        return await sendRaw(payload, canWrite: canWrite)
    }

    private static func presence(_ text: String) -> [String: Any] {
        [
            "since": NSNull(),
            "activities": [["name": "Custom Status", "type": 4, "state": text]],
            "status": "online",
            "afk": false
        ]
    }

    func sendPresence(text: String, canWrite: @Sendable () -> Bool) async {
        guard presenceReady, text != lastPresenceText else { return }
        let generation = connectionGeneration
        let sent = await sendRaw(["op": 3, "d": Self.presence(text)], canWrite: canWrite)
        if sent, generation == connectionGeneration {
            lastPresenceText = text
        }
    }

    private func receiveLoop(token: String, generation: Int) async {
        while !Task.isCancelled, let socket {
            do {
                let message = try await socket.receive()
                guard case .string(let text) = message,
                      let payload = dependencies.decodePayload(text)
                else { continue }

                guard !Task.isCancelled, generation == connectionGeneration else {
                    Self.logger.debug("Ignoring message for stale generation \(generation)")
                    break
                }

                // Only dispatch events enter application code. Keep ACKs and other
                // gateway controls moving while a rule waits on an external service.
                if payload.op == 0 {
                    guard let dispatchQueue else { return }
                    if case .dropped = dispatchQueue.yield(payload) {
                        // Resume from the last accepted sequence so the dropped event can be replayed.
                        await scheduleReconnect(reason: "Gateway event queue is full")
                        return
                    }
                }
                sequence = payload.s ?? sequence
                if payload.t == "READY",
                   case let .object(readyMap)? = payload.d,
                   case let .string(readySessionId)? = readyMap["session_id"] {
                    sessionId = readySessionId
                }

                await handleGatewayPayload(payload, token: token, generation: generation)
            } catch {
                let closeRawValue = socket.closeCode.rawValue
                if generation == connectionGeneration {
                    // Only a live socket's close says anything about the bot's health.
                    // A stale generation is a socket we replaced ourselves, and it always
                    // reports "going away" — surfacing that pinned the dashboard to
                    // "Action Required" for the rest of the process lifetime.
                    if closeRawValue > 0, !Self.cleanCloseCodes.contains(closeRawValue) {
                        await onGatewayClose?(closeRawValue)
                    }
                    if ConnectionDiagnostics.isUnrecoverableGatewayCloseCode(closeRawValue) {
                        await stopAfterRejection(closeCode: closeRawValue)
                    } else {
                        await scheduleReconnect(
                            reason: "Gateway receive failed: \(error.localizedDescription)",
                            closeCode: closeRawValue > 0 ? closeRawValue : nil
                        )
                    }
                } else {
                    Self.logger.debug("Old receive loop error ignored (generation \(generation) != current \(self.connectionGeneration))")
                }
                break
            }
        }
    }

    private func handleGatewayPayload(_ payload: GatewayPayload, token: String, generation: Int) async {
        guard generation == connectionGeneration else {
            Self.logger.debug("Ignoring payload for stale generation \(generation)")
            return
        }

        switch payload.op {
        case 10:
            if case let .object(hello)? = payload.d {
                let milliseconds: Double
                switch hello["heartbeat_interval"] {
                case .int(let value): milliseconds = Double(value)
                case .double(let value): milliseconds = value
                default: milliseconds = 0
                }
                if let interval = UInt64(exactly: (milliseconds * 1_000_000).rounded()), interval > 0 {
                    heartbeatInterval = interval
                }
            }
            reconnectTask?.cancel()
            _ = await reconnectTask?.value
            reconnectTask = nil
            if resumeOnHelloGeneration == generation,
               let sessionId,
               let sequence {
                let didSendResume = await resume(token: token, sessionId: sessionId, sequence: sequence)
                if !didSendResume {
                    await scheduleReconnect(reason: "Gateway RESUME send failed")
                    return
                }
            } else {
                guard await mayIdentify(token: token, generation: generation) else { return }
                guard await identify(token: token) else {
                    await scheduleReconnect(reason: "Gateway IDENTIFY send failed")
                    return
                }
            }
            await startHeartbeat()
        case 1:
            await sendHeartbeat()
        case 7:
            await scheduleReconnect(reason: "Gateway requested reconnect (op 7)")
        case 9:
            // Discord rejected the resumable session. The next IDENTIFY must
            // be fresh; retaining its sequence/session ID would make every
            // following reconnect retry the same invalid resume. Reconnecting
            // applies backoff: identifying straight away could loop on repeated
            // rejections and spend the daily IDENTIFY limit.
            resumeOnHelloGeneration = nil
            sequence = nil
            sessionId = nil
            await scheduleReconnect(reason: "Gateway invalidated the session (op 9)")
        case 11:
            awaitingScheduledHeartbeatAck = false
            if let sent = heartbeatSentAt {
                let latencyMs = max(
                    1,
                    Int((dependencies.dateProvider().timeIntervalSince(sent) * 1000).rounded())
                )
                heartbeatSentAt = nil
                await onHeartbeatLatency?(latencyMs)
            }
        default:
            if payload.t == "READY" || payload.t == "RESUMED" {
                presenceReady = true
                resumeOnHelloGeneration = nil
                reconnectAttempts = 0
                await onConnectionState?(.running)
            }
        }
    }

    private func openGatewayConnection(token: String, isReconnect: Bool) async {
        presenceReady = false
        awaitingScheduledHeartbeatAck = false
        heartbeatSentAt = nil
        connectionGeneration += 1
        let generation = connectionGeneration
        resumeOnHelloGeneration = isReconnect && sessionId != nil && sequence != nil
            ? generation
            : nil

        Self.logger.info("Opening gateway connection (generation \(generation), reconnect: \(isReconnect))")

        if isReconnect {
            await onConnectionState?(.reconnecting)
        } else {
            await onConnectionState?(.connecting)
        }

        // Cancel and await old tasks to prevent overlapping sockets and CFNetwork races
        heartbeatTask?.cancel()
        _ = await heartbeatTask?.value
        heartbeatTask = nil

        receiveTask?.cancel()
        _ = await receiveTask?.value
        receiveTask = nil

        if let oldSocket = socket {
            Self.logger.debug("Cancelling old socket (generation \(generation - 1))")
            oldSocket.cancel(with: .goingAway, reason: nil)
            socket = nil
        }

        let nextSocket = await dependencies.socketFactory(session, gatewayURL)
        socket = nextSocket
        nextSocket.resume()
        Self.logger.debug("New socket resumed (generation \(generation))")
        receiveTask = Task { [generation] in
            await self.receiveLoop(token: token, generation: generation)
        }
    }

    /// Whether a fresh IDENTIFY may be sent. When Discord's budget is nearly
    /// spent, this closes the socket and waits for the budget to reset.
    private func mayIdentify(token: String, generation: Int) async -> Bool {
        let limit = await dependencies.sessionStartLimit(session, token)
        guard generation == connectionGeneration, !userInitiatedDisconnect else { return false }
        guard let limit, limit.remaining <= Self.sessionStartReserve else { return true }
        await scheduleReconnect(
            reason: "Discord IDENTIFY limit nearly reached (\(limit.remaining) left)",
            minimumDelaySeconds: limit.resetAfterSeconds
        )
        socket?.cancel(with: .goingAway, reason: nil)
        return false
    }

    private static func fetchSessionStartLimit(session: URLSession, token: String) async -> SessionStartLimit? {
        guard let url = URL(string: "https://discord.com/api/v10/gateway/bot") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.setValue("Bot \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return SessionStartLimit(gatewayBotResponse: data)
    }

    /// Discord says not to reconnect after these closes, and each retry would
    /// spend IDENTIFY budget on a rejection that can't change. Nothing here
    /// suspends before the state is cleared, so a new `connect` can't be undone.
    private func stopAfterRejection(closeCode: Int) async {
        presenceReady = false
        Self.logger.error("Gateway rejected with close code \(closeCode); not reconnecting")
        dispatchTask?.cancel()
        dispatchQueue?.finish()
        reconnectTask?.cancel()
        reconnectTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        botToken = nil
        sequence = nil
        sessionId = nil
        resumeOnHelloGeneration = nil
        await onConnectionState?(.stopped)
    }

    private func scheduleReconnect(reason: String, closeCode: Int? = nil, minimumDelaySeconds: Int = 0) async {
        guard !userInitiatedDisconnect else { return }
        guard reconnectTask == nil else { return }
        guard let token = botToken, !token.isEmpty else { return }

        presenceReady = false
        reconnectAttempts += 1
        let baseDelaySeconds = min(30, 1 << min(reconnectAttempts, 5))
        let delaySeconds = max(minimumDelaySeconds, baseDelaySeconds + max(0, dependencies.reconnectJitter(baseDelaySeconds)))
        let generation = connectionGeneration
        await onConnectionState?(.reconnecting)
        await onReconnectDiagnostic?(ReconnectDiagnostic(
            at: dependencies.dateProvider(),
            generation: generation,
            delaySeconds: delaySeconds,
            closeCode: closeCode,
            reason: reason
        ))

        Self.logger.info("Scheduling reconnect in \(delaySeconds)s (generation \(generation), reason: \(reason))")

        reconnectTask = Task { [weak self] in
            guard let self else { return }
            await self.dependencies.sleep(UInt64(delaySeconds) * 1_000_000_000)
            guard !Task.isCancelled else {
                Self.logger.debug("Reconnect task cancelled (generation \(generation))")
                return
            }
            await self.reconnectTaskDidFire(token: token, generation: generation)
        }
    }

    private func reconnectTaskDidFire(token: String, generation: Int) async {
        reconnectTask = nil
        guard !userInitiatedDisconnect else { return }
        guard botToken == token else { return }
        guard generation == connectionGeneration else {
            Self.logger.info("Stale reconnect dropped (generation \(generation) != current \(self.connectionGeneration))")
            return
        }
        Self.logger.info("Reconnect firing (generation \(generation))")
        await openGatewayConnection(token: token, isReconnect: true)
    }

    private func startHeartbeat() async {
        heartbeatTask?.cancel()
        _ = await heartbeatTask?.value
        heartbeatTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: heartbeatInterval)
                guard !Task.isCancelled else { return }
                if awaitingScheduledHeartbeatAck {
                    await scheduleReconnect(reason: "Gateway heartbeat was not acknowledged")
                    return
                }
                awaitingScheduledHeartbeatAck = true
                await sendHeartbeat()
            }
        }
    }

    private func sendHeartbeat() async {
        heartbeatSentAt = dependencies.dateProvider()
        let payload: [String: Any] = ["op": 1, "d": sequence as Any]
        if !(await sendRaw(payload)), !Task.isCancelled {
            await scheduleReconnect(reason: "Gateway heartbeat send failed")
        }
    }

    private func identify(token: String) async -> Bool {
        // A fresh session starts with the latest saved fallback. RESUME keeps
        // the previous status until the next activity check.
        let generation = connectionGeneration
        let greeting = await initialStatus()
        guard generation == connectionGeneration, !userInitiatedDisconnect, !Task.isCancelled else { return false }
        lastPresenceText = greeting
        // GUILDS, MEMBERS*, MODERATION, EXPRESSIONS, INVITES, VOICE_STATES,
        // PRESENCES*, MESSAGES, MESSAGE_REACTIONS, MESSAGE_TYPING, DIRECT_MESSAGES,
        // DM_REACTIONS, MESSAGE_CONTENT*, SCHEDULED_EVENTS, MESSAGE_POLLS
        // (* privileged). Everything past what features use feeds the Rewind
        // server journal.
        let intents = 16_891_855
        let identify: [String: Any] = [
            "token": token,
            "intents": intents,
            "properties": ["$os": "macOS", "$browser": "SwiftBot", "$device": "SwiftBot"],
            "presence": Self.presence(greeting)
        ]
        return await sendRaw(["op": 2, "d": identify])
    }

    @discardableResult
    private func resume(token: String, sessionId: String, sequence: Int) async -> Bool {
        await sendRaw([
            "op": 6,
            "d": [
                "token": token,
                "session_id": sessionId,
                "seq": sequence
            ]
        ])
    }

    @discardableResult
    private func sendRaw(_ dictionary: [String: Any], canWrite: @Sendable () -> Bool = { true }) async -> Bool {
        guard let socket else {
            Self.logger.warning("Gateway send skipped: socket is not connected")
            return false
        }
        do {
            let data = try dependencies.encodeJSON(dictionary)
            if let text = String(data: data, encoding: .utf8) {
                guard !Task.isCancelled, canWrite() else { return false }
                try await socket.send(.string(text))
                return !Task.isCancelled && canWrite()
            }
        } catch {
            Self.logger.warning("Gateway send failed: \(error.localizedDescription)")
        }
        return false
    }
}

final class URLSessionGatewaySocket: DiscordGatewayConnection.Socket, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) {
        self.task = task
    }

    var closeCode: URLSessionWebSocketTask.CloseCode {
        task.closeCode
    }

    func resume() {
        task.resume()
    }

    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        task.cancel(with: closeCode, reason: reason)
    }

    func receive() async throws -> URLSessionWebSocketTask.Message {
        try await task.receive()
    }

    func send(_ message: URLSessionWebSocketTask.Message) async throws {
        try await task.send(message)
    }
}
