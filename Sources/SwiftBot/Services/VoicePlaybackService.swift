import AVFoundation
import Accelerate
import Foundation
import OSLog
import libdave_swift
import os

/// The test clock accelerates media only. Gateway and encryption deadlines
/// always use their real monotonic clock.
struct VoicePacketClock: Sendable {
    var now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    var sleepUntil: @Sendable (ContinuousClock.Instant) async throws -> Void = {
        try await ContinuousClock().sleep(until: $0)
    }
}

struct VoiceAudioMetrics: Sendable {
    var normalizedReads = 0
    var clippedInputSamples = 0
    var lastLevel: SpeechLevel?
    var pacingResets = 0
    var latePackets = 0
    var rosterPauses = 0
    var worstDispatchDelay = Duration.zero
    var maxEncodeNanoseconds: UInt64 = 0

    mutating func record(_ level: SpeechLevel) {
        lastLevel = level
        clippedInputSamples += level.clippedSamples
        if level.gain != 1 { normalizedReads += 1 }
    }

    /// Allow at most 2 ms of catch-up. A blocked write must not cause a
    /// burst of packets as the loop works through expired deadlines.
    mutating func nextDeadline(
        scheduled: ContinuousClock.Instant,
        sent: ContinuousClock.Instant,
        completed: ContinuousClock.Instant
    ) -> ContinuousClock.Instant {
        let interval = Duration.milliseconds(20)
        let delay = sent - scheduled
        worstDispatchDelay = max(worstDispatchDelay, delay)
        if delay >= .milliseconds(5) { latePackets += 1 }
        if completed >= scheduled + interval {
            pacingResets += 1
            return completed + interval
        }
        return max(scheduled + interval, sent + .milliseconds(18))
    }
}

/// The authenticated Voice gateway owns membership. The MLS roster is
/// separately verified by the coordinator and never grants authorization.
struct VoiceDaveRoster {
    private(set) var members: Set<String> = []
    private(set) var revision: UInt64 = 0

    var snapshot: DiscordDaveRosterSnapshot {
        .init(userIds: members.sorted(), revision: revision)
    }

    mutating func update(joining: [String] = [], leaving: String? = nil) throws -> Bool {
        let limit = DaveCoreSafetyLimits.maximumRosterMembers
        guard joining.count <= limit else {
            throw DaveError.payloadTooLarge(kind: "participants", maximum: limit, actual: joining.count)
        }
        var next = members
        for id in joining + [leaving].compactMap({ $0 }) {
            guard id.utf8.count <= 20, let number = UInt64(id), number > 0, String(number) == id else {
                throw DaveError.invalidDiscordUserId(id)
            }
        }
        next.formUnion(joining)
        if let leaving { next.remove(leaving) }
        guard next != members else { return false }
        guard next.count <= limit, revision < .max else {
            throw DaveError.payloadTooLarge(kind: "participants", maximum: limit, actual: next.count)
        }
        members = next
        revision += 1
        return true
    }
}

