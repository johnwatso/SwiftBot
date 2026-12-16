import Foundation

@MainActor
extension AppModel {
    func replaceVoicePresence(_ members: [VoiceMemberPresence]) async {
        activeVoice = await voicePresenceStore.replaceAll(with: members)
    }

    func clearVoicePresence() async {
        wikiPresence = WikiGamePresence()
        activeVoice = await voicePresenceStore.clearAll()
    }

    func clearVoicePresence(guildID: String) async {
        wikiPresence.clear(guildID: guildID)
        activeVoice = await voicePresenceStore.clearGuild(guildID)
    }
}
