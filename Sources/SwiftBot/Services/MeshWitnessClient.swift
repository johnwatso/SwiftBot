import Foundation
import RuruClient

/// Optional independent arbiter. Its credential is stored only in Keychain.
/// What the active Primary does if Ruru becomes unreachable past its local lease deadline.
enum RuruUnreachablePolicy: String, Codable, CaseIterable, Hashable, Sendable {
    /// Fail-closed default: stop Discord output and demote once the local lease expires.
    case pauseOnLeaseExpiry
    /// Decode only, migrated on startup. No longer an available policy.
    case stayPrimary

    var displayName: String {
        switch self {
        case .pauseOnLeaseExpiry: return "Pause when lease expires"
        case .stayPrimary: return "Stay as Primary"
        }
    }
}

struct MeshWitnessConfiguration: Codable, Equatable, Sendable {
    var initialSource: Bool?
    var endpoint = ""
    var clusterID = ""
    var token = ""

    var isConfigured: Bool { !endpoint.isEmpty || !clusterID.isEmpty || !token.isEmpty }
    var isValid: Bool {
        Self.isValidEndpoint(endpoint)
            && !clusterID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && token.trimmingCharacters(in: .whitespacesAndNewlines).count >= 32
    }

    /// HTTPS, or plain HTTP to loopback for development; never credentials,
    /// query or fragment in the URL.
    /// Which Ruru service this Mac's ownership depends on, without the token:
    /// cluster ID and endpoint host. Nodes compare fingerprints so a Mac set
    /// up differently cannot take over without the same lease authority.
    var ownershipFingerprint: String? {
        guard isValid, let host = URL(string: endpoint)?.host?.lowercased() else { return nil }
        return clusterID.trimmingCharacters(in: .whitespacesAndNewlines) + "@" + host
    }

    static func isValidEndpoint(_ endpoint: String) -> Bool {
        guard let url = URL(string: endpoint), let host = url.host,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return false }
        return url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost", "::1"].contains(host))
    }

    func toRuruConfiguration(nodeID: String, nodeName: String) -> RuruConfiguration? {
        guard isValid, let url = URL(string: endpoint) else { return nil }
        let name = nodeName.trimmingCharacters(in: .whitespacesAndNewlines)
        return RuruConfiguration(endpoint: url, clusterID: clusterID, nodeID: nodeID,
                                 nodeName: name.isEmpty ? nil : name, token: token)
    }
}

enum MeshWitnessSettingsStore {
    private static let account = "swiftbot.mesh.witness"
    static func read() throws -> MeshWitnessConfiguration {
        guard let value = try KeychainHelper.read(account: account) else { return .init() }
        let config = try JSONDecoder().decode(MeshWitnessConfiguration.self, from: Data(value.utf8))
        guard config.isValid else { throw RuruError.invalidRequest }
        return config
    }

    /// Presentation only. Ownership and pairing must distinguish a missing
    /// witness from an inaccessible or damaged credential.
    static func load() -> MeshWitnessConfiguration {
        (try? read()) ?? .init()
    }
    @discardableResult static func save(_ config: MeshWitnessConfiguration) -> Bool {
        if !config.isConfigured { return KeychainHelper.delete(account: account) }
        guard config.isValid, let data = try? JSONEncoder().encode(config),
              let value = String(data: data, encoding: .utf8) else { return false }
        return KeychainHelper.save(value, account: account)
    }

    /// Whether a connection sent by an older Primary is compatible with this
    /// node's own. Its token is never saved, because Ruru tokens can be bound
    /// to one node. A different configured authority must be resolved explicitly.
    static func canInherit(_ configuration: MeshWitnessConfiguration?, existing: MeshWitnessConfiguration) -> Bool {
        guard let configuration else { return true }
        guard configuration.isValid else { return false }
        guard existing.isConfigured else { return true }
        guard existing.isValid,
              let incoming = URLComponents(string: configuration.endpoint),
              let local = URLComponents(string: existing.endpoint) else { return false }
        func endpointPath(_ path: String) -> String {
            var result = path
            while result.hasSuffix("/") { result.removeLast() }
            return result
        }
        return configuration.clusterID == existing.clusterID
            && incoming.scheme?.lowercased() == local.scheme?.lowercased()
            && incoming.host?.lowercased() == local.host?.lowercased()
            && (incoming.port ?? (incoming.scheme?.lowercased() == "https" ? 443 : 80))
                == (local.port ?? (local.scheme?.lowercased() == "https" ? 443 : 80))
            && endpointPath(incoming.path) == endpointPath(local.path)
    }
}

