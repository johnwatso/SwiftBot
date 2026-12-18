import RuruClient
import XCTest
@testable import SwiftBot

/// Ruru witness settings and storage. Witness settings go through
/// `KeychainHelper`, which is in-memory under XCTest.
@MainActor
final class RuruWitnessSettingsTests: XCTestCase {

    private let fixtureConfiguration = MeshWitnessConfiguration(
        endpoint: "https://ruru.example.com",
        clusterID: "swiftbot-example",
        token: "EXAMPLE-ONLY-0123456789abcdefghijklmnopqrstuv"
    )

    override func setUp() {
        super.setUp()
        XCTAssertTrue(KeychainHelper.isRunningUnderXCTest)
        MeshWitnessSettingsStore.save(.init())
    }

    override func tearDown() {
        MeshWitnessSettingsStore.save(.init())
        super.tearDown()
    }

    func testConfigurationSavesThroughWitnessStoreWithoutRealKeychain() throws {
        let before = KeychainHelper.realKeychainAccessCount.load(ordering: .relaxed)
        XCTAssertTrue(MeshWitnessSettingsStore.save(fixtureConfiguration))
        XCTAssertEqual(MeshWitnessSettingsStore.load(), fixtureConfiguration)
        XCTAssertEqual(KeychainHelper.realKeychainAccessCount.load(ordering: .relaxed), before)
    }

    func testLoopbackHTTPRemainsAllowedForDevelopment() {
        XCTAssertTrue(MeshWitnessConfiguration.isValidEndpoint("http://127.0.0.1:38990"))
        XCTAssertFalse(MeshWitnessConfiguration.isValidEndpoint("http://ruru.example.com"))
        XCTAssertFalse(MeshWitnessConfiguration.isValidEndpoint("https://user:pass@ruru.example.com"))
    }

    func testInvalidSettingsNeverReplaceExistingOnes() {
        let existing = MeshWitnessConfiguration(endpoint: "https://old.example.com", clusterID: "old", token: String(repeating: "o", count: 40))
        XCTAssertTrue(MeshWitnessSettingsStore.save(existing))
        XCTAssertEqual(MeshWitnessSettingsStore.load(), existing)
        // An invalid configuration is also refused by the store itself.
        XCTAssertFalse(MeshWitnessSettingsStore.save(.init(endpoint: "http://r.example.com", clusterID: "c", token: "short")))
        XCTAssertEqual(MeshWitnessSettingsStore.load(), existing)
    }

    func testPeerConnectionCompatibilityWithNoLocalConnection() {
        let none = MeshWitnessConfiguration()
        XCTAssertTrue(MeshWitnessSettingsStore.canInherit(fixtureConfiguration, existing: none))
        XCTAssertFalse(MeshWitnessSettingsStore.canInherit(.init(endpoint: "http://not-ruru.example", clusterID: "bad", token: "short"), existing: none))
        XCTAssertTrue(MeshWitnessSettingsStore.canInherit(nil, existing: none), "Current Primaries omit this optional field")
    }

    func testPeerConnectionMustMatchThisNodesAuthority() {
        let local = MeshWitnessConfiguration(endpoint: "https://RURU.example.com:443/", clusterID: fixtureConfiguration.clusterID,
                                             token: String(repeating: "l", count: 40))
        XCTAssertTrue(MeshWitnessSettingsStore.canInherit(fixtureConfiguration, existing: local))
        var other = fixtureConfiguration
        other.endpoint = "https://ruru.example.com:8443"
        XCTAssertFalse(MeshWitnessSettingsStore.canInherit(other, existing: local))
        other = fixtureConfiguration
        other.clusterID = "another-service"
        XCTAssertFalse(MeshWitnessSettingsStore.canInherit(other, existing: local))
    }


