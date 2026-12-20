import Foundation
import OSLog

struct RecordingComment: Codable, Sendable, Equatable {
    let id: UUID
    let recordingKey: String
    let authorID: String
    let authorName: String
    let text: String
    let createdAt: Date
}

enum RecordingCommentError: Error {
    case invalidText, full, conflictingRetry
}

/// The active WebUI owns comments for local and shared clips. Reads reload the
/// file so imported SwiftMesh snapshots and restarts see the same history.
struct RecordingCommentLog: Sendable {
    static let fileName = "recording-comments.json"
    static let maximumBytes = 8 * 1024 * 1024
    let fileURL: URL

    init(fileURL: URL = SwiftBotStorage.folderURL().appendingPathComponent(Self.fileName)) {
        self.fileURL = fileURL
    }

    static func validate(_ data: Data) throws {
        guard data.count <= maximumBytes else { throw RecordingCommentError.full }
        let comments = try JSONDecoder().decode([RecordingComment].self, from: data)
        guard comments.count <= 10_000, Set(comments.map(\.id)).count == comments.count,
              comments.allSatisfy({ !$0.recordingKey.isEmpty && $0.recordingKey.utf8.count <= 1024
                && !$0.authorID.isEmpty && $0.authorID.utf8.count <= 128
                && !$0.authorName.isEmpty && $0.authorName.utf16.count <= 100
                && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && $0.text.utf16.count <= 2000 && $0.createdAt.timeIntervalSince1970.isFinite }),
              Dictionary(grouping: comments, by: \.recordingKey).values.allSatisfy({ $0.count <= 200 }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    func load() throws -> [RecordingComment] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let size = try FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber
        guard (size?.intValue ?? Self.maximumBytes + 1) <= Self.maximumBytes else { throw RecordingCommentError.full }
        let data = try Data(contentsOf: fileURL)
        try Self.validate(data)
        return try JSONDecoder().decode([RecordingComment].self, from: data)
    }

    func comments(for key: String) throws -> [RecordingComment] {
        try load().filter { $0.recordingKey == key }.sorted {
            $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt
        }
    }

    /// Synchronous read/append/atomic write on AppModel's MainActor; never
    /// acknowledge a comment until persistence succeeds. Retry IDs deduplicate.
    func append(id: UUID, key: String, authorID: String, authorName: String, text: String) throws -> RecordingComment {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf16.count <= 2000 else { throw RecordingCommentError.invalidText }
        var comments = try load()
        if let existing = comments.first(where: { $0.id == id }) {
            guard existing.recordingKey == key, existing.authorID == authorID, existing.text == trimmed else {
                throw RecordingCommentError.conflictingRetry
            }
            return existing
        }
        guard comments.count < 10_000, comments.filter({ $0.recordingKey == key }).count < 200 else {
            throw RecordingCommentError.full
        }
        let name = String(authorName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
        let comment = RecordingComment(
            id: id,
            recordingKey: key,
            authorID: authorID,
            authorName: name.isEmpty ? "SwiftBot user" : name,
            text: trimmed,
            createdAt: Date()
        )
        comments.append(comment)
        let data = try JSONEncoder().encode(comments)
        try Self.validate(data)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        return comment
    }
}
import CryptoKit
import RecordingsKit

enum SwiftBotStorage {
    static let appFolderName = "SwiftBot"
    static let settingsFileName = "settings.json"
    static let rulesFileName = "rules.json"
    static let discordCacheFileName = "discord-cache.json"
    static let meshCursorsFileName = "mesh-cursors.json"
    static let swiftMeshConfigFileName = "swiftmesh-config.json"
    static let clusterStateFileName = "cluster_state.json"
    static let mediaLibraryConfigFileName = "media-library.json"
    static let voiceActiveSessionsFileName = "voice-active-sessions.json"
    static let voiceSessionHistoryFileName = "voice-session-history.json"
    static let analyticsRuntimeFileName = "analytics-runtime.json"
    static let gameTrackingStateFileName = "game-tracking-state.json"
    static let communityStatsFileName = "community-stats.json"

    /// The test bundle is hosted by `SwiftBot.app` itself, so without this the
    /// suite reads and writes the same `settings.json`, caches and session
    /// history as the real bot: any test that builds an `AppModel` can, and
    /// did, overwrite a live configuration. Tests get a throwaway directory
    /// per process instead.
    private static let isRunningUnderXCTest: Bool =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil

    /// Resolved once so every store in a test process shares one directory —
    /// a fresh directory per call would break anything that writes and then
    /// reads its own state back.
    private static let testFolderURL: URL = {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SwiftBotTests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    static func folderURL() -> URL {
        // Screenshot demo mode is kept away from real data the same way.
        if isRunningUnderXCTest || ScreenshotDemo.isEnabled { return testFolderURL }
        let appSupport = URL.applicationSupportDirectory
        let folder = appSupport.appendingPathComponent(appFolderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

struct AnalyticsRuntimeSnapshot: Codable {
    var events: [ActivityEvent] = []
    var commandLog: [CommandLogEntry] = []
    var voiceLog: [VoiceEventLogEntry] = []
    var auditLog: [AuditLogEntry] = []
    var patchyLastCycleAt: Date?
    var automationLog: [AutomationLogEntry]?
}

actor AnalyticsRuntimeStore {
    private let url: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(filename: String = SwiftBotStorage.analyticsRuntimeFileName) {
        let folder = SwiftBotStorage.folderURL()
        self.url = folder.appendingPathComponent(filename)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    func load() -> AnalyticsRuntimeSnapshot {
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? decoder.decode(AnalyticsRuntimeSnapshot.self, from: data) else {
            return AnalyticsRuntimeSnapshot()
        }
        return snapshot
    }

    func save(_ snapshot: AnalyticsRuntimeSnapshot) {
        do { try encoder.encode(snapshot).write(to: url, options: .atomic) } catch { Logger().error("Analytics snapshot save failed: \(error.localizedDescription)") }
    }
}

private func existingConfiguration(at url: URL) throws -> Data? {
    do {
        return try Data(contentsOf: url)
    } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
        return nil
    }
}

actor ConfigStore {
    private let adminDiscordClientSecretAccount = "admin-discord-client-secret"
    private let adminWebCloudflareTokenAccount = "admin-web-cloudflare-token"
    private let adminWebPublicAccessTunnelTokenAccount = "admin-web-public-access-tunnel-token"
    private let adminWebLocalAuthPasswordAccount = "admin-web-local-auth-password"
    private let openAIAPIKeyAccount = "openai-api-key"
    private let swiftMinerAPIKeyAccount = "swiftminer-api-key"
    private let swiftMinerWebhookSecretAccount = "swiftminer-webhook-secret"
    /// Pre-multi-provider account name, migrated on first load.
    private let legacyFinalsIDAPITokenAccount = "finals-id-api-token"

    private func gameProviderTokenAccount(_ id: GameProviderID) -> String {
        "game-provider-token-\(id.rawValue)"
    }

    /// The scoped team key (finals.id Team/Organization), kept separately.
    private func gameProviderTeamTokenAccount(_ id: GameProviderID) -> String {
        "game-provider-team-token-\(id.rawValue)"
    }
    private let url: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(filename: String = SwiftBotStorage.settingsFileName, folderURL: URL? = nil) {
        let folder = folderURL ?? SwiftBotStorage.folderURL()
        self.url = folder.appendingPathComponent(filename)
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    private var saved: [String: String] = [:]
    private var loadFailed = false

    func load() throws -> BotSettings {
        loadFailed = true
        saved.removeAll()
        try MeshSnapshotDisk.recover(in: url.deletingLastPathComponent())
        guard let data = try existingConfiguration(at: url) else {
            loadFailed = false
            return BotSettings()
        }
        var settings = try decoder.decode(BotSettings.self, from: data)
        var needsScrub = false
        func resolve(_ legacy: String, _ name: String, preferDisk: Bool = false) throws -> String {
            let stored = try KeychainHelper.read(account: name)
            guard !legacy.isEmpty else { return stored ?? "" }
            needsScrub = true
            if let stored, !preferDisk || stored == legacy { return stored }
            try KeychainHelper.storeVerified(legacy, account: name)
            return legacy
        }

        settings.token = try resolve(settings.token, KeychainHelper.account)
        var admin = settings.adminWebUI
        admin.discordOAuth.clientSecret = try resolve(admin.discordOAuth.clientSecret, adminDiscordClientSecretAccount)
        admin.localAuthPassword = try resolve(admin.localAuthPassword, adminWebLocalAuthPasswordAccount)
        admin.cloudflareAPIToken = try resolve(admin.cloudflareAPIToken, adminWebCloudflareTokenAccount)
        admin.publicAccessTunnelToken = try resolve(admin.publicAccessTunnelToken, adminWebPublicAccessTunnelTokenAccount)
        settings.adminWebUI = admin

        let finals = gameProviderTokenAccount(.finalsID)
        if let legacy = try KeychainHelper.read(account: legacyFinalsIDAPITokenAccount) {
            if try KeychainHelper.read(account: finals) == nil {
                try KeychainHelper.storeVerified(legacy, account: finals)
            }
            // A different current token is authoritative. Do not overwrite it
            // or discard the only copy of an unmatched legacy credential.
            if try KeychainHelper.read(account: finals) == legacy {
                try KeychainHelper.remove(account: legacyFinalsIDAPITokenAccount)
            }
        }
        for id in GameProviderID.allCases {
            let token = try resolve(settings.gameProviders.token(for: id), gameProviderTokenAccount(id))
            settings.gameProviders.setToken(token, for: id)
            let team = try resolve(settings.gameProviders.teamToken(for: id), gameProviderTeamTokenAccount(id))
            settings.gameProviders.setTeamToken(team, for: id)
        }
        // Older SwiftMiner peers wrote newer pairings to disk.
        settings.swiftMiner.apiKey = try resolve(settings.swiftMiner.apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                                                 swiftMinerAPIKeyAccount, preferDisk: true)
        settings.swiftMiner.webhookSecret = try resolve(settings.swiftMiner.webhookSecret.trimmingCharacters(in: .whitespacesAndNewlines),
                                                        swiftMinerWebhookSecretAccount, preferDisk: true)
        if !settings.clusterSharedSecret.isEmpty {
            settings.clusterSharedSecret = try resolve(settings.clusterSharedSecret, "cluster-shared-secret")
        }
        if needsScrub { try writeSettingsFile(settings, migrating: true) }
        if try KeychainHelper.read(account: openAIAPIKeyAccount) != nil {
            try KeychainHelper.remove(account: openAIAPIKeyAccount)
        }
        saved = secrets(settings)
        loadFailed = false
        return settings
    }

    private func secrets(_ settings: BotSettings) -> [String: String] {
        let admin = settings.adminWebUI
        var values = [
            adminDiscordClientSecretAccount: admin.discordOAuth.clientSecret,
            adminWebLocalAuthPasswordAccount: admin.localAuthPassword,
            adminWebCloudflareTokenAccount: admin.cloudflareAPIToken,
            adminWebPublicAccessTunnelTokenAccount: admin.publicAccessTunnelToken,
            swiftMinerAPIKeyAccount: settings.swiftMiner.apiKey,
            swiftMinerWebhookSecretAccount: settings.swiftMiner.webhookSecret
        ]
        for id in GameProviderID.allCases {
            values[gameProviderTokenAccount(id)] = settings.gameProviders.token(for: id)
            values[gameProviderTeamTokenAccount(id)] = settings.gameProviders.teamToken(for: id)
        }
        values = values.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        values[KeychainHelper.account] = settings.token
        return values
    }

    func verifySyncedSecrets(_ settings: BotSettings) -> Bool {
        let expected = secrets(settings)
        for (name, value) in expected where name == KeychainHelper.account || name.hasPrefix("game-provider-") {
            do {
                if try (KeychainHelper.read(account: name) ?? "") == value { continue }
            } catch { Logger().error("Credential verification failed: \(error.localizedDescription)") }
            saved.removeAll()
            return false
        }
        return true
    }

    func save(_ settings: BotSettings) throws {
        guard !loadFailed else { throw CocoaError(.fileReadUnknown) }
        let values = secrets(settings)
        do {
            for (name, value) in values where value != saved[name] {
                if value.isEmpty {
                    try KeychainHelper.remove(account: name)
                } else {
                    try KeychainHelper.storeVerified(value, account: name)
                }
            }
            try writeSettingsFile(settings)
            saved = values
        } catch {
            // A partially completed batch invalidates both the new and old cache.
            saved.removeAll()
            throw error
        }
    }

    /// Writes settings.json with every secret blanked. Callers store the
    /// secrets in the Keychain first (`save`, or a migration in `load`).
    private func writeSettingsFile(_ settings: BotSettings, migrating: Bool = false) throws {
        var settingsToSave = settings

        // Always clear secrets from disk-stored settings.
        settingsToSave.token = ""
        settingsToSave.adminWebUI.discordOAuth.clientSecret = ""
        settingsToSave.adminWebUI.localAuthPassword = ""
        settingsToSave.adminWebUI.cloudflareAPIToken = ""
        settingsToSave.adminWebUI.publicAccessTunnelToken = ""
        settingsToSave.gameProviders.clearTokens()
        settingsToSave.swiftMiner.apiKey = ""
        settingsToSave.swiftMiner.webhookSecret = ""
        settingsToSave.clusterSharedSecret = ""
        // Keep the legacy node identity until SwiftMeshConfigStore is seeded.
        if !migrating {
            settingsToSave.clusterMode = .standalone
            settingsToSave.clusterNodeName = Host.current().localizedName ?? "SwiftBot Node"
            settingsToSave.clusterLeaderAddress = ""
            settingsToSave.clusterListenPort = 38787
            settingsToSave.clusterLeaderTerm = 0
        }

        let data = try encoder.encode(settingsToSave)
        try data.write(to: url, options: .atomic)
    }

    func exportMeshSyncedFiles(excludingFileNames: Set<String>, leaderTerm: Int = 0) -> Data? {
        let folder = url.deletingLastPathComponent()
        do {
            try MeshSnapshotDisk.recover(in: folder)
            let names = MeshSnapshotDisk.fileNames.subtracting(excludingFileNames)
            guard names.contains(SwiftBotStorage.settingsFileName), leaderTerm >= 0 else { return nil }
            var files: [MeshSyncedFile] = []
            var deleted: [String] = []
            for name in names.sorted() {
                let fileURL = folder.appendingPathComponent(name)
                guard FileManager.default.fileExists(atPath: fileURL.path) else {
                    guard name != SwiftBotStorage.settingsFileName else { return nil }
                    deleted.append(name)
                    continue
                }
                let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
                var data = try Data(contentsOf: fileURL)
                guard data.count <= MeshSnapshotDisk.maximumFileBytes else { return nil }
                if name == SwiftBotStorage.settingsFileName {
                    data = try MeshBotConfiguration.sharedData(from: data)
                } else {
                    try MeshSnapshotDisk.validateFile(data, named: name)
                }
                files.append(MeshSyncedFile(fileName: name, base64Data: data.base64EncodedString()))
            }
            let digest = try MeshSnapshotDisk.digest(files: files, deleted: deleted)
            let previous = try MeshSnapshotDisk.loadStamp(in: folder)
            guard previous.map({ leaderTerm >= $0.version.leaderTerm }) ?? true else { return nil }
            let version: MeshSnapshotVersion
            if let previous, previous.version.leaderTerm == leaderTerm {
                guard previous.version.revision < Int64.max else { return nil }
                version = MeshSnapshotVersion(
                    leaderTerm: leaderTerm,
                    revision: previous.digest == digest ? previous.version.revision : previous.version.revision + 1)
            } else {
                version = MeshSnapshotVersion(leaderTerm: leaderTerm, revision: 1)
            }
            let stamp = MeshSnapshotDisk.Stamp(version: version, digest: digest)
            try MeshSnapshotDisk.saveStamp(stamp, in: folder)
            let payload = MeshSyncedFilesPayload(
                generatedAt: Date(), files: files,
                leaderTerm: version.leaderTerm, revision: version.revision, deletedFileNames: deleted)
            return try encoder.encode(payload)
        } catch {
            return nil
        }
    }

    @discardableResult
    func importMeshSyncedFiles(_ data: Data, excludingFileNames: Set<String>, minimumLeaderTerm: Int = 0) -> Int {
        importMeshSnapshot(
            data, excludingFileNames: excludingFileNames,
            minimumLeaderTerm: minimumLeaderTerm).importedFileCount
    }

    /// Full snapshots carry deletions and a persisted (term, revision) stamp.
    /// Validate every entry before staging; never accept partial or stale input.
    func importMeshSnapshot(_ data: Data, excludingFileNames: Set<String> = [], minimumLeaderTerm: Int) -> MeshSnapshotImportResult {
        let folder = url.deletingLastPathComponent()
        func rejected(_ reason: String) -> MeshSnapshotImportResult {
            MeshSnapshotImportResult(accepted: false, importedFileCount: 0, version: nil, rejectionReason: reason)
        }
        do {
            try MeshSnapshotDisk.recover(in: folder)
            guard data.count <= MeshSnapshotDisk.maximumSnapshotBytes,
                  let payload = try? decoder.decode(MeshSyncedFilesPayload.self, from: data),
                  payload.schemaVersion == 2, let term = payload.leaderTerm,
                  let revision = payload.revision, revision > 0, term >= minimumLeaderTerm,
                  let deleted = payload.deletedFileNames else { return rejected("invalid_or_stale_snapshot") }
            let version = MeshSnapshotVersion(leaderTerm: term, revision: revision)
            let names = MeshSnapshotDisk.fileNames.subtracting(excludingFileNames)
            let writtenNames = payload.files.map(\.fileName)
            guard Set(writtenNames).count == writtenNames.count,
                  Set(deleted).count == deleted.count,
                  Set(writtenNames).isDisjoint(with: Set(deleted)),
                  Set(writtenNames).union(deleted) == names,
                  writtenNames.contains(SwiftBotStorage.settingsFileName) else { return rejected("invalid_manifest") }

            var staged: [MeshSyncedFile] = []
            for file in payload.files {
                guard let decoded = Data(base64Encoded: file.base64Data),
                      decoded.count <= MeshSnapshotDisk.maximumFileBytes else { return rejected("invalid_file") }
                let destination = folder.appendingPathComponent(file.fileName)
                if let values = try? destination.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink == true {
                    return rejected("symlink_destination")
                }
                let merged: Data
                if file.fileName == SwiftBotStorage.settingsFileName {
                    let local = try existingConfiguration(at: url) ?? encoder.encode(BotSettings())
                    merged = try MeshBotConfiguration.mergingSharedData(decoded, into: local)
                } else {
                    try MeshSnapshotDisk.validateFile(decoded, named: file.fileName)
                    merged = decoded
                }
                staged.append(MeshSyncedFile(fileName: file.fileName, base64Data: merged.base64EncodedString()))
            }
            let digest = try MeshSnapshotDisk.digest(files: payload.files, deleted: deleted)
            if let previous = try MeshSnapshotDisk.loadStamp(in: folder) {
                guard version >= previous.version else { return rejected("stale_revision") }
                if version == previous.version {
                    guard digest == previous.digest else { return rejected("conflicting_revision") }
                    return MeshSnapshotImportResult(accepted: true, importedFileCount: 0, version: version, rejectionReason: nil)
                }
            }
            let stamp = MeshSnapshotDisk.Stamp(version: version, digest: digest)
            try MeshSnapshotDisk.commit(files: staged, deleted: deleted, stamp: stamp, in: folder)
            return MeshSnapshotImportResult(
                accepted: true,
                importedFileCount: staged.count + deleted.count, version: version, rejectionReason: nil)
        } catch {
            return rejected("snapshot_storage_or_validation_failed")
        }
    }

    func meshSnapshotVersion() -> MeshSnapshotVersion? {
        (try? MeshSnapshotDisk.loadStamp(in: url.deletingLastPathComponent()))?.version
    }
}

/// Explicit bot configuration projection. Transport, recovery credentials,
/// startup preferences and mesh identity remain owned by the receiving Mac.
enum MeshBotConfiguration {
    static let sharedKeys: Set<String> = [
        "prefix", "commandsEnabled", "prefixCommandsEnabled", "slashCommandsEnabled", "disabledCommandKeys",
        "guildSettings", "discordStatus", "clusterWorkerOffloadEnabled", "clusterOffloadAIReplies", "clusterOffloadWikiLookups",
        "localAIDMReplyEnabled", "aiActivityAnswersEnabled", "recordingSourceOwners", "recordingGameOverrides",
        "recordingGameAliases", "operators", "userTimezones", "aiMemoryNotes", "localAISystemPrompt",
        "behavior", "welcomeFlow", "wikiBot", "patchy", "musicLinkWatch", "gameTracking",
        "gameProviders", "cachedBotIdentity", "help", "voice", "rewind"
    ]
    static let sharedAuthKeys: Set<String> = [
        "discordOAuth", "redirectPath", "restrictAccessToSpecificUsers", "allowedUserIDs", "memberAccessEnabled"
    ]

    static func withoutSecrets(_ value: BotSettings) -> BotSettings {
        var copy = value
        copy.token = ""
        copy.clusterSharedSecret = ""
        copy.adminWebUI.discordOAuth.clientSecret = ""
        copy.adminWebUI.localAuthPassword = ""
        copy.adminWebUI.cloudflareAPIToken = ""
        copy.adminWebUI.publicAccessTunnelToken = ""
        copy.gameProviders.clearTokens()
        copy.swiftMiner.apiKey = ""
        copy.swiftMiner.webhookSecret = ""
        return copy
    }

    static func sharedData(from data: Data) throws -> Data {
        let settings = try JSONDecoder().decode(BotSettings.self, from: data)
        let object = try dictionary(from: JSONEncoder().encode(withoutSecrets(settings)))
        var shared = object.filter { sharedKeys.contains($0.key) }
        let web = (object["adminWebUI"] as? [String: Any]) ?? [:]
        shared["adminWebUI"] = web.filter { sharedAuthKeys.contains($0.key) }
        // Voice identifiers are installed on a particular Mac.
        if var voice = shared["voice"] as? [String: Any] {
            voice.removeValue(forKey: "preferredVoiceIdentifier")
            shared["voice"] = voice
        }
        return try JSONSerialization.data(withJSONObject: shared, options: [.sortedKeys])
    }

    static func mergingSharedData(_ incoming: Data, into local: Data) throws -> Data {
        let shared = try dictionary(from: sharedData(from: incoming))
        let localSettings = try JSONDecoder().decode(BotSettings.self, from: local)
        var merged = try dictionary(from: JSONEncoder().encode(withoutSecrets(localSettings)))
        for key in sharedKeys {
            if let value = shared[key] { merged[key] = value }
        }
        var web = (merged["adminWebUI"] as? [String: Any]) ?? [:]
        for (key, value) in (shared["adminWebUI"] as? [String: Any]) ?? [:] { web[key] = value }
        merged["adminWebUI"] = web
        if var voice = merged["voice"] as? [String: Any] {
            voice["preferredVoiceIdentifier"] = localSettings.voice.preferredVoiceIdentifier
            merged["voice"] = voice
        }
        let result = try JSONSerialization.data(withJSONObject: merged, options: [.sortedKeys])
        _ = try JSONDecoder().decode(BotSettings.self, from: result)
        return result
    }

    private static func dictionary(from data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }
}

/// The journal is written before touching any destination. A crash rolls the
/// complete staged snapshot forward before ConfigStore reads it again; normal
/// I/O failures restore the original files and stamp instead of acknowledging
/// a partially imported snapshot. Ordering is always (term, revision).
enum MeshSnapshotDisk {
    static let fileNames: Set<String> = [
        SwiftBotStorage.settingsFileName, SwiftBotStorage.rulesFileName, "automations.json",
        "automation-executions.json", "bot-command-cooldowns.json", "automation-memory.json", RecordingCommentLog.fileName,
        SwiftBotStorage.voiceActiveSessionsFileName, SwiftBotStorage.voiceSessionHistoryFileName,
        SwiftBotStorage.gameTrackingStateFileName, SwiftBotStorage.communityStatsFileName
    ]
    static let maximumFileBytes = 16 * 1024 * 1024
    static let maximumSnapshotBytes = 96 * 1024 * 1024
    private static let stampName = "mesh-config-revision.json"
    private static let journalName = ".mesh-config-transaction.json"

    struct Stamp: Codable {
        let version: MeshSnapshotVersion
        let digest: String
    }
    struct Transaction: Codable {
        let files: [MeshSyncedFile]
        let deleted: [String]
        let stamp: Stamp
    }

    static func validateFile(_ data: Data, named name: String) throws {
        try validateJSON(data)
        switch name {
        case "automations.json":
            let rules = try JSONDecoder().decode([Automations.Rule].self, from: data)
            try AutomationWebhookVault.requireSealed(rules)
        case AutomationExecutionJournal.fileName:
            let records = try JSONDecoder().decode([AutomationExecutionCheckpoint].self, from: data)
            try AutomationWebhookVault.requireSealed(records.map(\.rule))
            guard records.count <= 1000, Set(records.map(\.id)).count == records.count,
                  records.allSatisfy({ $0.nextStep >= 0 && $0.nextStep <= $0.rule.steps.count }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        case AutomationMemory.fileName:
            _ = try JSONDecoder().decode(AutomationMemory.self, from: data)
        case "bot-command-cooldowns.json":
            _ = try JSONDecoder().decode([String: Date].self, from: data)
        case RecordingCommentLog.fileName:
            try RecordingCommentLog.validate(data)
        default: break
        }
    }

    static func validateJSON(_ data: Data) throws {
        _ = try JSONSerialization.jsonObject(with: data)
    }

    static func digest(files: [MeshSyncedFile], deleted: [String]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let manifest = MeshSyncedFilesPayload(
            generatedAt: Date(timeIntervalSince1970: 0),
            files: files.sorted { $0.fileName < $1.fileName }, deletedFileNames: deleted.sorted())
        return SHA256.hash(data: try encoder.encode(manifest)).map { String(format: "%02x", $0) }.joined()
    }

    static func loadStamp(in folder: URL) throws -> Stamp? {
        let url = folder.appendingPathComponent(stampName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(Stamp.self, from: Data(contentsOf: url))
    }

    static func saveStamp(_ stamp: Stamp, in folder: URL) throws {
        try JSONEncoder().encode(stamp).write(to: folder.appendingPathComponent(stampName), options: .atomic)
    }

    static func recover(in folder: URL) throws {
        let journal = folder.appendingPathComponent(journalName)
        guard FileManager.default.fileExists(atPath: journal.path) else { return }
        let transaction = try JSONDecoder().decode(Transaction.self, from: Data(contentsOf: journal))
        guard Set(transaction.files.map(\.fileName)).union(transaction.deleted).isSubset(of: fileNames) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try install(transaction, in: folder)
        try FileManager.default.removeItem(at: journal)
    }

    static func commit(files: [MeshSyncedFile], deleted: [String], stamp: Stamp, in folder: URL) throws {
        let manager = FileManager.default
        let journal = folder.appendingPathComponent(journalName)
        let transaction = Transaction(files: files, deleted: deleted, stamp: stamp)
        let names = Set(files.map(\.fileName)).union(deleted)
        var originalFiles: [MeshSyncedFile] = []
        var originalMissing: [String] = []
        for name in names {
            let url = folder.appendingPathComponent(name)
            if manager.fileExists(atPath: url.path) {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                originalFiles.append(MeshSyncedFile(
                    fileName: name,
                    base64Data: try Data(contentsOf: url).base64EncodedString()
                ))
            } else { originalMissing.append(name) }
        }
        let oldStamp = try loadStamp(in: folder)
        try JSONEncoder().encode(transaction).write(to: journal, options: .atomic)
        do {
            try install(transaction, in: folder)
            try manager.removeItem(at: journal)
        } catch {
            let originalError = error
            // Keep the journal if rollback fails: startup recovery can still
            // install the complete snapshot rather than trust mixed files.
            for original in originalFiles {
                guard let data = Data(base64Encoded: original.base64Data) else { continue }
                try data.write(to: folder.appendingPathComponent(original.fileName), options: .atomic)
            }
            for name in originalMissing {
                let url = folder.appendingPathComponent(name)
                if manager.fileExists(atPath: url.path) { try manager.removeItem(at: url) }
            }
            if let oldStamp {
                try saveStamp(oldStamp, in: folder)
            } else {
                let url = folder.appendingPathComponent(stampName)
                if manager.fileExists(atPath: url.path) { try manager.removeItem(at: url) }
            }
            try manager.removeItem(at: journal)
            throw originalError
        }
    }

    private static func install(_ transaction: Transaction, in folder: URL) throws {
        for file in transaction.files {
            guard let data = Data(base64Encoded: file.base64Data) else { throw CocoaError(.fileReadCorruptFile) }
            try data.write(to: folder.appendingPathComponent(file.fileName), options: .atomic)
        }
        for name in transaction.deleted {
            let url = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
        try saveStamp(transaction.stamp, in: folder)
    }
}

actor MeshCredentialEnrollmentStore {
    private struct State: Codable {
        var local: MeshCredentialEnrollment?
        var grants: [MeshCredentialGrant] = []
    }
    private let account: String
    private var loadedState: State?

    /// Read from the Keychain on first use, on this actor. Reading in `init`
    /// ran on the main thread while AppModel was created, so a Keychain
    /// prompt froze launch before any window appeared.
    private func readState() throws -> State {
        if let loadedState { return loadedState }
        let value = try KeychainHelper.read(account: account).map {
            try JSONDecoder().decode(State.self, from: Data($0.utf8))
        } ?? State()
        loadedState = value
        return value
    }

    init(account: String = "swiftmesh-credential-enrollment") {
        self.account = account
    }

    func loadOrCreateLocalEnrollment() throws -> MeshCredentialEnrollment {
        if let local = try readState().local { return local }
        let enrollment = Self.makeEnrollment()
        try saveLocalEnrollment(enrollment)
        return enrollment
    }

    func saveLocalEnrollment(_ enrollment: MeshCredentialEnrollment) throws {
        guard !enrollment.nodeID.isEmpty, Self.privateKey(enrollment.token) != nil else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        var copy = try readState()
        copy.local = enrollment
        try persist(copy)
    }

    func issueGrant(nodeName: String) throws -> MeshCredentialEnrollment {
        let enrollment = Self.makeEnrollment()
        try authorize(enrollment: enrollment, nodeName: nodeName)
        return enrollment
    }

    func authorize(enrollment: MeshCredentialEnrollment, nodeName: String) throws {
        guard !enrollment.nodeID.isEmpty, let key = Self.privateKey(enrollment.token) else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        let prior = try readState().grants.first { $0.nodeID == enrollment.nodeID }
        if prior?.publicKey == publicKey { return }
        var copy = try readState()
        copy.grants.removeAll { $0.nodeID == enrollment.nodeID }
        copy.grants.append(MeshCredentialGrant(
            nodeID: enrollment.nodeID, nodeName: nodeName,
            publicKey: publicKey, revision: (prior?.revision ?? 0) + 1))
        try persist(copy)
    }

    func authorizedPublicKey(nodeID: String) -> String? { try? readState().grants.first { $0.nodeID == nodeID }?.publicKey }
    func verifiedGrants() throws -> [MeshCredentialGrant] {
        try readState().grants.sorted { $0.nodeID < $1.nodeID }
    }

    func allGrants() -> [MeshCredentialGrant] { (try? verifiedGrants()) ?? [] }

    /// Authoritative full replacement intentionally propagates revocations.
    /// The caller must validate the leader term/config revision first.
    func replaceGrants(_ grants: [MeshCredentialGrant]) throws {
        guard Set(grants.map(\.nodeID)).count == grants.count,
              grants.allSatisfy({ grant in
                  guard !grant.nodeID.isEmpty, grant.revision > 0,
                        let raw = Data(base64Encoded: grant.publicKey) else { return false }
                  return (try? Curve25519.Signing.PublicKey(rawRepresentation: raw)) != nil
              }) else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        var copy = try readState()
        copy.grants = grants
        try persist(copy)
    }

    func revoke(nodeID: String) throws {
        var copy = try readState()
        copy.grants.removeAll { $0.nodeID == nodeID }
        try persist(copy)
    }

    private func persist(_ copy: State) throws {
        let data = try JSONEncoder().encode(copy)
        guard let encoded = String(data: data, encoding: .utf8) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        try KeychainHelper.storeVerified(encoded, account: account)
        loadedState = copy
    }

    private static func makeEnrollment() -> MeshCredentialEnrollment {
        MeshCredentialEnrollment(
            nodeID: UUID().uuidString,
            token: Curve25519.Signing.PrivateKey().rawRepresentation.base64EncodedString())
    }

    private static func privateKey(_ encoded: String) -> Curve25519.Signing.PrivateKey? {
        guard let raw = Data(base64Encoded: encoded) else { return nil }
        return try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    }
}

actor SwiftMeshConfigStore {
    private struct Checkpoint: Codable {
        let service: String
        let node: String
        let version: MeshSnapshotVersion
    }

    private var checkpointURL: URL { url.appendingPathExtension("verified") }

    func verifiedCheckpoint(service: String, node: String) throws -> MeshSnapshotVersion? {
        guard FileManager.default.fileExists(atPath: checkpointURL.path) else { return nil }
        let saved = try decoder.decode(Checkpoint.self, from: Data(contentsOf: checkpointURL))
        return saved.service == service && saved.node == node ? saved.version : nil
    }

    func recordCheckpoint(_ version: MeshSnapshotVersion?, service: String, node: String) throws {
        if let version {
            let stamp = Checkpoint(service: service, node: node, version: version)
            try encoder.encode(stamp).write(to: checkpointURL, options: .atomic)
        } else if FileManager.default.fileExists(atPath: checkpointURL.path) {
            try FileManager.default.removeItem(at: checkpointURL)
        }
    }

    private let clusterSharedSecretAccount = "cluster-shared-secret"
    private let url: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private var lastClusterSharedSecret: String?
    private var loadFailed = false

    init(filename: String = SwiftBotStorage.swiftMeshConfigFileName, folderURL: URL? = nil) {
        self.url = (folderURL ?? SwiftBotStorage.folderURL()).appendingPathComponent(filename)
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    func load() throws -> SwiftMeshSettings? {
        loadFailed = true
        lastClusterSharedSecret = nil
        let stored = try KeychainHelper.read(account: clusterSharedSecretAccount)
        guard let data = try existingConfiguration(at: url) else {
            loadFailed = false
            return nil
        }
        var settings = try decoder.decode(SwiftMeshSettings.self, from: data)
        let legacy = settings.sharedSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.sharedSecret = stored ?? legacy
        if !legacy.isEmpty {
            if stored == nil { try KeychainHelper.storeVerified(legacy, account: clusterSharedSecretAccount) }
            try writeScrubbed(settings)
        }
        lastClusterSharedSecret = settings.sharedSecret
        loadFailed = false
        return settings
    }

    func save(_ settings: SwiftMeshSettings) throws {
        guard !loadFailed else { throw CocoaError(.fileReadUnknown) }
        let secret = settings.sharedSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        if secret != lastClusterSharedSecret {
            lastClusterSharedSecret = nil
            if secret.isEmpty {
                try KeychainHelper.remove(account: clusterSharedSecretAccount)
            } else {
                try KeychainHelper.storeVerified(secret, account: clusterSharedSecretAccount)
            }
        }
        try writeScrubbed(settings)
        lastClusterSharedSecret = secret
    }

    private func writeScrubbed(_ settings: SwiftMeshSettings) throws {
        var copy = settings
        copy.sharedSecret = ""
        try encoder.encode(copy).write(to: url, options: .atomic)
    }
}

actor MediaLibraryConfigStore {
    private let url: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(filename: String = SwiftBotStorage.mediaLibraryConfigFileName) {
        let folder = SwiftBotStorage.folderURL()
        self.url = folder.appendingPathComponent(filename)
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    func load() -> MediaLibrarySettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? decoder.decode(MediaLibrarySettings.self, from: data) else {
            return MediaLibrarySettings()
        }
        return settings
    }

    func save(_ settings: MediaLibrarySettings) throws {
        var next = settings
        // Ordinary queued settings snapshots cannot change the separately
        // committed local sharing choice, including after pairing completes.
        if FileManager.default.fileExists(atPath: url.path) {
            next.sharedLibraryEnabled = load().sharedLibraryEnabled
        }
        try write(next)
    }

    func saveSharingChoice(_ settings: MediaLibrarySettings) throws {
        try write(settings)
    }

    private func write(_ settings: MediaLibrarySettings) throws {
        let data = try encoder.encode(settings)
        try data.write(to: url, options: .atomic)
    }

    func fileURL() -> URL {
        url
    }
}

actor DiscordCacheStore {
    private let url: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(filename: String = SwiftBotStorage.discordCacheFileName) {
        let folder = SwiftBotStorage.folderURL()
        self.url = folder.appendingPathComponent(filename)
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    func load() -> DiscordCacheSnapshot? {
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? decoder.decode(DiscordCacheSnapshot.self, from: data)
        else { return nil }
        return snapshot
    }

    func save(_ snapshot: DiscordCacheSnapshot) throws {
        let data = try encoder.encode(snapshot)
        try data.write(to: url, options: .atomic)
    }

    /// Remove the persisted cache file so stale server data (channel/role/member
    /// names from a previously-connected server) doesn't linger.
    func delete() {
        try? FileManager.default.removeItem(at: url)
    }
}

@MainActor
final class LogStore: ObservableObject {
    @Published var lines: [String] = []
    @Published var autoScroll = true

    private static let dateFormatter = ISO8601DateFormatter()

    func append(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("ViewBridge to RemoteViewService Terminated") ||
           trimmed.contains("NSViewBridgeErrorCanceled") {
            return
        }

        let stamp = Self.dateFormatter.string(from: Date())
        lines.append("[\(stamp)] \(line)")
        if lines.count > 500 {
            lines.removeFirst(lines.count - 500)
        }
    }

    func clear() {
        lines.removeAll()
    }

    func fullLog() -> String {
        lines.joined(separator: "\n")
    }
}

actor MeshCursorStore {
    private let url: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(filename: String = SwiftBotStorage.meshCursorsFileName) {
        let folder = SwiftBotStorage.folderURL()
        self.url = folder.appendingPathComponent(filename)
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    func load() -> [String: ReplicationCursor] {
        guard let data = try? Data(contentsOf: url),
              let cursors = try? decoder.decode([String: ReplicationCursor].self, from: data)
        else { return [:] }
        return cursors
    }

    func save(_ cursors: [String: ReplicationCursor]) throws {
        let data = try encoder.encode(cursors)
        try data.write(to: url, options: .atomic)
    }
}
