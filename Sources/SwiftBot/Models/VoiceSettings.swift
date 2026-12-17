import Foundation
import SwiftUI

// MARK: - Announcer tint palette

/// Named accent colours for voice channel configurations.
/// Stored as a string so it survives Codable round-trips.
enum AnnouncerTint: String, CaseIterable, Codable, Hashable {
    case purple, blue, orange, teal, pink, green, indigo

    var color: Color {
        switch self {
        case .purple: return .purple
        case .blue:   return .blue
        case .orange: return .orange
        case .teal:   return .teal
        case .pink:   return .pink
        case .green:  return .green
        case .indigo: return .indigo
        }
    }
}

// MARK: - Connection mode

enum AnnouncerConnectionMode: String, CaseIterable, Codable, Hashable {
    case fixed      = "fixed"
    case untilEmpty = "untilEmpty"

    var displayName: String {
        switch self {
        case .fixed:      return "Fixed time"
        case .untilEmpty: return "Until last person leaves"
        }
    }
}

/// A user-requested quiet period for one Announcer voice channel. This lives
/// in settings so an app restart cannot accidentally undo an explicit
/// `/announce disconnect` request.
struct AnnouncerManualHold: Codable, Hashable, Sendable {
    var guildID: String
    var voiceChannelID: String
    var expiresAt: Date

    func isActive(now: Date = Date()) -> Bool {
        now < expiresAt
    }

    func remainingSeconds(now: Date = Date()) -> Int {
        max(0, Int(expiresAt.timeIntervalSince(now).rounded(.up)))
    }
}

// MARK: - Per-channel configuration

struct AnnouncerVoiceChannelConfig: Identifiable, Codable, Hashable {
    let id: String
    var name: String
    var voiceChannelID: String              = ""
    var voiceChannelName: String            = "—"
    var symbol: String                      = "speaker.wave.2.bubble.fill"
    var tint: AnnouncerTint                 = .purple
    var autoJoin: Bool                      = false
    var introduceOnManualJoin: Bool         = false
    /// Join automatically when a member starts a Go Live stream in this channel.
    var autoJoinOnStream: Bool              = false
    /// Announce a short stream-specific intro when joining because of a stream.
    var introduceOnStreamJoin: Bool         = false
    /// Read the voice channel's own built-in text chat (Text-in-Voice) — this is
    /// the chat viewers see beside a Go Live stream.
    var readVoiceChannelChat: Bool          = true
    /// When true, messages posted by webhooks/integrations are skipped so only
    /// real server members are read aloud.
    var ignoreWebhooks: Bool                = false
    /// Skip messages authored by bots.
    var skipBots: Bool                      = false
    /// Strip URLs from the spoken text (on by default — reading URLs aloud is noise).
    var ignoreLinks: Bool                   = true
    /// Shorten (truncate) messages over the length cap instead of skipping them.
    var summariseLong: Bool                 = false
    /// Apply a tighter length cap so announcements stay brief.
    var keepShort: Bool                     = false
    /// Use on-device Apple Intelligence to rewrite long/noisy messages into a
    /// short spoken sentence when available, falling back to deterministic caps.
    var smartShortenWithAppleIntelligence: Bool = false
    /// Skip messages that are mostly emoji.
    var ignoreEmojiSpam: Bool               = false
    /// Avoid repeating one person's name for every read in a solo stretch.
    /// The name returns after another person speaks or two minutes of quiet.
    var suppressRepeatedSpeakerNames: Bool  = true
    /// Legacy preferences retained for older settings files. Playback uses
    /// only VoiceSettings.preferredVoiceIdentifier.
    var preferredVoiceIdentifier: String = ""
    var memberVoices: [String: String] = [:]
    var connectionMode: AnnouncerConnectionMode = .fixed
    var connectionMinutes: Int              = 20
    /// When using Until last person leaves, wait briefly for a member to come
    /// back before leaving. Reads are paused during this quiet grace period.
    var emptyChannelGraceSeconds: Int       = 30
    var textChannels: [String]              = []
    var enabled: Bool                       = true

