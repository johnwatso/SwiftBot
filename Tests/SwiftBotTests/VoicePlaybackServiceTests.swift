import AVFoundation
import CryptoKit
import XCTest
import libdave_swift
import Opus
@testable import SwiftBot

final class VoicePlaybackServiceTests: XCTestCase {

    private actor CompletionSignal {
        private var completed = false

        func finish() { completed = true }
        var isCompleted: Bool { completed }
    }

    private final class TestDateClock: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Date

        init(_ value: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
            self.value = value
        }

        func now() -> Date {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func advance(by interval: TimeInterval) {
            lock.lock()
            value = value.addingTimeInterval(interval)
            lock.unlock()
        }
    }

    private func makePipeline(
        resumeConfirmationTimeout: Duration = .seconds(5),
        connectionReadinessTimeout: Duration = .seconds(15),
        daveDowngradeTransitionTimeout: Duration = .seconds(12),
        daveTransitionGateProgressTimeout: Duration = .seconds(15),
        recoveredDaveIdleRefreshInterval: TimeInterval = 20 * 60,
        now: @escaping @Sendable () -> Date = { Date() }
    ) -> (VoicePlaybackService, FakeVoiceGateway, FakeVoiceTransport) {
        let server = makeVoiceServerInfo()
        let gateway = FakeVoiceGateway(server: server)
        let transport = FakeVoiceTransport()
        let playback = VoicePlaybackService(
            gatewayFactory: { _, _ in gateway },
            transportFactory: { _, _ in transport },
            resumeConfirmationTimeout: resumeConfirmationTimeout,
            connectionReadinessTimeout: connectionReadinessTimeout,
            daveDowngradeTransitionTimeout: daveDowngradeTransitionTimeout,
            daveTransitionGateProgressTimeout: daveTransitionGateProgressTimeout,
            recoveredDaveIdleRefreshInterval: recoveredDaveIdleRefreshInterval,
            now: now
        )
        return (playback, gateway, transport)
    }

    /// Drives the fake handshake to `.connected` with no DAVE negotiation.
    private func connect(
        _ playback: VoicePlaybackService,
        _ gateway: FakeVoiceGateway
    ) async throws {
        let connectTask = Task { try await playback.connect(server: gateway.server) }
        await waitUntil { await gateway.connectCount == 1 }
        await gateway.emitReady()
        await gateway.emitSessionDescription(daveProtocolVersion: nil)
        try await connectTask.value
    }

    private func makePath(
        status: VoiceNetworkPathSnapshot.Status,
        interfaces: [VoiceNetworkPathSnapshot.InterfaceType]
    ) -> VoiceNetworkPathSnapshot {
        VoiceNetworkPathSnapshot(
            status: status,
            activeInterfaceTypes: interfaces,
            isExpensive: false,
            isConstrained: false,
            supportsIPv4: true,
            supportsIPv6: true,
            supportsDNS: true
        )
    }

    /// Real MLS and Opus, fake Voice gateway and in-memory UDP. No Discord I/O.
    func testFounderProposalAndEncryptedRTPWithLocalMLSPeer() async throws {
        try await exerciseNativeVoice(rekey: false)
    }

    func testEncryptedPlaybackAfterParticipantRekey() async throws {
        try await exerciseNativeVoice(rekey: true)
    }