/// Top-level coordinator for one Discord voice connection. Owns the WS state
/// machine, UDP transport, Opus encoder, RTP builder, and encryption state.
/// Once `connect(server:)` returns successfully the caller can submit PCM
/// audio via `speak(pcm:)` and the service will pace 20 ms Opus frames out
/// over UDP.
actor VoicePlaybackService {
    private static let logger = Logger(subsystem: "com.swiftbot", category: "voice.playback")
    private static let signposter = OSSignposter(subsystem: "com.swiftbot", category: "voice.pipeline")

    /// Redacted, export-safe state for investigating an announcer that appears
    /// connected but is not delivering audio. It intentionally contains no
    /// endpoint, token, key material, or audio content.
    struct DiagnosticsSnapshot: Sendable {
        let status: String
        let connectionGeneration: UInt64
        let lastSuccessfulConnectionGeneration: UInt64?
        let lastFailureGeneration: UInt64?
        let lastFailureReason: String?
        let lastFailureIsHistorical: Bool
        let hasGateway: Bool
        let hasTransport: Bool
        let hasEncryption: Bool
        let hasOpusEncoder: Bool
        let hasSSRC: Bool
        let isSpeaking: Bool
        let speakingElapsedSeconds: Double?
        let didSendFirstAudioFrame: Bool
        let connectionEstablishedAt: Date?
        let lastAudioFrameSentAt: Date?
        let mediaIdleSeconds: Double?
        let recoveredDaveIdleRefreshArmed: Bool
        let recoveredDaveIdleRefreshThresholdSeconds: Int
        let opusProfile: String
        let opusSettings: OpusFrameEncoder.Settings?
        let mediaFeedback: OpusFrameEncoder.Feedback?
        let audioMetrics: VoiceAudioMetrics
        var effectiveOpusKbps: Double? {
            guard encodedAudioPacketCount > 0 else { return nil }
            return Double(encodedAudioByteCount) * 8 / (Double(encodedAudioPacketCount) * 20)
        }
        let encodedAudioPacketCount: UInt64
        let encodedAudioByteCount: UInt64
        let audioEncodeFailureCount: Int
        let audioSendFailureCount: Int
        let averageAudioEncodeMilliseconds: Double?
        let worstAudioQueueDelayMilliseconds: Double
        let keepaliveCounter: UInt32
        let keepaliveFailures: Int
        let lastKeepaliveAttemptAt: Date?
        let lastKeepaliveSuccessAt: Date?
        let lastKeepaliveFailureAt: Date?
        let lastKeepaliveFailureReason: String?
        let awaitingVoiceResume: Bool
        let voiceResumeAttemptsRemaining: Int
        let pathRecoveryRequested: Bool
        let networkPathRecoveryBudgetRemaining: Int
        let voiceResumeAttempts: Int
        let voiceResumeSuccesses: Int
        let daveRosterRevision: UInt64
        let daveParticipantCount: Int
        let daveMediaRequired: Bool
        let daveTransitionGatePending: Bool
        let daveMediaContextGeneration: UInt64
        let pendingDaveDowngradeTransitionId: UInt64?
        let pendingDaveSoleMemberReset: Bool
        let daveSessionGeneration: UInt64?
        let daveProtocolVersion: UInt16?
        let daveHandshakeState: String?
        let daveMediaReady: Bool?
        let daveAppliedTransitionCount: UInt64?
        let davePendingEpoch: UInt64?
        let davePendingTransitionId: UInt64?
        let daveActiveTransitionId: UInt64?
        let davePendingTransitionIds: [UInt64]
        let davePendingOutboundActionCount: Int?
        let daveExternalSenderState: String?
        let daveRosterMemberCount: Int?
        let daveUnrecognizedRosterCount: Int
        let daveEvictedTransitionCount: UInt64?
        let daveLastFailureCode: String?
        let daveLastFailureOrigin: String?
        let daveLastFailureIsHistorical: Bool
        let daveRecentEvents: [DaveDiagnosticEvent]
        let daveLastRecoveryAction: String?
        let daveLastTransitionAt: Date?
        let daveEncryptionSuccessCount: UInt64?
        let daveEncryptionFailureCount: UInt64?
    }

    enum Status: Sendable, Equatable {
        case idle
        case connecting
        case connected
        case disconnecting
        case failed(String)
    }

    typealias GatewayFactory = @Sendable (URLSession, VoiceServerInfo) -> any VoicePlaybackGateway
    typealias TransportFactory = @Sendable (String, UInt16) -> any VoiceMediaTransport

    /// A gateway receipt can close media immediately, before its potentially
    /// slow native MLS work reaches the serialized event tail.
    private enum DaveMediaGateRequest: Sendable {
        case none
        case prepareEpoch
        case departure
        case prepareTransition(transitionId: UInt64)
        case execute(transitionId: UInt64)
        case commitOrWelcome
    }

    private let session: URLSession
    private let gatewayFactory: GatewayFactory?
    private let outputGeneration: @Sendable () -> UInt64?
    private var owner: UInt64?
    private(set) var failureAllowsRecovery = true
    private var canWrite: Bool { owner != nil && outputGeneration() == owner }
    private let transportFactory: TransportFactory?
    private let resumeConfirmationTimeout: Duration
    /// The ordinary connection deadline protects a malformed/abandoned voice
    /// handshake. A verified DAVE sole-member reset clears this timer because
    /// the protocol intentionally waits for a future MLS group indefinitely.
    private let connectionReadinessTimeout: Duration
    /// A downgrade is only safe after Discord sends the matching Execute
    /// Transition. If that acknowledgement is lost, keeping the old MLS
    /// context alive produces a connected-looking but silent session, so bound
    /// the wait and let the normal reconnect path rebuild both transports.
    private let daveDowngradeTransitionTimeout: Duration
    /// Gate receipt is set before libdave work enters the serial event tail.
    /// Bound that progress independently of libdave's media-readiness
    /// watchdog: a native callback that never returns otherwise leaves the
    /// bot connected, visibly speaking, and permanently silent.
    private let daveTransitionGateProgressTimeout: Duration
    /// A native DAVE failure can recover cleanly yet leave a replacement media
    /// path that later becomes locally writable but inaudible after a long idle.
    /// Arm one proactive rebuild only after such a failure, and only when the
    /// next queued utterance crosses this idle boundary. Healthy sessions never
    /// pay a periodic reconnect cost.
    private let recoveredDaveIdleRefreshInterval: TimeInterval
    private let now: @Sendable () -> Date
    private let opusProfile: OpusFrameEncoder.Profile
    private let packetClock: VoicePacketClock
    private var audioMetrics = VoiceAudioMetrics()
    private var status: Status = .idle
    private var gateway: (any VoicePlaybackGateway)?
    private var transport: (any VoiceMediaTransport)?
    private var encryption: VoiceEncryption?
    private var rtp: RTPPacketBuilder?
    private var opus: OpusFrameEncoder?
    private var ssrc: UInt32?
    private var negotiatedMode: VoiceEncryptionMode?
    private var daveCoordinator: DaveSessionCoordinator?
    private var daveMediaRequired: Bool = false
    /// Set synchronously as soon as a DAVE epoch/reset event reaches the
    /// gateway callback, before that event is serialized behind native MLS
    /// work. This closes the tiny re-entrancy window in which one stale frame
    /// could otherwise be sent under the previous media context.
    private var daveTransitionGatePending = false
    /// Receipt sequence that armed the current fail-closed gate. A late
    /// media-ready result from an older queued event must never lift a gate
    /// armed by a newer gateway callback; a later successor event (including
    /// a post-sole-member Commit/Welcome with a different transition ID) may.
    private var daveTransitionGateReceipt: UInt64?
    private var daveExternalSender: Data?
    /// DAVE gateway callbacks arrive independently from the WebSocket receive
    /// loop. Swift actors are re-entrant at `await` points, so serialize their
    /// MLS work explicitly: a Welcome must never overtake its Prepare Epoch or
    /// a replayed Execute while native MLS is processing the previous event.
    private var daveEventTail: Task<Void, Never>?
    /// Gateway receipt order is captured synchronously before each callback is
    /// appended to `daveEventTail`. The active receipt remains stable across
    /// native awaits, so media-ready results can distinguish an older event
    /// completing late from a true successor of the currently gated event.
    private var daveGatewayEventReceiptCounter: UInt64 = 0
    private var activeDaveGatewayEventReceipt: UInt64?
    /// Invalidates an encrypted payload that was being prepared while an MLS
    /// context changed. This is separate from the connection generation: a
    /// valid connection can switch DAVE epochs without reconnecting.
    private var daveMediaContextGeneration: UInt64 = 0
    /// libdave keeps outbound gateway messages stable until the host confirms
    /// the WebSocket write. A short bounded retry lets an in-place gateway
    /// resume resend the exact key package / transition acknowledgement rather
    /// than generating a second MLS message.
    private var daveOutboxRetryTask: Task<Void, Never>?
    private var daveOutboxRetryAttempts = 0
    /// libdave owns the cryptographic readiness watchdog. This host-side task
    /// only observes its result so a stuck mid-call refresh triggers SwiftBot's
    /// normal reconnect path instead of leaving announcements paused forever.
    private var daveReadinessObservationTask: Task<Void, Never>?
    private var daveDowngradeTransitionDeadlineTask: Task<Void, Never>?
    private var daveTransitionGateProgressTask: Task<Void, Never>?
    /// Receipt whose serial-tail progress is currently bounded. A later
    /// gateway callback is not itself progress: it must actually reach the
    /// serial tail before it can replace this deadline. Otherwise a stream of
    /// callbacks behind one wedged native operation could defer recovery
    /// forever.
    private var daveTransitionGateProgressReceipt: UInt64?
    /// A receipt can legitimately receive a fresh deadline when its serialized
    /// operation finally begins. Pair it with a token so an old cancelled timer
    /// that woke at the same instant cannot mistake that restart for its own
    /// deadline and fail the healthy successor.
    private var daveTransitionGateProgressToken: UInt64 = 0
    /// Monotonically increasing ownership token for the live connection. Every
    /// gateway callback and asynchronous worker captures this token. A delayed
    /// callback from a previous WebSocket/UDP session must never be allowed to
    /// configure, fail, or send on a newer session after a reconnect.
    private var connectionGeneration: UInt64 = 0
    /// Transition id of an announced downgrade to protocol version 0. Audio
    /// keeps flowing MLS-encrypted until the matching execute-transition lands;
    /// then the session drops to transport-only encryption. Without honouring
    /// this, we keep sending frames no other client can decrypt — the bot looks
    /// connected and "speaking" while everyone hears silence.
    private var pendingDaveDowngradeTransitionId: UInt64?
    /// Execute can arrive while earlier MLS work is still serialized. Retain
    /// a short per-generation receipt history at the gateway boundary so the
    /// downgrade watchdog does not mistake a queued, already-received Execute
    /// for packet loss while a new MLS coordinator is being constructed.
    private var pendingDaveDowngradeExecuteReceived = false
    private var receivedDaveExecuteTransitionReceipts: [UInt64: UInt64] = [:]
    /// Voice binary transition IDs are 16-bit on the wire. Retaining only a
    /// recent receipt window prevents an ancient wrapped/reused ID from being
    /// treated as the Execute for a new downgrade, without losing a legitimate
    /// callback that is waiting behind a handful of serialized MLS events.
    private let daveExecuteTransitionReceiptRetentionWindow: UInt64 = 64
    /// Discord's epoch-1 sole-member reset arrives as Prepare Transition ID
    /// zero, immediately following (or occasionally queued just ahead of)
    /// Prepare Epoch. It is not a normal Ready/Execute exchange. Retain the
    /// signal until the coordinator has consumed the epoch, then execute it
    /// internally while keeping media fail-closed.
    private var pendingDaveSoleMemberReset = false
    private var participants = VoiceDaveRoster()
    private var pendingRemovalReceipt: UInt64?
    private var removalWaiters: [UUID: AsyncStream<Void>.Continuation] = [:]
    private var daveFailureTask: Task<Void, Never>?
    private var stagedDeadline: Task<Void, Never>?
    private var stagedDeadlineID: UInt64?
    private var pendingEventCount = 0
    private var lastDaveErrorAt: ContinuousClock.Instant?
    private var suppressedDaveErrors = 0
    private var encryptionFailures: UInt64 = 0
    private var resumeAttempts = 0
    private var resumeSuccesses = 0
    private var resumeStabilityTask: Task<Void, Never>?
    private var readyContinuation: CheckedContinuation<Void, Error>?
    private var readyContinuationGeneration: UInt64?
    /// Preserves a synchronous gateway-connect failure for the public
    /// `connect()` caller even when the worker fails before that caller has
    /// installed its readiness continuation.
    private var lastFailureGeneration: UInt64?
    private var lastFailureReason: String?
    private var lastSuccessfulConnectionGeneration: UInt64?
    /// Keep the terminal native report after teardown. Resetting libdave is
    /// necessary for recovery, but previously erased the only evidence that
    /// distinguishes an MLS epoch failure from a generic failed-closed state.
    private var lastDaveFailureReport: DaveFailureReport?
    private var lastDaveFailureConnectionGeneration: UInt64?
    /// Set by an actual DAVE failure and spent by at most one post-recovery
    /// idle-media rebuild. It deliberately survives the normal rejoin.
    private var recoveredDaveIdleRefreshArmed = false
    /// `gateway.connect()` is deliberately detached from the caller's
    /// readiness wait. Some socket implementations only finish their connect
    /// call after a close; keeping it as a cancellable worker means
    /// `disconnect()` can still resolve the public `connect()` call promptly.
    private var gatewayConnectTask: Task<Void, Never>?
    private var connectionTimeoutTask: Task<Void, Never>?
    /// True only while a `speak(...)` call is actively transmitting audio frames.
    private var isSpeaking: Bool = false
    /// The generation that owns `isSpeaking`. Without this, a cancelled old
    /// utterance can clear the flag (or fail the session) after a new
    /// connection has already begun speaking.
    private var speakingGeneration: UInt64?
    /// The individual `speak(...)` call that owns the Discord speaking state.
    /// Two announcements can share a connection generation, so generation
    /// alone is not sufficient to stop a delayed teardown from an earlier
    /// utterance switching off a newer one.
    private var speakingOperationReceipt: UInt64?
    /// Discord applies speaking updates in arrival order. Keep those writes
    /// ordered even while this actor is re-entrant: otherwise a delayed
    /// `speaking: false` from utterance A can arrive after utterance B's
    /// `speaking: true` and mute B despite local receipt ownership checks.
    private var speakingUpdateTail: Task<Void, Error>?
    /// Speech can be cancelled before Discord accepts `speaking: true`.
    /// Retaining the operation receipt from `speak` entry makes that timeout a
    /// recovery boundary even while the speaking indicator is still off.
    private var speechOperationReceiptCounter: UInt64 = 0
    private var recoveredSpeechOperationReceipts: Set<UInt64> = []
    /// Used only for diagnostics. This makes it possible to distinguish a
    /// gateway-speaking update from a first successfully encrypted UDP frame
    /// when investigating reports of a lit speaking indicator with no audio.
    private var speakingStartedAt: ContinuousClock.Instant?
    private var didSendFirstAudioFrameForSpeech = false
    /// Periodic Discord UDP keepalive. Keeps the NAT/UDP mapping alive between
    /// utterances so playback doesn't go stale — without sending RTP audio, so
    /// the speaking ring stays off while idle.
    private var keepaliveTask: Task<Void, Never>?
    private var keepaliveCounter: UInt32 = 0
    private var keepaliveFailureCount: Int = 0
    private var lastKeepaliveAttemptAt: Date?
    private var lastKeepaliveSuccessAt: Date?
    private var lastKeepaliveFailureAt: Date?
    private var lastKeepaliveFailureReason: String?
    private var connectionEstablishedAt: Date?
    private var lastAudioFrameSentAt: Date?
    private var encodedAudioPacketCount: UInt64 = 0
    private var encodedAudioByteCount: UInt64 = 0
    private var audioEncodeFailureCount: Int = 0
    private var audioSendFailureCount: Int = 0
    private var totalAudioEncodeNanoseconds: UInt64 = 0
    private var worstAudioQueueDelayNanoseconds: UInt64 = 0
    /// A path monitor can report several details for one route handoff. Once a
    /// usable new route has requested recovery, ignore the rest until the next
    /// connection generation owns a fresh UDP transport.
    private var pathRecoveryRequested = false
    /// Persists across automatic reconnects. Network.framework may publish a
    /// few path-detail changes while a Wi-Fi route settles; without a
    /// cross-generation cooldown each one could spend the entire announcer
    /// rejoin budget even though the route is usable.
    private var lastNetworkPathRecoveryAt: ContinuousClock.Instant?
    private let networkPathRecoveryCooldown: Duration = .seconds(20)
    /// A route can keep publishing policy/detail changes while the reconnect
    /// is underway. Spend at most one proactive path-triggered rebuild in an
    /// automatic rejoin chain; genuine UDP send/keepalive failures still have
    /// their normal recovery path and are never hidden by this budget.
    private let networkPathRecoveryBudget: Int = 1
    private var networkPathRecoveryBudgetRemaining: Int = 1
    /// A spent budget is only a route-settle guard, not a permanent opt-out of
    /// proactive recovery. Re-arm it after a sustained quiet connection so a
    /// later real Wi-Fi/NAT handoff is still protected.
    private let networkPathRecoveryBudgetStabilityWindow: Duration
    private var networkPathRecoveryBudgetResetTask: Task<Void, Never>?
    private var networkPathRecoveryBudgetResetToken: UInt64 = 0
    /// When the current connect attempt began, used to time each handshake phase
    /// in the diagnostics log (so a slow connect can be pinpointed).
    private var connectStartedAt: ContinuousClock.Instant?
    /// When the previous DAVE log line was emitted, so each line can show the gap
    /// since the last step (Δ) — the big Δ is where the handshake stalls.
    private var lastDaveStepAt: ContinuousClock.Instant?
    /// One in-place websocket RESUME is attempted per established session
    /// before falling back to a full rejoin; reset when a session connects or
    /// a resume is confirmed.
    private var voiceResumeAttemptsRemaining: Int = 1
    private var awaitingVoiceResume: Bool = false
    private var voiceResumeConfirmationTask: Task<Void, Never>?

    private var onStatusChange: (@Sendable (Status) async -> Void)?
    private var onDebug: (@Sendable (String) async -> Void)?
    /// Fired when DAVE media becomes ready again mid-connection (a re-key or
    /// downgrade finished) so the owner can resume paused announcement reads
    /// without waiting for a full reconnect.
    private var onDaveMediaReady: (@Sendable () async -> Void)?

    init(
        session: URLSession = .shared,
        outputGeneration: @escaping @Sendable () -> UInt64? = { 0 },
        gatewayFactory: GatewayFactory? = nil,
        transportFactory: TransportFactory? = nil,
        resumeConfirmationTimeout: Duration = .seconds(5),
        connectionReadinessTimeout: Duration = .seconds(15),
        daveDowngradeTransitionTimeout: Duration = .seconds(12),
        daveTransitionGateProgressTimeout: Duration = .seconds(15),
        networkPathRecoveryBudgetStabilityWindow: Duration = .seconds(30),
        opusProfile: OpusFrameEncoder.Profile = .reliable,
        packetClock: VoicePacketClock = VoicePacketClock(),
        recoveredDaveIdleRefreshInterval: TimeInterval = 20 * 60,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.session = session
        self.outputGeneration = outputGeneration
        self.gatewayFactory = gatewayFactory
        self.transportFactory = transportFactory
        self.resumeConfirmationTimeout = resumeConfirmationTimeout
        self.connectionReadinessTimeout = connectionReadinessTimeout
        self.daveDowngradeTransitionTimeout = daveDowngradeTransitionTimeout
        self.daveTransitionGateProgressTimeout = daveTransitionGateProgressTimeout
        self.networkPathRecoveryBudgetStabilityWindow = networkPathRecoveryBudgetStabilityWindow
        self.opusProfile = opusProfile
        self.packetClock = packetClock
        self.recoveredDaveIdleRefreshInterval = recoveredDaveIdleRefreshInterval
        self.now = now
    }

    func setOnStatusChange(_ handler: @escaping @Sendable (Status) async -> Void) {
        onStatusChange = handler
    }

    func setOnDebug(_ handler: @escaping @Sendable (String) async -> Void) {
        onDebug = handler
    }

    func setOnDaveMediaReady(_ handler: @escaping @Sendable () async -> Void) {
        onDaveMediaReady = handler
    }

    var currentStatus: Status { status }

    /// Run the full voice handshake: WS connect → READY → IP discovery →
    /// SELECT_PROTOCOL → SESSION_DESCRIPTION. Returns once the encrypted
    /// audio pipeline is ready to accept frames.
    func connect(server: VoiceServerInfo) async throws {
        switch status {
        case .idle, .failed:
            break
        case .connected where gateway?.server == server:
            // Discord can replay VOICE_STATE_UPDATE / VOICE_SERVER_UPDATE
            // after a main-gateway reconnect. The exact same credentials
            // already own a usable voice pipeline, so treating that replay as
            // a second connect would incorrectly take the announcer offline.
            await debug("Ignoring duplicate voice connect for the active session.")
            return
        case .connecting, .connected, .disconnecting:
            // Returning "success" here without a pipeline is how a phantom
            // Connected state happens when two connect paths race — surface
            // the conflict to the caller instead.
            throw VoicePipelineError.unexpectedPayload("voice connect requested while the pipeline is \(label(for: status)); disconnect first")
        }

        guard let grant = outputGeneration() else { throw VoicePipelineError.notConnected }
        let generation = beginConnection()
        owner = grant
        failureAllowsRecovery = true
        await setStatus(.connecting)
        guard isCurrentConnection(generation) else { throw VoicePipelineError.notConnected }
        connectStartedAt = ContinuousClock().now
        lastDaveStepAt = nil
        pendingDaveDowngradeTransitionId = nil
        pendingDaveDowngradeExecuteReceived = false
        receivedDaveExecuteTransitionReceipts.removeAll()
        pendingDaveSoleMemberReset = false
        daveTransitionGatePending = false
        daveTransitionGateReceipt = nil
        daveGatewayEventReceiptCounter = 0
        activeDaveGatewayEventReceipt = nil
        voiceResumeAttemptsRemaining = 1
        awaitingVoiceResume = false
        voiceResumeConfirmationTask?.cancel()
        voiceResumeConfirmationTask = nil
        daveOutboxRetryAttempts = 0
        pathRecoveryRequested = false
        if Task.isCancelled {
            await cancelConnectionIfCurrent(generation)
            throw CancellationError()
        }
        startConnectionTimeout(for: generation)

        try await withTaskCancellationHandler {
            do {
                let opus = try OpusFrameEncoder(profile: opusProfile)
                guard isCurrentConnection(generation) else {
                    throw VoicePipelineError.notConnected
                }
                self.opus = opus

                _ = try participants.update(joining: [server.userID])
                let gateway = gatewayFactory?(session, server) ?? VoiceGatewayConnection(
                    session: session, server: server, canWrite: { [outputGeneration] in outputGeneration() == grant }
                )
                self.gateway = gateway

                await gateway.setOnReady { [weak self] info in
                    await self?.handleReady(info, generation: generation)
                }
                await gateway.setOnSessionDescription { [weak self] key in
                    await self?.handleSessionDescription(key, generation: generation)
                }
                await gateway.setOnClose { [weak self] code in
                    await self?.handleGatewayClose(code, generation: generation)
                }
                await gateway.setOnDebug { [weak self] message in
                    await self?.debug(message, generation: generation)
                }
                await gateway.setOnProtocolError { [weak self] reason in
                    await self?.failIfCurrent("voice gateway protocol error: \(reason)", generation: generation)
                }
                await gateway.setOnClientsConnect { [weak self] userIds in
                    await self?.enqueueDaveGatewayEvent(generation: generation) { service in
                        await service.handleClientsConnect(userIds, generation: generation)
                    }
                }
                await gateway.setOnClientDisconnect { [weak self] userId in
                    await self?.enqueueDaveGatewayEvent(generation: generation, gate: .departure) { service in
                        await service.handleClientDisconnect(userId, generation: generation)
                    }
                }
                await gateway.setOnDavePrepareEpoch { [weak self] protocolVersion, epoch, transitionId in
                    await self?.enqueueDaveGatewayEvent(generation: generation, gate: .prepareEpoch) { service in
                        await service.handleDavePrepareEpoch(
                            protocolVersion: protocolVersion,
                            epoch: epoch,
                            transitionId: transitionId,
                            generation: generation
                        )
                    }
                }
                let requiresDave = gateway.requiresDave
                await gateway.setOnDavePrepareTransition { [weak self] protocolVersion, transitionId in
                    let gate: DaveMediaGateRequest = (transitionId == 0 || protocolVersion > 0 || requiresDave)
                        ? .prepareTransition(transitionId: transitionId)
                        : .none
                    await self?.enqueueDaveGatewayEvent(generation: generation, gate: gate) { service in
                        await service.handleDavePrepareTransition(
                            protocolVersion: protocolVersion,
                            transitionId: transitionId,
                            generation: generation
                        )
                    }
                }
                await gateway.setOnDaveExecuteTransition { [weak self] transitionId in
                    await self?.enqueueDaveGatewayEvent(generation: generation, gate: .execute(transitionId: transitionId)) { service in
                        await service.handleDaveExecuteTransition(transitionId, generation: generation)
                    }
                }
                await gateway.setOnDaveMlsExternalSender { [weak self] data in
                    await self?.enqueueDaveGatewayEvent(generation: generation) { service in
                        await service.handleDaveExternalSender(data, generation: generation)
                    }
                }
                await gateway.setOnDaveMlsProposals { [weak self] data in
                    await self?.enqueueDaveGatewayEvent(generation: generation) { service in
                        await service.handleDaveProposals(data, generation: generation)
                    }
                }
                await gateway.setOnDaveMlsAnnounceCommit { [weak self] data, transitionId in
                    await self?.enqueueDaveGatewayEvent(generation: generation, gate: .commitOrWelcome) { service in
                        await service.handleDaveAnnounceCommit(data, transitionId: transitionId, generation: generation)
                    }
                }
                await gateway.setOnDaveMlsWelcome { [weak self] data, transitionId in
                    await self?.enqueueDaveGatewayEvent(generation: generation, gate: .commitOrWelcome) { service in
                        await service.handleDaveWelcome(data, transitionId: transitionId, generation: generation)
                    }
                }
                await gateway.setOnResumed { [weak self] in
                    await self?.enqueueDaveGatewayEvent(generation: generation) { service in
                        await service.handleGatewayResumed(generation: generation)
                    }
                }

                guard isCurrentConnection(generation) else {
                    throw VoicePipelineError.notConnected
                }
                startGatewayConnection(gateway, generation: generation)
                try await waitForConnectionReadiness(generation)
            } catch {
                await failIfCurrent(
                    "voice connect failed: \(voiceErrorSummary(error))",
                    generation: generation
                )
                throw error
            }
        } onCancel: {
            Task { [weak self] in
                await self?.cancelConnectionIfCurrent(generation)
            }
        }
    }

    /// `preservingNetworkPathRecoveryCooldown` is used only by the automatic
    /// rejoin path. It prevents a burst of route-detail notifications from
    /// repeatedly recreating otherwise fresh voice sessions; deliberate UI
    /// disconnects retain the default and start a new route-recovery window.
    func disconnect(preservingNetworkPathRecoveryCooldown: Bool = false) async {
        guard status != .disconnecting else { return }
        let oldGateway = gateway
        let oldTransport = transport
        let oldDaveCoordinator = daveCoordinator
        let continuation = readyContinuation

        invalidateConnection()
        readyContinuation = nil
        readyContinuationGeneration = nil
        await setStatus(.disconnecting)
        gateway = nil
        transport = nil
        encryption = nil
        rtp = nil
        opus = nil
        ssrc = nil
        negotiatedMode = nil
        participants = VoiceDaveRoster()
        owner = nil
        if oldDaveCoordinator != nil {
            await daveLog("DAVE session torn down; MLS coordinator reset.")
        }
        daveCoordinator = nil
        daveMediaRequired = false
        daveTransitionGatePending = false
        daveTransitionGateReceipt = nil
        daveExternalSender = nil
        pendingDaveDowngradeTransitionId = nil
        pendingDaveDowngradeExecuteReceived = false
        receivedDaveExecuteTransitionReceipts.removeAll()
        pendingDaveSoleMemberReset = false
        if !preservingNetworkPathRecoveryCooldown {
            lastNetworkPathRecoveryAt = nil
            networkPathRecoveryBudgetRemaining = networkPathRecoveryBudget
        }
        connectStartedAt = nil
        lastDaveStepAt = nil
        continuation?.resume(throwing: VoicePipelineError.notConnected)
        await oldGateway?.disconnect()
        await oldTransport?.stop()
        await oldDaveCoordinator?.reset()
        await setStatus(.idle)
    }

    func getDaveDiagnostics() async -> DaveDiagnostics? {
        if let coordinator = daveCoordinator {
            return await coordinator.getDiagnostics()
        }
        return nil
    }

    func diagnosticsSnapshot() async -> DiagnosticsSnapshot {
        let dave = await daveCoordinator?.getDiagnostics()
        let daveFailure = dave?.lastFailure ?? lastDaveFailureReport
        let lastFailureIsHistorical = if let lastFailureGeneration,
                                         let lastSuccessfulConnectionGeneration {
            lastSuccessfulConnectionGeneration > lastFailureGeneration
        } else {
            false
        }
        let daveLastFailureIsHistorical = if dave?.lastFailure != nil {
            false
        } else if let lastDaveFailureConnectionGeneration,
                  let lastSuccessfulConnectionGeneration {
            lastSuccessfulConnectionGeneration > lastDaveFailureConnectionGeneration
        } else {
            false
        }
        let mediaIdleSeconds = (lastAudioFrameSentAt ?? connectionEstablishedAt).map {
            max(0, now().timeIntervalSince($0))
        }
        let speakingElapsedSeconds = speakingStartedAt.map { start in
            Self.durationSeconds(ContinuousClock().now - start)
        }
        return DiagnosticsSnapshot(
            status: label(for: status),
            connectionGeneration: connectionGeneration,
            lastSuccessfulConnectionGeneration: lastSuccessfulConnectionGeneration,
            lastFailureGeneration: lastFailureGeneration,
            lastFailureReason: lastFailureReason,
            lastFailureIsHistorical: lastFailureIsHistorical,
            hasGateway: gateway != nil,
            hasTransport: transport != nil,
            hasEncryption: encryption != nil,
            hasOpusEncoder: opus != nil,
            hasSSRC: ssrc != nil,
            isSpeaking: isSpeaking,
            speakingElapsedSeconds: speakingElapsedSeconds,
            didSendFirstAudioFrame: didSendFirstAudioFrameForSpeech,
            connectionEstablishedAt: connectionEstablishedAt,
            lastAudioFrameSentAt: lastAudioFrameSentAt,
            mediaIdleSeconds: mediaIdleSeconds,
            recoveredDaveIdleRefreshArmed: recoveredDaveIdleRefreshArmed,
            recoveredDaveIdleRefreshThresholdSeconds: Int(recoveredDaveIdleRefreshInterval),
            opusProfile: opusProfile.rawValue,
            opusSettings: opus?.settings,
            mediaFeedback: opus?.feedback,
            audioMetrics: audioMetrics,
            encodedAudioPacketCount: encodedAudioPacketCount,
            encodedAudioByteCount: encodedAudioByteCount,
            audioEncodeFailureCount: audioEncodeFailureCount,
            audioSendFailureCount: audioSendFailureCount,
            averageAudioEncodeMilliseconds: encodedAudioPacketCount > 0
                ? Double(totalAudioEncodeNanoseconds) / Double(encodedAudioPacketCount) / 1_000_000
                : nil,
            worstAudioQueueDelayMilliseconds: Double(worstAudioQueueDelayNanoseconds) / 1_000_000,
            keepaliveCounter: keepaliveCounter,
            keepaliveFailures: keepaliveFailureCount,
            lastKeepaliveAttemptAt: lastKeepaliveAttemptAt,
            lastKeepaliveSuccessAt: lastKeepaliveSuccessAt,
            lastKeepaliveFailureAt: lastKeepaliveFailureAt,
            lastKeepaliveFailureReason: lastKeepaliveFailureReason,
            awaitingVoiceResume: awaitingVoiceResume,
            voiceResumeAttemptsRemaining: voiceResumeAttemptsRemaining,
            pathRecoveryRequested: pathRecoveryRequested,
            networkPathRecoveryBudgetRemaining: networkPathRecoveryBudgetRemaining,
            voiceResumeAttempts: resumeAttempts,
            voiceResumeSuccesses: resumeSuccesses,
            daveRosterRevision: participants.revision,
            daveParticipantCount: participants.members.count,
            daveMediaRequired: daveMediaRequired,
            daveTransitionGatePending: daveTransitionGatePending,
            daveMediaContextGeneration: daveMediaContextGeneration,
            pendingDaveDowngradeTransitionId: pendingDaveDowngradeTransitionId,
            pendingDaveSoleMemberReset: pendingDaveSoleMemberReset,
            daveSessionGeneration: dave?.sessionGeneration,
            daveProtocolVersion: dave?.protocolVersion,
            daveHandshakeState: dave?.handshakeState.rawValue,
            daveMediaReady: dave?.mediaReady,
            daveAppliedTransitionCount: dave?.appliedTransitionCount,
            davePendingEpoch: dave?.pendingEpoch,
            davePendingTransitionId: dave?.pendingTransitionId,
            daveActiveTransitionId: dave?.activeTransitionId,
            davePendingTransitionIds: dave?.pendingTransitionIds ?? [],
            davePendingOutboundActionCount: dave?.pendingOutboundActionCount,
            daveExternalSenderState: dave?.externalSenderState.rawValue,
            daveRosterMemberCount: dave?.rosterMemberCount,
            daveUnrecognizedRosterCount: dave?.unrecognizedRosterMemberCount ?? 0,
            daveEvictedTransitionCount: dave?.evictedTransitionCount,
            daveLastFailureCode: daveFailure?.code.rawValue,
            daveLastFailureOrigin: daveFailure?.origin.rawValue,
            daveLastFailureIsHistorical: daveLastFailureIsHistorical,
            daveRecentEvents: dave?.recentEvents ?? [],
            daveLastRecoveryAction: dave?.lastRecoveryAction?.rawValue,
            daveLastTransitionAt: dave?.lastTransitionTimestamp,
            daveEncryptionSuccessCount: dave?.encryptionStats?.encryptSuccessCount,
            daveEncryptionFailureCount: encryptionFailures
        )
    }

    /// The libdave coordinator is the single source of truth for DAVE media
    /// readiness. Keeping a second Boolean here caused SwiftBot to resume
    /// speech before the matching Execute Transition had installed the new
    /// outbound ratchet.
    private func isDaveMediaReadyForCurrentSession() async -> Bool {
        guard !awaitingVoiceResume, pendingRemovalReceipt == nil, !daveTransitionGatePending else { return false }
        guard daveMediaRequired else { return gateway?.requiresDave == false }
        guard let coordinator = daveCoordinator else { return false }
        let mediaContextGeneration = daveMediaContextGeneration
        let diagnostics = await coordinator.getDiagnostics()
        // `getDiagnostics` yields the actor. A Prepare/Execute callback can
        // arm the gate while it is suspended, so revalidate every ownership
        // input before authorizing an RTP frame.
        guard !awaitingVoiceResume, pendingRemovalReceipt == nil, !daveTransitionGatePending,
              daveMediaRequired,
              daveMediaContextGeneration == mediaContextGeneration,
              daveCoordinator === coordinator else { return false }
        return diagnostics.mediaReady
    }

    /// Fail closed before a DAVE event enters the serialized native callback
    /// chain. The receipt is assigned synchronously at the gateway boundary,
    /// so a concurrently paced audio task cannot send through a stale context
    /// while an earlier native MLS event is still awaiting completion.
    private func armDaveTransitionGate(
        receipt: UInt64,
        generation: UInt64
    ) {
        guard isCurrentConnection(generation) else { return }
        daveMediaRequired = true
        daveTransitionGatePending = true
        daveTransitionGateReceipt = receipt
        daveMediaContextGeneration &+= 1
        // The first gated receipt bounds a preceding queued event too. Do not
        // replace an existing deadline merely because another callback arrived
        // behind it; only actual serialized-tail progress advances the timer.
        if daveTransitionGateProgressTask == nil {
            startDaveTransitionGateProgressWatchdog(receipt: receipt, generation: generation)
        }
    }

    private func startDaveTransitionGateProgressWatchdog(receipt: UInt64, generation: UInt64) {
        daveTransitionGateProgressTask?.cancel()
        daveTransitionGateProgressToken &+= 1
        let token = daveTransitionGateProgressToken
        daveTransitionGateProgressReceipt = receipt
        let timeout = daveTransitionGateProgressTimeout
        daveTransitionGateProgressTask = Task { [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.failIfDaveTransitionGateStalled(
                receipt: receipt,
                token: token,
                generation: generation
            )
        }
    }

    private func cancelDaveTransitionGateProgressWatchdog() {
        daveTransitionGateProgressTask?.cancel()
        daveTransitionGateProgressTask = nil
        daveTransitionGateProgressReceipt = nil
        daveTransitionGateProgressToken &+= 1
    }

    private func failIfDaveTransitionGateStalled(
        receipt: UInt64,
        token: UInt64,
        generation: UInt64
    ) async {
        guard isCurrentConnection(generation),
              daveTransitionGatePending,
              daveTransitionGateProgressReceipt == receipt,
              daveTransitionGateProgressToken == token else { return }
        await failIfCurrent(
            "DAVE secure-media transition did not make progress before its host deadline",
            generation: generation
        )
    }

    /// An Execute changes the authorization boundary just as much as a
    /// Prepare. Gate it immediately when this is an active DAVE session, and
    /// record matching downgrades before their serialized handler can run.
    private func armDaveExecuteTransitionGate(
        transitionId: UInt64,
        receipt: UInt64,
        generation: UInt64
    ) -> Bool {
        guard isCurrentConnection(generation) else { return false }
        let affectsActiveDaveMedia = daveMediaRequired
            || daveCoordinator != nil
            || pendingDaveDowngradeTransitionId == transitionId
        guard affectsActiveDaveMedia else { return false }
        if let existingReceipt = receivedDaveExecuteTransitionReceipts[transitionId] {
            receivedDaveExecuteTransitionReceipts[transitionId] = min(existingReceipt, receipt)
        } else {
            receivedDaveExecuteTransitionReceipts[transitionId] = receipt
        }
        if receipt > daveExecuteTransitionReceiptRetentionWindow {
            let oldestRetainedReceipt = receipt - daveExecuteTransitionReceiptRetentionWindow
            receivedDaveExecuteTransitionReceipts = receivedDaveExecuteTransitionReceipts.filter {
                $0.value >= oldestRetainedReceipt
            }
        }
        if pendingDaveDowngradeTransitionId == transitionId {
            pendingDaveDowngradeExecuteReceived = true
            // The original watchdog measures lost Execute packets. Once one
            // has been received, give the queued apply operation a fresh,
            // bounded processing window instead of falsely reconnecting.
            startDaveDowngradeTransitionDeadline(transitionId: transitionId, generation: generation)
        }
        armDaveTransitionGate(
            receipt: receipt,
            generation: generation
        )
        return true
    }

    /// `SendableAudioBuffer` entry point so a rendered buffer can cross from the
    /// announcer actor (the wrapped `AVAudioPCMBuffer` itself isn't `Sendable`).
    func speak(pcm wrapped: SendableAudioBuffer) async throws {
        try await speak(pcm: wrapped.buffer, level: wrapped.speechLevel)
    }

    /// Feed pre-resampled 48 kHz stereo Float32 PCM to the encoder. The buffer
    /// is sliced into 20 ms frames (960 samples per channel) and paced out at
    /// 20 ms intervals.
    func speak(pcm buffer: AVAudioPCMBuffer, level: SpeechLevel? = nil) async throws {
        let generation = connectionGeneration
        speechOperationReceiptCounter &+= 1
        let operationReceipt = speechOperationReceiptCounter
        try await withTaskCancellationHandler {
            try await streamSpeech(
                pcm: buffer,
                level: level,
                generation: generation,
                operationReceipt: operationReceipt
            )
        } onCancel: {
            Task { [weak self] in
                await self?.cancelSpeechForRecovery(
                    generation: generation,
                    operationReceipt: operationReceipt
                )
            }
        }
    }

    private func streamSpeech(
        pcm buffer: AVAudioPCMBuffer,
        level: SpeechLevel?,
        generation: UInt64,
        operationReceipt: UInt64
    ) async throws {
        try Task.checkCancellation()
        guard isCurrentConnection(generation),
              status == .connected,
              let gateway = gateway,
              let transport = transport,
              let opus = opus,
              let ssrc = ssrc else {
            throw VoicePipelineError.notConnected
        }
        guard canWrite else { throw VoicePipelineError.notConnected }
        try await rebuildRecoveredDaveMediaAfterLongIdleIfNeeded(generation: generation)
        guard isCurrentConnection(generation) else {
            throw VoicePipelineError.notConnected
        }
        guard await isDaveMediaReadyForCurrentSession() else {
            throw VoicePipelineError.daveNotReady
        }
        guard isCurrentConnection(generation) else {
            throw VoicePipelineError.notConnected
        }
        // Keep scratch storage local to this utterance across actor suspensions.
        guard buffer.format.sampleRate == opus.format.sampleRate,
              buffer.format.channelCount == opus.format.channelCount,
              buffer.floatChannelData != nil,
              buffer.frameLength > 0,
              let chunkBuffer = AVAudioPCMBuffer(
                pcmFormat: opus.format,
                frameCapacity: OpusFrameEncoder.samplesPerFrame
              ) else {
            throw VoicePipelineError.audioFormatUnsupported
        }
        let feedback = await transport.mediaFeedback()
        guard isCurrentConnection(generation), canWrite, transport === self.transport,
              opus === self.opus else { throw VoicePipelineError.notConnected }
        do {
            try opus.adapt(to: feedback)
        } catch {
            audioEncodeFailureCount += 1
            throw error
        }
        if let level { audioMetrics.record(level) }
        // Reserve speaking ownership before awaiting the ordered gateway write.
        // A prior utterance's deferred teardown can run while this `true`
        // update is still in flight; it must see this newer receipt and avoid
        // enqueuing an obsolete `false` after it.
        isSpeaking = true
        speakingGeneration = generation
        speakingOperationReceipt = operationReceipt
        speakingStartedAt = nil
        didSendFirstAudioFrameForSpeech = false
        do {
            try await sendSpeakingUpdate(
                true,
                gateway: gateway,
                ssrc: ssrc,
                generation: generation
            )
        } catch {
            await failIfCurrent("voice speaking update failed: \(voiceErrorSummary(error))", generation: generation)
            throw VoicePipelineError.socketClosed
        }
        guard isCurrentConnection(generation),
              speakingGeneration == generation,
              speakingOperationReceipt == operationReceipt else {
            throw VoicePipelineError.notConnected
        }
        speakingStartedAt = ContinuousClock().now
        defer {
            Task { [weak self] in
                await self?.finishSpeech(
                    generation: generation,
                    operationReceipt: operationReceipt,
                    gateway: gateway,
                    ssrc: ssrc
                )
            }
        }

        let samplesPerFrame = Int(OpusFrameEncoder.samplesPerFrame)
        let totalFrames = Int(buffer.frameLength)
        var nextDeadline = packetClock.now()

        // The fixed Discord silence packets bypass the encoder. Let the
        // final frame's zero padding drain its lookahead, then encode extra
        // zeros only when needed. Keep the normal pacing and DAVE checks.
        let framesToEncode = totalFrames + Int(opus.lookahead)
        var processed = 0
        while processed < framesToEncode {
            try Task.checkCancellation()
            let now = packetClock.now()
            if now > nextDeadline {
                noteAudioQueueDelay(now - nextDeadline)
            }
            if processed < totalFrames {
                try Self.prepareOpusFrame(from: buffer, startingAt: processed, into: chunkBuffer)
            } else {
                guard let samples = chunkBuffer.floatChannelData?[0] else {
                    throw VoicePipelineError.audioFormatUnsupported
                }
                vDSP_vclr(samples, 1, vDSP_Length(samplesPerFrame * Int(OpusFrameEncoder.channelCount)))
            }
            let sent: ContinuousClock.Instant
            do {
                sent = try await sendFrame(chunkBuffer, transport: transport, generation: generation)
            } catch VoicePipelineError.daveNotReady {
                throw VoicePipelineError.daveNotReady
            } catch VoicePipelineError.notConnected {
                throw VoicePipelineError.notConnected
            } catch let error as DaveError where error.recoveryHint == .retryLater {
                // libdave uses this for a normal transition race (for
                // example mediaNotReady while Execute is being applied). Drop
                // the current utterance into the announcer's bounded DAVE
                // retry path instead of tearing down an otherwise healthy WS.
                await debug("DAVE media changed while encrypting audio; pausing this read until the matching transition is ready.", generation: generation)
                throw VoicePipelineError.daveNotReady
            } catch {
                await failIfCurrent("voice audio send failed: \(voiceErrorSummary(error))", generation: generation)
                throw VoicePipelineError.socketClosed
            }
            processed += samplesPerFrame

            nextDeadline = audioMetrics.nextDeadline(scheduled: nextDeadline, sent: sent, completed: packetClock.now())
            try await packetClock.sleepUntil(nextDeadline)
        }

        // Standard Discord end-of-speech marker: a short burst of Opus silence
        // flushes the receiving decoder so the next utterance isn't clipped.
        do {
            try await sendTrailingSilence(5, transport: transport, generation: generation)
        } catch VoicePipelineError.daveNotReady {
            throw VoicePipelineError.daveNotReady
        } catch VoicePipelineError.notConnected {
            throw VoicePipelineError.notConnected
        } catch let error as DaveError where error.recoveryHint == .retryLater {
            await debug("DAVE media changed while finalizing audio; pausing this read until the matching transition is ready.", generation: generation)
            throw VoicePipelineError.daveNotReady
        } catch {
            await failIfCurrent("voice end-of-speech send failed: \(voiceErrorSummary(error))", generation: generation)
            throw VoicePipelineError.socketClosed
        }
    }

    /// Cancellation is a reliability boundary, not merely an early return:
    /// stop using the potentially wedged voice session so AppModel's existing
    /// bounded auto-rejoin can establish a fresh WebSocket and UDP transport.
    private func cancelSpeechForRecovery(generation: UInt64, operationReceipt: UInt64) async {
        guard isCurrentConnection(generation),
              status == .connected else { return }
        // `onCancel` runs while the `speak` scope is active, but its detached
        // actor hop may land after the operation has already unwound. The
        // generation is the ownership boundary; the receipt de-duplicates
        // recovery for this exact cancellation without relying on `isSpeaking`.
        guard recoveredSpeechOperationReceipts.insert(operationReceipt).inserted else { return }
        await debug("Voice playback was cancelled by its deadline; recovering the session.")
        await failIfCurrent("voice playback timed out", generation: generation)
    }

    private func finishRemovalWaiters() {
        for waiter in removalWaiters.values { waiter.finish() }
        removalWaiters.removeAll()
    }

    /// Keep the current PCM cursor while a departure is being applied. A
    /// completion only wakes the task. The coordinator still has to authorize
    /// the next frame. Disconnect, cancellation and a stuck callback are bounded.
    private func requirePacketReadiness(generation: UInt64) async throws {
        if pendingRemovalReceipt != nil {
            let id = UUID()
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            removalWaiters[id] = continuation
            audioMetrics.rosterPauses += 1
            let timeout = Task {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                continuation.finish()
            }
            defer {
                timeout.cancel()
                removalWaiters[id] = nil
            }
            var iterator = stream.makeAsyncIterator()
            _ = await iterator.next()
        }
        try Task.checkCancellation()
        guard isCurrentConnection(generation), canWrite else { throw VoicePipelineError.notConnected }
        guard await isDaveMediaReadyForCurrentSession() else { throw VoicePipelineError.daveNotReady }
        guard isCurrentConnection(generation), canWrite else { throw VoicePipelineError.notConnected }
    }

    /// Send `count` Opus silence frames at the end of an utterance. This is the
    /// standard Discord voice "end of speech" signal: it flushes the receiving
    /// client's Opus decoder so the next utterance starts cleanly. We do NOT
    /// send silence while idle — that would keep packets flowing on our SSRC and
    /// light the "speaking" ring continuously (Discord can't see the encrypted
    /// payload is silence, so any packet counts as activity).
    private func sendTrailingSilence(
        _ count: Int,
        transport: any VoiceMediaTransport,
        generation: UInt64
    ) async throws {
        guard isCurrentConnection(generation) else { throw VoicePipelineError.notConnected }
        // A DAVE Prepare can race the end-of-speech marker. Silence is still
        // media, so it must obey the same coordinator-owned gate as real Opus
        // frames; otherwise the final five packets can leak transport-only
        // payloads immediately after an upgrade is announced.
        guard isCurrentConnection(generation), let ssrc else { throw VoicePipelineError.notConnected }
        var nextDeadline = packetClock.now()
        for _ in 0..<count {
            try Task.checkCancellation()
            guard isCurrentConnection(generation) else { throw VoicePipelineError.notConnected }
            try await requirePacketReadiness(generation: generation)
            guard isCurrentConnection(generation) else { throw VoicePipelineError.notConnected }
            let sent = try await sendOpusPayload(
                RTPPacketBuilder.opusSilenceFrame, ssrc: ssrc, transport: transport, generation: generation
            )
            nextDeadline = audioMetrics.nextDeadline(scheduled: nextDeadline, sent: sent, completed: packetClock.now())
            try await packetClock.sleepUntil(nextDeadline)
        }
        guard isCurrentConnection(generation) else { throw VoicePipelineError.notConnected }
    }

    // MARK: - Private

    /// Interleave a 20 ms stereo frame and clear any tail left by the previous frame.
    static func prepareOpusFrame(
        from sourceBuffer: AVAudioPCMBuffer,
        startingAt sourceFrame: Int,
        into destination: AVAudioPCMBuffer
    ) throws {
        let interval = signposter.beginInterval("Prepare Opus Frame")
        defer { signposter.endInterval("Prepare Opus Frame", interval) }

        let samplesPerFrame = Int(OpusFrameEncoder.samplesPerFrame)
        let channels = Int(OpusFrameEncoder.channelCount)
        guard sourceFrame >= 0, sourceFrame < Int(sourceBuffer.frameLength),
              sourceBuffer.format.channelCount == OpusFrameEncoder.channelCount,
              sourceBuffer.format.sampleRate == OpusFrameEncoder.sampleRate,
              destination.format.channelCount == OpusFrameEncoder.channelCount,
              destination.format.sampleRate == OpusFrameEncoder.sampleRate,
              destination.format.isInterleaved,
              destination.frameCapacity >= OpusFrameEncoder.samplesPerFrame,
              let source = sourceBuffer.floatChannelData,
              let target = destination.floatChannelData?[0] else {
            throw VoicePipelineError.audioFormatUnsupported
        }

        let frames = min(samplesPerFrame, Int(sourceBuffer.frameLength) - sourceFrame)
        destination.frameLength = OpusFrameEncoder.samplesPerFrame
        if sourceBuffer.format.isInterleaved {
            target.update(from: source[0].advanced(by: sourceFrame * channels), count: frames * channels)
        } else {
            for frame in 0..<frames {
                target[2 * frame] = source[0][sourceFrame + frame]
                target[2 * frame + 1] = source[1][sourceFrame + frame]
            }
        }
        if frames < samplesPerFrame {
            vDSP_vclr(target.advanced(by: frames * channels), 1, vDSP_Length((samplesPerFrame - frames) * channels))
        }
    }

    private func sendFrame(
        _ buffer: AVAudioPCMBuffer,
        transport: any VoiceMediaTransport,
        generation: UInt64
    ) async throws -> ContinuousClock.Instant {
        guard isCurrentConnection(generation),
              let opus = opus,
              let ssrc = ssrc else {
            throw VoicePipelineError.notConnected
        }
        try await requirePacketReadiness(generation: generation)
        let encodeStartedAt = DispatchTime.now().uptimeNanoseconds
        let encodeInterval = Self.signposter.beginInterval("Opus Encode")
        defer { Self.signposter.endInterval("Opus Encode", encodeInterval) }
        let plainPayload: Data
        do {
            plainPayload = try opus.encode(buffer)
        } catch {
            audioEncodeFailureCount += 1
            throw error
        }
        noteEncodedAudioPacket(
            byteCount: plainPayload.count,
            durationNanoseconds: DispatchTime.now().uptimeNanoseconds - encodeStartedAt
        )
        return try await sendOpusPayload(plainPayload, ssrc: ssrc, transport: transport, generation: generation)
    }

    /// Speech and trailing silence share the same authorization and nonce
    /// boundary. Never carry a value copy of either counter across an await.
    private func sendOpusPayload(
        _ payload: Data, ssrc: UInt32, transport: any VoiceMediaTransport, generation: UInt64,
        retryAfterRemoval: Bool = true
    ) async throws -> ContinuousClock.Instant {
        let context = daveMediaContextGeneration
        let encrypted: Data
        if let coordinator = daveCoordinator {
            do {
                encrypted = try await coordinator.encryptDiscordAudioFrame(payload, ssrc: ssrc)
            } catch DaveError.mediaNotReady {
                throw VoicePipelineError.daveNotReady
            } catch {
                if isCurrentConnection(generation) { encryptionFailures &+= 1 }
                throw error
            }
            guard coordinator === daveCoordinator else { throw VoicePipelineError.daveNotReady }
        } else {
            guard !daveMediaRequired, gateway?.requiresDave == false else { throw VoicePipelineError.daveNotReady }
            encrypted = payload
        }
        // A departure may have raced native encryption. Discard the
        // unsent ciphertext and re-encrypt the same Opus bytes once after
        // authorization. RTP and transport nonces have not been reserved yet.
        if retryAfterRemoval, pendingRemovalReceipt != nil {
            try await requirePacketReadiness(generation: generation)
            return try await sendOpusPayload(
                payload, ssrc: ssrc, transport: transport, generation: generation, retryAfterRemoval: false
            )
        }
        guard await isDaveMediaReadyForCurrentSession(), context == daveMediaContextGeneration,
              !awaitingVoiceResume, !daveTransitionGatePending, pendingRemovalReceipt == nil else {
            throw VoicePipelineError.daveNotReady
        }
        try Task.checkCancellation()
        guard isCurrentConnection(generation), canWrite,
              var rtp, var encryption else { throw VoicePipelineError.notConnected }

        let header = rtp.nextHeader(samplesPerChannel: UInt32(OpusFrameEncoder.samplesPerFrame))
        let packet = try encryption.seal(rtpHeader: header, payload: encrypted)
        self.rtp = rtp
        self.encryption = encryption
        let sent = packetClock.now()
        do {
            try await transport.send(packet)
        } catch {
            if isCurrentConnection(generation) { audioSendFailureCount += 1 }
            throw error
        }
        guard isCurrentConnection(generation) else { throw VoicePipelineError.notConnected }
        lastAudioFrameSentAt = now()
        await noteFirstAudioFrameSent(generation: generation)
        guard isCurrentConnection(generation) else { throw VoicePipelineError.notConnected }
        return sent
    }

    private func finishSpeech(
        generation: UInt64,
        operationReceipt: UInt64,
        gateway: any VoicePlaybackGateway,
        ssrc: UInt32
    ) async {
        guard speakingGeneration == generation,
              speakingOperationReceipt == operationReceipt else { return }
        isSpeaking = false
        speakingGeneration = nil
        speakingOperationReceipt = nil
        speakingStartedAt = nil
        didSendFirstAudioFrameForSpeech = false
        guard isCurrentConnection(generation) else { return }
        try? await sendSpeakingUpdate(
            false,
            gateway: gateway,
            ssrc: ssrc,
            generation: generation
        )
    }

    /// Queue a gateway speaking update after all earlier updates. The actual
    /// gateway write is already deadline-bounded, but it cannot be issued
    /// concurrently with a prior true/false update or Discord may observe
    /// them in the opposite order.
    private func sendSpeakingUpdate(
        _ speaking: Bool,
        gateway: any VoicePlaybackGateway,
        ssrc: UInt32,
        generation: UInt64
    ) async throws {
        let previous = speakingUpdateTail
        let update = Task.detached { [weak self, previous, gateway] in
            if let previous {
                try await previous.value
            }
            guard let self,
                  await self.isCurrentConnection(generation) else {
                throw VoicePipelineError.notConnected
            }
            try Task.checkCancellation()
            try await gateway.sendSpeaking(speaking, ssrc: ssrc)
        }
        speakingUpdateTail = update
        try await update.value
    }

    private func noteFirstAudioFrameSent(generation: UInt64) async {
        guard isCurrentConnection(generation),
              speakingGeneration == generation,
              !didSendFirstAudioFrameForSpeech,
              let speakingStartedAt else { return }
        didSendFirstAudioFrameForSpeech = true
        let elapsed = Self.format(ContinuousClock().now - speakingStartedAt)
        await debug("Voice speaking update sent; first encrypted UDP audio frame sent \(elapsed) later.", generation: generation)
    }

    private func handleReady(_ info: VoiceReadyInfo, generation: UInt64) async {
        guard isCurrentConnection(generation), let gateway else { return }
        guard ssrc == nil, transport == nil, negotiatedMode == nil else {
            await debug("Ignoring duplicate voice READY for the active connection.", generation: generation)
            return
        }
        guard let mode = VoiceEncryptionMode.select(from: info.modes) else {
            await failIfCurrent("no supported encryption mode in \(info.modes)", generation: generation)
            return
        }

        ssrc = info.ssrc
        rtp = RTPPacketBuilder(ssrc: info.ssrc)
        negotiatedMode = mode
        await debug("[+\(elapsedSinceConnect())] Voice gateway ready; selected transport encryption: \(mode.rawValue).")
        guard isCurrentConnection(generation) else { return }

        let existingTransport = transport
        guard let owner, canWrite else {
            await fail("Voice output ownership expired", generation: generation, recoverable: false)
            return
        }
        let udp = transportFactory?(info.ip, info.port) ?? VoiceUDPTransport(
            host: info.ip, port: info.port, canWrite: { [outputGeneration] in outputGeneration() == owner }
        )
        transport = udp
        if let existingTransport {
            await existingTransport.stop()
        }
        guard isCurrentConnection(generation) else {
            await udp.stop()
            return
        }
        await udp.setOnNetworkPathChange { [weak self] previous, current in
            await self?.handleVoiceNetworkPathChange(
                previous: previous,
                current: current,
                generation: generation
            )
        }
        do {
            try await udp.start()
            guard isCurrentConnection(generation) else {
                await udp.stop()
                return
            }
            let address = try await udp.discoverAddress(ssrc: info.ssrc)
            guard isCurrentConnection(generation) else {
                await udp.stop()
                return
            }
            await debug("[+\(elapsedSinceConnect())] Voice UDP discovery returned \(address.ip):\(address.port); selecting protocol.")
            try await gateway.sendSelectProtocol(address: address, mode: mode)
            guard isCurrentConnection(generation) else {
                await udp.stop()
                return
            }
        } catch {
            if isCurrentConnection(generation) {
                await failIfCurrent("ip discovery failed: \(voiceErrorSummary(error))", generation: generation)
            } else {
                await udp.stop()
            }
        }
    }

    private func handleSessionDescription(_ key: VoiceSessionKey, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        guard encryption == nil else {
            await debug("Ignoring duplicate voice SESSION_DESCRIPTION for the active connection.", generation: generation)
            return
        }
        guard negotiatedMode == key.mode else {
            await failIfCurrent(
                "voice session description mode \(key.mode.rawValue) does not match negotiated mode \(negotiatedMode?.rawValue ?? "none")",
                generation: generation
            )
            return
        }
        guard key.hasValidSecretKeyLength else {
            await failIfCurrent("voice session description did not contain a 32-byte secret key", generation: generation)
            return
        }
        do {
            encryption = try VoiceEncryption(secretKey: key.secretKey, mode: key.mode)
        } catch {
            await failIfCurrent("voice transport encryption setup failed: \(voiceErrorSummary(error))", generation: generation)
            return
        }
        guard isCurrentConnection(generation) else { return }

        if let daveVersion = key.daveProtocolVersion, daveVersion > 0, ssrc != nil, gateway != nil {
            // Mark media as DAVE-gated before scheduling any native work. The
            // queued event processor then establishes the MLS group before it
            // accepts later Prepare/Welcome/Execute gateway messages.
            daveMediaRequired = true
            guard isCurrentConnection(generation) else { return }
            enqueueDaveGatewayEvent(generation: generation) { service in
                await service.establishDaveSession(
                    protocolVersion: daveVersion,
                    reason: "session description",
                    applyCachedExternalSender: true,
                    generation: generation
                )
            }
            await daveLog("DAVE negotiated version \(daveVersion); preparing MLS group.")
        } else {
            guard gateway?.requiresDave == false, !daveMediaRequired, daveCoordinator == nil else {
                await fail("DAVE required but not negotiated", generation: generation, recoverable: false)
                return
            }
            daveMediaRequired = false
            await daveLog("DAVE not negotiated for this voice session; media is transport-encrypted only.")
            await completeConnection(reason: "transport encryption ready", generation: generation)
        }
    }

    /// Create a fresh MLS coordinator for `protocolVersion`. libdave owns the
    /// key-package order and queues outbound work until this host confirms the
    /// WebSocket write. `applyCachedExternalSender` is false for an Op 24
    /// upgrade so Prepare Epoch is consumed before a cached sender can issue a
    /// key package for the wrong freshly-created group.
    private func establishDaveSession(
        protocolVersion: UInt16,
        reason: String,
        applyCachedExternalSender: Bool,
        generation: UInt64
    ) async {
        guard isCurrentConnection(generation), let gateway else { return }
        guard let groupId = UInt64(gateway.server.channelID), groupId > 0 else {
            await failIfCurrent(
                "DAVE requires a non-zero numeric voice channel ID; received \(gateway.server.channelID)",
                generation: generation
            )
            return
        }
        daveMediaRequired = true
        pendingDaveDowngradeTransitionId = nil
        pendingDaveDowngradeExecuteReceived = false
        // Do not clear Execute receipts here. An Execute callback can be
        // queued just after SESSION_DESCRIPTION / Prepare Epoch but before
        // this coordinator construction reaches its first await. The later
        // transport-only Prepare handler needs that receipt to distinguish an
        // already-received Execute from a genuinely missing one. Receipts are
        // bounded above and reset only with the connection or a completed
        // downgrade, which also prevents an old MLS context from leaking on.
        daveMediaContextGeneration &+= 1
        let previousCoordinator = daveCoordinator
        daveCoordinator = nil
        await previousCoordinator?.reset()
        guard isCurrentConnection(generation) else { return }
        // A stable auth session id keyed on the bot user gives libdave a
        // persisted MLS signature identity across sessions.
        let coordinator = DaveSessionCoordinator(
            authSessionId: gateway.server.userID,
            limits: .init(unrecognizedRosterMemberPolicy: .failClosed)
        )
        do {
            try await coordinator.configureForDiscordVoice(
                groupId: groupId,
                selfUserId: gateway.server.userID,
                protocolVersion: protocolVersion
            )
            guard isCurrentConnection(generation) else {
                await coordinator.reset()
                return
            }
            try await coordinator.updateDiscordRecognizedRoster(participants.snapshot)
            let events = await coordinator.diagnosticEvents()
            guard isCurrentConnection(generation) else { await coordinator.reset(); return }
            self.daveCoordinator = coordinator
            daveFailureTask?.cancel()
            daveFailureTask = Task { [weak self, weak coordinator] in
                for await event in events {
                    guard !Task.isCancelled else { return }
                    if event.kind == .sessionFailedClosed, let coordinator {
                        await self?.handleCoordinatorFailure(coordinator, report: event.failure, generation: generation)
                        return
                    }
                }
            }
            await daveLog("DAVE MLS coordinator configured after \(reason) revision=\(participants.revision) participants=\(participants.members.count)")
            if applyCachedExternalSender, let externalSender = daveExternalSender {
                let result = try await consumeDaveGatewayEvent(
                    .externalSender(externalSender),
                    reason: "\(reason) (external sender cached)",
                    generation: generation
                )
                guard isCurrentConnection(generation) else { return }
                await handleDaveGatewayResult(
                    result,
                    reason: "\(reason) (external sender cached)",
                    generation: generation
                )
                await daveLog("DAVE external sender reapplied after \(reason).")
            } else {
                await daveLog("Waiting for DAVE external sender before publishing a key package.")
                await verbose("awaiting Discord → MLS external-sender package (a large next Δ means Discord is the slow side here)")
            }
        } catch {
            await handleDaveGatewayError(error, context: "coordinator initialization", generation: generation)
        }
    }

    /// Discord announces transport-only downgrades with op 21. MLS protocol
    /// upgrades/rekeys arrive through op 24 (Prepare Epoch), where Discord
    /// supplies the transition ID that must later be matched by Execute.
    private func handleDavePrepareTransition(
        protocolVersion: UInt16,
        transitionId: UInt64,
        generation: UInt64
    ) async {
        guard isCurrentConnection(generation) else { return }
        if protocolVersion == 0, gateway?.requiresDave != false {
            await fail("DAVE downgrade refused", generation: generation, recoverable: false)
            return
        }
        if transitionId == 0 {
            // The sole-member reset is a special initialization signal, not a
            // transport-only downgrade. Set the gate before the first await so
            // an in-flight announcer cannot slip a plaintext frame through.
            daveMediaRequired = true
            pendingDaveSoleMemberReset = true
            await daveLog("DAVE sole-member reset received (Prepare Transition id 0); media is paused pending MLS group establishment.")
            await executePendingDaveSoleMemberResetIfPossible(generation: generation)
            return
        }
        if protocolVersion == 0 {
            await daveLog("DAVE prepare transition (id \(transitionId)): call downgrading to transport-only encryption.")
            guard isCurrentConnection(generation) else { return }
            pendingDaveDowngradeTransitionId = transitionId
            let receivedExecuteReceipt = receivedDaveExecuteTransitionReceipts[transitionId]
            pendingDaveDowngradeExecuteReceived = receivedExecuteReceipt != nil
            guard let gateway else { return }
            do {
                try await gateway.sendTransitionReady(transitionId: transitionId)
            } catch {
                guard isCurrentConnection(generation) else { return }
                await failIfCurrent(
                    "DAVE downgrade transition-ready send failed: \(voiceErrorSummary(error))",
                    generation: generation
                )
                return
            }
            guard isCurrentConnection(generation) else { return }
            startDaveDowngradeTransitionDeadline(transitionId: transitionId, generation: generation)
            // An out-of-order Execute can already have run before this
            // Prepare reached the serialized tail. Its callback receipt is
            // lower than the currently active Prepare receipt, so there will
            // be no later handler left to complete the downgrade. Honor it
            // only after Transition Ready was successfully sent.
            if let receivedExecuteReceipt,
               let activeReceipt = activeDaveGatewayEventReceipt,
               receivedExecuteReceipt < activeReceipt {
                await daveLog("DAVE downgrade Execute \(transitionId) arrived before its Prepare handler; applying it after transition-ready.")
                await applyDaveDowngrade(transitionId: transitionId, generation: generation)
                return
            }
            await daveLog("DAVE downgrade prepared (id \(transitionId)); transition-ready sent, awaiting execute-transition.")
        } else {
            await failIfCurrent(
                "unsupported non-zero DAVE Prepare Transition \(transitionId) (version \(protocolVersion)); expected Prepare Epoch",
                generation: generation
            )
        }
    }

    /// Drop the MLS session and return to transport-only media. From here on
    /// frames go out Opus-in-transport-encryption only, which is what every
    /// other client in a downgraded call expects to receive.
    private func applyDaveDowngrade(transitionId: UInt64, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        pendingDaveDowngradeTransitionId = nil
        pendingDaveDowngradeExecuteReceived = false
        receivedDaveExecuteTransitionReceipts.removeAll()
        daveDowngradeTransitionDeadlineTask?.cancel()
        daveDowngradeTransitionDeadlineTask = nil
        pendingDaveSoleMemberReset = false
        daveReadinessObservationTask?.cancel()
        daveReadinessObservationTask = nil
        let coordinator = daveCoordinator
        daveMediaContextGeneration &+= 1
        let downgradeMediaContextGeneration = daveMediaContextGeneration
        daveCoordinator = nil
        await coordinator?.reset()
        guard isCurrentConnection(generation) else { return }
        // A newer DAVE callback can arm its gate while libdave is resetting
        // the old coordinator. That callback is already queued behind this
        // one, but its receipt-time gate is live now; never erase it and send
        // transport-only media in the gap before the new MLS event runs.
        guard daveMediaContextGeneration == downgradeMediaContextGeneration else {
            await daveLog("DAVE downgrade \(transitionId) was superseded by a newer secure-media transition; preserving the newer media gate.")
            return
        }
        // The external sender belongs to the torn-down MLS group; Discord sends
        // a fresh one if the call later upgrades again.
        daveExternalSender = nil
        daveMediaRequired = false
        daveTransitionGatePending = false
        daveTransitionGateReceipt = nil
        cancelDaveTransitionGateProgressWatchdog()
        await daveLog("DAVE downgrade executed (id \(transitionId)); media is transport-encrypted only until Discord re-upgrades the call.")
        guard isCurrentConnection(generation) else { return }
        if status != .connected {
            await completeConnection(reason: "DAVE downgrade transition \(transitionId)", generation: generation)
        } else {
            await onDaveMediaReady?()
        }
    }

    private func handleClientsConnect(_ userIds: [String], generation: UInt64) async {
        await updateParticipants(joining: userIds, generation: generation)
    }

    private func handleClientDisconnect(_ userId: String, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        let receipt = activeDaveGatewayEventReceipt
        if userId == gateway?.server.userID {
            await failIfCurrent("Voice gateway removed the local participant", generation: generation)
            return
        }
        await updateParticipants(leaving: userId, generation: generation)
        guard isCurrentConnection(generation), pendingRemovalReceipt == receipt else { return }
        pendingRemovalReceipt = nil
        finishRemovalWaiters()
        if await isDaveMediaReadyForCurrentSession(), isCurrentConnection(generation) {
            await onDaveMediaReady?()
        }
    }

    private func updateParticipants(joining: [String] = [], leaving: String? = nil, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        do {
            guard try participants.update(joining: joining, leaving: leaving) else { return }
            try await daveCoordinator?.updateDiscordRecognizedRoster(participants.snapshot)
            guard isCurrentConnection(generation) else { return }
            // A solo reset intentionally has no deadline. Once another
            // participant arrives we expect group formation to make progress.
            if participants.members.count > 1, daveTransitionGatePending,
               daveTransitionGateProgressTask == nil, let receipt = activeDaveGatewayEventReceipt {
                startDaveTransitionGateProgressWatchdog(receipt: receipt, generation: generation)
            }
            await daveLog("DAVE roster revision=\(participants.revision) participants=\(participants.members.count)")
        } catch {
            await handleDaveGatewayError(error, context: "participant update", generation: generation)
        }
    }

    private func handleDavePrepareEpoch(
        protocolVersion: UInt16,
        epoch: UInt64,
        transitionId: UInt64,
        generation: UInt64
    ) async {
        guard isCurrentConnection(generation) else { return }
        guard protocolVersion > 0, epoch > 0 else {
            await failIfCurrent(
                "invalid DAVE Prepare Epoch (version \(protocolVersion), epoch \(epoch), transition \(transitionId))",
                generation: generation
            )
            return
        }
        // This state change must precede any logging or MLS awaits. A
        // transport-only call can be upgraded mid-announcement, and one
        // plaintext RTP packet after Op24 is already a protocol violation.
        daveMediaRequired = true
        await daveLog("DAVE prepare epoch received (version \(protocolVersion), epoch \(epoch), transition \(transitionId)).")
        guard isCurrentConnection(generation) else { return }
        do {
            let createdCoordinator = daveCoordinator == nil
            if createdCoordinator {
                guard epoch == 1 else {
                    await failIfCurrent(
                        "DAVE epoch \(epoch) arrived without an MLS session; a full voice rejoin is required",
                        generation: generation
                    )
                    return
                }
                // The call is upgrading from transport-only media to DAVE
                // mid-session (e.g. the last non-DAVE client left). Without
                // joining the new MLS group we would keep sending plaintext
                // frames nobody can decode.
                await daveLog("DAVE upgrade requested mid-call; establishing a new MLS session (version \(protocolVersion)).")
                guard isCurrentConnection(generation) else { return }
                await establishDaveSession(
                    protocolVersion: protocolVersion,
                    reason: "prepare epoch \(epoch)",
                    applyCachedExternalSender: false,
                    generation: generation
                )
                guard isCurrentConnection(generation), daveCoordinator != nil else { return }
            }

            let result = try await consumeDaveGatewayEvent(
                .prepareEpoch(
                    protocolVersion: protocolVersion,
                    epoch: epoch,
                    transitionId: transitionId
                ),
                reason: "prepare epoch \(epoch)",
                generation: generation
            )
            guard isCurrentConnection(generation) else { return }
                await handleDaveGatewayResult(
                    result,
                    reason: "prepare epoch \(epoch)",
                    generation: generation
                )
            await executePendingDaveSoleMemberResetIfPossible(generation: generation)
            guard isCurrentConnection(generation) else { return }

            // When creating a coordinator specifically for this Op 24 event,
            // register a sender cached before session creation only *after*
            // the event has recreated epoch 1. This prevents an obsolete key
            // package from being emitted for the pre-Prepare context.
            if createdCoordinator, epoch == 1, let externalSender = daveExternalSender {
                let senderResult = try await consumeDaveGatewayEvent(
                    .externalSender(externalSender),
                    reason: "prepare epoch \(epoch) (cached external sender)",
                    generation: generation
                )
                guard isCurrentConnection(generation) else { return }
                await handleDaveGatewayResult(
                    senderResult,
                    reason: "prepare epoch \(epoch) (cached external sender)",
                    generation: generation
                )
            }
            if epoch == 1 {
                await daveLog("DAVE MLS session prepared for epoch \(epoch); awaiting execute-transition \(transitionId).")
            } else {
                await daveLog("DAVE retained MLS session prepared for epoch \(epoch); continuing on the active media context until execute-transition \(transitionId).")
            }
        } catch {
            await handleDaveGatewayError(error, context: "prepare epoch \(epoch)", generation: generation)
        }
    }

    /// Consumes a queued Op21 ID-zero sole-member reset only once its Op24
    /// epoch-1 preparation is present in libdave. This accommodates event
    /// dispatch ordering without ever sending a Transition Ready for ID zero.
    private func executePendingDaveSoleMemberResetIfPossible(generation: UInt64) async {
        guard isCurrentConnection(generation),
              pendingDaveSoleMemberReset,
              let coordinator = daveCoordinator else { return }
        // Callbacks that arrive after this boundary represent a fresh DAVE
        // transition and keep their own progress watchdog. The callbacks
        // already queued up to this point are the validated sole-member flow;
        // only after libdave consumes it may that flow wait indefinitely.
        let resetValidationBoundaryReceipt = daveGatewayEventReceiptCounter
        let diagnostics = await coordinator.getDiagnostics()
        guard isCurrentConnection(generation), diagnostics.pendingEpoch == 1 else { return }

        pendingDaveSoleMemberReset = false
        do {
            let result = try await consumeDaveGatewayEvent(
                .executeTransition(0),
                reason: "sole-member reset",
                generation: generation
            )
            guard isCurrentConnection(generation) else { return }
            await handleDaveGatewayResult(
                result,
                reason: "sole-member reset",
                generation: generation
            )
            guard isCurrentConnection(generation) else { return }
            if let progressReceipt = daveTransitionGateProgressReceipt,
               progressReceipt <= resetValidationBoundaryReceipt {
                cancelDaveTransitionGateProgressWatchdog()
            }
            if status == .connecting {
                // This is an authenticated protocol state, not a stalled
                // handshake. Keep the voice socket alive and wait for Discord
                // to establish a real group; a gateway close/disconnect still
                // provides the normal recovery boundary.
                connectionTimeoutTask?.cancel()
                connectionTimeoutTask = nil
            }
            await daveLog("DAVE sole-member reset executed; media remains paused until a future MLS Commit or Welcome establishes a ratchet.")
        } catch {
            await handleDaveGatewayError(error, context: "sole-member reset", generation: generation)
        }
    }

    private func handleDaveExecuteTransition(_ transitionId: UInt64, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        await daveLog("DAVE execute transition received (id \(transitionId)).")
        guard isCurrentConnection(generation) else { return }
        if pendingDaveDowngradeTransitionId == transitionId {
            await applyDaveDowngrade(transitionId: transitionId, generation: generation)
            return
        }
        guard daveCoordinator != nil else {
            await daveLog("DAVE execute transition ignored; no active MLS session.")
            return
        }
        do {
            let result = try await consumeDaveGatewayEvent(
                .executeTransition(transitionId),
                reason: "execute transition \(transitionId)",
                generation: generation
            )
            guard isCurrentConnection(generation) else { return }
            await handleDaveGatewayResult(
                result,
                reason: "execute transition \(transitionId)",
                generation: generation
            )
        } catch {
            await handleDaveGatewayError(error, context: "execute transition \(transitionId)", generation: generation)
        }
    }

    /// A DAVE downgrade cannot be considered complete merely because we sent
    /// Transition Ready: Discord must authorize the exact transition with
    /// Execute. Treat a missing Execute as a recoverable connection failure
    /// rather than leaving media encrypted with a stale ratchet indefinitely.
    private func startDaveDowngradeTransitionDeadline(transitionId: UInt64, generation: UInt64) {
        guard isCurrentConnection(generation), pendingDaveDowngradeTransitionId == transitionId else { return }
        daveDowngradeTransitionDeadlineTask?.cancel()
        daveDowngradeTransitionDeadlineTask = Task { [weak self, daveDowngradeTransitionTimeout] in
            do {
                try await Task.sleep(for: daveDowngradeTransitionTimeout)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.failIfDaveDowngradeExecutionIsMissing(
                transitionId: transitionId,
                generation: generation
            )
        }
    }

    private func failIfDaveDowngradeExecutionIsMissing(
        transitionId: UInt64,
        generation: UInt64
    ) async {
        guard isCurrentConnection(generation), pendingDaveDowngradeTransitionId == transitionId else { return }
        let detail = pendingDaveDowngradeExecuteReceived
            ? "was received but was not applied before its processing deadline"
            : "was not received before its deadline"
        await failIfCurrent(
            "DAVE downgrade transition \(transitionId) \(detail)",
            generation: generation
        )
    }

    private func handleDaveExternalSender(_ data: Data, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        guard !data.isEmpty, data.count <= DaveCoreSafetyLimits.maximumMlsPayloadBytes else {
            await fail("Invalid DAVE external sender length", generation: generation, recoverable: false)
            return
        }
        await daveLog("DAVE external sender package received (\(data.count) bytes).")
        guard isCurrentConnection(generation) else { return }
        if let existing = daveExternalSender, existing != data {
            await fail(
                "conflicting DAVE external sender packages were received for one voice session",
                generation: generation, recoverable: false
            )
            return
        }

        // The sender can arrive before SESSION_DESCRIPTION / Prepare Epoch.
        // Cache it, but do not issue a key package until a configured libdave
        // coordinator accepts these exact bytes.
        if daveCoordinator == nil {
            daveExternalSender = data
            await daveLog("DAVE external sender cached until the MLS coordinator is configured.")
            return
        }
        do {
            let result = try await consumeDaveGatewayEvent(
                .externalSender(data),
                reason: "external sender",
                generation: generation
            )
            guard isCurrentConnection(generation) else { return }
            daveExternalSender = data
            await handleDaveGatewayResult(result, reason: "external sender", generation: generation)
            await daveLog("DAVE external sender submitted to native MLS; any key package uses the acknowledged gateway outbox.")
            await verbose("awaiting Discord → MLS proposals")
        } catch {
            await handleDaveGatewayError(error, context: "external sender", generation: generation)
        }
    }

    private func handleDaveProposals(_ data: Data, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        guard let coordinator = daveCoordinator else {
            await daveLog("DAVE MLS proposals ignored before a local MLS group was configured (\(data.count) bytes).")
            return
        }
        let diagnostics = await coordinator.getDiagnostics()
        guard isCurrentConnection(generation) else { return }
        // Discord specifies that proposals received before we have a local
        // group are ignored. A configured coordinator alone is not enough:
        // it may only be waiting for the external sender/initial group.
        guard diagnostics.isExternalSenderRegistered else {
            await daveLog("DAVE MLS proposals ignored before a local MLS group was established (\(data.count) bytes).")
            return
        }
        await daveLog("DAVE MLS proposals received (\(data.count) bytes).")
        do {
            let result = try await consumeDaveGatewayEvent(
                .proposals(data, rosterRevision: participants.revision),
                reason: "proposals",
                generation: generation
            )
            guard isCurrentConnection(generation) else { return }
            await handleDaveGatewayResult(result, reason: "proposals", generation: generation)
            await daveLog("DAVE MLS proposals processed; commit/welcome response is in the reliable outbox.")
            await verbose("awaiting Discord → announce-commit / welcome + execute-transition")
        } catch {
            await handleDaveGatewayError(error, context: "proposals", generation: generation)
        }
    }

    private func handleDaveAnnounceCommit(_ data: Data, transitionId: UInt64, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        await daveLog("DAVE announce commit received (id \(transitionId), \(data.count) bytes).")
        guard daveCoordinator != nil else {
            await failIfCurrent("DAVE commit arrived before a configured MLS session", generation: generation)
            return
        }
        do {
            let result = try await consumeDaveGatewayEvent(
                .commit(data, transitionId: transitionId, rosterRevision: participants.revision),
                reason: "commit \(transitionId)",
                generation: generation
            )
            guard isCurrentConnection(generation) else { return }
            await handleDaveGatewayResult(
                result,
                reason: "commit \(transitionId)",
                generation: generation
            )
            if result.needsRecovery {
                await daveLog("DAVE commit rejected; coordinator reset and recovery actions remain queued (id \(transitionId)).")
                return
            }
            await daveLog("DAVE commit processed; transition-ready is queued (id \(transitionId)).")
        } catch {
            await handleDaveGatewayError(error, context: "commit \(transitionId)", generation: generation)
        }
    }

    private func handleDaveWelcome(_ data: Data, transitionId: UInt64, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        await daveLog("DAVE welcome received (id \(transitionId), \(data.count) bytes).")
        guard isCurrentConnection(generation) else { return }
        guard daveCoordinator != nil else {
            await failIfCurrent("DAVE welcome arrived before a configured MLS session", generation: generation)
            return
        }
        do {
            let result = try await consumeDaveGatewayEvent(
                .welcome(
                    data,
                    transitionId: transitionId,
                    rosterRevision: participants.revision
                ),
                reason: "welcome \(transitionId)",
                generation: generation
            )
            guard isCurrentConnection(generation) else { return }
            await handleDaveGatewayResult(
                result,
                reason: "welcome \(transitionId)",
                generation: generation
            )
            if result.needsRecovery {
                await daveLog("DAVE welcome rejected; coordinator reset and recovery actions remain queued (id \(transitionId)).")
                return
            }
            await daveLog("DAVE welcome processed; transition-ready is queued (id \(transitionId)).")
        } catch {
            await handleDaveGatewayError(error, context: "welcome \(transitionId)", generation: generation)
        }
    }

    /// Reduces a gateway event inside libdave, then drains only the stable
    /// envelopes it owns. An action is acknowledged strictly after the write
    /// succeeds, so a resume can safely replay the same bytes.
    private func consumeDaveGatewayEvent(
        _ event: DiscordDaveGatewayEvent,
        reason: String,
        generation: UInt64
    ) async throws -> DiscordDaveGatewayResult {
        guard isCurrentConnection(generation), let coordinator = daveCoordinator else {
            throw VoicePipelineError.notConnected
        }
        let result = try await coordinator.consumeDiscordGatewayEvent(event)
        guard isCurrentConnection(generation) else {
            throw VoicePipelineError.notConnected
        }
        guard daveOutboxRetryTask == nil else { return result }
        do {
            try await deliverDaveGatewayOutbox(reason: reason, generation: generation)
        } catch {
            guard isCurrentConnection(generation) else { throw VoicePipelineError.notConnected }
            await daveLogError("DAVE gateway outbox write failed (\(reason)); retaining exact action for retry: \(voiceErrorSummary(error))")
            scheduleDaveOutboxRetry(generation: generation)
        }
        return result
    }

    private func deliverDaveGatewayOutbox(reason: String, generation: UInt64) async throws {
        guard isCurrentConnection(generation), let coordinator = daveCoordinator else {
            throw VoicePipelineError.notConnected
        }
        guard !awaitingVoiceResume else { return }
        let envelopes = await coordinator.pendingDiscordGatewayActions()
        for envelope in envelopes {
            guard isCurrentConnection(generation) else {
                throw VoicePipelineError.notConnected
            }
            try await sendDaveOutboundAction(envelope.action, reason: reason, generation: generation)
            guard isCurrentConnection(generation) else {
                throw VoicePipelineError.notConnected
            }
            await coordinator.acknowledgeDiscordGatewayAction(envelope.id)
        }
        guard isCurrentConnection(generation) else { return }
        if await coordinator.pendingDiscordGatewayActions().isEmpty {
            daveOutboxRetryAttempts = 0
            daveOutboxRetryTask?.cancel()
            daveOutboxRetryTask = nil
        }
    }

    private func sendDaveOutboundAction(
        _ action: DiscordDaveOutboundAction,
        reason: String,
        generation: UInt64
    ) async throws {
        guard isCurrentConnection(generation), canWrite, let gateway else {
            throw VoicePipelineError.notConnected
        }
        switch action {
        case .mlsKeyPackage(let data):
            try await gateway.sendMlsKeyPackage(data)
            await daveLog("DAVE MLS key package sent after \(reason).")
        case .mlsCommitWelcome(let data):
            try await gateway.sendMlsCommitWelcome(data)
            await daveLog("DAVE MLS commit/welcome sent after \(reason).")
        case .transitionReady(let transitionId):
            try await gateway.sendTransitionReady(transitionId: transitionId)
            await daveLog("DAVE transition-ready sent after \(reason) (id \(transitionId)).")
        case .invalidCommitWelcome(let transitionId):
            try await gateway.sendInvalidCommitWelcome(transitionId: transitionId)
            await daveLog("DAVE invalid commit/welcome sent after \(reason) (id \(transitionId)).")
        }
    }

    private func scheduleDaveOutboxRetry(generation: UInt64) {
        guard isCurrentConnection(generation), daveOutboxRetryTask == nil else { return }
        let delay = VoiceRecoveryBackoff.jittered(.milliseconds(500 << min(daveOutboxRetryAttempts, 2)))
        daveOutboxRetryTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.enqueueDaveGatewayEvent(generation: generation) { service in
                await service.retryDaveGatewayOutbox(generation: generation)
            }
        }
    }

    private func retryDaveGatewayOutbox(generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        daveOutboxRetryTask = nil
        do {
            try await deliverDaveGatewayOutbox(reason: "outbox retry", generation: generation)
        } catch {
            guard isCurrentConnection(generation) else { return }
            daveOutboxRetryAttempts += 1
            if daveOutboxRetryAttempts >= 3 {
                await failIfCurrent(
                    "DAVE gateway actions could not be delivered after \(daveOutboxRetryAttempts) retries: \(voiceErrorSummary(error))",
                    generation: generation
                )
            } else {
                await daveLogError("DAVE outbox retry \(daveOutboxRetryAttempts)/3 failed: \(voiceErrorSummary(error))")
                scheduleDaveOutboxRetry(generation: generation)
            }
        }
    }

    private func handleCoordinatorFailure(
        _ coordinator: DaveSessionCoordinator,
        report: DaveFailureReport?,
        generation: UInt64
    ) async {
        guard isCurrentConnection(generation), coordinator === daveCoordinator else { return }
        await fail("DAVE session failed closed", generation: generation, report: report)
    }

    private func cancelStagedDeadline() {
        stagedDeadline?.cancel()
        stagedDeadline = nil
        stagedDeadlineID = nil
    }

    // The coordinator's readiness watchdog is inactive while the previous
    // sender remains usable. Bound that interval even when media is ready.
    private func observeStagedTransition(_ state: DaveDiagnostics, generation: UInt64) {
        let pending = state.pendingTransitionIds.first
        guard pending != stagedDeadlineID else { return }
        cancelStagedDeadline()
        guard let pending else { return }
        stagedDeadlineID = pending
        stagedDeadline = Task { [weak self, daveTransitionGateProgressTimeout] in
            do { try await Task.sleep(for: daveTransitionGateProgressTimeout) } catch { return }
            guard let self, !Task.isCancelled else { return }
            await self.expireStagedTransition(pending, generation: generation)
        }
    }

    private func expireStagedTransition(_ id: UInt64, generation: UInt64) async {
        guard !Task.isCancelled, isCurrentConnection(generation), stagedDeadlineID == id else { return }
        await failIfCurrent("DAVE transition \(id) stalled awaiting matching gateway event", generation: generation)
    }

    private func handleDaveGatewayResult(
        _ result: DiscordDaveGatewayResult,
        reason: String,
        generation: UInt64
    ) async {
        guard isCurrentConnection(generation) else { return }
        if result.diagnostics.handshakeState == .failed {
            await fail("DAVE session failed closed", generation: generation, report: result.diagnostics.lastFailure)
            return
        }
        observeStagedTransition(result.diagnostics, generation: generation)
        if result.needsRecovery {
            await daveLog("DAVE \(reason) requested recovery (\(result.recoveryHint.rawValue)); coordinator has queued its safe recovery actions.")
        }
        guard result.mediaReady else {
            if status == .connected, daveMediaRequired {
                await updateDaveReadinessObservationIfNeeded(reason: reason, generation: generation)
            }
            if result.recoveryHint == .retryLater {
                await verbose("DAVE \(reason) is awaiting its matching MLS transition (\(result.diagnostics.handshakeState.rawValue)).")
            }
            return
        }

        if daveTransitionGatePending {
            guard let activeReceipt = activeDaveGatewayEventReceipt,
                  let gateReceipt = daveTransitionGateReceipt,
                  activeReceipt >= gateReceipt else {
                await verbose("DAVE \(reason) reported media ready for an older queued event; retaining the newer media gate.")
                return
            }
            daveTransitionGatePending = false
            daveTransitionGateReceipt = nil
            cancelDaveTransitionGateProgressWatchdog()
        }
        daveReadinessObservationTask?.cancel()
        daveReadinessObservationTask = nil
        if status == .connected {
            await logDaveState("\(reason); secure media active")
            await onDaveMediaReady?()
        } else {
            await completeConnection(reason: "DAVE \(reason) authorized secure media", generation: generation)
        }
    }

    private func handleDaveGatewayError(_ error: Error, context: String, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        let failure = error as? DaveError
        let reason = "DAVE \(context) failed code=\(failure?.failureCode.rawValue ?? "unknown") origin=\(failure?.failureOrigin.rawValue ?? "host")"
        let retry = failure?.recoveryHint != .fatal && failure?.failureOrigin != .policy
            && failure?.failureCode != .externalSenderConflict
        let state = await daveCoordinator?.getDiagnostics()
        let report = state?.lastFailure.flatMap { $0.sessionGeneration == state?.sessionGeneration ? $0 : nil }
        await fail(reason, generation: generation, recoverable: retry, report: report)
    }

    /// Spend the one-shot recovery armed by an earlier native DAVE failure.
    /// The utterance has not sent a speaking update or media yet, so the
    /// announcer can safely retain it while AppModel performs its ordinary
    /// bounded rejoin. This targets the observed post-recovery idle failure
    /// without periodically reconnecting every healthy Announcer session.
    private func rebuildRecoveredDaveMediaAfterLongIdleIfNeeded(generation: UInt64) async throws {
        guard isCurrentConnection(generation),
              status == .connected,
              recoveredDaveIdleRefreshArmed,
              recoveredDaveIdleRefreshInterval > 0,
              let idleSince = lastAudioFrameSentAt ?? connectionEstablishedAt else { return }
        let idleSeconds = max(0, now().timeIntervalSince(idleSince))
        guard idleSeconds >= recoveredDaveIdleRefreshInterval else { return }

        // Spend before failing the connection. The recovery reason deliberately
        // does not claim a second DAVE failure, so `fail` cannot re-arm it.
        recoveredDaveIdleRefreshArmed = false
        let roundedIdle = Int(idleSeconds.rounded(.down))
        await debug(
            "Recovered secure-media session was idle for \(roundedIdle)s; rebuilding voice once before sending the queued announcement.",
            generation: generation
        )
        await failIfCurrent(
            "recovered secure-media session was idle for \(roundedIdle)s; rebuilding once before queued speech",
            generation: generation
        )
        throw VoicePipelineError.socketClosed
    }

    /// A fresh Announcer session is not a recovery from the failure that armed
    /// the post-DAVE idle rebuild. Without this, a failure from an earlier
    /// session forced a reconnect on the first long-idle read of a clean join.
    func discardRecoveredDaveIdleRefresh() {
        recoveredDaveIdleRefreshArmed = false
    }

    private func scheduleDaveReadinessObservation(reason: String, generation: UInt64) {
        guard isCurrentConnection(generation), status == .connected, daveMediaRequired else { return }
        daveReadinessObservationTask?.cancel()
        daveReadinessObservationTask = Task { [weak self] in
            // libdave expires its own watchdog at ten seconds. Observe just
            // after that boundary; this task never mutates cryptographic state.
            try? await Task.sleep(for: .seconds(11))
            guard !Task.isCancelled else { return }
            await self?.failIfDaveMediaRemainsUnavailable(reason: reason, generation: generation)
        }
    }

    /// The coordinator owns the actual transition deadline. Do not give an
    /// initialization-only state (notably the sole-member reset) a synthetic
    /// host timer just because its media is intentionally unavailable.
    private func updateDaveReadinessObservationIfNeeded(reason: String, generation: UInt64) async {
        guard isCurrentConnection(generation), status == .connected, daveMediaRequired,
              let coordinator = daveCoordinator else { return }
        let watchdog = await coordinator.evaluateMediaReadinessWatchdog()
        guard isCurrentConnection(generation) else { return }
        if case .pending = watchdog {
            scheduleDaveReadinessObservation(reason: reason, generation: generation)
        } else {
            daveReadinessObservationTask?.cancel()
            daveReadinessObservationTask = nil
        }
    }

    private func failIfDaveMediaRemainsUnavailable(reason: String, generation: UInt64) async {
        guard isCurrentConnection(generation), status == .connected, daveMediaRequired else { return }
        guard let coordinator = daveCoordinator else {
            await failIfCurrent("DAVE coordinator disappeared while waiting for \(reason)", generation: generation)
            return
        }
        let diagnostics = await coordinator.getDiagnostics()
        guard isCurrentConnection(generation), !diagnostics.mediaReady else { return }
        let watchdog = await coordinator.evaluateMediaReadinessWatchdog()
        guard isCurrentConnection(generation) else { return }
        if case .pending = watchdog {
            // A replacement event refreshed the coordinator-owned deadline
            // while this observer slept; it is not a failure yet.
            return
        }
        guard diagnostics.handshakeState == .failed else { return }
        await failIfCurrent(
            "DAVE media encryption did not recover after \(reason) (state \(diagnostics.handshakeState.rawValue))",
            generation: generation
        )
    }

    private func handleGatewayClose(_ code: Int, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        if status == .connected, isResumableVoiceClose(code), voiceResumeAttemptsRemaining > 0, let gateway = gateway {
            voiceResumeAttemptsRemaining -= 1
            resumeAttempts += 1
            daveMediaContextGeneration &+= 1
            awaitingVoiceResume = true
            await debug("Voice gateway closed (\(code)); attempting an in-place session resume before a full rejoin.")
            guard isCurrentConnection(generation) else { return }
            do {
                try await gateway.resume()
                guard isCurrentConnection(generation) else { return }
                startVoiceResumeConfirmationTimeout(generation: generation)
            } catch {
                guard isCurrentConnection(generation) else { return }
                awaitingVoiceResume = false
                await failIfCurrent("voice session resume failed: \(voiceErrorSummary(error))", generation: generation)
            }
            return
        }
        if status == .connecting || status == .connected {
            await fail("gateway closed (\(code))", generation: generation,
                       recoverable: ![4004, 4011, 4012, 4016, 4017, 4020].contains(code))
        }
    }

    /// Abnormal transport drops leave the voice session resumable, as does
    /// 4015 (voice server crashed). Codes like 4006/4009 invalidate the
    /// session and need the full rejoin path.
    private func isResumableVoiceClose(_ code: Int) -> Bool {
        switch code {
        case 0, 1001, 1006, 4015:
            return true
        default:
            return false
        }
    }

    private func handleGatewayResumed(generation: UInt64) async {
        guard isCurrentConnection(generation), awaitingVoiceResume else { return }
        awaitingVoiceResume = false
        voiceResumeConfirmationTask?.cancel()
        voiceResumeConfirmationTask = nil
        resumeSuccesses += 1
        resumeStabilityTask?.cancel()
        resumeStabilityTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            await self?.restoreResumeBudget(generation: generation)
        }
        await debug("Voice session resumed in place; media continues on the existing transport.")
        guard isCurrentConnection(generation) else { return }
        if await isDaveMediaReadyForCurrentSession(), isCurrentConnection(generation) { await onDaveMediaReady?() }
        guard daveCoordinator != nil else { return }
        do {
            try await deliverDaveGatewayOutbox(reason: "voice gateway resume", generation: generation)
        } catch {
            guard isCurrentConnection(generation) else { return }
            await daveLogError("DAVE gateway resume could not flush the retained outbox: \(voiceErrorSummary(error))")
            scheduleDaveOutboxRetry(generation: generation)
        }
    }

    private func restoreResumeBudget(generation: UInt64) {
        guard isCurrentConnection(generation), !awaitingVoiceResume, status == .connected else { return }
        voiceResumeAttemptsRemaining = 1
    }

    private func startVoiceResumeConfirmationTimeout(generation: UInt64) {
        guard isCurrentConnection(generation) else { return }
        voiceResumeConfirmationTask?.cancel()
        voiceResumeConfirmationTask = Task { [weak self, resumeConfirmationTimeout] in
            try? await Task.sleep(for: resumeConfirmationTimeout)
            guard !Task.isCancelled else { return }
            await self?.failIfResumeUnconfirmed(generation: generation)
        }
    }

    private func failIfResumeUnconfirmed(generation: UInt64) async {
        guard isCurrentConnection(generation), awaitingVoiceResume else { return }
        awaitingVoiceResume = false
        await failIfCurrent("voice session resume was not confirmed in time", generation: generation)
    }

    private func failIfCurrent(_ reason: String, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        await fail(reason, generation: generation)
    }

    /// Revoke the connection before the first suspension. A watchdog must
    /// never wait in the same actor queue as the operation that stalled.
    private func fail(
        _ reason: String,
        generation: UInt64,
        recoverable: Bool = true,
        report liveDaveFailure: DaveFailureReport? = nil
    ) async {
        guard isCurrentConnection(generation) else { return }
        failureAllowsRecovery = canWrite && recoverable && liveDaveFailure?.origin != .policy
            && liveDaveFailure?.code != .externalSenderConflict
        if let liveDaveFailure {
            lastDaveFailureReport = liveDaveFailure
            lastDaveFailureConnectionGeneration = generation
        }
        if liveDaveFailure != nil || reason.localizedCaseInsensitiveContains("DAVE") {
            recoveredDaveIdleRefreshArmed = true
        }
        let recordedReason = Self.failureReason(reason, including: liveDaveFailure)
        Self.logger.error("voice pipeline failed: \(recordedReason)")
        let oldGateway = gateway
        let oldTransport = transport
        let oldDaveCoordinator = daveCoordinator
        let continuation = readyContinuationGeneration == generation ? readyContinuation : nil

        lastFailureGeneration = generation
        lastFailureReason = recordedReason

        invalidateConnection()
        readyContinuation = nil
        readyContinuationGeneration = nil
        gateway = nil
        transport = nil
        encryption = nil
        rtp = nil
        opus = nil
        ssrc = nil
        negotiatedMode = nil
        participants = VoiceDaveRoster()
        owner = nil
        daveCoordinator = nil
        daveMediaRequired = false
        daveTransitionGatePending = false
        daveTransitionGateReceipt = nil
        cancelDaveTransitionGateProgressWatchdog()
        daveExternalSender = nil
        pendingDaveDowngradeTransitionId = nil
        pendingDaveDowngradeExecuteReceived = false
        receivedDaveExecuteTransitionReceipts.removeAll()
        pendingDaveSoleMemberReset = false
        connectStartedAt = nil
        lastDaveStepAt = nil
        await setStatus(.failed(recordedReason))
        continuation?.resume(throwing: VoicePipelineError.unexpectedPayload(recordedReason))
        await oldGateway?.disconnect()
        await oldTransport?.stop()
        await oldDaveCoordinator?.reset()
    }

    private func completeConnection(reason: String, generation: UInt64) async {
        guard isCurrentConnection(generation), status != .connected else { return }
        if daveMediaRequired {
            guard await isDaveMediaReadyForCurrentSession() else {
                await verbose("DAVE handshake is not authorized for media yet; awaiting the matching execute-transition.")
                return
            }
            guard isCurrentConnection(generation) else { return }
        }
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        await debug("Voice media ready in \(elapsedSinceConnect()): \(reason).")
        guard isCurrentConnection(generation) else { return }
        if daveMediaRequired {
            await logDaveState("secure session active")
            guard isCurrentConnection(generation) else { return }
        }
        let continuation = readyContinuationGeneration == generation ? readyContinuation : nil
        readyContinuation = nil
        readyContinuationGeneration = nil
        await setStatus(.connected)
        guard connectionGeneration == generation, status == .connected else {
            continuation?.resume(throwing: VoicePipelineError.notConnected)
            return
        }
        connectionEstablishedAt = now()
        lastSuccessfulConnectionGeneration = generation
        continuation?.resume()
        startKeepalive(generation: generation)
        scheduleNetworkPathRecoveryBudgetResetIfNeeded(generation: generation)
    }

    /// Discord UDP keepalive loop: every 5 s send an 8-byte datagram (a
    /// little-endian counter in the first 4 bytes) to keep the NAT/UDP mapping
    /// warm so the next utterance isn't dropped as stale. This is NOT an RTP
    /// audio packet, so Discord doesn't light the speaking ring for it.
    private func startKeepalive(generation: UInt64) {
        guard isCurrentConnection(generation), status == .connected else { return }
        keepaliveTask?.cancel()
        keepaliveCounter = 0
        keepaliveFailureCount = 0
        keepaliveTask = Task { [weak self] in
            let clock = ContinuousClock()
            let interval = Duration.seconds(5)
            var nextDeadline = clock.now.advanced(by: interval)
            while !Task.isCancelled {
                try? await clock.sleep(until: nextDeadline)
                nextDeadline = nextDeadline.advanced(by: interval)
                guard let self else { return }
                do {
                    guard try await self.sendKeepaliveDatagram(generation: generation) else { return }
                    await self.resetKeepaliveFailureCount(generation: generation)
                } catch {
                    await self.handleKeepaliveFailure(error, generation: generation)
                }
            }
        }
    }

    /// Send one keepalive datagram. Returns `false` once the connection is no
    /// longer active so the loop can exit.
    private func sendKeepaliveDatagram(generation: UInt64) async throws -> Bool {
        guard isCurrentConnection(generation), status == .connected, let transport = transport else { return false }
        guard canWrite else {
            await fail("Voice output ownership expired", generation: generation, recoverable: false)
            return false
        }
        var packet = Data(count: 8)
        let counter = keepaliveCounter
        packet[0] = UInt8(counter & 0xff)
        packet[1] = UInt8((counter >> 8) & 0xff)
        packet[2] = UInt8((counter >> 16) & 0xff)
        packet[3] = UInt8((counter >> 24) & 0xff)
        keepaliveCounter &+= 1
        lastKeepaliveAttemptAt = Date()
        try await transport.send(packet)
        guard isCurrentConnection(generation) else { return false }
        lastKeepaliveSuccessAt = Date()
        lastKeepaliveFailureReason = nil
        return true
    }

    private func resetKeepaliveFailureCount(generation: UInt64) {
        guard isCurrentConnection(generation) else { return }
        keepaliveFailureCount = 0
    }

    private func handleKeepaliveFailure(_ error: Error, generation: UInt64) async {
        guard isCurrentConnection(generation), status == .connected else { return }
        keepaliveFailureCount += 1
        lastKeepaliveFailureAt = Date()
        lastKeepaliveFailureReason = voiceErrorSummary(error)
        await debug("Voice UDP keepalive failed (\(keepaliveFailureCount)/2): \(voiceErrorSummary(error))")
        guard isCurrentConnection(generation) else { return }
        if keepaliveFailureCount >= 2 {
            await failIfCurrent("voice UDP keepalive failed repeatedly: \(voiceErrorSummary(error))", generation: generation)
        }
    }

    /// A route change can leave a UDP socket pinned to an obsolete interface,
    /// even when no announcement is currently speaking. `VoiceUDPTransport`
    /// has already suppressed its initial observation and repeated equal
    /// `NWPath` values; a later satisfied path can be a Wi-Fi roam or route
    /// handoff that Network.framework cannot express as a different interface
    /// type. Rebuild once before the next read becomes a silent probe, but
    /// throttle detail-only bursts across the automatic reconnect boundary.
    private func handleVoiceNetworkPathChange(
        previous: VoiceNetworkPathSnapshot,
        current: VoiceNetworkPathSnapshot,
        generation: UInt64
    ) async {
        guard isCurrentConnection(generation), status == .connected else { return }
        noteNetworkPathActivityForBudgetReset(generation: generation)
        guard current.status == .satisfied else {
            await debug("Voice network path became unavailable; waiting for a usable route before considering voice recovery.", generation: generation)
            return
        }
        guard !pathRecoveryRequested else { return }
        guard networkPathRecoveryBudgetRemaining > 0 else {
            await debug(
                "Voice network path changed after the proactive recovery budget was spent; retaining the fresh UDP session and relying on UDP health checks for any real delivery failure.",
                generation: generation
            )
            return
        }
        let now = ContinuousClock().now
        let recoveredFromUnavailablePath = previous.status != .satisfied
        if !recoveredFromUnavailablePath,
           let lastNetworkPathRecoveryAt,
           now - lastNetworkPathRecoveryAt < networkPathRecoveryCooldown {
            await debug(
                "Voice network path changed again \(Self.format(now - lastNetworkPathRecoveryAt)) after recovery; keeping the fresh UDP session during the 20-second route-settle cooldown.",
                generation: generation
            )
            return
        }
        pathRecoveryRequested = true
        lastNetworkPathRecoveryAt = now
        networkPathRecoveryBudgetRemaining -= 1
        let previousInterfaces = previous.activeInterfaceTypes.map(\.rawValue).joined(separator: ",")
        let currentInterfaces = current.activeInterfaceTypes.map(\.rawValue).joined(separator: ",")
        await debug(
            "Voice network path changed (\(previousInterfaces.isEmpty ? "unknown" : previousInterfaces) → \(currentInterfaces.isEmpty ? "unknown" : currentInterfaces)); rebuilding the voice session before further audio.",
            generation: generation
        )
        await failIfCurrent("voice network path changed", generation: generation)
    }

    /// Any subsequent path publication while the budget is spent extends the
    /// settle window. This avoids restoring the one proactive rebuild while
    /// Network.framework is still churning policy/address details.
    private func noteNetworkPathActivityForBudgetReset(generation: UInt64) {
        guard networkPathRecoveryBudgetRemaining < networkPathRecoveryBudget else { return }
        scheduleNetworkPathRecoveryBudgetResetIfNeeded(generation: generation)
    }

    private func scheduleNetworkPathRecoveryBudgetResetIfNeeded(generation: UInt64) {
        guard isCurrentConnection(generation),
              status == .connected,
              networkPathRecoveryBudgetRemaining < networkPathRecoveryBudget else { return }
        networkPathRecoveryBudgetResetTask?.cancel()
        networkPathRecoveryBudgetResetToken &+= 1
        let token = networkPathRecoveryBudgetResetToken
        let stabilityWindow = networkPathRecoveryBudgetStabilityWindow
        networkPathRecoveryBudgetResetTask = Task { [weak self] in
            do {
                try await Task.sleep(for: stabilityWindow)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.restoreNetworkPathRecoveryBudget(
                token: token,
                generation: generation
            )
        }
    }

    private func restoreNetworkPathRecoveryBudget(token: UInt64, generation: UInt64) async {
        guard token == networkPathRecoveryBudgetResetToken,
              isCurrentConnection(generation),
              status == .connected else { return }
        networkPathRecoveryBudgetResetTask = nil
        networkPathRecoveryBudgetRemaining = networkPathRecoveryBudget
        lastNetworkPathRecoveryAt = nil
        await debug(
            "Voice network path stayed stable after recovery; restoring one proactive route-rebuild budget.",
            generation: generation
        )
    }

    // MARK: - Connection lifetime

    /// Start a new ownership epoch. All prior workers are cancelled before any
    /// new gateway callbacks are installed, so old socket completions can only
    /// observe a stale generation.
    private func beginConnection() -> UInt64 {
        connectionGeneration &+= 1
        cancelConnectionWorkers()
        lastKeepaliveAttemptAt = nil
        lastKeepaliveSuccessAt = nil
        lastKeepaliveFailureAt = nil
        lastKeepaliveFailureReason = nil
        connectionEstablishedAt = nil
        lastAudioFrameSentAt = nil
        audioMetrics = VoiceAudioMetrics()
        encodedAudioPacketCount = 0
        encodedAudioByteCount = 0
        audioEncodeFailureCount = 0
        audioSendFailureCount = 0
        totalAudioEncodeNanoseconds = 0
        worstAudioQueueDelayNanoseconds = 0
        return connectionGeneration
    }

    private func noteEncodedAudioPacket(byteCount: Int, durationNanoseconds: UInt64) {
        encodedAudioPacketCount &+= 1
        encodedAudioByteCount &+= UInt64(byteCount)
        totalAudioEncodeNanoseconds &+= durationNanoseconds
        audioMetrics.maxEncodeNanoseconds = max(audioMetrics.maxEncodeNanoseconds, durationNanoseconds)
    }

    private func noteAudioQueueDelay(_ delay: Duration) {
        let nanoseconds = UInt64(max(0, Self.durationSeconds(delay)) * 1_000_000_000)
        worstAudioQueueDelayNanoseconds = max(worstAudioQueueDelayNanoseconds, nanoseconds)
    }

    /// Make every outstanding callback and worker stale before tearing down its
    /// resources. Cancellation is best-effort for URLSession/UDP work; the
    /// generation check is the hard guarantee.
    private func invalidateConnection() {
        connectionGeneration &+= 1
        cancelConnectionWorkers()
        isSpeaking = false
        speakingGeneration = nil
        speakingOperationReceipt = nil
        speakingStartedAt = nil
        didSendFirstAudioFrameForSpeech = false
        recoveredSpeechOperationReceipts.removeAll()
        awaitingVoiceResume = false
        keepaliveFailureCount = 0
        connectionEstablishedAt = nil
        pathRecoveryRequested = false
    }

    private func cancelConnectionWorkers() {
        speakingUpdateTail?.cancel()
        speakingUpdateTail = nil
        gatewayConnectTask?.cancel()
        gatewayConnectTask = nil
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        keepaliveTask?.cancel()
        keepaliveTask = nil
        voiceResumeConfirmationTask?.cancel()
        voiceResumeConfirmationTask = nil
        resumeStabilityTask?.cancel()
        resumeStabilityTask = nil
        daveFailureTask?.cancel()
        daveFailureTask = nil
        pendingRemovalReceipt = nil
        finishRemovalWaiters()
        pendingEventCount = 0
        cancelStagedDeadline()
        daveEventTail?.cancel()
        daveEventTail = nil
        activeDaveGatewayEventReceipt = nil
        daveGatewayEventReceiptCounter = 0
        daveOutboxRetryTask?.cancel()
        daveOutboxRetryTask = nil
        daveOutboxRetryAttempts = 0
        daveReadinessObservationTask?.cancel()
        daveReadinessObservationTask = nil
        daveDowngradeTransitionDeadlineTask?.cancel()
        daveDowngradeTransitionDeadlineTask = nil
        cancelDaveTransitionGateProgressWatchdog()
        networkPathRecoveryBudgetResetTask?.cancel()
        networkPathRecoveryBudgetResetTask = nil
        networkPathRecoveryBudgetResetToken &+= 1
    }

    /// Queue one DAVE/MLS callback behind earlier callbacks from this voice
    /// connection. The task chain is reset on every generation change, while
    /// each operation still checks the generation before it touches state.
    private func enqueueDaveGatewayEvent(
        generation: UInt64,
        gate: DaveMediaGateRequest = .none,
        _ operation: @escaping @Sendable (VoicePlaybackService) async -> Void
    ) {
        guard isCurrentConnection(generation) else { return }
        guard pendingEventCount < 64 else {
            daveTransitionGatePending = true
            if pendingEventCount == 64 {
                pendingEventCount += 1
                Task { await failIfCurrent("DAVE event backlog exceeded", generation: generation) }
            }
            return
        }
        pendingEventCount += 1
        daveGatewayEventReceiptCounter &+= 1
        let receipt = daveGatewayEventReceiptCounter
        let gateWasArmed: Bool
        switch gate {
        case .departure:
            pendingRemovalReceipt = receipt
            daveMediaContextGeneration &+= 1
            gateWasArmed = false
        case .none:
            gateWasArmed = false
        case .prepareEpoch, .commitOrWelcome:
            armDaveTransitionGate(receipt: receipt, generation: generation)
            gateWasArmed = true
        case .prepareTransition:
            armDaveTransitionGate(receipt: receipt, generation: generation)
            gateWasArmed = true
        case .execute(let transitionId):
            gateWasArmed = armDaveExecuteTransitionGate(
                transitionId: transitionId,
                receipt: receipt,
                generation: generation
            )
        }
        let previous = daveEventTail
        let task = Task { [weak self] in
            _ = await previous?.result
            guard !Task.isCancelled, let self else { return }
            await self.runDaveGatewayEvent(
                receipt: receipt,
                generation: generation,
                gateWasArmed: gateWasArmed,
                operation: operation
            )
        }
        daveEventTail = task
    }

    private func runDaveGatewayEvent(
        receipt: UInt64,
        generation: UInt64,
        gateWasArmed: Bool,
        operation: @escaping @Sendable (VoicePlaybackService) async -> Void
    ) async {
        guard isCurrentConnection(generation), !Task.isCancelled else { return }
        if gateWasArmed {
            // Reaching this point proves the serial tail advanced past any
            // older callback. It is now safe to give this native operation its
            // own bounded processing window; later receipt-time callbacks do
            // not get to extend it until they make the same progress.
            advanceDaveTransitionGateProgressWatchdog(
                to: receipt,
                generation: generation
            )
        }
        activeDaveGatewayEventReceipt = receipt
        await operation(self)
        // A cancelled native MLS call can resume after a replacement voice
        // connection has already reused the local receipt counter. Never let
        // that old task clear the new connection's active gate owner.
        guard isCurrentConnection(generation) else { return }
        pendingEventCount -= 1
        if activeDaveGatewayEventReceipt == receipt {
            activeDaveGatewayEventReceipt = nil
        }
        advanceDaveTransitionGateProgressWatchdogAfterEvent(
            completedReceipt: receipt,
            generation: generation
        )
    }

    /// Move the deadline only when a gated callback has actually reached the
    /// serialized tail. Arrival order alone is intentionally insufficient.
    private func advanceDaveTransitionGateProgressWatchdog(
        to receipt: UInt64,
        generation: UInt64
    ) {
        guard isCurrentConnection(generation),
              daveTransitionGatePending,
              daveTransitionGateProgressTask != nil else { return }
        startDaveTransitionGateProgressWatchdog(receipt: receipt, generation: generation)
    }

    /// A completion is concrete serial-tail progress. If a newer gated receipt
    /// was queued while this event was running, advance the deadline to that
    /// successor before it starts; a stalled predecessor can never be hidden
    /// simply by receiving more gateway callbacks.
    private func advanceDaveTransitionGateProgressWatchdogAfterEvent(
        completedReceipt: UInt64,
        generation: UInt64
    ) {
        guard isCurrentConnection(generation),
              daveTransitionGatePending,
              daveTransitionGateProgressTask != nil,
              let latestGateReceipt = daveTransitionGateReceipt,
              latestGateReceipt > completedReceipt else { return }
        startDaveTransitionGateProgressWatchdog(
            receipt: latestGateReceipt,
            generation: generation
        )
    }

    private func isCurrentConnection(_ generation: UInt64) -> Bool {
        guard connectionGeneration == generation else { return false }
        switch status {
        case .connecting, .connected:
            return true
        case .idle, .disconnecting, .failed:
            return false
        }
    }

    private func startGatewayConnection(_ gateway: any VoicePlaybackGateway, generation: UInt64) {
        guard isCurrentConnection(generation) else { return }
        gatewayConnectTask?.cancel()
        gatewayConnectTask = Task { [weak self] in
            do {
                try await gateway.connect()
                await self?.gatewayConnectDidFinish(generation: generation)
            } catch {
                await self?.gatewayConnectDidFail(error, generation: generation)
            }
        }
    }

    private func gatewayConnectDidFinish(generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        gatewayConnectTask = nil
    }

    private func gatewayConnectDidFail(_ error: Error, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        await failIfCurrent("gateway connect failed: \(voiceErrorSummary(error))", generation: generation)
    }

    /// The gateway can deliver READY and SESSION_DESCRIPTION before its
    /// `connect()` implementation returns. Check the state synchronously while
    /// installing the continuation so that early success/failure cannot strand
    /// the public caller waiting forever.
    private func waitForConnectionReadiness(_ generation: UInt64) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            guard connectionGeneration == generation else {
                if lastFailureGeneration == generation, let lastFailureReason {
                    continuation.resume(throwing: VoicePipelineError.unexpectedPayload(lastFailureReason))
                    return
                }
                continuation.resume(throwing: VoicePipelineError.notConnected)
                return
            }
            switch status {
            case .connected:
                continuation.resume()
            case .failed(let reason):
                continuation.resume(throwing: VoicePipelineError.unexpectedPayload(reason))
            case .connecting:
                readyContinuation = continuation
                readyContinuationGeneration = generation
            case .idle, .disconnecting:
                continuation.resume(throwing: VoicePipelineError.notConnected)
            }
        }
    }

    private func cancelConnectionIfCurrent(_ generation: UInt64) async {
        guard connectionGeneration == generation, status == .connecting else { return }
        await fail("voice connection was cancelled", generation: generation, recoverable: false)
    }

    private func startConnectionTimeout(for generation: UInt64) {
        guard isCurrentConnection(generation) else { return }
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = Task { [weak self, connectionReadinessTimeout] in
            try? await Task.sleep(for: connectionReadinessTimeout)
            guard !Task.isCancelled else { return }
            await self?.failIfCurrent("timed out waiting for voice media readiness", generation: generation)
        }
    }

    private func setStatus(_ new: Status) async {
        status = new
        await onStatusChange?(new)
    }

    private func debug(_ message: String) async {
        await onDebug?(message)
    }

    private func debug(_ message: String, generation: UInt64) async {
        guard isCurrentConnection(generation) else { return }
        await debug(message)
    }

    private static func failureReason(
        _ reason: String,
        including report: DaveFailureReport?
    ) -> String {
        guard let report else { return reason }
        let details = [
            "code=\(report.code.rawValue)",
            "origin=\(report.origin.rawValue)"
        ]
        let suffix = details.joined(separator: ", ")
        guard !reason.contains(suffix) else { return reason }
        return "\(reason) [\(suffix)]"
    }

    private static func format(_ duration: Duration) -> String {
        let seconds = durationSeconds(duration)
        return String(format: "%.1fs", seconds)
    }

    private static func durationSeconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds)
            + Double(duration.components.attoseconds) / 1_000_000_000_000_000_000
    }

    /// Time since the current connect attempt began, e.g. "2.1s", for timing the
    /// handshake phases in the diagnostics log. "?" before a connect starts.
    private func elapsedSinceConnect() -> String {
        guard let start = connectStartedAt else { return "?" }
        return Self.format(ContinuousClock().now - start)
    }

    /// `[+total Δsince-last-step]` prefix for DAVE lines, and advances the
    /// step clock. The large Δ on a line is the gap we spent waiting before it.
    private func daveTimingPrefix() -> String {
        let now = ContinuousClock().now
        let total = connectStartedAt.map { Self.format(now - $0) } ?? "?"
        let delta = lastDaveStepAt.map { Self.format(now - $0) } ?? total
        lastDaveStepAt = now
        return "[+\(total) Δ\(delta)]"
    }

    /// Mirror a DAVE protocol/handshake event to both the OS log (Console) and
    /// the in-app voice diagnostics log. Each line is stamped with the time since
    /// connect started and the gap since the previous step, so a slow handshake
    /// phase is obvious. Tracks key-exchange/transition state only — never
    /// spoken/decrypted content.
    private func daveLog(_ message: String) async {
        let stamped = "\(daveTimingPrefix()) \(message)"
        Self.logger.info("\(stamped, privacy: .public)")
        await debug(stamped)
    }

    /// Like `daveLog`, for failure paths (logged at error level).
    private func daveLogError(_ message: String) async {
        let now = ContinuousClock.now
        if let lastDaveErrorAt, now - lastDaveErrorAt < .seconds(2) {
            suppressedDaveErrors += 1
            return
        }
        lastDaveErrorAt = now
        let stamped = "\(daveTimingPrefix()) \(message) suppressed=\(suppressedDaveErrors)"
        suppressedDaveErrors = 0
        Self.logger.error("\(stamped, privacy: .public)")
        await debug(stamped)
    }

    /// Extra-detailed diagnostics that only surface in DEBUG builds (Dev), so
    /// release logs stay clean. Used for blow-by-blow voice/DAVE tracing.
    private func verbose(_ message: String) async {
        #if DEBUG
        await debug("🔍 [+\(elapsedSinceConnect())] \(message)")
        #endif
    }

    /// Snapshot the live MLS epoch + handshake state for the diagnostics log.
    private func logDaveState(_ context: String) async {
        guard let coordinator = daveCoordinator else { return }
        let d = await coordinator.getDiagnostics()
        guard coordinator === daveCoordinator else { return }
        await daveLog("DAVE \(context) generation=\(connectionGeneration) version=\(d.protocolVersion) handshake=\(d.handshakeState.rawValue) transitions=\(d.appliedTransitionCount) revision=\(participants.revision) members=\(d.rosterMemberCount) staged=\(d.pendingTransitionIds.count)")
    }

    private func label(for status: Status) -> String {
        switch status {
        case .idle: return "idle"
        case .connecting: return "connecting"
        case .connected: return "connected"
        case .disconnecting: return "disconnecting"
        case .failed: return "failed"
        }
    }
}