    func testWitnessConfigurationJSONShapeIsStable() throws {
        let json = #"{"endpoint":"https://w.example.com","clusterID":"c","token":"\#(String(repeating: "t", count: 32))"}"#
        let config = try JSONDecoder().decode(MeshWitnessConfiguration.self, from: Data(json.utf8))
        XCTAssertTrue(config.isValid)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), ["endpoint", "clusterID", "token"])
    }
}

/// The SwiftMesh map's Ruru chip uses `GET /health`; it never affects ownership.
final class MeshWitnessHealthTests: XCTestCase {
    private func report(health: MeshWitnessHealth, validLease: Bool, mode: ClusterMode = .leader) -> OverviewHealthReport {
        var settings = BotSettings()
        settings.clusterMode = mode
        return OverviewHealthReport(.init(
            status: .running, settings: settings, events: [], commandLog: [], enabledAutomationCount: 1,
            clusterNodes: [], clusterSnapshot: ClusterSnapshot(), diagnostics: ConnectionDiagnostics(),
            lastGatewayEventName: "READY", intentsAccepted: true, lastVoiceStateAt: nil,
            lastClusterStatusSuccessAt: nil, patchyLastCycleAt: nil, patchyIsCycleRunning: false,
            memoryText: "--", witnessHealth: health, witnessLeaseValid: validLease
        ))
    }

    func testWebOverviewDistinguishesOutageLeaseExpiryAndRestartRecovery() {
        let holding = report(health: .unreachable, validLease: true)
        XCTAssertEqual(holding.overall, .warning)
        XCTAssertTrue(holding.attention.contains { $0.id == "ruru-reachability" && $0.detail.contains("local deadline") })
        let expired = report(health: .unreachable, validLease: false, mode: .standby)
        XCTAssertEqual(expired.overall, .critical)
        XCTAssertTrue(expired.attention.contains { $0.id == "ruru-reachability" && $0.detail.contains("cannot take ownership") })
        XCTAssertEqual(report(health: .recovering, validLease: false).overall, .warning)
        XCTAssertFalse(report(health: .ready, validLease: false).attention.contains { $0.id == "ruru-reachability" })
        XCTAssertFalse(report(health: .unreachable, validLease: false, mode: .standalone).attention.contains { $0.id == "ruru-reachability" })
    }

    func testOutageAndRecoveryActivityIsRecordedOncePerTransition() {
        XCTAssertNotNil(MeshWitnessHealth.unreachable.transitionMessage(from: .ready))
        XCTAssertNotNil(MeshWitnessHealth.unreachable.transitionMessage(from: .checking))
        XCTAssertNil(MeshWitnessHealth.unreachable.transitionMessage(from: .unreachable))
        XCTAssertNotNil(MeshWitnessHealth.recovering.transitionMessage(from: .unreachable))
        XCTAssertNotNil(MeshWitnessHealth.ready.transitionMessage(from: .recovering))
        XCTAssertNotNil(MeshWitnessHealth.ready.transitionMessage(from: .unreachable))
        XCTAssertNil(MeshWitnessHealth.ready.transitionMessage(from: .checking))
        XCTAssertNil(MeshWitnessHealth.ready.transitionMessage(from: .ready))
    }

    private func client(status: Int, body: String?) async -> MeshWitnessClient {
        HealthStubURLProtocol.response = body.map { (status, Data($0.utf8)) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HealthStubURLProtocol.self]
        let client = MeshWitnessClient(session: URLSession(configuration: configuration))
        await client.configure(.init(endpoint: "https://ruru.example.com/", clusterID: "c", token: String(repeating: "t", count: 32)), nodeID: "node")
        return client
    }

    override func tearDown() {
        HealthStubURLProtocol.response = nil
        HealthStubURLProtocol.lastRequest = nil
        super.tearDown()
    }