    private func exerciseNativeVoice(rekey: Bool) async throws {
        guard let helper = ProcessInfo.processInfo.environment["DAVE_EXTERNAL_SENDER_HELPER"] else {
            throw XCTSkip("Set TEST_RUNNER_DAVE_EXTERNAL_SENDER_HELPER to the pinned libdave test helper")
        }
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = ["300"]
        // Do not inject the Xcode test runner into the native subprocess.
        process.environment = [:]
        process.standardError = FileHandle.nullDevice
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            if process.isRunning { process.terminate() }
        }
        defer {
            deadline.cancel()
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }
        func read(_ name: String) throws -> Data {
            var line = Data()
            while line.count < 100_000 {
                guard let byte = output.fileHandleForReading.readData(ofLength: 1).first else {
                    throw VoicePipelineError.unexpectedPayload("No helper response for \(name)")
                }
                if byte == 10 { break }
                line.append(byte)
            }
            let prefix = Data((name + " ").utf8)
            guard line.starts(with: prefix) else { throw VoicePipelineError.unexpectedPayload(name) }
            var bytes = Data()
            var hex = line.dropFirst(prefix.count)
            while !hex.isEmpty {
                guard hex.count >= 2, let value = UInt8(String(decoding: hex.prefix(2), as: UTF8.self), radix: 16)
                else { throw VoicePipelineError.unexpectedPayload(name) }
                bytes.append(value)
                hex = hex.dropFirst(2)
            }
            return bytes
        }
        func write(_ name: String, _ bytes: Data) throws {
            let hex = bytes.map { String(format: "%02x", $0) }.joined()
            try input.fileHandleForWriting.write(contentsOf: Data((name + " " + hex + "\n").utf8))
        }
        let sender = try read("EXTERNAL_SENDER")
        let receiver = DaveSessionCoordinator(limits: .init(unrecognizedRosterMemberPolicy: .failClosed))
        try await receiver.configureForDiscordVoice(groupId: 300, selfUserId: "400", protocolVersion: 1)
        try await receiver.updateDiscordRecognizedRoster(.init(userIds: ["200", "400"], revision: 2))
        _ = try await receiver.registerDiscordExternalSender(sender, publishInitialKeyPackage: false)
        try write("KEY_PACKAGE", await receiver.getMarshalledKeyPackage())
        let proposal = try read("PROPOSAL")
        let gateway = FakeVoiceGateway(server: makeVoiceServerInfo(), requiresDave: true)
        let transport = FakeVoiceTransport()
        let service = VoicePlaybackService(gatewayFactory: { _, _ in gateway }, transportFactory: { _, _ in transport })
        let connect = Task { try await service.connect(server: gateway.server) }
        defer { connect.cancel() }
        await waitUntil { await gateway.connectCount == 1 }
        await gateway.emitReady()
        await gateway.emitClientsConnect(["400", "400"])
        await gateway.emitMlsExternalSender(sender)
        await gateway.emitSessionDescription(daveProtocolVersion: 1)
        await waitUntil { await gateway.keyPackagesSent == 1 }
        await gateway.emitClientsConnect(["400"])
        await gateway.failNextCommitWrite()
        await gateway.emitMlsProposals(proposal)
        await gateway.emitMlsProposals(proposal)
        await waitUntil { await gateway.commitWelcomePayloads.count == 1 }
        let attempts = await gateway.commitAttempts
        XCTAssertEqual(attempts.count, 2)
        XCTAssertTrue(attempts.first == attempts.last, "outbox must retry the identical MLS payload")
        let combined = await gateway.commitWelcomePayloads.first
        try write("COMMIT_WELCOME", XCTUnwrap(combined))
        let commit = try read("COMMIT")
        let welcome = try read("WELCOME")
        await gateway.emitMlsAnnounceCommit(commit, transitionId: 0)
        _ = try await receiver.processDiscordWelcomeForOutbound(welcome, transitionId: 0, rosterRevision: 2)
        try await connect.value
        let state = await service.diagnosticsSnapshot()
        XCTAssertEqual(state.daveRosterRevision, 2)
        XCTAssertEqual(state.daveRosterMemberCount, 2)
        let replies = await gateway.commitWelcomePayloads.count
        XCTAssertEqual(replies, 1)
        // A tone entirely within the last 5 ms is lost if we jump straight
        // to Discord's fixed silence packets without draining Opus.
        let speech = makeRenderedBuffer()
        let channels = try XCTUnwrap(speech.buffer.floatChannelData)
        for i in 0..<960 {
            let tone: Float = i < 720 ? 0 : 0.45 * sin(Float(i) * 2 * .pi / 48)
            channels[0][i] = tone
            channels[1][i] = tone
        }
        let format = try OpusFrameEncoder().format
        let decoder = try Opus.Decoder(format: format)
        try await service.speak(pcm: speech)
        let packets = await transport.sentPackets.filter { $0.count > 12 }
        XCTAssertEqual(packets.count, 7)
        for (index, packet) in packets.enumerated() {
            let box = try AES.GCM.SealedBox(
                nonce: AES.GCM.Nonce(data: Data(packet.suffix(4)) + Data(count: 8)),
                ciphertext: packet.dropFirst(12).dropLast(20), tag: packet.dropLast(4).suffix(16)
            )
            let sealed = try AES.GCM.open(box, using: SymmetricKey(data: Data(repeating: 7, count: 32)),
                                          authenticating: packet.prefix(12))
            let opus = try await receiver.decryptDiscordAudioFrame(sealed, from: "200")
            XCTAssertFalse(opus.isEmpty)
            if index >= 2 {
                XCTAssertEqual(opus, RTPPacketBuilder.opusSilenceFrame)
            } else {
                let decoded = try decoder.decode(opus)
                if index == 1 {
                    let samples = try XCTUnwrap(decoded.floatChannelData)[0]
                    let energy = (0..<960).reduce(Float.zero) { $0 + samples[2 * $1] * samples[2 * $1] }
                    XCTAssertGreaterThan(energy, 1, "The encrypted final tone must reach the decoder")
                }
            }
        }
        if rekey {
            let joining = DaveSessionCoordinator(limits: .init(unrecognizedRosterMemberPolicy: .failClosed))
            try await joining.configureForDiscordVoice(groupId: 300, selfUserId: "500", protocolVersion: 1)
            _ = try await joining.registerDiscordExternalSender(sender, publishInitialKeyPackage: false)
            let roster = DiscordDaveRosterSnapshot(userIds: ["200", "400", "500"], revision: 3)
            await gateway.emitClientsConnect(["500", "500"])
            await waitUntil { await service.diagnosticsSnapshot().daveRosterRevision == 3 }
            try await receiver.updateDiscordRecognizedRoster(roster)
            try await joining.updateDiscordRecognizedRoster(roster)
            try write("REKEY_PACKAGE", await joining.getMarshalledKeyPackage())
            let update = try read("REKEY_PROPOSAL")
            _ = try await receiver.processDiscordProposalsForOutbound(update, rosterRevision: 3)
            await gateway.emitMlsProposals(update)
            await waitUntil { await gateway.commitWelcomePayloads.count == 2 }
            let replies = await gateway.commitWelcomePayloads
            guard replies.count == 2 else { return XCTFail("Missing rekey response") }
            try write("REKEY_COMMIT_WELCOME", replies[1])
            let nextCommit = try read("REKEY_COMMIT")
            let nextWelcome = try read("REKEY_WELCOME")
            _ = try await receiver.processDiscordCommitForOutbound(nextCommit, transitionId: 1, rosterRevision: 3)
            _ = try await joining.processDiscordWelcomeForOutbound(nextWelcome, transitionId: 1, rosterRevision: 3)
            await gateway.emitMlsAnnounceCommit(nextCommit, transitionId: 1)
            await waitUntil { await gateway.transitionReadyIds.contains(1) }
            await gateway.emitExecuteTransition(1)
            _ = await receiver.executeDiscordTransition(1)
            _ = await joining.executeDiscordTransition(1)
            await waitUntil { await service.diagnosticsSnapshot().daveActiveTransitionId == 1 }
            await transport.discardPackets()
            try await service.speak(pcm: makeRenderedBuffer())
            let nextPackets = await transport.sentPackets.filter { $0.count > 12 }
            XCTAssertEqual(nextPackets.count, 7)
            for packet in nextPackets {
                let box = try AES.GCM.SealedBox(
                    nonce: AES.GCM.Nonce(data: Data(packet.suffix(4)) + Data(count: 8)),
                    ciphertext: packet.dropFirst(12).dropLast(20), tag: packet.dropLast(4).suffix(16)
                )
                let sealed = try AES.GCM.open(box, using: SymmetricKey(data: Data(repeating: 7, count: 32)),
                                              authenticating: packet.prefix(12))
                let a = try await receiver.decryptDiscordAudioFrame(sealed, from: "200")
                let b = try await joining.decryptDiscordAudioFrame(sealed, from: "200")
                XCTAssertTrue(!a.isEmpty && a == b, "Both members must decrypt the same post-rekey media")
            }
            await joining.reset()
            await receiver.reset()
            await service.disconnect()
            return
        }
        await gateway.emitClientDisconnect("400")
        await gateway.emitClientDisconnect("400")
        await waitUntil { await service.diagnosticsSnapshot().daveMediaReady == false }
        let departure = await service.diagnosticsSnapshot()
        XCTAssertEqual(departure.daveRosterRevision, 3)
        XCTAssertEqual(departure.status, "connected")
        await service.disconnect()
        await receiver.reset()
    }

    func testDiagnosticSummaryExcludesPayloadsAndURLs() {
        let marker = "sensitive-test-data"
        let network = URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: marker])
        XCTAssertFalse(voiceErrorSummary(network).contains(marker))
        XCTAssertFalse(voiceErrorSummary(VoicePipelineError.unexpectedPayload(marker)).contains(marker))
    }

    func testSharedVoiceSequenceRejectsReplaysAndGapsAcrossWrap() {
        var cursor = VoiceGatewaySequence()
        XCTAssertEqual(cursor.ack, -1)
        for sequence in [65534, 65535, 0, 1] {
            XCTAssertEqual(cursor.accept(sequence), .accepted)
            XCTAssertEqual(cursor.accept(sequence), .replay)
        }
        XCTAssertEqual(cursor.accept(65535), .replay)
        XCTAssertEqual(cursor.accept(3), .gap)
        XCTAssertEqual(cursor.accept(-1), .gap)
        XCTAssertEqual(cursor.ack, 1)
        XCTAssertEqual(cursor.accept(2), .accepted)
    }

    func testRapidRosterChurnIsIdempotentAndInvalidBatchesAreAtomic() throws {
        var roster = VoiceDaveRoster()
        XCTAssertTrue(try roster.update(joining: ["200"]))
        for _ in 0..<256 {
            XCTAssertTrue(try roster.update(joining: ["400", "400"]))
            XCTAssertFalse(try roster.update(joining: ["400"]))
            XCTAssertTrue(try roster.update(leaving: "400"))
            XCTAssertFalse(try roster.update(leaving: "400"))
        }
        XCTAssertThrowsError(try roster.update(joining: ["500", "00"]))
        XCTAssertEqual(roster.snapshot, .init(userIds: ["200"], revision: 513))
    }

    func testMandatoryDaveRejectsAbsentNegotiationAndDowngrade() async throws {
        for version: UInt16? in [nil, 0, 1] {
            let gateway = FakeVoiceGateway(server: makeVoiceServerInfo(), requiresDave: true)
            let transport = FakeVoiceTransport()
            let service = VoicePlaybackService(gatewayFactory: { _, _ in gateway }, transportFactory: { _, _ in transport })
            let task = Task { try await service.connect(server: gateway.server) }
            await waitUntil { await gateway.connectCount == 1 }
            await gateway.emitReady()
            await gateway.emitSessionDescription(daveProtocolVersion: version)
            if version == 1 {
                await waitUntil { await service.getDaveDiagnostics() != nil }
                await gateway.emitPrepareTransition(version: 0, transitionId: 72)
            }
            if case .success = await task.result { XCTFail("Transport-only connection") }
            let retry = await service.failureAllowsRecovery
            let sent = await transport.sentPackets
            XCTAssertFalse(retry)
            XCTAssertTrue(sent.isEmpty)
            await service.disconnect()
        }
    }

    func testResumeGatesMediaAndRepeatedDropsConsumeBudget() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)
        await gateway.emitClose(1006)
        do {
            try await playback.speak(pcm: makeRenderedBuffer())
            XCTFail("No media during an unconfirmed resume")
        } catch VoicePipelineError.daveNotReady {}
        let packets = await transport.sentPackets
        XCTAssertTrue(packets.isEmpty)
        await gateway.emitResumed()
        await waitUntil { await playback.diagnosticsSnapshot().voiceResumeSuccesses == 1 }
        try await playback.speak(pcm: makeRenderedBuffer())
        await gateway.emitClose(1006)
        let count = await gateway.resumeCount
        XCTAssertEqual(count, 1)
        guard case .failed = await playback.currentStatus else { return XCTFail("Expected a clean rejoin") }
    }

    func testMeshRevocationAndRegrantCannotReviveOldAudio() async throws {
        let permit = DiscordWritePermit()
        permit.update(enabled: true, deadline: nil)
        let gateway = FakeVoiceGateway(server: makeVoiceServerInfo())
        let transport = FakeVoiceTransport()
        let playback = VoicePlaybackService(outputGeneration: { try? permit.capture() },
                                            gatewayFactory: { _, _ in gateway }, transportFactory: { _, _ in transport })
        try await connect(playback, gateway)
        permit.update(enabled: false, deadline: nil)
        permit.update(enabled: true, deadline: nil)
        do {
            try await playback.speak(pcm: makeRenderedBuffer())
            XCTFail("Old owner sent audio")
        } catch VoicePipelineError.notConnected {}
        let sent = await transport.sentPackets
        XCTAssertTrue(sent.isEmpty)
        await playback.disconnect()
    }

    func testOverlappingPlaybackReservesDistinctTransportNonces() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)
        await transport.setSendsBlocked(true)
        let first = Task { try await playback.speak(pcm: makeRenderedBuffer()) }
        await waitUntil { await transport.blockedSendCount == 1 }
        let second = Task { try await playback.speak(pcm: makeRenderedBuffer()) }
        await waitUntil { await transport.blockedSendCount == 2 }
        await transport.setSendsBlocked(false)
        await transport.releaseBlockedSends()
        try await first.value
        try await second.value
        let packets = await transport.sentPackets
        XCTAssertEqual(packets.count, 14)
        XCTAssertEqual(Set(packets.map { Data($0.suffix(4)) }).count, packets.count)
        XCTAssertEqual(Set(packets.map { Data($0[2..<4]) }).count, packets.count)
        await playback.disconnect()
    }

    func testConnectCompletesWithoutDave() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)

        let status = await playback.currentStatus
        XCTAssertEqual(status, .connected)
        let started = await transport.started
        XCTAssertTrue(started)
        let selects = await gateway.selectProtocolCount
        XCTAssertEqual(selects, 1)
    }

    func testConnectingVoiceSessionAcceptsQueuedAnnouncements() {
        XCTAssertTrue(VoiceConnectionStatus.connecting.canQueueAnnouncements)
        XCTAssertTrue(VoiceConnectionStatus.recovering("rejoining").canQueueAnnouncements)
        XCTAssertFalse(VoiceConnectionStatus.failed("offline").canQueueAnnouncements)
    }

    func testDuplicateHandshakeEventsAreIdempotent() async throws {
        let (playback, gateway, transport) = makePipeline()
        let connectTask = Task { try await playback.connect(server: gateway.server) }
        await waitUntil { await gateway.connectCount == 1 }

        await gateway.emitReady()
        await gateway.emitReady(ssrc: 999)
        let selects = await gateway.selectProtocolCount
        XCTAssertEqual(selects, 1, "a replayed READY must not replace the active UDP transport")

        await gateway.emitSessionDescription(daveProtocolVersion: nil)
        await gateway.emitSessionDescription(daveProtocolVersion: nil)
        try await connectTask.value

        let status = await playback.currentStatus
        let stopped = await transport.stopped
        XCTAssertEqual(status, .connected)
        XCTAssertFalse(stopped)
    }

    func testRepeatedConnectForSameActiveServerIsIgnored() async throws {
        let (playback, gateway, _) = makePipeline()
        try await connect(playback, gateway)

        try await playback.connect(server: gateway.server)

        let status = await playback.currentStatus
        let connects = await gateway.connectCount
        XCTAssertEqual(status, .connected)
        XCTAssertEqual(connects, 1, "replayed credentials must not reopen an active voice WebSocket")
    }

    func testFinalFramePaddingDrainsOpusOnlyWhenNeeded() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)
        let delay = try OpusFrameEncoder().lookahead
        XCTAssertGreaterThan(delay, 0)
        let boundary = OpusFrameEncoder.samplesPerFrame - delay
        for (length, encoded) in [(boundary, 1), (boundary + 1, 2), (960, 2), (961, 2)] {
            let before = await transport.sentPackets.count
            try await playback.speak(pcm: makeRenderedBuffer(frames: length))
            let after = await transport.sentPackets.count
            XCTAssertEqual(after - before, encoded + 5, "PCM frames: \(length)")
        }
        await playback.disconnect()
    }

    func testSpeakSendsFramesOverTransport() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)

        try await playback.speak(pcm: makeRenderedBuffer())

        let packets = await transport.sentPackets
        XCTAssertFalse(packets.isEmpty, "PCM must produce RTP packets on the transport")
        let diagnostics = await playback.diagnosticsSnapshot()
        XCTAssertEqual(diagnostics.opusProfile, "reliable")
        XCTAssertGreaterThan(diagnostics.encodedAudioPacketCount, 0)
        XCTAssertGreaterThan(diagnostics.encodedAudioByteCount, 0)
        XCTAssertEqual(diagnostics.audioEncodeFailureCount, 0)
        XCTAssertEqual(diagnostics.audioSendFailureCount, 0)
        let speaking = await gateway.speakingUpdates
        XCTAssertEqual(speaking.first, true)
    }

    func testHealthySessionDoesNotRefreshSolelyForLongIdle() async throws {
        let clock = TestDateClock()
        let (playback, gateway, transport) = makePipeline(
            recoveredDaveIdleRefreshInterval: 60,
            now: clock.now
        )
        try await connect(playback, gateway)

        try await playback.speak(pcm: makeRenderedBuffer())
        let firstPacketCount = await transport.sentPackets.count
        clock.advance(by: 61)
        try await playback.speak(pcm: makeRenderedBuffer())

        let diagnostics = await playback.diagnosticsSnapshot()
        let finalPacketCount = await transport.sentPackets.count
        XCTAssertEqual(diagnostics.status, "connected")
        XCTAssertFalse(diagnostics.recoveredDaveIdleRefreshArmed)
        XCTAssertGreaterThan(finalPacketCount, firstPacketCount)
        await playback.disconnect()
    }

    func testFreshSessionDiscardsIdleRefreshArmedByEarlierFailure() async throws {
        let clock = TestDateClock()
        let server = makeVoiceServerInfo()
        let firstGateway = FakeVoiceGateway(server: server)
        let secondGateway = FakeVoiceGateway(server: server)
        let firstTransport = FakeVoiceTransport()
        let secondTransport = FakeVoiceTransport()
        let pipeline = SequencedVoicePipeline(
            gateways: [firstGateway, secondGateway],
            transports: [firstTransport, secondTransport]
        )
        let playback = VoicePlaybackService(
            gatewayFactory: { session, info in pipeline.makeGateway(session, info) },
            transportFactory: { host, port in pipeline.makeTransport(host, port) },
            daveTransitionGateProgressTimeout: .milliseconds(50),
            recoveredDaveIdleRefreshInterval: 60,
            now: clock.now
        )

        try await connect(playback, firstGateway)
        await firstGateway.emitPrepareEpoch(version: 1, epoch: 1, transitionId: 19)
        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }
        var diagnostics = await playback.diagnosticsSnapshot()
        XCTAssertTrue(diagnostics.recoveredDaveIdleRefreshArmed)

        await playback.disconnect()
        await playback.discardRecoveredDaveIdleRefresh()
        try await connect(playback, secondGateway)
        try await playback.speak(pcm: makeRenderedBuffer())
        let firstPacketCount = await secondTransport.sentPackets.count
        clock.advance(by: 61)
        try await playback.speak(pcm: makeRenderedBuffer())

        diagnostics = await playback.diagnosticsSnapshot()
        let finalPacketCount = await secondTransport.sentPackets.count
        XCTAssertEqual(diagnostics.status, "connected")
        XCTAssertFalse(diagnostics.recoveredDaveIdleRefreshArmed)
        XCTAssertGreaterThan(finalPacketCount, firstPacketCount)
        await playback.disconnect()
    }

    func testRecoveredDaveFailureRefreshesMediaOnceAfterLongIdle() async throws {
        let clock = TestDateClock()
        let server = makeVoiceServerInfo()
        let firstGateway = FakeVoiceGateway(server: server)
        let secondGateway = FakeVoiceGateway(server: server)
        let thirdGateway = FakeVoiceGateway(server: server)
        let firstTransport = FakeVoiceTransport()
        let secondTransport = FakeVoiceTransport()
        let thirdTransport = FakeVoiceTransport()
        let pipeline = SequencedVoicePipeline(
            gateways: [firstGateway, secondGateway, thirdGateway],
            transports: [firstTransport, secondTransport, thirdTransport]
        )
        let playback = VoicePlaybackService(
            gatewayFactory: { session, info in pipeline.makeGateway(session, info) },
            transportFactory: { host, port in pipeline.makeTransport(host, port) },
            daveTransitionGateProgressTimeout: .milliseconds(50),
            recoveredDaveIdleRefreshInterval: 60,
            now: clock.now
        )

        try await connect(playback, firstGateway)
        await firstGateway.emitPrepareEpoch(version: 1, epoch: 1, transitionId: 19)
        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }
        var diagnostics = await playback.diagnosticsSnapshot()
        XCTAssertTrue(diagnostics.recoveredDaveIdleRefreshArmed)
        XCTAssertFalse(diagnostics.lastFailureIsHistorical)

        await playback.disconnect()
        try await connect(playback, secondGateway)
        diagnostics = await playback.diagnosticsSnapshot()
        XCTAssertTrue(diagnostics.recoveredDaveIdleRefreshArmed)
        XCTAssertTrue(diagnostics.lastFailureIsHistorical)

        try await playback.speak(pcm: makeRenderedBuffer())
        let packetsBeforeIdleRefresh = await secondTransport.sentPackets.count
        clock.advance(by: 61)
        do {
            try await playback.speak(pcm: makeRenderedBuffer())
            XCTFail("the first post-DAVE long idle must rebuild media before speaking")
        } catch VoicePipelineError.socketClosed {
            // Expected: the announcer retains the batch and AppModel performs
            // its existing bounded automatic rejoin.
        } catch {
            XCTFail("expected socketClosed for the one-shot media rebuild, got \(error)")
        }

        diagnostics = await playback.diagnosticsSnapshot()
        let packetsAfterIdleRefresh = await secondTransport.sentPackets.count
        XCTAssertEqual(diagnostics.status, "failed")
        XCTAssertFalse(diagnostics.recoveredDaveIdleRefreshArmed)
        XCTAssertEqual(packetsAfterIdleRefresh, packetsBeforeIdleRefresh)
        XCTAssertTrue(diagnostics.lastFailureReason?.contains("rebuilding once") == true)

        await playback.disconnect()
        try await connect(playback, thirdGateway)
        try await playback.speak(pcm: makeRenderedBuffer())
        let firstReplacementPacketCount = await thirdTransport.sentPackets.count
        clock.advance(by: 61)
        try await playback.speak(pcm: makeRenderedBuffer())

        diagnostics = await playback.diagnosticsSnapshot()
        let finalReplacementPacketCount = await thirdTransport.sentPackets.count
        XCTAssertEqual(diagnostics.status, "connected")
        XCTAssertFalse(diagnostics.recoveredDaveIdleRefreshArmed)
        XCTAssertGreaterThan(finalReplacementPacketCount, firstReplacementPacketCount)
        await playback.disconnect()
    }

    func testCancellingActiveSpeechFailsSessionForCleanRecovery() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)

        // Keep the task in the pacing loop long enough to cancel mid-utterance.
        let speaking = Task {
            try await playback.speak(pcm: makeRenderedBuffer(frames: 48_000))
        }
        await waitUntil { !(await transport.sentPackets).isEmpty }

        speaking.cancel()
        _ = try? await speaking.value
        await waitUntil {
            if case .failed = await playback.currentStatus { return true }
            return false
        }
    }

    func testCancellingBlockedSpeechReturnsWithoutManualSendRelease() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)
        await transport.setSendsBlocked(true)
        let completion = CompletionSignal()

        let speech = Task {
            _ = try? await playback.speak(pcm: makeRenderedBuffer(frames: 48_000))
            await completion.finish()
        }
        await waitUntil { await transport.blockedSendCount == 1 }

        speech.cancel()
        await waitUntil(timeout: 1) { await completion.isCompleted }
        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }
        _ = await speech.result
    }

    func testCancellingSpeechBeforeSpeakingIndicatorFailsSessionForRecovery() async throws {
        let (playback, gateway, _) = makePipeline()
        try await connect(playback, gateway)
        await gateway.setSpeakingSendsBlocked(true)

        let speech = Task {
            _ = try? await playback.speak(pcm: makeRenderedBuffer(frames: 48_000))
        }
        await waitUntil { await gateway.blockedSpeakingSendCount == 1 }

        // The websocket write is wedged before `streamSpeech` has set
        // `isSpeaking`. Cancellation must still fail this generation rather
        // than leave a connected-looking silent voice session behind.
        speech.cancel()
        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }

        await gateway.releaseBlockedSpeakingSends()
        _ = await speech.result
    }

    func testSpeakingUpdatesStayOrderedAcrossOverlappingUtterances() async throws {
        let (playback, gateway, _) = makePipeline()
        try await connect(playback, gateway)
        await gateway.setSpeakingFalseSendsBlocked(true)

        // Let A reach its asynchronous teardown, then begin B while A's
        // `speaking: false` write is still in flight. Discord must see A's
        // false before B's true; otherwise the delayed false can mute B.
        let first = Task {
            try await playback.speak(pcm: makeRenderedBuffer())
        }
        await waitUntil { await gateway.blockedSpeakingFalseSendCount == 1 }

        let second = Task {
            try await playback.speak(pcm: makeRenderedBuffer())
        }
        try? await Task.sleep(for: .milliseconds(80))
        let updatesWhileTeardownBlocked = await gateway.speakingUpdates
        XCTAssertEqual(
            updatesWhileTeardownBlocked,
            [true],
            "the next speaking update must wait behind the prior teardown"
        )

        await gateway.setSpeakingFalseSendsBlocked(false)
        await gateway.releaseBlockedSpeakingFalseSends()
        try await first.value
        try await second.value
        await waitUntil { (await gateway.speakingUpdates).count == 4 }
        let finalUpdates = await gateway.speakingUpdates
        XCTAssertEqual(finalUpdates, [true, false, true, false])
    }

    func testNewSpeechReservesSpeakingOwnershipBeforeItsTrueUpdateCompletes() async throws {
        let (playback, gateway, _) = makePipeline()
        try await connect(playback, gateway)

        // Let A start normally, then hold B's `speaking: true` write. A's
        // asynchronous teardown now runs while B's update is in flight. It
        // must see B's reserved receipt and not queue a stale false behind it.
        let first = Task {
            try await playback.speak(pcm: makeRenderedBuffer())
        }
        await waitUntil { (await gateway.speakingUpdates) == [true] }

        await gateway.setSpeakingSendsBlocked(true)
        let second = Task {
            try await playback.speak(pcm: makeRenderedBuffer())
        }
        await waitUntil { await gateway.blockedSpeakingSendCount == 1 }

        try await first.value
        try? await Task.sleep(for: .milliseconds(80))
        await gateway.setSpeakingSendsBlocked(false)
        await gateway.releaseBlockedSpeakingSends()
        try await second.value

        await waitUntil { (await gateway.speakingUpdates).count >= 3 }
        try? await Task.sleep(for: .milliseconds(80))
        let updates = await gateway.speakingUpdates
        XCTAssertEqual(
            updates,
            [true, true, false],
            "an old teardown must not enqueue false after a newer true update"
        )
    }

    func testNetworkPathBaselineDoesNotRecoverHealthyIdleSession() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)

        await transport.emitNetworkPathUpdate(makePath(status: .satisfied, interfaces: [.wifi]))
        let status = await playback.currentStatus
        XCTAssertEqual(status, .connected, "the first path observation is only a baseline")
    }

    func testUsableNetworkPathChangeRebuildsIdleSessionBeforeNextRead() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)

        await transport.emitNetworkPathUpdate(makePath(status: .satisfied, interfaces: [.wifi]))
        await transport.emitNetworkPathUpdate(makePath(status: .satisfied, interfaces: [.cellular]))
        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }
    }

    func testSameInterfaceRouteChangeRebuildsSessionBeforeNextRead() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)

        let wifi = makePath(status: .satisfied, interfaces: [.wifi])
        // `NWPath` can change when a device roams between Wi-Fi access points
        // even if its public interface summary is still `satisfied Wi-Fi`.
        // The transport already suppressed the initial baseline, so this later
        // callback must rebuild rather than leave UDP pinned to the old route.
        await transport.emitNetworkPathRouteChange(from: wifi, to: wifi)

        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }
    }

    func testRouteSettleCooldownSurvivesAutomaticRecoveryConnection() async throws {
        let server = makeVoiceServerInfo()
        let firstGateway = FakeVoiceGateway(server: server)
        let secondGateway = FakeVoiceGateway(server: server)
        let firstTransport = FakeVoiceTransport()
        let secondTransport = FakeVoiceTransport()
        let pipeline = SequencedVoicePipeline(
            gateways: [firstGateway, secondGateway],
            transports: [firstTransport, secondTransport]
        )
        let playback = VoicePlaybackService(
            gatewayFactory: { session, info in pipeline.makeGateway(session, info) },
            transportFactory: { host, port in pipeline.makeTransport(host, port) }
        )

        let firstConnect = Task { try await playback.connect(server: server) }
        await waitUntil { await firstGateway.connectCount == 1 }
        await firstGateway.emitReady()
        await firstGateway.emitSessionDescription(daveProtocolVersion: nil)
        try await firstConnect.value

        let wifi = makePath(status: .satisfied, interfaces: [.wifi])
        await firstTransport.emitNetworkPathRouteChange(from: wifi, to: wifi)
        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }

        // This is the service-level equivalent of AppModel's automatic
        // recovery teardown: retain the path cooldown, then establish a clean
        // replacement connection on the route that is still settling.
        await playback.disconnect(preservingNetworkPathRecoveryCooldown: true)
        let secondConnect = Task { try await playback.connect(server: server) }
        await waitUntil { await secondGateway.connectCount == 1 }
        await secondGateway.emitReady(ssrc: 84)
        await secondGateway.emitSessionDescription(daveProtocolVersion: nil)
        try await secondConnect.value

        await secondTransport.emitNetworkPathRouteChange(from: wifi, to: wifi)
        try? await Task.sleep(for: .milliseconds(50))
        let status = await playback.currentStatus
        XCTAssertEqual(status, .connected, "route-settle churn must not consume another automatic rejoin")
        let replacementStopped = await secondTransport.stopped
        XCTAssertFalse(replacementStopped)

        await playback.disconnect()
    }

    func testPathRecoveryBudgetDefersChurnThenRearmsAfterStability() async throws {
        let server = makeVoiceServerInfo()
        let firstGateway = FakeVoiceGateway(server: server)
        let secondGateway = FakeVoiceGateway(server: server)
        let firstTransport = FakeVoiceTransport()
        let secondTransport = FakeVoiceTransport()
        let pipeline = SequencedVoicePipeline(
            gateways: [firstGateway, secondGateway],
            transports: [firstTransport, secondTransport]
        )
        let playback = VoicePlaybackService(
            gatewayFactory: { session, info in pipeline.makeGateway(session, info) },
            transportFactory: { host, port in pipeline.makeTransport(host, port) },
            networkPathRecoveryBudgetStabilityWindow: .milliseconds(100)
        )

        let firstConnect = Task { try await playback.connect(server: server) }
        await waitUntil { await firstGateway.connectCount == 1 }
        await firstGateway.emitReady()
        await firstGateway.emitSessionDescription(daveProtocolVersion: nil)
        try await firstConnect.value

        let wifi = makePath(status: .satisfied, interfaces: [.wifi])
        await firstTransport.emitNetworkPathRouteChange(from: wifi, to: wifi)
        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }

        // Preserve the automatic-recovery policy, then reconnect. A route
        // returning from unavailable normally bypasses the settle cooldown;
        // it must still respect the one proactive-rebuild budget rather than
        // consume every AppModel rejoin attempt during path churn.
        await playback.disconnect(preservingNetworkPathRecoveryCooldown: true)
        let secondConnect = Task { try await playback.connect(server: server) }
        await waitUntil { await secondGateway.connectCount == 1 }
        await secondGateway.emitReady(ssrc: 85)
        await secondGateway.emitSessionDescription(daveProtocolVersion: nil)
        try await secondConnect.value

        let unavailable = makePath(status: .unsatisfied, interfaces: [])
        await secondTransport.emitNetworkPathRouteChange(from: unavailable, to: wifi)
        try? await Task.sleep(for: .milliseconds(50))
        let status = await playback.currentStatus
        XCTAssertEqual(status, .connected, "a recovered route must not spend a second automatic path rebuild")
        let replacementStopped = await secondTransport.stopped
        XCTAssertFalse(replacementStopped)

        // Once the replacement has stayed quiet beyond the route-settle
        // window, restore the proactive guard. A later genuine handoff must
        // not be ignored permanently just because an earlier route churned.
        try? await Task.sleep(for: .milliseconds(150))
        await secondTransport.emitNetworkPathRouteChange(from: unavailable, to: wifi)
        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }

        await playback.disconnect()
    }

    func testUsableNetworkPathChangeDuringSpeechFailsForFreshRecovery() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)

        let speech = Task {
            try await playback.speak(pcm: makeRenderedBuffer(frames: 48_000))
        }
        await waitUntil { (await gateway.speakingUpdates).contains(true) }

        await transport.emitNetworkPathUpdate(makePath(status: .satisfied, interfaces: [.wifi]))
        await transport.emitNetworkPathUpdate(makePath(status: .unsatisfied, interfaces: []))
        let statusAfterRouteLoss = await playback.currentStatus
        XCTAssertEqual(statusAfterRouteLoss, .connected, "route loss alone waits for a usable route")
        await transport.emitNetworkPathUpdate(makePath(status: .satisfied, interfaces: [.cellular]))

        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }
        _ = try? await speech.value
    }

    func testConnectWhileConnectingThrows() async throws {
        let (playback, gateway, _) = makePipeline()
        let firstConnect = Task { try await playback.connect(server: gateway.server) }
        await waitUntil { await gateway.connectCount == 1 }

        do {
            try await playback.connect(server: gateway.server)
            XCTFail("second connect while connecting must throw")
        } catch {
            // expected
        }

        // Unblock and fail the first attempt cleanly.
        await gateway.emitClose(4006)
        _ = try? await firstConnect.value
    }

    func testAbnormalCloseResumesInPlace() async throws {
        let (playback, gateway, _) = makePipeline()
        try await connect(playback, gateway)

        await gateway.emitClose(1006)
        await waitUntil { await gateway.resumeCount == 1 }

        await gateway.emitResumed()
        let status = await playback.currentStatus
        XCTAssertEqual(status, .connected, "a confirmed resume must keep the session connected")
    }

    func testNonResumableCloseFailsWithoutResume() async throws {
        let (playback, gateway, _) = makePipeline()
        try await connect(playback, gateway)

        await gateway.emitClose(4006)
        await waitUntil {
            if case .failed = await playback.currentStatus { return true }
            return false
        }
        let resumes = await gateway.resumeCount
        XCTAssertEqual(resumes, 0, "4006 invalidates the session; resume must not be attempted")
    }

    func testUnconfirmedResumeFailsAfterTimeout() async throws {
        let (playback, gateway, _) = makePipeline(resumeConfirmationTimeout: .milliseconds(100))
        try await connect(playback, gateway)

        await gateway.emitClose(1006)
        await waitUntil { await gateway.resumeCount == 1 }

        await waitUntil {
            if case .failed = await playback.currentStatus { return true }
            return false
        }
    }

    /// Regression: a coordinator configured the way `establishDaveSession`
    /// does — including the persistent `authSessionId` — must be able to
    /// marshal its MLS key package. On framework builds with a null key
    /// store (pre-1.3.1 libdave-swift), a non-nil id aborts leaf-node init
    /// and the handshake dies at the media-readiness timeout with no audio.
    func testDaveCoordinatorWithAuthSessionIdProducesKeyPackage() async throws {
        let coordinator = DaveSessionCoordinator(authSessionId: "1077354549104345159")
        _ = try await coordinator.configureDiscordVoiceSession(
            groupId: 1_480_049_140_082_933_860,
            selfUserId: "1077354549104345159",
            protocolVersion: 1
        )
        let keyPackage = try await coordinator.getMarshalledKeyPackage()
        XCTAssertFalse(keyPackage.isEmpty, "configured session must yield a non-empty MLS key package")
    }

    func testPreGroupMlsProposalsAreIgnoredWithoutFailingConnection() async throws {
        let (playback, gateway, transport) = makePipeline()
        let connectTask = Task { try await playback.connect(server: gateway.server) }
        await waitUntil { await gateway.connectCount == 1 }
        await gateway.emitReady()

        // Discord can replay buffered binary MLS gateway traffic before the
        // SESSION_DESCRIPTION has given us a DAVE group. These bytes must be
        // ignored, rather than parsed as an MLS proposal or treated as a fatal
        // protocol failure. Deliberately do not pretend this is a valid MLS
        // message: native acceptance needs a real Discord fixture.
        await gateway.emitMlsProposals(Data([0x01, 0x02, 0x03]))
        await gateway.emitSessionDescription(daveProtocolVersion: 1)

        await waitUntil { await playback.getDaveDiagnostics() != nil }
        try? await Task.sleep(for: .milliseconds(50))

        let status = await playback.currentStatus
        let commitWelcomes = await gateway.commitWelcomePayloads
        let packets = await transport.sentPackets
        XCTAssertEqual(status, .connecting, "a pre-group proposal must not fail the pending DAVE handshake")
        XCTAssertTrue(commitWelcomes.isEmpty, "pre-group proposals must not generate an MLS commit/welcome")
        XCTAssertTrue(packets.isEmpty)

        await playback.disconnect()
        _ = await connectTask.result
    }

    func testDaveGroupIsTheVoiceChannelNotTheGuild() async throws {
        // libdave ignores every Commit whose group differs from the one it was
        // initialised with. A guild-ID group still joined by Welcome, then fell
        // an epoch behind — inaudible to listeners — at the next arrival.
        let (playback, gateway, _) = makePipeline()
        let connectTask = Task { try await playback.connect(server: gateway.server) }
        await waitUntil { await gateway.connectCount == 1 }
        await gateway.emitReady()
        await gateway.emitSessionDescription(daveProtocolVersion: 1)
        await waitUntil { await playback.getDaveDiagnostics() != nil }

        let diagnostics = await playback.getDaveDiagnostics()
        let configured = diagnostics?.recentEvents.first { $0.kind == .sessionConfigured }
        XCTAssertEqual(configured?.detail, "group \(gateway.server.channelID), protocol 1")

        await playback.disconnect()
        _ = await connectTask.result
    }

    func testDaveDowngradeWaitsForMatchingExecuteBeforeCompletingConnection() async throws {
        let (playback, gateway, transport) = makePipeline()
        let connectTask = Task { try await playback.connect(server: gateway.server) }
        await waitUntil { await gateway.connectCount == 1 }
        await gateway.emitReady()
        await gateway.emitSessionDescription(daveProtocolVersion: 1)

        // Call downgrades to transport-only before the MLS handshake finishes.
        await gateway.emitPrepareTransition(version: 0, transitionId: 5)
        await waitUntil { await gateway.transitionReadyIds.contains(5) }

        // `transition-ready` only acknowledges preparation. It is unsafe to
        // complete the pipeline (and allow media) until Discord authorizes the
        // exact same transition ID with Execute.
        let statusBeforeExecute = await playback.currentStatus
        let packetsBeforeExecute = await transport.sentPackets
        XCTAssertEqual(statusBeforeExecute, .connecting)
        XCTAssertTrue(packetsBeforeExecute.isEmpty)

        await gateway.emitExecuteTransition(4)
        try? await Task.sleep(for: .milliseconds(50))
        let statusAfterWrongExecute = await playback.currentStatus
        XCTAssertEqual(statusAfterWrongExecute, .connecting, "an Execute for a different transition must not downgrade media")

        await gateway.emitExecuteTransition(5)

        try await connectTask.value
        let status = await playback.currentStatus
        XCTAssertEqual(status, .connected)

        try await playback.speak(pcm: makeRenderedBuffer())
        let packets = await transport.sentPackets
        XCTAssertFalse(packets.isEmpty, "downgraded session must still send audio frames")
    }

    func testDaveDowngradeHonorsExecuteAlreadyProcessedBeforePrepareHandler() async throws {
        let (playback, gateway, _) = makePipeline(
            daveDowngradeTransitionTimeout: .milliseconds(500)
        )
        let connectTask = Task { try await playback.connect(server: gateway.server) }
        await waitUntil { await gateway.connectCount == 1 }
        await gateway.emitReady()
        await gateway.emitSessionDescription(daveProtocolVersion: 1)
        await waitUntil { await playback.getDaveDiagnostics() != nil }

        // A retained/replayed Execute can reach the callback before the
        // serialized Prepare handler runs. Once transition-ready is sent, the
        // recorded earlier receipt must finish the downgrade rather than let
        // its watchdog mistake the already-seen Execute for packet loss.
        await gateway.emitExecuteTransition(17)
        try? await Task.sleep(for: .milliseconds(20))
        await gateway.emitPrepareTransition(version: 0, transitionId: 17)
        await waitUntil { await gateway.transitionReadyIds.contains(17) }

        try await connectTask.value
        let status = await playback.currentStatus
        XCTAssertEqual(status, .connected)
    }

    func testDaveDowngradeRetainsExecuteQueuedDuringCoordinatorSetup() async throws {
        let (playback, gateway, _) = makePipeline(
            daveDowngradeTransitionTimeout: .milliseconds(500)
        )
        let connectTask = Task { try await playback.connect(server: gateway.server) }
        await waitUntil { await gateway.connectCount == 1 }
        await gateway.emitReady()

        // SESSION_DESCRIPTION queues coordinator setup, but it does not wait
        // for libdave to finish configuring. A replayed Execute can therefore
        // be recorded before setup reaches the event tail; clearing it during
        // construction would strand the following Prepare v0 until timeout.
        await gateway.emitSessionDescription(daveProtocolVersion: 1)
        await gateway.emitExecuteTransition(18)
        await gateway.emitPrepareTransition(version: 0, transitionId: 18)
        await waitUntil { await gateway.transitionReadyIds.contains(18) }

        try await connectTask.value
        let status = await playback.currentStatus
        XCTAssertEqual(status, .connected)
    }

    func testDaveDowngradeMissingExecuteFailsAtDeadline() async throws {
        let (playback, gateway, _) = makePipeline(
            daveDowngradeTransitionTimeout: .milliseconds(100)
        )
        let connectTask = Task { try await playback.connect(server: gateway.server) }
        await waitUntil { await gateway.connectCount == 1 }
        await gateway.emitReady()
        await gateway.emitSessionDescription(daveProtocolVersion: 1)
        await gateway.emitPrepareTransition(version: 0, transitionId: 9)
        await waitUntil { await gateway.transitionReadyIds.contains(9) }

        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }
        let result = await connectTask.result
        if case .success = result {
            XCTFail("a DAVE downgrade without Execute must not leave the pipeline connected")
        }
    }

    func testPrepareEpochImmediatelyGatesMediaAndRetainsTransitionID() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)

        // Use an ID that would be corrupted by an `Int`/floating-point bridge.
        // This drives the full VoicePlaybackGateway callback path, rather than
        // testing the JSON decoder in isolation.
        let transitionID = UInt64.max - 1
        await gateway.emitPrepareEpoch(version: 1, epoch: 1, transitionId: transitionID)

        await waitUntil {
            guard let diagnostics = await playback.getDaveDiagnostics() else { return false }
            return diagnostics.pendingEpoch == 1
                && diagnostics.pendingTransitionId == transitionID
                && !diagnostics.mediaReady
        }

        do {
            try await playback.speak(pcm: makeRenderedBuffer())
            XCTFail("media must remain blocked until DAVE receives the matching Execute Transition")
        } catch VoicePipelineError.daveNotReady {
            // Expected: libdave owns readiness and has not activated this
            // transition's outbound ratchet.
        } catch {
            XCTFail("expected daveNotReady before Execute, got \(error)")
        }

        let speakingUpdates = await gateway.speakingUpdates
        let packetsBeforeExecute = await transport.sentPackets
        XCTAssertTrue(speakingUpdates.isEmpty, "DAVE gating must happen before a speaking update or trailing-silence send")
        XCTAssertTrue(packetsBeforeExecute.isEmpty)
        await playback.disconnect()
    }

    func testDaveGateProgressWatchdogRecoversStalledSecureTransition() async throws {
        let (playback, gateway, _) = makePipeline(
            daveTransitionGateProgressTimeout: .milliseconds(100)
        )
        try await connect(playback, gateway)

        // No external sender/Execute follows this upgrade. The gate remains
        // closed, so the host watchdog must recover rather than leave a
        // connected-looking announcer paused indefinitely.
        await gateway.emitPrepareEpoch(version: 1, epoch: 1, transitionId: 19)
        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }
    }

    func testDaveGateWatchdogIsNotDeferredByCallbacksBehindStalledTail() async throws {
        let (playback, gateway, _) = makePipeline(
            daveTransitionGateProgressTimeout: .milliseconds(100)
        )
        let connectTask = Task { try await playback.connect(server: gateway.server) }
        await waitUntil { await gateway.connectCount == 1 }
        await gateway.emitReady()
        await gateway.emitSessionDescription(daveProtocolVersion: 1)
        await waitUntil { await playback.getDaveDiagnostics() != nil }

        // Hold a downgrade handler in its transition-ready write. The next
        // Execute is a gated callback waiting behind that serial tail event;
        // a continuing stream of later Executes must not restart its host
        // deadline merely because they reached the gateway boundary.
        await gateway.setTransitionReadySendsBlocked(true)
        await gateway.emitPrepareTransition(version: 0, transitionId: 50)
        await waitUntil { await gateway.blockedTransitionReadySendCount == 1 }

        await gateway.emitExecuteTransition(50)
        let callbackFlood = Task {
            var transitionID: UInt64 = 51
            while !Task.isCancelled {
                await gateway.emitExecuteTransition(transitionID)
                transitionID &+= 1
                do {
                    try await Task.sleep(for: .milliseconds(20))
                } catch {
                    return
                }
            }
        }

        await waitUntil(timeout: 1) {
            if case .failed = await playback.currentStatus { return true }
            return false
        }
        callbackFlood.cancel()
        _ = await callbackFlood.result

        // The fake deliberately models a non-cooperative write. Release it so
        // the queued task can unwind after the generation is invalidated.
        await gateway.releaseBlockedTransitionReadySends()
        _ = await connectTask.result
    }

    func testZeroIDSoleMemberResetFollowsPrepareEpochWithoutLiftingDaveGate() async throws {
        let (playback, gateway, transport) = makePipeline(
            connectionReadinessTimeout: .milliseconds(250),
            daveTransitionGateProgressTimeout: .milliseconds(100)
        )
        let connectTask = Task { try await playback.connect(server: gateway.server) }
        await waitUntil { await gateway.connectCount == 1 }
        await gateway.emitReady()
        await gateway.emitSessionDescription(daveProtocolVersion: 1)
        await waitUntil { await playback.getDaveDiagnostics() != nil }

        // Discord first prepares the epoch with a normal transition ID. The
        // following Op21 ID-zero signal is the sole-member-reset discriminator;
        // its protocol version is non-zero and it must never be treated as a
        // normal transport-only downgrade or acknowledged with transition-ready.
        let epochTransitionID: UInt64 = 77
        await gateway.emitPrepareEpoch(version: 1, epoch: 1, transitionId: epochTransitionID)
        await waitUntil(timeout: 1) {
            guard let diagnostics = await playback.getDaveDiagnostics() else { return false }
            return diagnostics.pendingEpoch == 1
                && diagnostics.pendingTransitionId == epochTransitionID
                && !diagnostics.mediaReady
        }

        await gateway.emitPrepareTransition(version: 1, transitionId: 0)
        await waitUntil(timeout: 1) {
            guard let diagnostics = await playback.getDaveDiagnostics() else { return false }
            return diagnostics.lastRecoveryAction == .pauseMedia
                && diagnostics.pendingEpoch == nil
                && diagnostics.pendingTransitionId == nil
                && !diagnostics.mediaReady
        }

        let status = await playback.currentStatus
        let diagnostics = await playback.getDaveDiagnostics()
        let readyIDs = await gateway.transitionReadyIds
        let packets = await transport.sentPackets
        XCTAssertEqual(status, .connecting, "sole-member reset must not fail the pending voice connection")
        XCTAssertEqual(diagnostics?.lastRecoveryAction, .pauseMedia)
        XCTAssertNil(diagnostics?.pendingEpoch)
        XCTAssertNil(diagnostics?.pendingTransitionId)
        XCTAssertFalse(diagnostics?.mediaReady ?? true)
        XCTAssertFalse(readyIDs.contains(0), "sole-member reset must not emit a transition-ready gateway message")
        XCTAssertTrue(packets.isEmpty)

        // A normal connection deadline is appropriate for a malformed
        // handshake, but not for this valid indefinite solo state. Let the
        // injected deadline pass and prove the transport remains safely
        // connected-but-DAVE-gated rather than entering the rejoin loop.
        try? await Task.sleep(for: .milliseconds(350))
        let statusAfterOrdinaryDeadline = await playback.currentStatus
        XCTAssertEqual(statusAfterOrdinaryDeadline, .connecting)

        await playback.disconnect()
        _ = await connectTask.result
    }

    func testDisconnectResolvesConnectWhenGatewayConnectNeverReturns() async throws {
        let server = makeVoiceServerInfo()
        let gateway = FakeVoiceGateway(server: server)
        await gateway.setConnectBlocked(true)
        let transport = FakeVoiceTransport()
        let playback = VoicePlaybackService(
            gatewayFactory: { _, _ in gateway },
            transportFactory: { _, _ in transport }
        )
        let completion = CompletionSignal()

        let connectTask = Task {
            do {
                try await playback.connect(server: server)
            } catch {
                // The test expects disconnect to resolve this call even while
                // the underlying gateway ignores cancellation.
            }
            await completion.finish()
        }
        await waitUntil { await gateway.connectCount == 1 }

        await playback.disconnect()
        await waitUntil(timeout: 1) { await completion.isCompleted }
        let status = await playback.currentStatus
        XCTAssertEqual(status, .idle)

        // Let the intentionally non-cooperative fake finish its detached
        // worker so the test leaves no background work behind.
        await gateway.releaseBlockedConnects()
        _ = await connectTask.result
    }

    func testLateGatewayCallbacksCannotMutateReplacementConnection() async throws {
        let server = makeVoiceServerInfo()
        let firstGateway = FakeVoiceGateway(server: server)
        let secondGateway = FakeVoiceGateway(server: server)
        let firstTransport = FakeVoiceTransport()
        let secondTransport = FakeVoiceTransport()
        let pipeline = SequencedVoicePipeline(
            gateways: [firstGateway, secondGateway],
            transports: [firstTransport, secondTransport]
        )
        let playback = VoicePlaybackService(
            gatewayFactory: { session, info in pipeline.makeGateway(session, info) },
            transportFactory: { host, port in pipeline.makeTransport(host, port) }
        )

        let firstConnect = Task { try await playback.connect(server: server) }
        await waitUntil { await firstGateway.connectCount == 1 }
        await firstGateway.emitReady()
        await firstGateway.emitSessionDescription(daveProtocolVersion: nil)
        try await firstConnect.value
        await playback.disconnect()

        let secondConnect = Task { try await playback.connect(server: server) }
        await waitUntil { await secondGateway.connectCount == 1 }
        await secondGateway.emitReady(ssrc: 84)
        await secondGateway.emitSessionDescription(daveProtocolVersion: nil)
        try await secondConnect.value

        // Simulate callbacks retained by the closed socket arriving after the
        // replacement session is healthy. These used to overwrite the active
        // RTP/UDP state or fail the new connection.
        await firstGateway.emitReady(ssrc: 777)
        await firstGateway.emitSessionDescription(daveProtocolVersion: nil)
        await firstGateway.emitClose(4006)
        await firstGateway.emitResumed()

        let status = await playback.currentStatus
        let replacementSelects = await secondGateway.selectProtocolCount
        let staleSelects = await firstGateway.selectProtocolCount
        let replacementStopped = await secondTransport.stopped
        XCTAssertEqual(status, .connected)
        XCTAssertEqual(replacementSelects, 1)
        XCTAssertEqual(staleSelects, 1)
        XCTAssertFalse(replacementStopped, "a late READY must not stop the replacement UDP transport")

        await playback.disconnect()
    }

    func testCancellingStaleSpeechCannotFailReplacementConnection() async throws {
        let server = makeVoiceServerInfo()
        let firstGateway = FakeVoiceGateway(server: server)
        let secondGateway = FakeVoiceGateway(server: server)
        let firstTransport = FakeVoiceTransport()
        let secondTransport = FakeVoiceTransport()
        let pipeline = SequencedVoicePipeline(
            gateways: [firstGateway, secondGateway],
            transports: [firstTransport, secondTransport]
        )
        let playback = VoicePlaybackService(
            gatewayFactory: { session, info in pipeline.makeGateway(session, info) },
            transportFactory: { host, port in pipeline.makeTransport(host, port) }
        )

        let firstConnect = Task { try await playback.connect(server: server) }
        await waitUntil { await firstGateway.connectCount == 1 }
        await firstGateway.emitReady()
        await firstGateway.emitSessionDescription(daveProtocolVersion: nil)
        try await firstConnect.value

        await firstTransport.setSendsBlocked(true)
        let speechFinished = CompletionSignal()
        let staleSpeech = Task {
            _ = try? await playback.speak(pcm: makeRenderedBuffer(frames: 48_000))
            await speechFinished.finish()
        }
        await waitUntil { await firstTransport.blockedSendCount == 1 }

        await playback.disconnect()
        let secondConnect = Task { try await playback.connect(server: server) }
        await waitUntil { await secondGateway.connectCount == 1 }
        await secondGateway.emitReady(ssrc: 84)
        await secondGateway.emitSessionDescription(daveProtocolVersion: nil)
        try await secondConnect.value

        staleSpeech.cancel()
        await waitUntil(timeout: 1) { await speechFinished.isCompleted }

        let status = await playback.currentStatus
        let replacementStopped = await secondTransport.stopped
        XCTAssertEqual(status, .connected)
        XCTAssertFalse(replacementStopped)

        _ = await staleSpeech.result
        await playback.disconnect()
    }
}