    init(
        id: String,
        name: String,
        voiceChannelID: String = "",
        voiceChannelName: String = "—",
        symbol: String = "speaker.wave.2.bubble.fill",
        tint: AnnouncerTint = .purple,
        autoJoin: Bool = false,
        introduceOnManualJoin: Bool = false,
        autoJoinOnStream: Bool = false,
        introduceOnStreamJoin: Bool = false,
        readVoiceChannelChat: Bool = true,
        ignoreWebhooks: Bool = false,
        skipBots: Bool = false,
        ignoreLinks: Bool = true,
        summariseLong: Bool = false,
        keepShort: Bool = false,
        smartShortenWithAppleIntelligence: Bool = false,
        ignoreEmojiSpam: Bool = false,
        suppressRepeatedSpeakerNames: Bool = true,
        preferredVoiceIdentifier: String = "",
        memberVoices: [String: String] = [:],
        connectionMode: AnnouncerConnectionMode = .fixed,
        connectionMinutes: Int = 20,
        emptyChannelGraceSeconds: Int = 30,
        textChannels: [String] = [],
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.voiceChannelID = voiceChannelID
        self.voiceChannelName = voiceChannelName
        self.symbol = symbol
        self.tint = tint
        self.autoJoin = autoJoin
        self.introduceOnManualJoin = introduceOnManualJoin
        self.autoJoinOnStream = autoJoinOnStream
        self.introduceOnStreamJoin = introduceOnStreamJoin
        self.readVoiceChannelChat = readVoiceChannelChat
        self.ignoreWebhooks = ignoreWebhooks
        self.skipBots = skipBots
        self.ignoreLinks = ignoreLinks
        self.summariseLong = summariseLong
        self.keepShort = keepShort
        self.smartShortenWithAppleIntelligence = smartShortenWithAppleIntelligence
        self.ignoreEmojiSpam = ignoreEmojiSpam
        self.suppressRepeatedSpeakerNames = suppressRepeatedSpeakerNames
        self.preferredVoiceIdentifier = preferredVoiceIdentifier
        self.memberVoices = memberVoices
        self.connectionMode = connectionMode
        self.connectionMinutes = connectionMinutes
        self.emptyChannelGraceSeconds = emptyChannelGraceSeconds
        self.textChannels = textChannels
        self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case voiceChannelID
        case voiceChannelName
        case symbol
        case tint
        case autoJoin
        case introduceOnManualJoin
        case autoJoinOnStream
        case introduceOnStreamJoin
        case readVoiceChannelChat
        case ignoreWebhooks
        case skipBots
        case ignoreLinks
        case summariseLong
        case keepShort
        case smartShortenWithAppleIntelligence
        case ignoreEmojiSpam
        case suppressRepeatedSpeakerNames
        case preferredVoiceIdentifier
        case memberVoices
        case connectionMode
        case connectionMinutes
        case emptyChannelGraceSeconds
        case textChannels
        case enabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        voiceChannelID = try container.decodeIfPresent(String.self, forKey: .voiceChannelID) ?? ""
        voiceChannelName = try container.decodeIfPresent(String.self, forKey: .voiceChannelName) ?? "—"
        symbol = try container.decodeIfPresent(String.self, forKey: .symbol) ?? "speaker.wave.2.bubble.fill"
        tint = try container.decodeIfPresent(AnnouncerTint.self, forKey: .tint) ?? .purple
        autoJoin = try container.decodeIfPresent(Bool.self, forKey: .autoJoin) ?? false
        introduceOnManualJoin = try container.decodeIfPresent(Bool.self, forKey: .introduceOnManualJoin) ?? false
        autoJoinOnStream = try container.decodeIfPresent(Bool.self, forKey: .autoJoinOnStream) ?? false
        introduceOnStreamJoin = try container.decodeIfPresent(Bool.self, forKey: .introduceOnStreamJoin) ?? false
        readVoiceChannelChat = try container.decodeIfPresent(Bool.self, forKey: .readVoiceChannelChat) ?? true
        ignoreWebhooks = try container.decodeIfPresent(Bool.self, forKey: .ignoreWebhooks) ?? false
        skipBots = try container.decodeIfPresent(Bool.self, forKey: .skipBots) ?? false
        ignoreLinks = try container.decodeIfPresent(Bool.self, forKey: .ignoreLinks) ?? true
        summariseLong = try container.decodeIfPresent(Bool.self, forKey: .summariseLong) ?? false
        keepShort = try container.decodeIfPresent(Bool.self, forKey: .keepShort) ?? false
        smartShortenWithAppleIntelligence = try container.decodeIfPresent(Bool.self, forKey: .smartShortenWithAppleIntelligence) ?? false
        ignoreEmojiSpam = try container.decodeIfPresent(Bool.self, forKey: .ignoreEmojiSpam) ?? false
        suppressRepeatedSpeakerNames = try container.decodeIfPresent(Bool.self, forKey: .suppressRepeatedSpeakerNames) ?? true
        memberVoices = try container.decodeIfPresent([String: String].self, forKey: .memberVoices) ?? [:]
        preferredVoiceIdentifier = try container.decodeIfPresent(String.self, forKey: .preferredVoiceIdentifier) ?? ""
        connectionMode = try container.decodeIfPresent(AnnouncerConnectionMode.self, forKey: .connectionMode) ?? .fixed
        connectionMinutes = try container.decodeIfPresent(Int.self, forKey: .connectionMinutes) ?? 20
        emptyChannelGraceSeconds = try container.decodeIfPresent(Int.self, forKey: .emptyChannelGraceSeconds) ?? 30
        textChannels = try container.decodeIfPresent([String].self, forKey: .textChannels) ?? []
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

// MARK: - VoiceSettings

/// The complete Kokoro recipe identifies a saved blend. Only an explicit
/// update changes its uses. Renaming or removing a label preserves the audio.
struct AnnouncerCustomVoiceEdit: Codable, Sendable {
    enum Action: String, Codable, Sendable { case save, update, remove }
    let action: Action
    let voiceID: String
    var name: String?
    var previousName: String?
    var replacementID: String?

    enum Failure: Error {
        case invalidBlend, invalidName, duplicateName, duplicateBlend, stale
    }
}

/// Persisted configuration for the Voice / Announcer tab.
/// Stored as the `voice` substruct on `BotSettings`.
struct VoiceSettings: Codable, Hashable {
    /// Discord guild ID of the server whose voice channel the bot will join.
    var guildID: String = ""

    /// Discord voice channel ID the bot will connect to.
    var voiceChannelID: String = ""

    /// Comma-separated text channel IDs retained in the settings and admin API.
    var watchedTextChannelID: String = ""

    var watchedTextChannelIDs: [String] {
        watchedTextChannelID.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var announcerChannelIDs: [String] {
        var ids = watchedTextChannelIDs
        if !voiceChannelID.isEmpty,
           announcerConfigs.first(where: { $0.voiceChannelID == voiceChannelID })?.readVoiceChannelChat != false {
            ids.append(voiceChannelID)
        }
        return ids
    }

    /// The single system voice or Kokoro mix for all speech on this Mac.
    /// Empty uses the enabled local Kokoro default, otherwise the usual automatic English voice.
    var preferredVoiceIdentifier: String = ""

    /// Whether the text-channel announcement source is enabled.
    var textChannelSourceEnabled: Bool = false

    /// Whether the service should auto-connect to the configured voice
    /// channel when the bot starts up.
    var autoConnect: Bool = false

    /// Per-voice-channel announcer configurations created in the Announcer tab.
    var announcerConfigs: [AnnouncerVoiceChannelConfig] = []

    /// Shared with other Macs through the voice settings in SwiftMesh.
    private(set) var customVoices: [String: String] = [:]

    /// Compare the observed name on the same actor as the edit. Two admins can
    /// add unrelated voices without either replacing the other's library.
    mutating func editCustomVoice(_ edit: AnnouncerCustomVoiceEdit) throws {
        let id = edit.voiceID
        func validBlend(_ value: String) -> Bool {
            value.hasPrefix(KokoroVoice.prefix) &&
                KokoroVoice(String(value.dropFirst(KokoroVoice.prefix.count)))?.secondary != nil
        }
        guard validBlend(id) else {
            throw AnnouncerCustomVoiceEdit.Failure.invalidBlend
        }
        guard customVoices[id] == edit.previousName else { throw AnnouncerCustomVoiceEdit.Failure.stale }
        switch edit.action {
        case .save:
            let name = (edit.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.utf16.count <= 48,
                  name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
                throw AnnouncerCustomVoiceEdit.Failure.invalidName
            }
            guard !customVoices.contains(where: { $0.key != id && $0.value.caseInsensitiveCompare(name) == .orderedSame }) else {
                throw AnnouncerCustomVoiceEdit.Failure.duplicateName
            }
            customVoices[id] = name
        case .update:
            guard let name = edit.previousName else { throw AnnouncerCustomVoiceEdit.Failure.stale }
            guard let replacement = edit.replacementID, replacement != id, validBlend(replacement) else {
                throw AnnouncerCustomVoiceEdit.Failure.invalidBlend
            }
            guard customVoices[replacement] == nil else { throw AnnouncerCustomVoiceEdit.Failure.duplicateBlend }
            customVoices.removeValue(forKey: id)
            customVoices[replacement] = name
            if preferredVoiceIdentifier == id { preferredVoiceIdentifier = replacement }
        case .remove:
            guard edit.previousName != nil else { throw AnnouncerCustomVoiceEdit.Failure.stale }
            customVoices.removeValue(forKey: id)
        }
    }

    /// Reject a stale selection after another administrator edits a blend.
    func checkVoiceLinks(_ links: [String: String]?) throws {
        if let links, !links.allSatisfy({ customVoices[$0.key] == $0.value }) {
            throw AnnouncerCustomVoiceEdit.Failure.stale
        }
    }

    /// Suppresses automatic joins and recovery for one explicitly disconnected
    /// Announcer until the time expires or a user manually joins/rejoins it.
    var manualAnnouncerHold: AnnouncerManualHold?

    init() {}

    enum CodingKeys: String, CodingKey {
        case guildID
        case voiceChannelID
        case watchedTextChannelID
        case preferredVoiceIdentifier
        case textChannelSourceEnabled
        case autoConnect
        case announcerConfigs
        case customVoices
        case manualAnnouncerHold
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guildID = try container.decodeIfPresent(String.self, forKey: .guildID) ?? ""
        voiceChannelID = try container.decodeIfPresent(String.self, forKey: .voiceChannelID) ?? ""
        watchedTextChannelID = try container.decodeIfPresent(String.self, forKey: .watchedTextChannelID) ?? ""
        preferredVoiceIdentifier = try container.decodeIfPresent(String.self, forKey: .preferredVoiceIdentifier) ?? ""
        textChannelSourceEnabled = try container.decodeIfPresent(Bool.self, forKey: .textChannelSourceEnabled) ?? false
        autoConnect = try container.decodeIfPresent(Bool.self, forKey: .autoConnect) ?? false
        customVoices = try container.decodeIfPresent([String: String].self, forKey: .customVoices) ?? [:]
        announcerConfigs = try container.decodeIfPresent([AnnouncerVoiceChannelConfig].self, forKey: .announcerConfigs) ?? []
        manualAnnouncerHold = try container.decodeIfPresent(AnnouncerManualHold.self, forKey: .manualAnnouncerHold)
    }
}
