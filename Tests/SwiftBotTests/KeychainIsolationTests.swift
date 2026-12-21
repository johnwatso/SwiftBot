import XCTest
@testable import SwiftBot

/// Tests run inside SwiftBot.app and share the developer's login Keychain. These
/// guard the in-memory store that keeps them off it: on 2026-09-15 a test run
/// saved blank settings and deleted the bot's real secrets.
final class KeychainIsolationTests: XCTestCase {
    func testHelperUsesInMemoryStoreUnderXCTest() {
        XCTAssertTrue(KeychainHelper.isRunningUnderXCTest)
        let before = KeychainHelper.realKeychainAccessCount.load(ordering: .relaxed)
        let account = "keychain-isolation-\(UUID().uuidString)"

        XCTAssertTrue(KeychainHelper.save("secret", account: account))
        XCTAssertEqual(KeychainHelper.load(account: account), "secret")
        XCTAssertTrue(KeychainHelper.update(Data("rotated".utf8), account: account))
        XCTAssertEqual(KeychainHelper.load(account: account), "rotated")
        XCTAssertTrue(KeychainHelper.delete(account: account))
        XCTAssertNil(KeychainHelper.load(account: account))

        XCTAssertEqual(KeychainHelper.realKeychainAccessCount.load(ordering: .relaxed), before)
    }

    /// The exact path that wiped the secrets: saving settings whose secrets are
    /// blank because they were never loaded.
    func testSavingBlankSettingsNeverReachesTheRealKeychain() async throws {
        let before = KeychainHelper.realKeychainAccessCount.load(ordering: .relaxed)
        let store = ConfigStore(filename: "keychain-isolation-\(UUID().uuidString).json")
        try await store.save(BotSettings())
        XCTAssertEqual(KeychainHelper.realKeychainAccessCount.load(ordering: .relaxed), before)
    }
}

extension KeychainIsolationTests {
    func testInterruptedMigrationRetainsFileAndRetriesAllSecrets() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(SwiftBotStorage.settingsFileName)
        let store = ConfigStore(folderURL: folder)
        var settings = BotSettings()
        settings.swiftMiner.apiKey = "synthetic-api"
        settings.swiftMiner.webhookSecret = "synthetic-secret"
        let original = try JSONEncoder().encode(settings)
        try original.write(to: file)
        let account = "swiftminer-webhook-secret"
        let accounts = [account, "swiftminer-api-key"]
        let before = accounts.map { KeychainHelper.load(account: $0) }
        defer {
            for (name, value) in zip(accounts, before) {
                if let value { KeychainHelper.save(value, account: name) } else { KeychainHelper.delete(account: name) }
            }
        }
        try KeychainHelper.remove(account: account)
        for failure in [KeychainHelper.Operation.read, .write] {
            do {
                _ = try await KeychainHelper.$simulatedFailure.withValue({ op, name in
                    op == failure && name == account ? errSecInteractionNotAllowed : nil
                }) { try await store.load() }
                XCTFail("Migration should fail closed")
            } catch let error as KeychainHelper.Failure {
                XCTAssertEqual(error.status, errSecInteractionNotAllowed)
            }
            XCTAssertEqual(try Data(contentsOf: file), original)
        }
        let recovered = try await store.load()
        XCTAssertEqual(recovered.swiftMiner.webhookSecret, settings.swiftMiner.webhookSecret)
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("synthetic-"))
        XCTAssertEqual(try KeychainHelper.read(account: account), settings.swiftMiner.webhookSecret)
    }

    func testFailedMeshWriteAndDeleteAreRetried() async throws {
        let account = "cluster-shared-secret"
        let before = try KeychainHelper.read(account: account)
        defer {
            if let before { KeychainHelper.save(before, account: account) } else { KeychainHelper.delete(account: account) }
        }
        let name = UUID().uuidString
        let store = SwiftMeshConfigStore(filename: name)
        defer { try? FileManager.default.removeItem(at: SwiftBotStorage.folderURL().appendingPathComponent(name)) }
        for failure in [KeychainHelper.Operation.write, .delete] {
            var mesh = BotSettings().swiftMeshSettings
            mesh.sharedSecret = failure == .write ? "fixture" : ""
            let snapshot = mesh
            do {
                try await KeychainHelper.$simulatedFailure.withValue({ op, key in
                    op == failure && key == account ? errSecAuthFailed : nil
                }) { try await store.save(snapshot) }
                XCTFail("Expected write failure")
            } catch let error as KeychainHelper.Failure {
                XCTAssertEqual(error.status, errSecAuthFailed)
            }
            try await store.save(snapshot)
            XCTAssertEqual(try KeychainHelper.read(account: account), failure == .write ? "fixture" : nil)
        }
    }

    func testFailedReadBlocksDefaultOverwriteUntilRecovery() async throws {
        let name = UUID().uuidString
        let url = SwiftBotStorage.folderURL().appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ConfigStore(filename: name)
        let original = Data("{".utf8)
        try original.write(to: url)
        do { _ = try await store.load(); XCTFail("Expected decoding failure") } catch is DecodingError {}
        do { try await store.save(BotSettings()); XCTFail("Unexpected overwrite") } catch is CocoaError {}
        XCTAssertEqual(try Data(contentsOf: url), original)
        var restored = BotSettings()
        restored.prefix = "!"
        try JSONEncoder().encode(restored).write(to: url)
        let loaded = try await store.load()
        XCTAssertEqual(loaded.prefix, "!")
    }
}