extension VoicePlaybackServiceTests {
    func testOpusStereoLayoutAndReusedFinalFramePadding() throws {
        let encoder = try OpusFrameEncoder()
        let frame = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: encoder.format, frameCapacity: 960))
        for interleaved in [true, false] {
            let format = try XCTUnwrap(AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: interleaved
            ))
            let source = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 962))
            source.frameLength = 962
            let samples = try XCTUnwrap(source.floatChannelData)
            for i in 0..<962 {
                let value = Float(i + 1) / 1024
                samples[0][i * source.stride] = value
                samples[1][i * source.stride] = -value
            }
            try VoicePlaybackService.prepareOpusFrame(from: source, startingAt: 0, into: frame)
            let output = try XCTUnwrap(frame.floatChannelData)[0]
            XCTAssertEqual(frame.frameLength, 960)
            XCTAssertEqual(output[1918], 960.0 / 1024)
            XCTAssertEqual(output[1919], -960.0 / 1024)
            XCTAssertFalse(try encoder.encode(frame).isEmpty)

            try VoicePlaybackService.prepareOpusFrame(from: source, startingAt: 960, into: frame)
            XCTAssertEqual(output[0], 961.0 / 1024)
            XCTAssertEqual(output[1], -961.0 / 1024)
            XCTAssertEqual(output[2], 962.0 / 1024)
            XCTAssertEqual(output[3], -962.0 / 1024)
            XCTAssertTrue((4..<1920).allSatisfy { output[$0] == 0 })
            XCTAssertFalse(try encoder.encode(frame).isEmpty)
            XCTAssertThrowsError(try VoicePlaybackService.prepareOpusFrame(from: source, startingAt: 962, into: frame))
        }
        frame.frameLength = 480
        XCTAssertThrowsError(try encoder.encode(frame))
    }
}

