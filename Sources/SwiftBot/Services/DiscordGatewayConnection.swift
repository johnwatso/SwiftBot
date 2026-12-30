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
        func interruptForResume()
        func receive() async throws -> URLSessionWebSocketTask.Message
        func send(_ message: URLSessionWebSocketTask.Message) async throws
    }

    struct Dependencies {
        var helloTimeout: Duration = .seconds(15)
        var readyTimeout: Duration = .seconds(30)
        var firstHeartbeatDelay: @Sendable (UInt64) -> UInt64 = { UInt64.random(in: 0..<$0) }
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
    private var progressTask: Task<Void, Never>?
    private var canAuthenticate: @Sendable () -> Bool = { false }
    private var resumeURL: URL?
    private var tryDefaultGateway = false
    private var ackTimeoutTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var heartbeatSentAt: Date?
    private var awaitingScheduledHeartbeatAck = false
    private var dispatchQueue: AsyncStream<GatewayPayload>.Continuation?
    private var dispatchTask: Task<Void, Never>?
    private var receiveTask: Task<Void, Never>?
    private var schedulingReconnect = false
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

    func connect(
        token: String, initialStatus: @escaping @Sendable () async -> String = { DiscordBotPresence.idle }
    ) async {
        await connect(token: token, canAuthenticate: { true }, initialStatus: initialStatus)
    }

    func connect(
        token: String,
        canAuthenticate: @escaping @Sendable () -> Bool,
        initialStatus: @escaping @Sendable () async -> String = { DiscordBotPresence.idle }
    ) async {
        let normalizedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedToken.isEmpty, canAuthenticate() else {
            await disconnect()
            return
        }
        retireSocket(preserveSession: false)
        let generation = connectionGeneration
        await stopDispatching()
        guard generation == connectionGeneration else { return }
        guard canAuthenticate() else { await disconnect(); return }
        self.canAuthenticate = canAuthenticate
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

    /// Invalidate callbacks before cancelling the transport. URLSession can keep a
    /// receive suspended after Swift task cancellation until the peer closes.
    /// Never wait for that peer (or a blocked send) to authorize a replacement.
    private func retireSocket(preserveSession: Bool) {
        connectionGeneration += 1
        schedulingReconnect = false
        presenceReady = false
        progressTask?.cancel()
        progressTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        ackTimeoutTask?.cancel()
        ackTimeoutTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        let old = socket
        socket = nil
        if preserveSession, sessionId != nil {
            old?.interruptForResume()
        } else {
            old?.cancel(with: .normalClosure, reason: nil)
            forgetSession()
        }
        resumeOnHelloGeneration = nil
        awaitingScheduledHeartbeatAck = false
        heartbeatSentAt = nil
    }

    private func forgetSession() {
        resumeURL = nil
        sequence = nil
        sessionId = nil
        resumeOnHelloGeneration = nil
        tryDefaultGateway = false
    }

    func disconnect() async {
        userInitiatedDisconnect = true
        retireSocket(preserveSession: false)
        let generation = connectionGeneration
        canAuthenticate = { false }
        botToken = nil
        await stopDispatching()
        guard generation == connectionGeneration else { return }
        await onConnectionState?(.stopped)
    }

    private func current(_ generation: Int) -> Bool {
        generation == connectionGeneration && !userInitiatedDisconnect && canAuthenticate()
    }

    // During backoff we only read terminal rejections and session invalidation.
    // A suspended callback must not let a late authentication or voice write through.
    private func acceptingWrites(_ generation: Int) -> Bool {
        current(generation) && !schedulingReconnect && reconnectTask == nil
    }

    private func watchProgress(_ phase: String, timeout: Duration, generation: Int) {
        progressTask?.cancel()
        progressTask = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            await self?.progressExpired(phase, generation: generation)
        }
    }

    private func progressExpired(_ phase: String, generation: Int) async {
        guard !Task.isCancelled, generation == connectionGeneration else { return }
        await scheduleReconnect(reason: "Gateway timed out waiting for \(phase)", transportFailed: true)
    }

    /// Carry the negotiated version and encoding to Discord's own resume host.
    /// Never send credentials to an arbitrary origin supplied by a payload.
    private func validatedResumeURL(_ value: DiscordJSON?) -> URL? {
        guard gatewayURL.host == "gateway.discord.gg",
              case let .string(address) = value,
              var url = URLComponents(string: address), url.scheme == "wss",
              let host = url.host?.lowercased(), host.hasSuffix(".discord.gg"),
              url.user == nil, url.password == nil, url.port == nil,
              url.path.isEmpty || url.path == "/" else { return nil }
        url.query = gatewayURL.query
        url.fragment = nil
        return url.url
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
        while !Task.isCancelled, current(generation), let socket {
            do {
                let message = try await socket.receive()
                guard case .string(let text) = message,
                      let payload = dependencies.decodePayload(text)
                else { continue }

                guard !Task.isCancelled, current(generation) else {
                    Self.logger.debug("Ignoring message for stale generation \(generation)")
                    break
                }

                // Drain frames during backoff so a terminal close can still
                // cancel the retry. Late events cannot update the resume cursor.
                if schedulingReconnect || reconnectTask != nil {
                    if payload.op == 9, payload.d != .bool(true) { forgetSession() }
                    continue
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
                    resumeURL = validatedResumeURL(readyMap["resume_gateway_url"])
                }

                await handleGatewayPayload(payload, token: token, generation: generation)
            } catch {
                let closeRawValue = socket.closeCode.rawValue
                if current(generation) {
                    // Only a live socket's close says anything about the bot's health.
                    // A stale generation is a socket we replaced ourselves, and it always
                    // reports "going away" — surfacing that pinned the dashboard to
                    // "Action Required" for the rest of the process lifetime.
                    if closeRawValue > 0, !Self.cleanCloseCodes.contains(closeRawValue) {
                        await onGatewayClose?(closeRawValue)
                    }
                    guard generation == connectionGeneration else { return }
                    if [4007, 4009].contains(closeRawValue) {
                        forgetSession()
                    }
                    if ConnectionDiagnostics.isUnrecoverableGatewayCloseCode(closeRawValue) {
                        await stopAfterRejection(closeCode: closeRawValue)
                    } else if current(generation) {
                        await scheduleReconnect(
                            reason: Self.receiveFailure(error),
                            closeCode: closeRawValue > 0 ? closeRawValue : nil,
                            transportFailed: true
                        )
                    }
                } else {
                    Self.logger.debug("Old receive loop error ignored (generation \(generation) != current \(self.connectionGeneration))")
                }
                break
            }
        }
    }

    // These strings can appear in the operator console and system log.
    // Keep URLs, response bodies and localized transport errors out of both.
    private static func receiveFailure(_ error: Error) -> String {
        guard let error = error as? URLError else { return "Gateway receive failed" }
        switch error.code {
        case .timedOut: return "Gateway connection timed out"
        case .networkConnectionLost: return "Gateway connection lost"
        case .notConnectedToInternet: return "Network offline"
        case .cannotFindHost, .dnsLookupFailed: return "Gateway DNS lookup failed"
        default: return "Gateway transport error \(error.errorCode)"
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
            guard acceptingWrites(generation) else { return }
            Self.logger.info("Gateway HELLO generation \(generation)")
            watchProgress("READY or RESUMED", timeout: dependencies.readyTimeout, generation: generation)
            // Count from HELLO, independent of a slow budget check or presence lookup.
            startHeartbeat(generation: generation)
            if resumeOnHelloGeneration == generation,
               let sessionId,
               let sequence {
                let didSendResume = await resume(token: token, sessionId: sessionId, sequence: sequence)
                guard current(generation) else { return }
                if !didSendResume {
                    await scheduleReconnect(reason: "Gateway RESUME send failed", transportFailed: true)
                    return
                }
            } else {
                guard await mayIdentify(token: token, generation: generation) else { return }
                let sent = await identify(token: token)
                guard current(generation) else { return }
                guard sent else {
                    await scheduleReconnect(reason: "Gateway IDENTIFY send failed")
                    return
                }
            }
        case 1:
            await sendHeartbeat()
        case 7:
            await scheduleReconnect(reason: "Gateway requested reconnect (op 7)")
        case 9:
            // An invalid session is resumable only on an explicit true.
            if payload.d != .bool(true) {
                forgetSession()
            }
            await scheduleReconnect(reason: "Gateway invalidated the session (op 9)")
        case 11:
            ackTimeoutTask?.cancel()
            ackTimeoutTask = nil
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
                guard reconnectTask == nil, current(generation) else { return }
                progressTask?.cancel()
                progressTask = nil
                Self.logger.notice("Gateway \(generation) ready, resumed \(payload.t == "RESUMED")")
                presenceReady = true
                tryDefaultGateway = false
                resumeOnHelloGeneration = nil
                reconnectAttempts = 0
                await onConnectionState?(.running)
            }
        }
    }

    private func openGatewayConnection(token: String, isReconnect: Bool) async {
        if isReconnect { retireSocket(preserveSession: true) }
        let generation = connectionGeneration
        guard current(generation) else { return }
        let resuming = isReconnect && sessionId != nil && sequence != nil
        resumeOnHelloGeneration = resuming ? generation : nil
        Self.logger.info("Opening gateway connection generation \(generation), resume \(resuming)")
        await onConnectionState?(isReconnect ? .reconnecting : .connecting)
        guard current(generation) else { return }
        watchProgress("HELLO", timeout: dependencies.helloTimeout, generation: generation)
        let route = resuming && !tryDefaultGateway ? resumeURL ?? gatewayURL : gatewayURL
        let nextSocket = await dependencies.socketFactory(session, route)
        guard acceptingWrites(generation) else {
            nextSocket.cancel(with: .normalClosure, reason: nil)
            return
        }
        socket = nextSocket
        nextSocket.resume()
        Self.logger.notice("Gateway \(generation) socket started, resume \(resuming), preferred route \(route == self.resumeURL)")
        receiveTask = Task { [generation] in
            await self.receiveLoop(token: token, generation: generation)
        }
    }

    /// Whether a fresh IDENTIFY may be sent. When Discord's budget is nearly
    /// spent, this closes the socket and waits for the budget to reset.
    private func mayIdentify(token: String, generation: Int) async -> Bool {
        let limit = await dependencies.sessionStartLimit(session, token)
        guard acceptingWrites(generation) else { return false }
        guard let limit, limit.remaining <= Self.sessionStartReserve else { return true }
        await scheduleReconnect(
            reason: "Discord IDENTIFY limit nearly reached (\(limit.remaining) left)",
            minimumDelaySeconds: limit.resetAfterSeconds
        )
        if generation == connectionGeneration { socket?.cancel(with: .goingAway, reason: nil) }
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
        retireSocket(preserveSession: false)
        canAuthenticate = { false }
        botToken = nil
        await onConnectionState?(.stopped)
    }

    private func scheduleReconnect(
        reason: String, closeCode: Int? = nil, minimumDelaySeconds: Int = 0, transportFailed: Bool = false
    ) async {
        guard !userInitiatedDisconnect, canAuthenticate(), !Task.isCancelled else { return }
        guard reconnectTask == nil, !schedulingReconnect, let token = botToken else { return }
        schedulingReconnect = true
        progressTask?.cancel()
        progressTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        ackTimeoutTask?.cancel()
        ackTimeoutTask = nil
        // A failed resume host can stay unreachable after the network returns.
        // Alternate with the original route without discarding a valid cursor.
        if transportFailed, resumeOnHelloGeneration == connectionGeneration, resumeURL != nil {
            tryDefaultGateway.toggle()
        }

        presenceReady = false
        reconnectAttempts += 1
        let baseDelaySeconds = min(30, 1 << min(reconnectAttempts, 5))
        let delaySeconds = max(minimumDelaySeconds, baseDelaySeconds + max(0, dependencies.reconnectJitter(baseDelaySeconds)))
        let generation = connectionGeneration
        await onConnectionState?(.reconnecting)
        guard current(generation) else { return }
        await onReconnectDiagnostic?(ReconnectDiagnostic(
            at: dependencies.dateProvider(),
            generation: generation,
            delaySeconds: delaySeconds,
            closeCode: closeCode,
            reason: reason
        ))

        guard current(generation) else { return }
        schedulingReconnect = false
        Self.logger.notice("Gateway \(generation) retry in \(delaySeconds)s, close \(closeCode ?? 0), \(reason, privacy: .public)")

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
        guard current(generation), !Task.isCancelled else { return }
        reconnectTask = nil
        guard botToken == token else { return }
        Self.logger.info("Reconnect firing (generation \(generation))")
        await openGatewayConnection(token: token, isReconnect: true)
    }

    private func startHeartbeat(generation: Int) {
        heartbeatTask?.cancel()
        let interval = heartbeatInterval
        let firstDelay = min(dependencies.firstHeartbeatDelay(interval), interval)
        let firstBeat = ContinuousClock.now + .nanoseconds(firstDelay)
        heartbeatTask = Task {
            var due = firstBeat
            while !Task.isCancelled {
                do { try await Task.sleep(until: due, clock: .continuous) } catch { return }
                guard acceptingWrites(generation), !Task.isCancelled else { return }
                if awaitingScheduledHeartbeatAck {
                    await scheduleReconnect(reason: "Gateway heartbeat was not acknowledged")
                    return
                }
                awaitingScheduledHeartbeatAck = true
                await sendHeartbeat()
                // Avoid adding send latency to every period or sending catch-up bursts after sleep.
                due += .nanoseconds(interval)
                let now = ContinuousClock.now
                if due <= now { due = now + .nanoseconds(interval) }
            }
        }
    }

    private func sendHeartbeat() async {
        let generation = connectionGeneration
        if ackTimeoutTask == nil {
            let interval = heartbeatInterval
            // A stuck send cannot be allowed to suspend its own watchdog.
            ackTimeoutTask = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: interval) } catch { return }
                await self?.progressExpired("heartbeat ACK", generation: generation)
            }
        }
        heartbeatSentAt = dependencies.dateProvider()
        let payload: [String: Any] = ["op": 1, "d": sequence as Any]
        if !(await sendRaw(payload)), !Task.isCancelled {
            await scheduleReconnect(reason: "Gateway heartbeat send failed", transportFailed: true)
        }
    }

    private func identify(token: String) async -> Bool {
        // A fresh session starts with the latest saved fallback. RESUME keeps
        // the previous status until the next activity check.
        let generation = connectionGeneration
        let greeting = await initialStatus()
        guard acceptingWrites(generation), !Task.isCancelled else { return false }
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
        let generation = connectionGeneration
        guard acceptingWrites(generation), let socket else {
            Self.logger.warning("Gateway send skipped: socket is not connected")
            return false
        }
        do {
            let data = try dependencies.encodeJSON(dictionary)
            if let text = String(data: data, encoding: .utf8) {
                guard acceptingWrites(generation), !Task.isCancelled, canWrite() else { return false }
                try await socket.send(.string(text))
                return acceptingWrites(generation) && !Task.isCancelled && canWrite()
            }
        } catch {
            Self.logger.warning("Gateway send failed, code \((error as NSError).code)")
        }
        return false
    }
}

extension DiscordGatewayConnection.Socket {
    func interruptForResume() { cancel(with: .goingAway, reason: nil) }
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

    func interruptForResume() {
        // A 1000/1001 close explicitly invalidates Discord's resumable session.
        task.cancel()
    }

    func receive() async throws -> URLSessionWebSocketTask.Message {
        try await task.receive()
    }

    func send(_ message: URLSessionWebSocketTask.Message) async throws {
        try await task.send(message)
    }
}
