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