extension VoicePlaybackServiceTests {
    func testPacketPacerBoundsCatchUpEvenAfterSlowWrite() {
        let start = ContinuousClock.now
        var metrics = VoiceAudioMetrics()
        var scheduled = start
        for i in 0..<10_000 {
            let late = i.isMultiple(of: 100)
            let sent = scheduled + (late ? .milliseconds(90) : .milliseconds(i % 5))
            let stalled = i.isMultiple(of: 25)
            let completion = sent + (stalled ? .milliseconds(80) : .milliseconds(1))
            scheduled = metrics.nextDeadline(scheduled: scheduled, sent: sent, completed: completion)
            XCTAssertGreaterThanOrEqual(scheduled - sent, .milliseconds(18))
            if stalled { XCTAssertEqual(scheduled - completion, .milliseconds(20)) }
        }
        XCTAssertEqual(metrics.latePackets, 100)
        XCTAssertEqual(metrics.pacingResets, 400)
        XCTAssertEqual(metrics.worstDispatchDelay, .milliseconds(90))
    }

    func testSpeechControlsFollowMediaFeedbackAndRecoverToProfile() async throws {
        let (playback, gateway, transport) = makePipeline()
        try await connect(playback, gateway)
        await transport.setMediaFeedback(.init(constrained: true))
        let loud = makeRenderedBuffer().buffer
        loud.floatChannelData![0][0] = 2
        try await playback.speak(pcm: AnnouncerAudioGuardrails.validateAndRepair(loud))
        var snapshot = await playback.diagnosticsSnapshot()
        XCTAssertEqual(snapshot.opusSettings?.bitrate, 64_000)
        XCTAssertEqual(snapshot.opusSettings?.expectedLoss, 10)
        XCTAssertNil(snapshot.mediaFeedback?.lossPercent)
        XCTAssertEqual(snapshot.audioMetrics.clippedInputSamples, 1)
        XCTAssertEqual(snapshot.audioMetrics.normalizedReads, 1)
        XCTAssertGreaterThan(snapshot.effectiveOpusKbps ?? 0, 0)
        XCTAssertGreaterThan(snapshot.audioMetrics.maxEncodeNanoseconds, 0)
        await transport.setMediaFeedback(.init(constrained: false, receiverReport: (40, 200)))
        try await playback.speak(pcm: makeRenderedBuffer())
        snapshot = await playback.diagnosticsSnapshot()
        XCTAssertEqual(snapshot.opusSettings?.expectedLoss, 20)
        XCTAssertEqual(snapshot.opusSettings?.fec, true)
        await transport.setMediaFeedback(.init(constrained: false, receiverReport: (1, 200)))
        try await playback.speak(pcm: makeRenderedBuffer())
        snapshot = await playback.diagnosticsSnapshot()
        XCTAssertEqual(snapshot.opusSettings?.bitrate, 96_000)
        XCTAssertEqual(snapshot.opusSettings?.expectedLoss, 3)
        await transport.setMediaFeedback(.init(constrained: false, receiverReport: (400, 200)))
        try await playback.speak(pcm: makeRenderedBuffer())
        snapshot = await playback.diagnosticsSnapshot()
        XCTAssertNil(snapshot.mediaFeedback?.lossPercent)
        XCTAssertEqual(snapshot.opusSettings?.expectedLoss, 10)
        await playback.disconnect()
    }