/// Reachability of the witness from this Mac, from its unauthenticated
/// `GET /health`. Display only: never used to decide ownership.
enum MeshWitnessHealth: Equatable, Sendable {
    case checking
    /// Accepting lease requests.
    case ready
    /// Restarted and waiting out a full lease before new grants (503).
    case recovering
    case unreachable

    /// The WebUI's `witness.health` value.
    var webValue: String {
        switch self {
        case .checking: "checking"
        case .ready: "ready"
        case .recovering: "recovering"
        case .unreachable: "unreachable"
        }
    }

    var displayName: String {
        switch self {
        case .checking: "Checking"
        case .ready: "Ready"
        case .recovering: "Recovering"
        case .unreachable: "Unreachable"
        }
    }

    /// Operator guidance only. A health response never grants or extends a lease.
    func operatorDetail(leaseValid: Bool) -> String {
        switch self {
        case .checking:
            return "Checking Ruru from this Mac."
        case .ready:
            return leaseValid ? "Ruru is reachable and this Mac holds a valid local lease."
                : "Ruru is reachable. This Mac does not hold a valid local lease."
        case .recovering:
            return "Ruru is reachable but waiting out earlier leases after a restart. New grants and renewals are paused until recovery finishes."
        case .unreachable:
            let permission = leaseValid
                ? "The current lease lasts only until its local deadline; SwiftBot stops guarded work if it cannot renew."
                : "This Mac has no valid local lease and cannot take ownership."
            return "This Mac cannot reach Ruru. Check the Ruru Mac, its network and Internet Access. " + permission
        }
    }

    /// One Activity entry per observed outage/recovery edge, without network details or credentials.
    func transitionMessage(from previous: Self?) -> String? {
        guard self != previous else { return nil }
        if self == .unreachable { return "Ruru is unreachable from this Mac. Check the Ruru Mac, its network and Internet Access. Existing lease deadlines still apply." }
        if self == .recovering, previous == .unreachable { return "Ruru is reachable again and is waiting for earlier leases to expire." }
        if self == .ready, previous == .unreachable || previous == .recovering { return "Ruru is reachable and accepting lease requests again." }
        return nil
    }
}

/// The outcome of renewing a lease. Ruru answering "no" is different from
/// not hearing from Ruru: only the first means another Mac may now own it.
enum MeshOwnershipRenewal: Equatable, Sendable {
    case renewed
    /// Ruru refused: the lease expired, changed owner, or the token was rejected.
    case lost
    /// No usable answer (network, timeout, 503 during Ruru's restart
    /// quarantine). `stillValid` is whether this Mac's local deadline has
    /// not yet passed, so it may keep the lease and retry.
    case unreachable(stillValid: Bool)
}

/// SwiftBot's application-specific mapping onto Ruru's generic readiness
/// contract. It is strictly diagnostic and is never read by lease or promotion
/// paths.
struct MeshOperationalReadiness: Sendable {
    let state: RuruOperationalState
    let components: [RuruOperationalComponent]

    static func evaluate(automationsLoaded: Bool, hasDiscordToken: Bool,
                         hasSnapshot: Bool, credentialsApproved: Bool,
                         peerState: RuruOperationalState, discordStatus: BotStatus, passive: Bool = false) -> Self {
        // Keep the readiness decision independent of the display-only gateway reason.
        let discordReady = discordStatus == .running || passive
        let gatewayReason: String
        if !hasDiscordToken {
            gatewayReason = "token_missing"
        } else if passive {
            gatewayReason = "standby"
        } else {
            gatewayReason = switch discordStatus {
            case .running: "connected"
            case .connecting: "connecting"
            case .reconnecting: "reconnecting"
            case .stopped: "not_connected"
            }
        }
        let components: [RuruOperationalComponent] = [
            .init(namespace: "swiftbot", id: "configuration", state: automationsLoaded ? .ready : .synchronizing,
                  reasonCode: automationsLoaded ? "loaded" : "loading"),
            .init(namespace: "swiftbot", id: "credentials", state: credentialsApproved ? .ready : .outdated,
                  reasonCode: credentialsApproved ? "approved" : "approval_missing"),
            .init(namespace: "swiftbot", id: "snapshot", state: hasSnapshot ? .ready : .synchronizing,
                  reasonCode: hasSnapshot ? "current" : "initial_sync_pending"),
            .init(namespace: "swiftbot", id: "peer-sync", state: peerState,
                  reasonCode: peerState == .ready ? "current" : peerState == .degraded ? "peer_unreachable" : "status_unknown"),
            .init(namespace: "swiftbot", id: "discord", state: hasDiscordToken ? (discordReady ? .ready : .unknown) : .outdated,
                  reasonCode: gatewayReason)
        ]
        let state: RuruOperationalState
        if components.contains(where: { $0.state == .degraded }) {
            state = .degraded
        } else if components.contains(where: { $0.state == .outdated }) {
            state = .outdated
        } else if components.contains(where: { $0.state == .synchronizing }) {
            state = .synchronizing
        } else if components.contains(where: { $0.state == .unknown }) {
            state = .unknown
        } else {
            state = .ready
        }
        return .init(state: state, components: components)
    }
}

