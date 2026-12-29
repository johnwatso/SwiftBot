import Foundation
import CryptoKit

/// Explicit bot configuration projection. Transport, recovery credentials,
/// startup preferences and mesh identity remain owned by the receiving Mac.
enum MeshBotConfiguration {
    static let sharedKeys: Set<String> = [
        "prefix", "commandsEnabled", "prefixCommandsEnabled", "slashCommandsEnabled", "disabledCommandKeys",
        "guildSettings", "botProfile", "discordStatus", "clusterWorkerOffloadEnabled", "clusterOffloadAIReplies", "clusterOffloadWikiLookups",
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