    func testMusicStereoAndPacketOwnershipAcrossBufferReuse() throws {
        let encoder = try OpusFrameEncoder(profile: .music)
        let decoder = try Opus.Decoder(format: encoder.format)
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: encoder.format, frameCapacity: 960))
        pcm.frameLength = 960
        let samples = try XCTUnwrap(pcm.floatChannelData)[0]
        var packets = [Data]()
        var copies = [[UInt8]]()
        for i in 0..<60 {
            for frame in 0..<960 {
                samples[2 * frame] = 0.3 * sin(Float(frame) * 2 * .pi / 120)
                samples[2 * frame + 1] = 0.3 * sin(Float(frame) * 2 * .pi / 80)
            }
            if i == 30 { try encoder.adapt(to: .init(constrained: true)) }
            let data = try encoder.encode(pcm)
            copies.append(Array(data))
            packets.append(data)
        }
        XCTAssertEqual(encoder.settings.bitrate, 96_000)
        XCTAssertFalse(encoder.settings.fec)
        var stereoDifference: Float = 0
        for i in packets.indices {
            XCTAssertEqual(Array(packets[i]), copies[i])
            let decoded = try decoder.decode(packets[i])
            let values = try XCTUnwrap(decoded.floatChannelData)[0]
            for j in 0..<960 { stereoDifference += abs(values[2 * j] - values[2 * j + 1]) }
        }
        XCTAssertGreaterThan(stereoDifference, 100)
        let speech = try OpusFrameEncoder(profile: .lowLatency)
        try speech.adapt(to: .init(constrained: false, receiverReport: (16, 200)))
        XCTAssertTrue(speech.settings.fec)
        try speech.adapt(to: .init(constrained: false))
        XCTAssertFalse(speech.settings.fec)
        for loss in [(-1, 100), (1, 0), (5, 20), (100, 5_000)] {
            XCTAssertNil(OpusFrameEncoder.Feedback(constrained: false, receiverReport: loss).lossPercent)
        }
    }
}