extension KeychainIsolationTests {
    func testRestartBetweenSettingsScrubAndMeshSeedPreservesSecret() async throws {
        let account = "cluster-shared-secret"
        let before = try KeychainHelper.read(account: account)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            if let before { KeychainHelper.save(before, account: account) } else { KeychainHelper.delete(account: account) }
            try? FileManager.default.removeItem(at: folder)
        }
        try KeychainHelper.remove(account: account)
        var original = BotSettings()
        original.clusterSharedSecret = "legacy-mesh-fixture"
        original.clusterMode = .standby
        let url = folder.appendingPathComponent(SwiftBotStorage.settingsFileName)
        try JSONEncoder().encode(original).write(to: url)
        _ = try await ConfigStore(folderURL: folder).load()
        XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains(original.clusterSharedSecret))
        let recovered = try await ConfigStore(folderURL: folder).load()
        let mesh = SwiftMeshConfigStore(folderURL: folder)
        try await mesh.save(recovered.swiftMeshSettings)
        let restarted = try await SwiftMeshConfigStore(folderURL: folder).load()
        XCTAssertEqual(restarted?.mode, .standby)
        XCTAssertEqual(restarted?.sharedSecret, original.clusterSharedSecret)
    }

    func testEnrollmentReadbackFailureCannotRestoreRevokedGrantFromCache() async throws {
        let account = UUID().uuidString
        defer { KeychainHelper.delete(account: account) }
        let store = MeshCredentialEnrollmentStore(account: account)
        let enrollment = try await store.issueGrant(nodeName: "Fixture")
        do {
            try await KeychainHelper.$simulatedFailure.withValue({ op, key in
                op == .read && key == account ? errSecInteractionNotAllowed : nil
            }) { try await store.revoke(nodeID: enrollment.nodeID) }
            XCTFail("Expected readback failure")
        } catch let error as KeychainHelper.Failure {
            XCTAssertEqual(error.status, errSecInteractionNotAllowed)
        }
        let recovered = await store.authorizedPublicKey(nodeID: enrollment.nodeID)
        XCTAssertNil(recovered)
    }

    func testReplacementWriteFailureNeverErasesExistingDiscordToken() async throws {
        let old = KeychainHelper.loadToken()
        defer { if let old { KeychainHelper.saveToken(old) } else { KeychainHelper.deleteToken() } }
        let store = ConfigStore(filename: UUID().uuidString)
        try await store.persistDiscordToken("initial")
        do {
            try await KeychainHelper.$simulatedFailure.withValue({ op, _ in
                op == .write ? errSecAuthFailed : nil
            }) { try await store.persistDiscordToken("replacement") }
            XCTFail("Expected rejected replacement")
        } catch let error as KeychainHelper.Failure {
            XCTAssertEqual(error.status, errSecAuthFailed)
        }
        XCTAssertEqual(KeychainHelper.loadToken(), "initial")
        try await store.persistDiscordToken("replacement")
        XCTAssertEqual(KeychainHelper.loadToken(), "replacement")
    }
}

