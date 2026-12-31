import Foundation
import Observation
import OSLog

/// Observable rule list backed by a JSON file in Application Support.
///
/// SwiftUI views bind directly to `rules`. The engine reads a snapshot via
/// `snapshot()` when an event fires.
@MainActor
@Observable
final class AutomationStore {

    private(set) var rules: [Automations.Rule] = []
    private(set) var isLoaded: Bool = false
    private(set) var hasLoadFailure = false

    private let fileURL: URL
    private let sealRule: @Sendable (Automations.Rule) throws -> Automations.Rule
    private let logger = Logger(subsystem: "com.swiftbot", category: "automations.store")
    private var saveTask: Task<Void, Never>?

    /// Fires after each successful save. Used by AppModel to mirror changes.
    var onPersisted: (@MainActor () -> Void)?

    init(fileURL: URL? = nil, sealRule: @escaping @Sendable (Automations.Rule) throws -> Automations.Rule = { try AutomationWebhookVault.seal($0) }) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        self.sealRule = sealRule
    }

    /// Via `SwiftBotStorage` rather than resolving Application Support again:
    /// a second copy of the path silently opts this store out of the test
    /// redirection there, and back onto the live automations file.
    static func defaultFileURL() -> URL {
        SwiftBotStorage.folderURL().appendingPathComponent("automations.json")
    }

    // MARK: - Load / Save

    func load() {
        saveTask?.cancel()
        hasLoadFailure = false
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            rules = []
            isLoaded = true
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode([Automations.Rule].self, from: data)
            // Files written before webhook URLs moved to the Keychain.
            let migrated = try decoded.map(sealRule)
            // Finish migration on disk before publishing rules or allowing a
            // snapshot. On failure, preserve the original file for retry.
            if migrated != decoded { try writeRules(migrated) }
            rules = migrated
            isLoaded = true
            logger.info("Loaded \(self.rules.count) automation(s)")
        } catch {
            logger.error("Failed to load automations: \(error.localizedDescription)")
            hasLoadFailure = true
            rules = []
            isLoaded = true
        }
    }

    /// Debounced save — call after mutations.
    func scheduleSave() {
        guard !hasLoadFailure else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            await self?.saveNow()
        }
    }

    @discardableResult
    func saveNow() async -> Bool {
        guard !hasLoadFailure else { return false }
        let snap = rules
        do {
            try writeRules(snap)
            logger.info("Saved \(snap.count) automation(s)")
            onPersisted?()
            return true
        } catch {
            logger.error("Failed to save automations: \(error.localizedDescription)")
            return false
        }
    }

    private func writeRules(_ rules: [Automations.Rule]) throws {
        try AutomationWebhookVault.requireSealed(rules)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(rules).write(to: fileURL, options: .atomic)
    }

    // MARK: - Mutations

    /// Commit an approved edit synchronously on the owning Mac. A refused
    /// disk write must not publish an in-memory edit or schedule a later retry.
    func replaceVoiceAlert(old: Automations.Rule, new: Automations.Rule) -> Bool {
        guard isLoaded, !hasLoadFailure, old.id == new.id, let index = rules.firstIndex(of: old) else { return false }
        var updated = rules
        updated[index] = new
        do {
            try new.validate()
            try writeRules(updated)
        } catch { return false }
        saveTask?.cancel()
        rules = updated
        onPersisted?()
        return true
    }

    /// A webhook step with a blank URL keeps the URL already saved for it.
    @discardableResult
    func upsert(_ rule: Automations.Rule) -> Bool {
        guard !hasLoadFailure else { return false }
        let before = rules
        let sealed: Automations.Rule
        do {
            sealed = try sealRule(rule)
            try AutomationWebhookVault.requireSealed([sealed])
        } catch {
            logger.error("Failed to save webhook credential: \(error.localizedDescription)")
            return false
        }
        if let i = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[i] = sealed
        } else {
            rules.append(sealed)
        }
        AutomationWebhookVault.deleteUnreferenced(previous: before, current: rules)
        scheduleSave()
        return true
    }

    func remove(id: String) {
        guard !hasLoadFailure else { return }
        let before = rules
        rules.removeAll { $0.id == id }
        AutomationWebhookVault.deleteUnreferenced(previous: before, current: rules)
        scheduleSave()
    }

    func toggleEnabled(id: String) {
        guard !hasLoadFailure else { return }
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[i].enabled.toggle()
        scheduleSave()
    }

    #if DEBUG
    func setRulesForTesting(_ rules: [Automations.Rule]) {
        self.rules = rules
    }
    #endif

    /// Snapshot for the engine to evaluate against off-main.
    nonisolated func snapshot() async -> [Automations.Rule] {
        await MainActor.run { self.rules }
    }
}