    func testReadyRecoveringAndUnreachable() async {
        let ready = await client(status: 200, body: #"{"ready":true}"#).health()
        XCTAssertEqual(ready, .ready)
        XCTAssertEqual(HealthStubURLProtocol.lastRequest?.url?.absoluteString, "https://ruru.example.com/health")
        XCTAssertEqual(HealthStubURLProtocol.lastRequest?.httpMethod, "GET")
        XCTAssertNil(HealthStubURLProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization"))

        let recovering = await client(status: 503, body: #"{"ready":false}"#).health()
        XCTAssertEqual(recovering, .recovering)
        let failed = await client(status: 503, body: #"{"error":"authority_unavailable"}"#).health()
        XCTAssertEqual(failed, .unreachable)
        let wrongPage = await client(status: 200, body: "<html>").health()
        XCTAssertEqual(wrongPage, .unreachable)
        let offline = await client(status: 0, body: nil).health()
        XCTAssertEqual(offline, .unreachable)
    }

    func testUnconfiguredWitnessHasNoHealth() async {
        let health = await MeshWitnessClient().health()
        XCTAssertNil(health)
    }
}


final class RuruBackupConnectionTests: XCTestCase {
    override func tearDown() {
        BackupRuruURLProtocol.serviceStatus = 200
        BackupRuruURLProtocol.clusterID = "service"
        BackupRuruURLProtocol.leaseEnabled = true
        BackupRuruURLProtocol.healthStatus = 200
        BackupRuruURLProtocol.requests = []
        super.tearDown()
    }

    private func client() async -> MeshWitnessClient {
        BackupRuruURLProtocol.requests = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BackupRuruURLProtocol.self]
        let client = MeshWitnessClient(session: URLSession(configuration: configuration))
        await client.configure(.init(endpoint: "https://ruru.example.com", clusterID: "service", token: String(repeating: "t", count: 32)), nodeID: "backup")
        return client
    }

    @MainActor
    func testPrimaryBrokersNodeBoundReplyOnlyForItsSessionAndCurrentLease() async throws {
        BackupRuruURLProtocol.requests = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BackupRuruURLProtocol.self]
        let transport = URLSession(configuration: configuration)
        defer { transport.invalidateAndCancel() }
        let model = AppModel()
        model.settings.clusterMode = .standby
        model.settings.requiredRuruService = "service"
        model.lastPublishedRole = .leader
        model.meshLocalNodeID = "owner"
        let witness = MeshWitnessConfiguration(initialSource: true, endpoint: "https://ruru.example.test",
                                               clusterID: "service", token: String(repeating: "P", count: 43))
        model.recordingWitnessConfiguration = witness
        let config = try XCTUnwrap(witness.toRuruConfiguration(nodeID: "owner", nodeName: "Primary"))
        let client = RuruLeaseClient(configuration: config, session: transport)
        model.ruruLeaseClient = client
        let grant = try await client.acquire()
        let installed = await model.installRuruLease(grant, generation: model.ruruConnectionGeneration, deadline: grant.deadline)
        XCTAssertTrue(installed)
        let local = MeshCredentialEnrollment(nodeID: UUID().uuidString, token: Data(repeating: 4, count: 32).base64EncodedString())
        let join = try BackupJoin(enrollment: local, name: "Test")
        let start = BackupPairingCommand(operation: "start", request: join.text, check: BackupJoin.fingerprint(join.text), code: "7KQ4-M2XP")
        let status = BackupPairingCommand(operation: "status")
        XCTAssertEqual(model.pairBackup(start, sessionID: "one", transport: transport).state, "waiting")
        XCTAssertEqual(model.pairBackup(start, sessionID: "one", transport: transport).state, "failed")
        await model.backupPairing?.task?.value
        XCTAssertNil(model.pairBackup(status, sessionID: "two").reply)
        let result = model.pairBackup(status, sessionID: "one")
        XCTAssertEqual(result.state, "approved")
        let encoded = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        XCTAssertFalse(encoded.contains(witness.token))
        XCTAssertFalse(encoded.contains(String(repeating: "Z", count: 43)))
        let saved = try join.open(XCTUnwrap(result.reply), check: XCTUnwrap(result.check), enrollment: local)
        XCTAssertEqual(saved.token, String(repeating: "Z", count: 43))
        XCTAssertEqual(saved.initialSource, false)
        XCTAssertEqual(model.currentRuruLease, grant)
        XCTAssertEqual(BackupRuruURLProtocol.requests.map { $0.url!.path }, ["/v1/lease/acquire", "/v1/service/relay", "/v1/pair", "/v1/pair/status"])
        XCTAssertTrue(BackupRuruURLProtocol.requests.suffix(2).allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
        model.ruruConnectionGeneration = UUID()
        XCTAssertNil(model.pairBackup(status, sessionID: "one").reply)
        XCTAssertNil(model.backupPairing)
    }

    func testVerifiesServiceTokenWithoutAcquiringOrReleasingOwnership() async {
        let client = await client()
        let verified = await client.verifyServiceConnection()
        XCTAssertTrue(verified)
        XCTAssertEqual(BackupRuruURLProtocol.requests.map { $0.url!.path }, ["/v1/service", "/health"])
        XCTAssertTrue(BackupRuruURLProtocol.requests.allSatisfy { $0.httpMethod == "GET" })
        XCTAssertEqual(BackupRuruURLProtocol.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer " + String(repeating: "t", count: 32))
        XCTAssertNil(BackupRuruURLProtocol.requests.last?.value(forHTTPHeaderField: "Authorization"))
    }

    func testPublicHealthCannotMakeWrongTokenOrServiceReady() async {
        for status in [401, 403, 503] {
            BackupRuruURLProtocol.serviceStatus = status
            let verified = await client().verifyServiceConnection()
            XCTAssertFalse(verified)
            XCTAssertEqual(BackupRuruURLProtocol.requests.count, 1)
        }
        BackupRuruURLProtocol.serviceStatus = 200
        BackupRuruURLProtocol.clusterID = "another-service"
        let wrongService = await client().verifyServiceConnection()
        XCTAssertFalse(wrongService)
    }

    func testRecoveringOrUnsupportedAuthorityCannotMarkBackupReady() async {
        BackupRuruURLProtocol.healthStatus = 503
        let recovering = await client().verifyServiceConnection()
        XCTAssertFalse(recovering)
        BackupRuruURLProtocol.healthStatus = 200
        BackupRuruURLProtocol.leaseEnabled = false
        let unsupported = await client().verifyServiceConnection()
        XCTAssertFalse(unsupported)
    }
}

private final class BackupRuruURLProtocol: URLProtocol {
    nonisolated(unsafe) static var serviceStatus = 200
    nonisolated(unsafe) static var clusterID = "service"
    nonisolated(unsafe) static var leaseEnabled = true
    nonisolated(unsafe) static var healthStatus = 200
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        let isService = request.url!.path == "/v1/service"
        let status = isService ? Self.serviceStatus : Self.healthStatus
        var body: [String: Any] = isService
            ? ["version": 1, "authority": "Ruru", "clusterID": Self.clusterID,
               "capabilities": ["lease": ["version": 1, "enabled": Self.leaseEnabled]]]
            : ["ready": status == 200]
        switch request.url?.path {
        case "/v1/lease/acquire":
            body = ["ownerNodeID": "owner", "term": 4, "leaseSessions": true, "expiresInSeconds": 30]
        case "/v1/service/relay":
            body = ["owner": "owner", "term": 4, "keys": [:], "receipts": [:]]
        case "/v1/pair":
            body = ["pairingID": "fixture", "transferKeyAccepted": true]
        case "/v1/pair/status":
            body = ["status": "approved", "clusterID": Self.clusterID, "token": String(repeating: "Z", count: 43)]
        default: break
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class HealthStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var response: (Int, Data)?
    nonisolated(unsafe) static var lastRequest: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastRequest = request
        guard let (status, body) = Self.response, let url = request.url,
              let reply = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