extension VoicePlaybackServiceTests {
    /// Advances only media deadlines. Inject a repeatable 85 ms scheduling
    /// stall, leaving gateway handshakes, encryption and cancellation intact.
    private final class MediaTestClock: @unchecked Sendable {
        private let lock = NSLock()
        private var instant = ContinuousClock.now
        private var waits = 0
        func now() -> ContinuousClock.Instant { lock.withLock { instant } }
        func advance(_ deadline: ContinuousClock.Instant) {
            lock.withLock {
                waits += 1
                instant = deadline + (waits.isMultiple(of: 53) ? .milliseconds(85) : .zero)
            }
        }
    }

    private actor ReadStats {
        var completed = 0
        var maximumDepth = 0
        func spoke(_ count: Int) { completed += count }
        func queued(_ depth: Int) { maximumDepth = max(maximumDepth, depth) }
    }

    private func processFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    /// Real Announcer, Opus and transport encryption, synthetic voices and
    /// gateway/UDP. The separate native MLS test exercises real group changes.
    func testAnnouncerEnduranceThroughResumeAndOwnershipChanges() async throws {
        let full = ProcessInfo.processInfo.environment["SWIFTBOT_AUDIO_ENDURANCE"] == "1"
        let cycles = full ? 20 : 2
        let bursts = full ? 5 : 1
        let stats = ReadStats()
        let initial = processFootprint()
        var peak = initial
        var encoded: UInt64 = 0
        var packetCount = 0
        var resets = 0
        var resumeCount = 0
        var rosterPauses = 0
        var encodeMilliseconds = 0.0
        let cpuStart = clock()
        let start = ContinuousClock.now
        let permit = DiscordWritePermit()
        for cycle in 0..<cycles {
            permit.update(enabled: true, deadline: nil)
            let timer = MediaTestClock()
            let gateway = FakeVoiceGateway(server: makeVoiceServerInfo())
            let transport = FakeVoiceTransport()
            let service = VoicePlaybackService(
                outputGeneration: { try? permit.capture() },
                gatewayFactory: { _, _ in gateway },
                transportFactory: { _, _ in transport },
                packetClock: VoicePacketClock(now: { timer.now() }, sleepUntil: { deadline in
                    try Task.checkCancellation()
                    timer.advance(deadline)
                })
            )
            try await connect(service, gateway)
            let announcer = try VoiceAnnouncementService(
                playback: service,
                renderOverride: { text, _ in
                    // Vary synthetic pitch, level, duration and final packet padding.
                    let count = [480, 960, 1400, 3830][text.utf8.count % 4]
                    let pcm = makeRenderedBuffer(frames: AVAudioFrameCount(count))
                    let samples = pcm.buffer.floatChannelData!
                    let amplitude: Float = text.utf8.count.isMultiple(of: 2) ? 0.04 : 0.25
                    let period = Float(100 + text.utf8.count % 80)
                    for frame in 0..<count {
                        let value = amplitude * sin(Float(frame) * 2 * .pi / period)
                        samples[0][frame] = value
                        samples[1][frame] = value
                    }
                    return pcm
                },
                onDidSpeak: { count in await stats.spoke(count) }
            )
            await announcer.setOnQueueChange { queue in await stats.queued(queue.count) }
            for burst in 0..<bursts {
                if burst == bursts / 2 {
                    await gateway.emitClose(1006)
                    let prior = await transport.sentPackets.count
                    do {
                        try await service.speak(pcm: makeRenderedBuffer())
                        XCTFail("Media escaped the resume gate")
                    } catch VoicePipelineError.daveNotReady {}
                    let after = await transport.sentPackets.count
                    XCTAssertEqual(prior, after)
                    await gateway.emitResumed()
                    await waitUntil { await service.diagnosticsSnapshot().voiceResumeSuccesses == 1 }
                }
                await transport.setMediaFeedback(.init(constrained: burst.isMultiple(of: 2)))
                await gateway.emitClientsConnect(["401", "402", "401"])
                for item in 0..<20 {
                    // Long enough to prevent message coalescing.
                    await announcer.enqueue("Read \(cycle) \(burst) " + String(repeating: "a", count: 220 + item))
                }
                await gateway.emitClientDisconnect("401")
                await gateway.emitClientDisconnect("401")
                await gateway.emitClientDisconnect("402")
                let idle = await announcer.waitUntilIdle(timeout: .seconds(20))
                guard idle else { return XCTFail("Voice queue stalled") }
                let completed = await stats.completed
                XCTAssertEqual(completed, (cycle * bursts + burst + 1) * 20)
                let health = await announcer.healthSnapshot
                XCTAssertEqual(health.queueDepth, 0)
                XCTAssertEqual(health.phase, .idle)
                let packets = await transport.sentPackets.filter { $0.count > 12 }
                XCTAssertEqual(Set(packets.map { Data($0.suffix(4)) }).count, packets.count)
                packetCount += packets.count
                await transport.discardPackets()
                peak = max(peak, processFootprint())
            }
            let diagnostics = await service.diagnosticsSnapshot()
            encoded += diagnostics.encodedAudioPacketCount
            encodeMilliseconds += (diagnostics.averageAudioEncodeMilliseconds ?? 0) * Double(diagnostics.encodedAudioPacketCount)
            resets += diagnostics.audioMetrics.pacingResets
            rosterPauses += diagnostics.audioMetrics.rosterPauses
            resumeCount += diagnostics.voiceResumeSuccesses
            XCTAssertEqual(diagnostics.audioEncodeFailureCount + diagnostics.audioSendFailureCount, 0)
            permit.update(enabled: false, deadline: nil)
            permit.update(enabled: true, deadline: nil)
            do {
                try await service.speak(pcm: makeRenderedBuffer())
                XCTFail("Regrant reactivated stale audio")
            } catch VoicePipelineError.notConnected {}
            let stale = await transport.sentPackets
            XCTAssertTrue(stale.isEmpty)
            await service.disconnect()
            let closed = await service.diagnosticsSnapshot()
            XCTAssertFalse(closed.hasOpusEncoder || closed.hasTransport || closed.hasEncryption)
        }
        let completed = await stats.completed
        let depth = await stats.maximumDepth
        XCTAssertLessThanOrEqual(depth, 20)
        XCTAssertEqual(resumeCount, cycles)
        // Each burst covers the four deterministic lengths five times:
        // 1, 2, 2 and 5 encoded packets, plus five silence packets per read.
        XCTAssertEqual(encoded, UInt64(cycles * bursts * 50))
        XCTAssertEqual(packetCount, Int(encoded) + 5 * completed)
        XCTAssertGreaterThan(resets, 0)
        let cpu = Double(clock() - cpuStart) / Double(CLOCKS_PER_SEC)
        print("Audio endurance reads=\(completed) cycles=\(cycles) resumes=\(resumeCount) packets=\(packetCount) encoded=\(encoded) resets=\(resets) rosterPauses=\(rosterPauses) depth=\(depth)")
        print("Audio endurance elapsed=\(ContinuousClock.now - start) cpuSeconds=\(cpu) encodeMs=\(encodeMilliseconds / Double(max(1, encoded))) footprintBytes=\(initial),\(peak),\(processFootprint())")
    }
}