actor MeshWitnessClient {
    enum ParticipantRole: String, Encodable { case active, standby, worker, unknown }
    private struct ParticipantReport: Encodable {
        let version = 1
        let clusterID: String
        let nodeID: String
        let nodeName: String?
        let role: ParticipantRole
        let webUIURL: String?
        let powerSource: String?
        let externalPower: Bool?
        let batteryPercent: Int?
        let batteryTimeRemaining: Int?
        let sessionEnding: Bool?
    }
    private var config = MeshWitnessConfiguration()
    private var nodeID = ""
    private var nodeName: String?
    private var presenceCapability: (supported: Bool, checked: ContinuousClock.Instant)?
    private var operationalStatusCapability: (supported: Bool, checked: ContinuousClock.Instant)?
    private var operationalStatusClient: RuruLeaseClient?
    private var configurationGeneration = UUID()
    private let session: URLSession

    init(session: URLSession? = nil) {
        let settings = URLSessionConfiguration.ephemeral
        settings.waitsForConnectivity = false
        settings.timeoutIntervalForRequest = 5
        settings.timeoutIntervalForResource = 5
        self.session = session ?? URLSession(
            configuration: settings,
            delegate: NoRedirectURLSessionDelegate.shared,
            delegateQueue: nil
        )
    }

    func configure(_ configuration: MeshWitnessConfiguration, nodeID: String, nodeName: String = "") {
        let name = nodeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedName = !name.isEmpty && name.utf8.count <= 256 && name.rangeOfCharacter(from: .controlCharacters) == nil ? name : nil
        // A name change is cosmetic and must preserve the existing permission.
        guard config != configuration || self.nodeID != nodeID || self.nodeName != normalizedName else { return }
        config = configuration
        self.nodeID = nodeID
        self.nodeName = normalizedName
        configurationGeneration = UUID()
        discoveryID = UUID()
        evidence = nil
        presenceCapability = nil
        operationalStatusCapability = nil
        operationalStatusClient = configuration.toRuruConfiguration(nodeID: nodeID, nodeName: normalizedName ?? "")
            .map { RuruLeaseClient(configuration: $0, session: session) }
    }

    // Read the additive field alongside the pinned client's description.
    // No dashboard poll makes a new authority request or grants permission.
    struct StandbySample: Decodable, Sendable {
        let automaticFailover: Bool
        let readyCount: Int
        let validForSeconds: Double
    }
    private struct EvidenceEnvelope: Decodable { let standbyEvidence: StandbySample? }
    private var evidence: (sample: StandbySample, deadline: ContinuousClock.Instant)?
    private var discoveryID = UUID()

    func standbySnapshot(now: ContinuousClock.Instant = .now) -> (StandbySample, Double)? {
        guard let evidence, now < evidence.deadline else { return nil }
        let remaining = (evidence.deadline - now).components
        return (evidence.sample, Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18)
    }

    func describeService() async throws -> RuruServiceDescription {
        let id = UUID()
        discoveryID = id
        let start = ContinuousClock.now
        do {
            guard config.isValid, !nodeID.isEmpty,
                  let url = URL(string: config.endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/service")
            else { throw URLError(.badURL) }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5)
            request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
            try Task.checkCancellation()
            let (data, response) = try await session.data(for: request)
            guard id == discoveryID, !Task.isCancelled else { throw CancellationError() }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200, data.count <= 4096 else { throw RuruError.server(status: status, code: "discovery_failed") }
            let info = try JSONDecoder().decode(RuruServiceDescription.self, from: data)
            guard info.version == 1, info.authority == "Ruru", info.clusterID == config.clusterID else {
                throw RuruError.server(status: 200, code: "wrong_service")
            }
            evidence = nil
            if info.supports("standbyEvidence"),
               let sample = try? JSONDecoder().decode(EvidenceEnvelope.self, from: data).standbyEvidence,
               sample.readyCount >= 0, (0...30).contains(sample.validForSeconds) {
                evidence = (sample, start + .seconds(sample.validForSeconds))
            }
            return info
        } catch {
            if id == discoveryID { evidence = nil }
            throw error
        }
    }

    /// Reports this Mac even while it is standby. This neither requests nor
    /// extends ownership. Feature detection keeps earlier Ruru versions usable.
    @discardableResult
    func reportPresence(role: ParticipantRole, webUIURL: String? = nil, power: PowerSnapshot? = nil,
                        sessionEnding: Bool? = nil) async -> Bool {
        guard config.isValid, !nodeID.isEmpty, !Task.isCancelled else { return false }
        let generation = configurationGeneration
        let configuration = config
        let endpoint = configuration.endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let needsDiscovery = presenceCapability.map { ContinuousClock.now - $0.checked >= .seconds(60) } ?? true
        if needsDiscovery {
            guard let url = URL(string: endpoint + "/v1/service") else { return false }
            var discovery = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5)
            discovery.setValue("Bearer \(configuration.token)", forHTTPHeaderField: "Authorization")
            guard let (data, response) = try? await session.data(for: discovery),
                  generation == configurationGeneration, !Task.isCancelled,
                  (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 4096,
                  let service = try? JSONDecoder().decode(ServiceDescription.self, from: data),
                  service.version == 1, service.authority == "Ruru", service.clusterID == configuration.clusterID else { return false }
            presenceCapability = (service.capabilities["participantPresence"]?.version == 1 &&
                                  service.capabilities["participantPresence"]?.enabled == true, .now)
        }
        guard presenceCapability?.supported == true, generation == configurationGeneration else { return false }
        do {
            try await submitPresence(role: role, webUIURL: webUIURL, power: power,
                                     sessionEnding: sessionEnding, expected: configuration)
            return true
        } catch { return false }
    }

    /// Periodic monitoring has already verified capabilities for this connection.
    func submitPresence(role: ParticipantRole, webUIURL: String?, power: PowerSnapshot?,
                        sessionEnding: Bool? = nil, expected configuration: MeshWitnessConfiguration) async throws {
        let generation = configurationGeneration
        let endpoint = configuration.endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard config == configuration, config.isValid, !nodeID.isEmpty, !Task.isCancelled,
              let url = URL(string: endpoint + "/v1/participants/report") else { throw CancellationError() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("Bearer \(configuration.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let report = ParticipantReport(
            clusterID: configuration.clusterID, nodeID: nodeID, nodeName: nodeName,
            role: role, webUIURL: Self.reportedWebUIURL(webUIURL),
            powerSource: power?.source.rawValue,
            externalPower: power?.externalPower,
            batteryPercent: power?.batteryPercent,
            batteryTimeRemaining: power?.timeRemainingSeconds,
            sessionEnding: sessionEnding
        )
        request.httpBody = try JSONEncoder().encode(report)
        let (data, response) = try await session.data(for: request)
        guard generation == configurationGeneration, !Task.isCancelled else { throw CancellationError() }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, data.count <= 4096,
              let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              reply["version"] as? Int == 1, reply["accepted"] as? Bool == true else {
            throw RuruError.server(status: status, code: "presence_rejected")
        }
    }

    /// Reports SwiftBot's local readiness through RuruClient's typed API.
    /// Feature detection leaves earlier Ruru versions compatible.
    @discardableResult
    func reportOperationalStatus(_ readiness: MeshOperationalReadiness) async -> Bool {
        guard config.isValid, !nodeID.isEmpty, !Task.isCancelled, let client = operationalStatusClient else { return false }
        let generation = configurationGeneration
        let needsDiscovery = operationalStatusCapability.map { ContinuousClock.now - $0.checked >= .seconds(60) } ?? true
        if needsDiscovery {
            guard let description = try? await client.describe(), generation == configurationGeneration, !Task.isCancelled else { return false }
            operationalStatusCapability = (description.supports("operationalStatus"), .now)
        }
        guard operationalStatusCapability?.supported == true, generation == configurationGeneration, !Task.isCancelled else { return false }
        do {
            try await client.reportOperationalStatus(state: readiness.state, components: readiness.components)
            return generation == configurationGeneration && !Task.isCancelled
        } catch {
            return false
        }
    }

    /// Only advertise this Mac's credential-free HTTPS website origin.
    nonisolated static func reportedWebUIURL(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 256,
              value.utf8.allSatisfy({ $0 > 32 && $0 < 127 && $0 != 92 }),
              let components = URLComponents(string: value), components.scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil, components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/",
              components.port.map({ (1...65535).contains($0) }) != false, components.url != nil,
              host.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                  (48...57).contains($0) || [45, 46, 58, 91, 93].contains($0) }) else { return nil }
        var origin = URLComponents()
        origin.scheme = "https"; origin.host = host.lowercased()
        origin.port = components.port == 443 ? nil : components.port
        return origin.string
    }

    /// Verify the imported service token without competing with the Primary
    /// for its lease. Public `/health` alone cannot verify service access.
    func verifyServiceConnection() async -> Bool {
        guard config.isValid,
              let url = URL(string: config.endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/service") else { return false }
        let expectedClusterID = config.clusterID
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.count <= 4096,
              let service = try? JSONDecoder().decode(ServiceDescription.self, from: data),
              service.version == 1, service.authority == "Ruru",
              service.clusterID == expectedClusterID,
              service.capabilities["lease"]?.version == 1,
              service.capabilities["lease"]?.enabled == true else { return false }
        return await health() == .ready
    }

    private struct ServiceDescription: Decodable {
        let version: Int
        let authority: String
        let clusterID: String
        let capabilities: [String: Capability]

        struct Capability: Decodable {
            let version: Int
            let enabled: Bool
        }
    }

    /// Reads Ruru's Preferred Primary with this service's bearer token. Returns
    /// nil when no valid witness is configured. Read-only on Ruru's side, and
    /// never a grant of permission here.
    func primaryPolicy() async -> MeshPrimaryPolicyFetch? {
        await primaryPolicyResult().value
    }

    func primaryPolicyResult() async -> (value: MeshPrimaryPolicyFetch?, outcome: String) {
        guard config.isValid,
              let url = URL(string: config.endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/service/policy"),
              let body = try? JSONEncoder().encode(["clusterID": config.clusterID]) else { return (nil, "unconfigured") }
        let clusterID = config.clusterID
        let generation = configurationGeneration
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        guard let (data, response) = try? await session.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return (.unavailable, "transport error") }
        guard generation == configurationGeneration, !Task.isCancelled else { return (nil, "cancelled") }
        if status == 404 { return (.unsupported, "unsupported") }
        guard status == 200 else { return (.unavailable, "HTTP \(status)") }
        guard data.count <= 4096, let policy = MeshPrimaryPolicy.decode(data, expectedClusterID: clusterID) else {
            return (.unavailable, "invalid reply")
        }
        return (.policy(policy), "accepted")
    }

    /// Probes public health separately from authenticated service access.
    func health() async -> MeshWitnessHealth? {
        await healthResult().value
    }

    func healthResult() async -> (value: MeshWitnessHealth?, outcome: String) {
        guard config.isValid,
              let url = URL(string: config.endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/health") else {
            return (nil, "unconfigured")
        }
        let generation = configurationGeneration
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        guard let (data, response) = try? await session.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return (.unreachable, "transport error") }
        guard generation == configurationGeneration, !Task.isCancelled else { return (nil, "cancelled") }
        let ready = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["ready"] as? Bool
        if status == 200, ready == true { return (.ready, "ready") }
        if status == 503, ready == false { return (.recovering, "recovering") }
        return (.unreachable, status == 200 ? "invalid reply" : "HTTP \(status)")
    }

}

/// "7kq4 m2xp" → "7KQ4-M2XP"; nil if the text isn’t a short code.
enum RuruPairingCode {
    static func normalized(_ text: String) -> String? { RuruPairing.normalizedCode(text) }
}

extension RuruPairing.Failure: @retroactive LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidCode: "Ruru didn’t accept this code. It may be mistyped, already used, or expired; create a new one in Ruru."
        case .rejected: "The request was rejected in Ruru."
        case .expired: "Nobody approved the request in time. Create a new code in Ruru and try again."
        case .throttled: "Ruru received too many wrong codes. Wait a minute, then try again."
        case .server: "Ruru returned an unexpected error."
        case .transport(let detail): "Ruru couldn’t be reached: \(detail)"
        }
    }
}
