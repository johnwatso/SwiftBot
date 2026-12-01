import Foundation
import XCTest
@testable import SwiftBot

final class DiscordGatewayConnectionTests: XCTestCase {
    func testConnectWithEmptyTokenStopsWithoutOpeningSocket() async {
        let factory = SocketFactoryQueue(sockets: [FakeGatewaySocket()])
        let recorder = EventRecorder()
        let connection = makeConnection(factory: factory)

        await connection.setOnConnectionState { state in
            await recorder.record(state: state)
        }

        await connection.connect(token: "   ")

        let states = await recorder.states()
        let createdCount = await factory.createdCount()
        XCTAssertEqual(states, [.stopped])
        XCTAssertEqual(createdCount, 0)
    }

    func testHelloSendsIdentifyAndRemainsConnectingUntilReady() async {
        let socket = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#)
            ]
        )
        let factory = SocketFactoryQueue(sockets: [socket])
        let recorder = EventRecorder()
        let connection = makeConnection(factory: factory)

        await connection.setOnConnectionState { state in
            await recorder.record(state: state)
        }

        await connection.connect(token: "bot-token")

        let ready = await waitUntil {
            let sent = await socket.sentTexts()
            return sent.contains(where: { $0.contains("\"op\":2") })
        }

        XCTAssertTrue(ready)
        let states = await recorder.states()
        XCTAssertEqual(states, [.connecting])
        let sent = await socket.sentTexts()
        XCTAssertTrue(sent.contains(where: { $0.contains("\"op\":2") && $0.contains("bot-token") }))

        await connection.disconnect()
    }

    func testHeartbeatAckReportsLatencyAfterHeartbeatRequest() async {
        let dateProvider = FixedDateProvider(
            dates: [
                Date(timeIntervalSince1970: 10),
                Date(timeIntervalSince1970: 10.25)
            ]
        )
        let socket = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .success(#"{"op":1,"d":null}"#),
                .success(#"{"op":11,"d":null}"#)
            ]
        )
        let factory = SocketFactoryQueue(sockets: [socket])
        let recorder = EventRecorder()
        let connection = makeConnection(factory: factory, dateProvider: { dateProvider.next() })

        await connection.setOnHeartbeatLatency { latencyMs in
            await recorder.record(latency: latencyMs)
        }

        await connection.connect(token: "bot-token")

        let reported = await waitUntil {
            await recorder.latencies().count == 1
        }

        XCTAssertTrue(reported)
        let latencies = await recorder.latencies()
        XCTAssertEqual(latencies, [250])
        let sent = await socket.sentTexts()
        XCTAssertTrue(sent.contains(where: { $0.contains("\"op\":2") }))
        XCTAssertTrue(sent.contains(where: { $0.contains("\"op\":1") }))

        await connection.disconnect()
    }

    func testReceiveFailureReportsCloseCodeAndReconnects() async {
        let failingSocket = FakeGatewaySocket(
            scriptedResults: [.failure(SocketFailure.disconnected)],
            closeCodeOnFailure: .protocolError
        )
        let replacementSocket = FakeGatewaySocket()
        let factory = SocketFactoryQueue(sockets: [failingSocket, replacementSocket])
        let recorder = EventRecorder()
        let connection = makeConnection(
            factory: factory,
            sleep: { _ in }
        )

        await connection.setOnConnectionState { state in
            await recorder.record(state: state)
        }
        await connection.setOnGatewayClose { code in
            await recorder.record(closeCode: code)
        }

        await connection.connect(token: "bot-token")

        let reconnected = await waitUntil {
            await factory.createdCount() == 2
        }

        XCTAssertTrue(reconnected)
        let states = await recorder.states()
        let closeCodes = await recorder.closeCodes()
        XCTAssertTrue(states.contains(.reconnecting))
        XCTAssertEqual(closeCodes, [URLSessionWebSocketTask.CloseCode.protocolError.rawValue])

        await connection.disconnect()
    }

    func testGoingAwayCloseReconnectsWithoutFlaggingAnAbnormalClose() async {
        let failingSocket = FakeGatewaySocket(
            scriptedResults: [.failure(SocketFailure.disconnected)],
            closeCodeOnFailure: .goingAway
        )
        let replacementSocket = FakeGatewaySocket()
        let factory = SocketFactoryQueue(sockets: [failingSocket, replacementSocket])
        let recorder = EventRecorder()
        let connection = makeConnection(
            factory: factory,
            sleep: { _ in }
        )

        await connection.setOnGatewayClose { code in
            await recorder.record(closeCode: code)
        }

        await connection.connect(token: "bot-token")

        let reconnected = await waitUntil {
            await factory.createdCount() == 2
        }

        XCTAssertTrue(reconnected)
        let closeCodes = await recorder.closeCodes()
        XCTAssertTrue(closeCodes.isEmpty, "1001 is Discord cycling a host, not a fault to report")

        await connection.disconnect()
    }

    func testUnrecoverableCloseStopsInsteadOfReconnecting() async {
        for code in ConnectionDiagnostics.unrecoverableGatewayCloseCodes.sorted() {
            let rejected = FakeGatewaySocket(
                scriptedResults: [
                    .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                    .failure(SocketFailure.disconnected)
                ],
                closeCodeOnFailure: URLSessionWebSocketTask.CloseCode(rawValue: code)!
            )
            let factory = SocketFactoryQueue(sockets: [rejected, FakeGatewaySocket()])
            let recorder = EventRecorder()
            let reconnects = ReconnectDiagnosticRecorder()
            let connection = makeConnection(factory: factory, sleep: { _ in })
            await connection.setOnConnectionState { state in
                await recorder.record(state: state)
            }
            await connection.setOnGatewayClose { code in
                await recorder.record(closeCode: code)
            }
            await connection.setOnReconnectDiagnostic { diagnostic in
                await reconnects.record(diagnostic)
            }

            await connection.connect(token: "bot-token")

            let stopped = await waitUntil {
                await recorder.states().last == .stopped
            }
            XCTAssertTrue(stopped, "Close \(code)")
            let closeCodes = await recorder.closeCodes()
            XCTAssertEqual(closeCodes, [code])
            let scheduled = await reconnects.diagnostics()
            XCTAssertTrue(scheduled.isEmpty, "Close \(code) must not schedule a reconnect")
            let created = await factory.createdCount()
            XCTAssertEqual(created, 1, "Close \(code) must not open another socket")
        }
    }

    func testUnrecoverableCloseCancelsAPendingReconnect() async {
        let rejected = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":7,"d":null}"#),
                .failure(SocketFailure.disconnected)
            ],
            closeCodeOnFailure: URLSessionWebSocketTask.CloseCode(rawValue: 4004)!
        )
        let factory = SocketFactoryQueue(sockets: [rejected, FakeGatewaySocket()])
        let recorder = EventRecorder()
        let connection = makeConnection(
            factory: factory,
            sleep: { _ in try? await Task.sleep(nanoseconds: 50_000_000) }
        )
        await connection.setOnConnectionState { state in
            await recorder.record(state: state)
        }

        await connection.connect(token: "bot-token")

        let stopped = await waitUntil {
            await recorder.states().last == .stopped
        }
        XCTAssertTrue(stopped)
        try? await Task.sleep(nanoseconds: 200_000_000)
        let created = await factory.createdCount()
        XCTAssertEqual(created, 1, "The reconnect scheduled by op 7 must not fire after a rejection")
    }

    func testConnectAfterRejectionIdentifiesAgain() async {
        let rejected = FakeGatewaySocket(
            scriptedResults: [.failure(SocketFailure.disconnected)],
            closeCodeOnFailure: URLSessionWebSocketTask.CloseCode(rawValue: 4014)!
        )
        let replacement = FakeGatewaySocket(
            scriptedResults: [.success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#)]
        )
        let factory = SocketFactoryQueue(sockets: [rejected, replacement])
        let recorder = EventRecorder()
        let connection = makeConnection(factory: factory, sleep: { _ in })
        await connection.setOnConnectionState { state in
            await recorder.record(state: state)
        }

        await connection.connect(token: "bot-token")
        let stopped = await waitUntil {
            await recorder.states().last == .stopped
        }
        XCTAssertTrue(stopped)

        await connection.connect(token: "fixed-token")
        let identified = await waitUntil {
            await replacement.sentTexts().contains(where: { $0.contains("\"op\":2") && $0.contains("fixed-token") })
        }
        XCTAssertTrue(identified)
        await connection.disconnect()
    }

    func testReconnectResumesGatewaySessionWithoutASecondIdentify() async {
        let initialSocket = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .success(#"{"op":0,"s":42,"t":"READY","d":{"session_id":"session-1"}}"#),
                .failure(SocketFailure.disconnected)
            ]
        )
        let resumedSocket = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .success(#"{"op":0,"s":43,"t":"RESUMED","d":{}}"#)
            ]
        )
        let factory = SocketFactoryQueue(sockets: [initialSocket, resumedSocket])
        let recorder = EventRecorder()
        let connection = makeConnection(factory: factory, sleep: { _ in }, reconnectJitter: { _ in 0 })

        await connection.setOnConnectionState { state in
            await recorder.record(state: state)
        }
        await connection.connect(token: "bot-token")

        let resumed = await waitUntil {
            let sent = await resumedSocket.sentTexts()
            let states = await recorder.states()
            return sent.contains(where: { $0.contains("\"op\":6") })
                && states.last == .running
        }

        XCTAssertTrue(resumed)
        let sent = await resumedSocket.sentTexts()
        XCTAssertTrue(sent.contains(where: { $0.contains("\"op\":6") && $0.contains("session-1") }))
        XCTAssertFalse(sent.contains(where: { $0.contains("\"op\":2") }), "a resumable reconnect must not re-identify")

        await connection.disconnect()
    }

    func testUnreadyReconnectsKeepIncreasingBackoffUntilReady() async {
        let initialSocket = FakeGatewaySocket(
            scriptedResults: [.failure(SocketFailure.disconnected)]
        )
        let helloThenFailure = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .failure(SocketFailure.disconnected)
            ]
        )
        let readyThenFailure = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .success(#"{"op":0,"s":1,"t":"READY","d":{"session_id":"session-1"}}"#),
                .failure(SocketFailure.disconnected)
            ]
        )
        let factory = SocketFactoryQueue(sockets: [initialSocket, helloThenFailure, readyThenFailure, FakeGatewaySocket()])
        let recorder = ReconnectDiagnosticRecorder()
        let connection = makeConnection(factory: factory, sleep: { _ in }, reconnectJitter: { _ in 0 })
        await connection.setOnReconnectDiagnostic { diagnostic in
            await recorder.record(diagnostic)
        }

        await connection.connect(token: "bot-token")

        let retried = await waitUntil {
            await factory.createdCount() == 4
        }

        XCTAssertTrue(retried)
        let delays = await recorder.diagnostics().map(\.delaySeconds)
        XCTAssertEqual(delays, [2, 4, 2], "HELLO alone must not reset reconnect backoff, while READY must reset it")
        await connection.disconnect()
    }

    func testInvalidSessionBacksOffInsteadOfIdentifyingImmediately() async {
        let rejected = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .success(#"{"op":9,"d":false}"#)
            ]
        )
        let replacement = FakeGatewaySocket(
            scriptedResults: [.success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#)]
        )
        let factory = SocketFactoryQueue(sockets: [rejected, replacement])
        let recorder = ReconnectDiagnosticRecorder()
        let connection = makeConnection(factory: factory, sleep: { _ in }, reconnectJitter: { _ in 0 })
        await connection.setOnReconnectDiagnostic { diagnostic in
            await recorder.record(diagnostic)
        }

        await connection.connect(token: "bot-token")

        let identified = await waitUntil {
            await replacement.sentTexts().contains(where: { $0.contains("\"op\":2") })
        }

        XCTAssertTrue(identified)
        let rejectedIdentifies = await rejected.sentTexts().filter { $0.contains("\"op\":2") }.count
        XCTAssertEqual(rejectedIdentifies, 1, "Op 9 must not trigger another IDENTIFY on the same socket")
        let delays = await recorder.diagnostics().map(\.delaySeconds)
        XCTAssertEqual(delays, [2])
        await connection.disconnect()
    }

    func testNearlySpentIdentifyBudgetWaitsForReset() async {
        let held = FakeGatewaySocket(
            scriptedResults: [.success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#)]
        )
        let afterReset = FakeGatewaySocket(
            scriptedResults: [.success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#)]
        )
        let factory = SocketFactoryQueue(sockets: [held, afterReset])
        let limits = SessionStartLimitQueue(limits: [
            .init(remaining: 20, resetAfterSeconds: 3600),
            .init(remaining: 1000, resetAfterSeconds: 1)
        ])
        let recorder = ReconnectDiagnosticRecorder()
        let connection = makeConnection(
            factory: factory,
            sleep: { _ in },
            reconnectJitter: { _ in 0 },
            sessionStartLimit: { _, _ in await limits.next() }
        )
        await connection.setOnReconnectDiagnostic { diagnostic in
            await recorder.record(diagnostic)
        }

        await connection.connect(token: "bot-token")

        let identified = await waitUntil {
            await afterReset.sentTexts().contains(where: { $0.contains("\"op\":2") })
        }

        XCTAssertTrue(identified)
        let heldSent = await held.sentTexts()
        XCTAssertFalse(heldSent.contains(where: { $0.contains("\"op\":2") }))
        let delays = await recorder.diagnostics().map(\.delaySeconds)
        XCTAssertEqual(delays, [3600])
        await connection.disconnect()
    }

    func testSessionStartLimitDecodesAndRoundsResetUp() {
        let body = #"{"url":"wss://gateway.discord.gg","shards":1,"session_start_limit":{"total":1000,"remaining":42,"reset_after":1500,"max_concurrency":1}}"#
        XCTAssertEqual(
            DiscordGatewayConnection.SessionStartLimit(gatewayBotResponse: Data(body.utf8)),
            .init(remaining: 42, resetAfterSeconds: 2)
        )
        XCTAssertNil(DiscordGatewayConnection.SessionStartLimit(gatewayBotResponse: Data("{}".utf8)))
    }

    /// A ten-minute delay used to hold the receive loop, which awaits each
    /// payload handler: later messages and heartbeat ACKs went unread.
    func testDelayedAutomationDoesNotHoldTheReceiveLoop() async {
        func message(_ id: String) -> String {
            #"{"op":0,"s":1,"t":"MESSAGE_CREATE","d":{"id":"\#(id)","channel_id":"c","guild_id":"g","content":"hi","author":{"id":"u","username":"tester"}}}"#
        }
        let socket = FakeGatewaySocket(
            scriptedResults: [
                .success(#"{"op":10,"d":{"heartbeat_interval":60000}}"#),
                .success(message("first")),
                .success(message("second")),
                .success(#"{"op":1,"d":null}"#),
                .success(#"{"op":11,"d":null}"#)
            ]
        )
        let sends = DispatchRecorder()
        let engine = AutomationService(aiService: DiscordAIService(), dependencies: .init(
            sendMessage: { _, _, _ in await sends.record("send") },
            sendPayloadMessage: { _, _, _ in await sends.record("send") },
            sendDM: { _, _ in }, addReaction: { _, _, _, _ in }, deleteMessage: { _, _, _ in },
            addRole: { _, _, _, _ in }, removeRole: { _, _, _, _ in }, timeoutMember: { _, _, _, _ in },
            kickMember: { _, _, _, _ in }, moveMember: { _, _, _, _ in }, sendWebhook: { _, _ in },
            resolveChannelName: { _, _ in "general" }, resolveGuildName: { _ in "guild" }, log: { _ in },
            recordAutomationRun: { _, _, _, _, _, _ in }
        ))
        let rule = Automations.Rule(id: "slow", name: "Slow reply", trigger: .init(kind: .messageCreated), steps: [
            .init(kind: .delay, delaySeconds: 600),
            .init(kind: .sendMessage, sendTarget: .sameChannel, content: "late")
        ])
        let handled = DispatchRecorder()
        let recorder = EventRecorder()
        let connection = makeConnection(factory: SocketFactoryQueue(sockets: [socket]))
        await connection.setOnPayload { payload in
            guard payload.t == "MESSAGE_CREATE", case let .object(map)? = payload.d, case let .string(id)? = map["id"] else { return }
            let event = SwiftBotEvent.message(.init(guildId: "g", userId: "u", username: "tester", channelId: "c",
                messageId: id, content: "hi", isDirectMessage: false, authorIsBot: false))
            await engine.dispatch(event: event, rules: [rule], token: "bot-token")
            await handled.record(id)
        }
        await connection.setOnHeartbeatLatency { await recorder.record(latency: $0) }

        await connection.connect(token: "bot-token")
        let caughtUp = await waitUntil {
            let messages = await handled.values()
            let latencies = await recorder.latencies()
            return messages == ["first", "second"] && !latencies.isEmpty
        }

        XCTAssertTrue(caughtUp, "The second message and the heartbeat ACK must be read while the first run waits")
        let earlySends = await sends.values()
        XCTAssertTrue(earlySends.isEmpty, "The delay itself is still honoured")
        _ = await engine.pauseAndDrain()
        await connection.disconnect()
    }

    func testMissingScheduledAckReconnects() async {
        let socket = FakeGatewaySocket(scriptedResults: [.success(#"{"op":10,"d":{"heartbeat_interval":10}}"#)])
        let factory = SocketFactoryQueue(sockets: [socket, FakeGatewaySocket()])
        let connection = makeConnection(factory: factory, sleep: { delay in
            if delay < 1_000_000_000 { try? await Task.sleep(nanoseconds: delay) }
        })
        await connection.connect(token: "test")
        let replaced = await waitUntil { await factory.createdCount() == 2 }
        XCTAssertTrue(replaced)
        await connection.disconnect()
    }

    func testFailedIdentifyReconnectsWithoutReportingRunning() async {
        let socket = FakeGatewaySocket(scriptedResults: [.success(#"{"op":10,"d":{}}"#)], failWrites: true)
        let factory = SocketFactoryQueue(sockets: [socket, FakeGatewaySocket()])
        let connection = makeConnection(factory: factory, sleep: { _ in })
        let recorder = EventRecorder()
        await connection.setOnConnectionState { await recorder.record(state: $0) }
        await connection.connect(token: "test")
        let replaced = await waitUntil { await factory.createdCount() == 2 }
        XCTAssertTrue(replaced)
        let states = await recorder.states()
        XCTAssertFalse(states.contains(.running))
        await connection.disconnect()
    }

    func testAckIsReadWhileApplicationHandlerIsSuspendedAndEventsStayOrdered() async {
        let socket = FakeGatewaySocket(scriptedResults: [
            .success(#"{"op":0,"s":1,"t":"FIRST","d":{}}"#),
            .success(#"{"op":0,"s":2,"t":"SECOND","d":{}}"#),
            .success(#"{"op":1,"d":null}"#),
            .success(#"{"op":11,"d":null}"#)
        ])
        let connection = makeConnection(factory: SocketFactoryQueue(sockets: [socket]))
        let (gate, release) = AsyncStream<Void>.makeStream()
        let events = DispatchRecorder()
        let recorder = EventRecorder()
        await connection.setOnPayload { event in
            if event.t == "FIRST" { for await _ in gate {} }
            await events.record(event.t ?? "")
        }
        await connection.setOnHeartbeatLatency { await recorder.record(latency: $0) }
        await connection.connect(token: "test")
        let acknowledged = await waitUntil { await recorder.latencies().count == 1 }
        let pending = await events.values()
        release.finish()
        XCTAssertTrue(acknowledged)
        XCTAssertTrue(pending.isEmpty)
        let ordered = await waitUntil { await events.values() == ["FIRST", "SECOND"] }
        XCTAssertTrue(ordered)
        await connection.disconnect()
    }

    func testFullDispatchQueueResumesFromLastQueuedSequence() async throws {
        var frames: [Result<String, Error>] = [.success(#"{"op":0,"s":1,"t":"READY","d":{"session_id":"s"}}"#)]
        for sequence in 2...600 {
            frames.append(.success(#"{"op":0,"s":\#(sequence),"t":"EVENT","d":{}}"#))
        }
        let replacement = FakeGatewaySocket(scriptedResults: [.success(#"{"op":10,"d":{}}"#)])
        let factory = SocketFactoryQueue(sockets: [FakeGatewaySocket(scriptedResults: frames), replacement])
        let connection = makeConnection(factory: factory, sleep: { _ in })
        let (gate, release) = AsyncStream<Void>.makeStream()
        let delivered = DispatchRecorder()
        await connection.setOnPayload { event in
            if event.s == 1 { for await _ in gate {} }
            await delivered.record(String(event.s ?? 0))
        }
        await connection.connect(token: "test")
        let resumed = await waitUntil { await replacement.sentTexts().contains { $0.contains("\"op\":6") } }
        release.finish()
        XCTAssertTrue(resumed)
        let sent = await replacement.sentTexts()
        let resume = try XCTUnwrap(sent.first)
        let payload = try JSONDecoder().decode(GatewayPayload.self, from: Data(resume.utf8))
        guard case .object(let fields) = payload.d, case .int(let cursor) = fields["seq"] else {
            return XCTFail("Missing resume cursor")
        }
        XCTAssertTrue((1..<600).contains(cursor))
        let drained = await waitUntil { await delivered.values().count == cursor }
        XCTAssertTrue(drained)
        let sequences = await delivered.values()
        XCTAssertEqual(sequences, (1...cursor).map(String.init))
        await connection.disconnect()
    }

    private func makeConnection(
        factory: SocketFactoryQueue,
        dateProvider: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (UInt64) async -> Void = { nanoseconds in
            try? await Task.sleep(nanoseconds: nanoseconds)
        },
        reconnectJitter: @escaping @Sendable (Int) -> Int = { _ in 0 },
        sessionStartLimit: @escaping @Sendable (URLSession, String) async -> DiscordGatewayConnection.SessionStartLimit? = { _, _ in nil }
    ) -> DiscordGatewayConnection {
        DiscordGatewayConnection(
            session: URLSession(configuration: .ephemeral),
            gatewayURL: URL(string: "wss://gateway.discord.gg/?v=10&encoding=json")!,
            dependencies: .init(
                socketFactory: { _, _ in
                    await factory.nextSocket()
                },
                dateProvider: dateProvider,
                sleep: sleep,
                reconnectJitter: reconnectJitter,
                sessionStartLimit: sessionStartLimit
            )
        )
    }

    private func waitUntil(
        timeoutNanoseconds: UInt64 = 1_500_000_000,
        intervalNanoseconds: UInt64 = 20_000_000,
        condition: @escaping @Sendable () async -> Bool
    ) async -> Bool {
        let deadline = Date().timeIntervalSince1970 + (Double(timeoutNanoseconds) / 1_000_000_000)
        while Date().timeIntervalSince1970 < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: intervalNanoseconds)
        }
        return await condition()
    }
}

private enum SocketFailure: Error {
    case disconnected
}

private actor DispatchRecorder {
    private var recorded: [String] = []
    func record(_ value: String) { recorded.append(value) }
    func values() -> [String] { recorded }
}

private actor EventRecorder {
    private var recordedStates: [BotStatus] = []
    private var recordedLatencies: [Int] = []
    private var recordedCloseCodes: [Int] = []

    func record(state: BotStatus) {
        recordedStates.append(state)
    }

    func record(latency: Int) {
        recordedLatencies.append(latency)
    }

    func record(closeCode: Int) {
        recordedCloseCodes.append(closeCode)
    }

    func states() -> [BotStatus] {
        recordedStates
    }

    func latencies() -> [Int] {
        recordedLatencies
    }

    func closeCodes() -> [Int] {
        recordedCloseCodes
    }
}

private actor ReconnectDiagnosticRecorder {
    private var recorded: [DiscordGatewayConnection.ReconnectDiagnostic] = []

    func record(_ diagnostic: DiscordGatewayConnection.ReconnectDiagnostic) {
        recorded.append(diagnostic)
    }

    func diagnostics() -> [DiscordGatewayConnection.ReconnectDiagnostic] {
        recorded
    }
}

private actor SessionStartLimitQueue {
    private var limits: [DiscordGatewayConnection.SessionStartLimit]

    init(limits: [DiscordGatewayConnection.SessionStartLimit]) {
        self.limits = limits
    }

    func next() -> DiscordGatewayConnection.SessionStartLimit? {
        limits.isEmpty ? nil : limits.removeFirst()
    }
}

private actor SocketFactoryQueue {
    private var sockets: [FakeGatewaySocket]
    private var created = 0

    init(sockets: [FakeGatewaySocket]) {
        self.sockets = sockets
    }

    func nextSocket() -> FakeGatewaySocket {
        created += 1
        if sockets.isEmpty {
            return FakeGatewaySocket()
        }
        return sockets.removeFirst()
    }

    func createdCount() -> Int {
        created
    }
}

private final class FakeGatewaySocket: DiscordGatewayConnection.Socket, @unchecked Sendable {
    private actor State {
        private var scriptedResults: [Result<String, Error>]
        private var sentTexts: [String] = []

        init(scriptedResults: [Result<String, Error>]) {
            self.scriptedResults = scriptedResults
        }

        func nextResult() async -> Result<String, Error>? {
            guard !scriptedResults.isEmpty else { return nil }
            return scriptedResults.removeFirst()
        }

        func recordSent(_ text: String) {
            sentTexts.append(text)
        }

        func snapshotSentTexts() -> [String] {
            sentTexts
        }
    }

    private let failWrites: Bool
    private let state: State
    private let closeCodeOnFailure: URLSessionWebSocketTask.CloseCode
    private let lock = NSLock()
    private var storedCloseCode: URLSessionWebSocketTask.CloseCode = .invalid

    init(
        scriptedResults: [Result<String, Error>] = [],
        closeCodeOnFailure: URLSessionWebSocketTask.CloseCode = .invalid,
        failWrites: Bool = false
    ) {
        self.failWrites = failWrites
        state = State(scriptedResults: scriptedResults)
        self.closeCodeOnFailure = closeCodeOnFailure
    }

    var closeCode: URLSessionWebSocketTask.CloseCode {
        lock.lock()
        defer { lock.unlock() }
        return storedCloseCode
    }

    func resume() {}

    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        lock.lock()
        storedCloseCode = closeCode
        lock.unlock()
    }

    func receive() async throws -> URLSessionWebSocketTask.Message {
        if let next = await state.nextResult() {
            switch next {
            case .success(let text):
                return .string(text)
            case .failure(let error):
                setStoredCloseCode(closeCodeOnFailure)
                throw error
            }
        }

        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        throw CancellationError()
    }

    func send(_ message: URLSessionWebSocketTask.Message) async throws {
        if failWrites { throw SocketFailure.disconnected }
        guard case .string(let text) = message else { return }
        await state.recordSent(text)
    }

    func sentTexts() async -> [String] {
        await state.snapshotSentTexts()
    }

    private func setStoredCloseCode(_ closeCode: URLSessionWebSocketTask.CloseCode) {
        lock.lock()
        storedCloseCode = closeCode
        lock.unlock()
    }
}

private final class FixedDateProvider: @unchecked Sendable {
    private let lock = NSLock()
    private var dates: [Date]
    private var fallback: Date

    init(dates: [Date]) {
        self.dates = dates
        fallback = dates.last ?? Date(timeIntervalSince1970: 0)
    }

    func next() -> Date {
        lock.lock()
        defer { lock.unlock() }
        guard !dates.isEmpty else { return fallback }
        let nextDate = dates.removeFirst()
        fallback = nextDate
        return nextDate
    }
}