extension VoicePlaybackServiceTests {
    func testDepartureMidSilencePausesWithoutReplayingSpeech() async throws {
        let gateway = FakeVoiceGateway(server: makeVoiceServerInfo())
        let transport = FakeVoiceTransport()
        let (release, latch) = AsyncStream<Void>.makeStream()
        defer { latch.finish() }
        let service = VoicePlaybackService(
            gatewayFactory: { _, _ in gateway },
            transportFactory: { _, _ in transport },
            packetClock: VoicePacketClock(sleepUntil: { _ in
                if await transport.sentPackets.count == 3 {
                    await gateway.emitClientDisconnect("401")
                }
            })
        )
        try await connect(service, gateway)
        await gateway.emitClientsConnect(["401"])
        await waitUntil { await service.diagnosticsSnapshot().daveRosterRevision == 2 }
        await service.setOnDebug { message in
            if message.contains("roster revision=3 ") {
                var it = release.makeAsyncIterator()
                _ = await it.next()
            }
        }
        let speech = Task { try await service.speak(pcm: makeRenderedBuffer()) }
        await waitUntil(timeout: 0.8) { await service.diagnosticsSnapshot().audioMetrics.rosterPauses == 1 }
        let gated = await transport.sentPackets
        XCTAssertEqual(gated.count, 3)
        latch.finish()
        try await speech.value
        let packets = await transport.sentPackets
        let diagnostics = await service.diagnosticsSnapshot()
        XCTAssertEqual(packets.count, 7)
        XCTAssertEqual(diagnostics.encodedAudioPacketCount, 2)
        await service.disconnect()
    }
}