/// Webhook URLs usually carry their own authorization token, so they live in
/// the Keychain. Rules in memory, `automations.json`, the execution journal
/// and mesh snapshots hold only `webhookCredentialId`. Each new URL gets a new
/// ID, so a changed URL also changes the rule, and Standbys pull the URLs over
/// `/v1/mesh/credentials`.
enum AutomationWebhookVault {
    private static let accountPrefix = "automation-webhook."

    enum StorageError: LocalizedError {
        case keychainUnavailable, inlineCredential

        var errorDescription: String? {
            switch self {
            case .keychainUnavailable: "Couldn’t save the webhook credential in Keychain. Unlock Keychain and try again."
            case .inlineCredential: "Webhook credentials must be saved in Keychain before saving or sharing an automation."
            }
        }
    }

    static func requireSealed(_ rules: [Automations.Rule]) throws {
        guard rules.allSatisfy({ rule in rule.steps.allSatisfy { ($0.webhookUrl ?? "").isEmpty } }) else {
            throw StorageError.inlineCredential
        }
    }

    static func url(for id: String) -> String? {
        guard !id.isEmpty else { return nil }
        return KeychainHelper.load(account: accountPrefix + id)
    }

    @discardableResult
    static func store(_ url: String, id: String) -> Bool {
        KeychainHelper.save(url, account: accountPrefix + id)
    }

    /// Never return an inline credential after a failed Keychain write.
    /// Callers preserve the existing rule/file and report a retryable failure.
    static func seal(
        _ rule: Automations.Rule,
        save: (String, String) -> Bool = { store($0, id: $1) }
    ) throws -> Automations.Rule {
        var sealed = rule
        var created: [String] = []
        var succeeded = false
        defer {
            if !succeeded {
                for id in created { KeychainHelper.delete(account: accountPrefix + id) }
            }
        }
        for index in sealed.steps.indices {
            let url = (sealed.steps[index].webhookUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if url.isEmpty {
                sealed.steps[index].webhookUrl = nil
                continue
            }
            let id = UUID().uuidString
            guard save(url, id) else { throw StorageError.keychainUnavailable }
            created.append(id)
            sealed.steps[index].webhookUrl = nil
            sealed.steps[index].webhookCredentialId = id
        }
        succeeded = true
        return sealed
    }

    static func credentialIds(in rules: [Automations.Rule]) -> Set<String> {
        Set(rules.flatMap(\.steps).compactMap(\.webhookCredentialId).filter { !$0.isEmpty })
    }

    /// Every saved URL the rules reference, keyed by credential ID.
    static func urls(for rules: [Automations.Rule]) -> [String: String] {
        var result: [String: String] = [:]
        for id in credentialIds(in: rules) { result[id] = url(for: id) }
        return result
    }

    static func deleteUnreferenced(previous: [Automations.Rule], current: [Automations.Rule]) {
        for id in credentialIds(in: previous).subtracting(credentialIds(in: current)) {
            KeychainHelper.delete(account: accountPrefix + id)
        }
    }
}
