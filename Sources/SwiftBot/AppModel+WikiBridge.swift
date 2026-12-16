import Foundation
import SwiftUI

extension AppModel {

    // MARK: - Wiki Bridge

    /// Shared persist choke point for Lookup edits. On a Failover the local
    /// mutation has already been applied optimistically; forward the whole
    /// `wikiBot` section to the Primary (revert on failure). Otherwise persist
    /// locally as usual.
    func persistWikiBotEdit() {
        if forwardsConfigEditsToPrimary {
            forwardConfigMutationToPrimary(.replaceWikiBot(settings.wikiBot), revertOnFailure: true)
        } else {
            saveSettings()
            refreshWikiCommands()
        }
    }

    func refreshWikiCommands() {
        if !settings.wikiBot.isEnabled { wikiPresence = WikiGamePresence() }
        lastSlashGuildRegistrationAt.removeAll()
        Task { await registerSlashCommandsIfNeeded() }
    }

    func setWikiBridgeEnabled(_ enabled: Bool) {
        settings.wikiBot.isEnabled = enabled
        settings.wikiBot.normalizeSources()
        persistWikiBotEdit()
    }

    func setWikiBridgeAnswersQuestions(_ enabled: Bool) {
        settings.wikiBot.answersQuestions = enabled
        persistWikiBotEdit()
    }

    func addWikiBridgeSourceTarget(_ target: WikiSource) {
        settings.wikiBot.sources.append(target)
        settings.wikiBot.normalizeSources()
        persistWikiBotEdit()
    }

    func updateWikiBridgeSourceTarget(_ target: WikiSource) {
        guard let idx = settings.wikiBot.sources.firstIndex(where: { $0.id == target.id }) else { return }
        settings.wikiBot.sources[idx] = target
        settings.wikiBot.normalizeSources()
        persistWikiBotEdit()
    }

    func deleteWikiBridgeSourceTarget(_ targetID: UUID) {
        settings.wikiBot.sources.removeAll { $0.id == targetID }
        settings.wikiBot.normalizeSources()
        persistWikiBotEdit()
        Task {
            await wikiUsageStore.removeSource(targetID)
            await refreshWikiUsageSummaries()
        }
    }

    func toggleWikiBridgeSourceTargetEnabled(_ targetID: UUID) {
        guard let idx = settings.wikiBot.sources.firstIndex(where: { $0.id == targetID }) else { return }
        settings.wikiBot.sources[idx].enabled.toggle()
        settings.wikiBot.normalizeSources()
        persistWikiBotEdit()
    }

    func setWikiBridgePrimarySource(_ targetID: UUID) {
        settings.wikiBot.setPrimarySource(targetID)
        settings.wikiBot.normalizeSources()
        persistWikiBotEdit()
    }

    func testWikiBridgeSource(targetID: UUID) {
        Task {
            guard let target = settings.wikiBot.sources.first(where: { $0.id == targetID }) else { return }
            let usesWeaponCommand = target.commands.contains { normalizedWikiCommandTrigger($0.trigger) == "weapon" }
            let testQuery = usesWeaponCommand ? "AKM" : "Main Page"
            let result = await wikiLookupService.lookupWiki(query: testQuery, source: target)
            updateWikiBridgeSourceRuntimeState(id: targetID) { entry in
                entry.lastLookupAt = Date()
                if let result {
                    entry.lastStatus = "Resolved: \(result.title)"
                } else {
                    entry.lastStatus = "No result for \"\(testQuery)\""
                }
            }
            persistSettingsQuietly()
        }
    }

    func runWikiBridgeSourceTestQuery(source: WikiSource, query: String) async -> FinalsWikiLookupResult? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return await wikiLookupService.lookupWiki(query: source.resolvingAlias(trimmed), source: source)
    }

    func updateWikiBridgeSourceRuntimeState(id: UUID, apply: (inout WikiSource) -> Void) {
        guard let idx = settings.wikiBot.sources.firstIndex(where: { $0.id == id }) else { return }
        var target = settings.wikiBot.sources[idx]
        apply(&target)
        settings.wikiBot.sources[idx] = target
    }

}

/// Only current playing titles, never a history. Match at query time so that
/// adding or renaming a game works even if the member was already playing.
struct WikiGamePresence {
    private var titles: [String: [String: [String]]] = [:]

    mutating func seed(guildID: String, guild: [String: DiscordJSON], settings: WikiBotSettings, bots: Set<String>) {
        clear(guildID: guildID)
        guard settings.isEnabled, case let .array(presences)? = guild["presences"] else { return }
        for case let .object(map) in presences {
            guard let event = GatewayEventDispatcher.parsePresence(map, guildID: guildID),
                  !bots.contains(event.userID) else { continue }
            receive(event, settings: settings)
        }
    }

    private static func words(_ text: String) -> String {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    /// Whole words keep short names like "cod" out of "code". Prefer specific
    /// editions over a franchise, and leave equally good matches unresolved.
    static func match(_ text: String, sources: [WikiSource], inQuestion: Bool = false) -> WikiSource? {
        let phrase = " " + words(text) + " "
        var best: WikiSource?
        var score = 0
        for source in sources where source.enabled {
            let name = words(source.name).split(separator: " ").filter { $0 != "wiki" }.joined(separator: " ")
            let commands = source.commands.filter(\.enabled).map { words($0.trigger) }
            for key in [name] + commands where key.count >= 2 && key != "lookup" {
                let token = " " + key + " "
                guard inQuestion ? phrase.contains(token) : phrase.hasPrefix(token) else { continue }
                if key.count > score {
                    score = key.count
                    best = source
                } else if key.count == score && best?.id != source.id {
                    best = nil
                }
            }
        }
        return best
    }

    mutating func receive(_ event: GatewayPresenceUpdateEvent, settings: WikiBotSettings) {
        guard settings.isEnabled else { titles.removeAll(); return }
        let names = event.playingActivities.map(\.name)
        if names.isEmpty {
            clear(guildID: event.guildID, userID: event.userID)
        } else {
            titles[event.guildID, default: [:]][event.userID] = names
        }
    }

    mutating func clear(guildID: String, userID: String? = nil) {
        if let userID { titles[guildID]?[userID] = nil }
        if userID == nil || titles[guildID]?.isEmpty == true { titles[guildID] = nil }
    }

    func game(userID: String, guildID: String, voice: [VoiceMemberPresence], sources: [WikiSource]) -> WikiSource? {
        guard let playing = titles[guildID] else { return nil }
        func vote(_ member: String) -> UUID? {
            guard let names = playing[member] else { return nil }
            let ids = Set(names.compactMap { Self.match($0, sources: sources)?.id })
            return ids.count == 1 ? ids.first : nil
        }
        if let own = vote(userID) { return sources.first { $0.id == own } }
        guard let channel = voice.first(where: { $0.guildId == guildID && $0.userId == userID })?.channelId else { return nil }
        let peers = Set(voice.filter { $0.guildId == guildID && $0.channelId == channel }.map(\.userId))
        let votes = peers.compactMap { vote($0) }
        return sources.first { source in votes.filter { $0 == source.id }.count > votes.count / 2 }
    }
}

extension AppModel {
    func currentWikiGame(userID: String?, guildID: String?) -> WikiSource? {
        guard settings.wikiBot.isEnabled, let userID, let guildID else { return nil }
        return wikiPresence.game(userID: userID, guildID: guildID, voice: activeVoice, sources: settings.wikiBot.sources)
    }
}
