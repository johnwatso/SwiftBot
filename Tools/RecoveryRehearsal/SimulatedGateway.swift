import Foundation
import RuruClient

// Test-only socket. The real parser must process HELLO and READY, send a
// heartbeat, then receive the associated ACK. No Discord calls or credentials.
private actor RehearsalSocket: DiscordGatewayConnection.Socket {
    nonisolated let closeCode = URLSessionWebSocketTask.CloseCode.invalid
    nonisolated func resume() {}
    nonisolated func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {}

    private var frames = [
        #"{"op":10,"d":{"heartbeat_interval":60000}}"#,
        #"{"op":0,"t":"READY","s":1,"d":{"session_id":"local"}}"#,
        #"{"op":1,"d":null}"#
    ]

    func send(_ message: URLSessionWebSocketTask.Message) throws {
        guard case .string(let text) = message,
              let payload = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        if payload["op"] as? Int == 1 { frames.append(#"{"op":11,"d":null}"#) }
    }

    func receive() async throws -> URLSessionWebSocketTask.Message {
        if frames.isEmpty { try await Task.sleep(for: .seconds(10)) }
        guard !frames.isEmpty else { throw URLError(.timedOut) }
        return .string(frames.removeFirst())
    }
}

// Only included in disposable ChaosParticipant builds after a local test effect.
@MainActor
enum SimulatedGateway {
    private static let reporter = SwiftBotRecovery()
    private static let connection = UUID()
    private static var running = false
    private static var acknowledged = false
    enum Failure: Error { case unexpectedConfirmationResult }

    static func check(_ lease: RuruLease) async throws {
        var dependencies = DiscordGatewayConnection.Dependencies()
        dependencies.socketFactory = { _, _ in RehearsalSocket() }
        dependencies.sessionStartLimit = { _, _ in nil }
        let gateway = DiscordGatewayConnection(
            session: URLSession(configuration: .ephemeral),
            gatewayURL: URL(string: "ws://127.0.0.1:1")!,
            dependencies: dependencies
        )
        acknowledged = false
        await gateway.setOnConnectionState { state in await MainActor.run { running = state == .running } }
        await gateway.setOnHeartbeatLatency { _ in await MainActor.run { acknowledged = running } }
        await gateway.connect(token: "local-fixture")
        let deadline = ContinuousClock.now + .seconds(3)
        while !acknowledged && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let serviceID = await client.configuration.clusterID
        func acknowledge(output: Bool) async -> Bool {
            await reporter.heartbeatAcknowledged(
                client: client, lease: lease, serviceID: serviceID, connection: connection
            ) {
                guard let current = box.get(), current.leaseID == lease.leaseID, current.term == lease.term,
                      current.isValid else { return nil }
                return .init(verifiedTerm: current.term, gatewayRunning: running, applicationReady: true,
                             activeOwner: current.ownerNodeID == nodeID, outputAllowed: output, transferring: false)
            }
        }
        guard acknowledged, await !acknowledge(output: false), await acknowledge(output: true),
              await !acknowledge(output: true) else { throw Failure.unexpectedConfirmationResult }
        log.write(["ev": "swiftbot_checks_passed", "term": lease.term, "inst": instance])
        await gateway.disconnect()
    }
}