extension VoicePlaybackServiceTests {
    func testConsecutiveDeparturesDuringSilenceKeepTheSameRead() async throws {
        let gateway = FakeVoiceGateway(server: makeVoiceServerInfo())
        let transport = FakeVoiceTransport()
        let (bursts, trigger) = AsyncStream<Void>.makeStream()
        let changes = Task {
            for await _ in bursts {
                // A duplicate departure is still an ordered gateway event.
                // A new receipt can arrive as the preceding waiter wakes up.
                for _ in 0..<24 {
                    await gateway.emitClientDisconnect("401")
                    await Task.yield()
                }
            }
        }
        defer { trigger.finish() }
        let service = VoicePlaybackService(
            gatewayFactory: { _, _ in gateway },
            transportFactory: { _, _ in transport },
            packetClock: VoicePacketClock(sleepUntil: { _ in
                if await transport.sentPackets.count % 7 == 3 {
                    trigger.yield()
                    await gateway.emitClientDisconnect("401")
                }
            })
        )
        try await connect(service, gateway)
        for _ in 0..<12 {
            try await service.speak(pcm: makeRenderedBuffer())
        }
        trigger.finish()
        await changes.value
        let packets = await transport.sentPackets
        let diagnostics = await service.diagnosticsSnapshot()
        XCTAssertEqual(packets.count, 12 * 7)
        XCTAssertEqual(diagnostics.encodedAudioPacketCount, 12 * 2)
        await service.disconnect()
    }
}