extension KeychainIsolationTests {
    func testMissingSettingsRetainsCredentialsWithoutStartingBotWithDefaults() async throws {
        let old = KeychainHelper.loadToken()
        let filename = UUID().uuidString
        defer {
            if let old { KeychainHelper.saveToken(old) } else { KeychainHelper.deleteToken() }
            try? FileManager.default.removeItem(at: SwiftBotStorage.folderURL().appendingPathComponent(filename))
        }
        try KeychainHelper.storeVerified("recovery-fixture", account: KeychainHelper.account)
        let store = ConfigStore(filename: filename)
        let recovered = try await store.load()
        XCTAssertFalse(recovered.autoStart)
        XCTAssertEqual(recovered.token, "recovery-fixture")
        try await store.save(recovered)
        XCTAssertEqual(KeychainHelper.loadToken(), "recovery-fixture")
    }
}

extension KeychainIsolationTests {
    func testAmbiguousStandaloneSeedCannotDiscardAStandbyRole() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var legacy = BotSettings().swiftMeshSettings
        legacy.sharedSecret = "retained-fixture"
        let store = SwiftMeshConfigStore(folderURL: folder)
        do {
            _ = try await store.loadOrSeed(from: legacy)
            XCTFail("A placeholder cannot establish ownership")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileReadNoSuchFile)
        }
        do {
            try await store.save(legacy)
            XCTFail("Refused seed must block subsequent default writes")
        } catch is CocoaError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(SwiftBotStorage.swiftMeshConfigFileName).path))
    }

    func testMalformedWitnessCannotBecomeAnUnconfiguredAuthority() throws {
        let name = "swiftbot.mesh.witness"
        let old = try KeychainHelper.read(account: name)
        defer { if let old { KeychainHelper.save(old, account: name) } else { KeychainHelper.delete(account: name) } }
        try KeychainHelper.storeVerified("{", account: name)
        XCTAssertThrowsError(try MeshWitnessSettingsStore.read())
        try KeychainHelper.remove(account: name)
        XCTAssertFalse(try MeshWitnessSettingsStore.read().isConfigured)
    }
}

extension KeychainIsolationTests {
    func testSetupFileFailureRestoresPreviousCredentialsAndAllowsRetry() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ConfigStore(folderURL: folder)
        let password = "admin-web-local-auth-password"
        let accounts = [KeychainHelper.account, password]
        let before = try accounts.map { try KeychainHelper.read(account: $0) }
        defer {
            for (name, value) in zip(accounts, before) {
                if let value { KeychainHelper.save(value, account: name) } else { KeychainHelper.delete(account: name) }
            }
            try? FileManager.default.removeItem(at: folder)
        }

        var previous = BotSettings()
        previous.token = "prior.token"
        try KeychainHelper.storeVerified(previous.token, account: KeychainHelper.account)
        try KeychainHelper.remove(account: password)
        var draft = previous
        draft.token = "draft.token"
        draft.adminWebUI.localAuthPassword = "draft-password"
        do {
            try await store.saveSetup(draft, replacing: previous)
            XCTFail("Saving to a missing folder should fail")
        } catch is CocoaError {}
        XCTAssertEqual(try KeychainHelper.read(account: KeychainHelper.account), previous.token)
        XCTAssertNil(try KeychainHelper.read(account: password))

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await store.saveSetup(draft, replacing: previous)
        let file = folder.appendingPathComponent(SwiftBotStorage.settingsFileName)
        let json = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(json.contains(draft.token))
        XCTAssertFalse(json.contains(draft.adminWebUI.localAuthPassword))
        let loaded = try await ConfigStore(folderURL: folder).load()
        XCTAssertEqual(loaded.token, draft.token)
        XCTAssertEqual(loaded.adminWebUI.localAuthPassword, draft.adminWebUI.localAuthPassword)
    }
}
