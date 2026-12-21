import XCTest
@testable import SwiftBot

final class MeshSnapshotTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testSharedConfigurationPreservesLocalTunnelAndCompanions() async throws {
        let origin = ConfigStore(folderURL: try directory())
        let destination = ConfigStore(folderURL: try directory())
        var primary = BotSettings()
        primary.prefix = "?"
        primary.adminWebUI.hostname = "primary.example.com"
        primary.adminWebUI.discordOAuth.clientID = "shared-discord-app"
        primary.adminWebUI.cloudflareAPIToken = "primary-api-secret"
        primary.adminWebUI.publicAccessTunnelToken = "primary-tunnel-secret"
        primary.swiftMiner.apiKey = "primary-companion-secret"
        try await origin.save(primary)
        var backup = BotSettings()
        backup.adminWebUI.hostname = "swiftbot2.example.com"
        backup.adminWebUI.publicBaseURL = "https://swiftbot2.example.com"
        backup.adminWebUI.additionalTunnelHostnames = [AdditionalTunnelHostname(hostname: "local.example.com", service: "http://localhost:8080", label: "Local companion")]
        backup.clusterNodeName = "Backup Mac"
        backup.clusterMode = .standby
        backup.autoStart = true
        backup.presenceMode = .menuBar
        backup.adminWebUI.localAuthEnabled = true
        backup.adminWebUI.localAuthUsername = "backup-admin"
        backup.swiftMiner.enabled = true
        try await destination.save(backup)
        let snapshotValue = await origin.exportMeshSyncedFiles(excludingFileNames: [], leaderTerm: 3)
        let snapshot = try XCTUnwrap(snapshotValue)
        let decoded = try JSONDecoder().decode(MeshSyncedFilesPayload.self, from: snapshot)
        let settingsFile = try XCTUnwrap(decoded.files.first { $0.fileName == "settings.json" })
        let shared = String(decoding: try XCTUnwrap(Data(base64Encoded: settingsFile.base64Data)), as: UTF8.self)
        XCTAssertFalse(shared.contains("primary-api-secret"))
        XCTAssertFalse(shared.contains("primary-tunnel-secret"))
        XCTAssertFalse(shared.contains("primary-companion-secret"))
        let imported = await destination.importMeshSnapshot(snapshot, minimumLeaderTerm: 3)
        XCTAssertTrue(imported.accepted)
        let loaded = try await destination.load()
        XCTAssertEqual(loaded.prefix, "?")
        XCTAssertEqual(loaded.adminWebUI.discordOAuth.clientID, "shared-discord-app")
        XCTAssertEqual(loaded.adminWebUI.hostname, "swiftbot2.example.com")
        XCTAssertTrue(loaded.autoStart)
        XCTAssertEqual(loaded.presenceMode, .menuBar)
        XCTAssertTrue(loaded.adminWebUI.localAuthEnabled)
        XCTAssertEqual(loaded.adminWebUI.localAuthUsername, "backup-admin")
        XCTAssertTrue(loaded.swiftMiner.enabled)
        XCTAssertEqual(loaded.adminWebUI.additionalTunnelHostnames, backup.adminWebUI.additionalTunnelHostnames)
        let mergedIdentity = try MeshBotConfiguration.mergingSharedData(Data(base64Encoded: settingsFile.base64Data)!, into: JSONEncoder().encode(backup))
        let identity = try JSONDecoder().decode(BotSettings.self, from: mergedIdentity)
        XCTAssertEqual(identity.clusterNodeName, "Backup Mac")
    }

    func testUnmigratedWebhookSecretsCannotBeExportedOrImported() async throws {
        let folder = try directory()
        let source = ConfigStore(folderURL: folder)
        try await source.save(BotSettings())
        let cleanValue = await source.exportMeshSyncedFiles(excludingFileNames: [], leaderTerm: 2)
        let clean = try JSONDecoder().decode(MeshSyncedFilesPayload.self, from: XCTUnwrap(cleanValue))
        let rule = Automations.Rule(name: "Legacy webhook", trigger: .init(kind: .messageCreated), steps: [
            .init(kind: .webhook, webhookUrl: "https://hooks.example.com/legacy-secret")
        ])
        let event = SwiftBotEvent.message(.init(guildId: "g", userId: "u", username: "tester", channelId: "c",
            messageId: "m", content: "test", isDirectMessage: false, authorIsBot: false))
        let files = [
            "automations.json": try JSONEncoder().encode([rule]),
            AutomationExecutionJournal.fileName: try JSONEncoder().encode([AutomationExecutionCheckpoint(id: "legacy", rule: rule, event: event)])
        ]
        for (name, data) in files {
            let url = folder.appendingPathComponent(name)
            try data.write(to: url)
            let exported = await source.exportMeshSyncedFiles(excludingFileNames: [], leaderTerm: 2)
            XCTAssertNil(exported, "Do not replicate a legacy file whose Keychain migration has not succeeded")

            let targetFolder = try directory()
            let target = ConfigStore(folderURL: targetFolder)
            let injected = MeshSyncedFilesPayload(generatedAt: Date(),
                files: clean.files + [MeshSyncedFile(fileName: name, base64Data: data.base64EncodedString())],
                leaderTerm: 2, revision: clean.revision,
                deletedFileNames: (clean.deletedFileNames ?? []).filter { $0 != name })
            let imported = await target.importMeshSnapshot(try JSONEncoder().encode(injected), minimumLeaderTerm: 2)
            XCTAssertFalse(imported.accepted)
            XCTAssertFalse(FileManager.default.fileExists(atPath: targetFolder.appendingPathComponent(name).path))
            XCTAssertEqual(try Data(contentsOf: url), data, "Preserve the original for a local migration retry")
            try FileManager.default.removeItem(at: url)
        }
    }

    func testStaleAndConflictingSnapshotsCannotOverwriteState() async throws {
        let source = ConfigStore(folderURL: try directory())
        let target = ConfigStore(folderURL: try directory())
        var settings = BotSettings()
        try await source.save(settings)
        let firstValue = await source.exportMeshSyncedFiles(excludingFileNames: [], leaderTerm: 7)
        let first = try XCTUnwrap(firstValue)
        let initial = await target.importMeshSnapshot(first, minimumLeaderTerm: 7)
        XCTAssertTrue(initial.accepted)
        settings.prefix = "new"
        try await source.save(settings)
        let secondValue = await source.exportMeshSyncedFiles(excludingFileNames: [], leaderTerm: 7)
        let second = try XCTUnwrap(secondValue)
        let latest = await target.importMeshSnapshot(second, minimumLeaderTerm: 7)
        let stale = await target.importMeshSnapshot(first, minimumLeaderTerm: 7)
        XCTAssertTrue(latest.accepted)
        XCTAssertFalse(stale.accepted)
        var conflicting = try JSONDecoder().decode(MeshSyncedFilesPayload.self, from: first)
        conflicting.revision = try JSONDecoder().decode(MeshSyncedFilesPayload.self, from: second).revision
        let conflict = await target.importMeshSnapshot(try JSONEncoder().encode(conflicting), minimumLeaderTerm: 7)
        XCTAssertFalse(conflict.accepted)
        let loaded = try await target.load()
        XCTAssertEqual(loaded.prefix, "new")
        let replay = await target.importMeshSnapshot(second, minimumLeaderTerm: 7)
        XCTAssertTrue(replay.accepted)
        XCTAssertEqual(replay.importedFileCount, 0)
    }

    func testUnknownFilesAndInvalidManifestAreRejectedAtomically() async throws {
        let source = ConfigStore(folderURL: try directory())
        let target = ConfigStore(folderURL: try directory())
        try await source.save(BotSettings())
        let snapshotValue = await source.exportMeshSyncedFiles(excludingFileNames: [], leaderTerm: 2)
        let snapshot = try XCTUnwrap(snapshotValue)
        let original = try JSONDecoder().decode(MeshSyncedFilesPayload.self, from: snapshot)
        let injected = MeshSyncedFilesPayload(generatedAt: Date(), files: original.files + [MeshSyncedFile(fileName: "../outside.json", base64Data: Data("{}".utf8).base64EncodedString())], leaderTerm: 2, revision: 1, deletedFileNames: original.deletedFileNames)
        let result = await target.importMeshSnapshot(try JSONEncoder().encode(injected), minimumLeaderTerm: 2)
        XCTAssertFalse(result.accepted)
        let version = await target.meshSnapshotVersion()
        XCTAssertNil(version)
    }
}
