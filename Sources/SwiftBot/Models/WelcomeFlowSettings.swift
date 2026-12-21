import Foundation

enum WelcomeFlowMessageFormat: String, Codable, Hashable, CaseIterable, Identifiable {
    case plainText
    case embed

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .plainText: return "Plain Text"
        case .embed: return "Embed"
        }
    }
}

/// What to do when a joining member's account is younger than `minAccountAgeDays`.
enum WelcomeFlowAccountAgeAction: String, Codable, Hashable, CaseIterable, Identifiable {
    /// Silently skip all welcome handling (no message, no DM, no roles).
    case skipWelcome
    /// Send a notice to the configured mod-alert channel and skip welcome handling.
    case alertModerators

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .skipWelcome: return "Skip silently"
        case .alertModerators: return "Alert moderators"
        }
    }
}

struct WelcomeFlowSettings: Codable, Hashable {
    var publicWelcomeEnabled: Bool = false
    var publicChannelId: String = ""
    var publicMessageFormat: WelcomeFlowMessageFormat = .plainText
    var publicMessageTemplate: String = "👋 Welcome {username} to **{server}**!"
    /// Optional pool of message templates. When non-empty, one is picked at random per join.
    /// Falls back to `publicMessageTemplate` when empty.
    var publicMessageTemplatePool: [String] = []
    var publicEmbedTitleTemplate: String = "Welcome to {server}"
    var publicEmbedFooterTemplate: String = "Member #{memberCount}"
    var publicEmbedColor: Int = 5_793_266
    /// When true, the embed includes the joining member's avatar as a thumbnail.
    var publicEmbedShowAvatar: Bool = true
    /// When true, the embed includes a "{username} joined" author line with the avatar icon.
    var publicEmbedShowAuthor: Bool = false
    var dmWelcomeEnabled: Bool = false
    var dmMessageTemplate: String = """
    Welcome to {server}, {username}! Glad to have you here.
    """
    /// When true, a public fallback line is posted in the welcome channel when the DM is blocked.
    var dmFallbackToChannelEnabled: Bool = true
    var dmFallbackTemplate: String = "👋 {userMention} — I tried to send you a welcome DM but your DMs are closed."
    var autoRoleEnabled: Bool = false
    var autoRoleId: String = ""
    var nextStepRules: [WelcomeFlowRule] = []
    var burstThreshold: Int = 10
    /// When true, members flagged as bots by Discord are ignored entirely.
    var skipBots: Bool = true
    /// Minimum account age in days. 0 disables the gate.
    var minAccountAgeDays: Int = 0
    var accountAgeAction: WelcomeFlowAccountAgeAction = .skipWelcome
    /// Channel used for "low-age account" alerts when `accountAgeAction == .alertModerators`.
    var modAlertChannelId: String = ""

    // MARK: Goodbye
    var goodbyeEnabled: Bool = false
    var goodbyeChannelId: String = ""
    var goodbyeMessageFormat: WelcomeFlowMessageFormat = .plainText
    var goodbyeMessageTemplate: String = "👋 {username} just left **{server}**."
    var goodbyeEmbedTitleTemplate: String = "Goodbye from {server}"
    var goodbyeEmbedFooterTemplate: String = "{memberCount} members remaining"
    var goodbyeEmbedColor: Int = 14_633_293

    var hasGoodbyeMessage: Bool {
        let hasBody = !goodbyeMessageTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasTitle = !goodbyeEmbedTitleTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return goodbyeEnabled &&
            !goodbyeChannelId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (goodbyeMessageFormat == .plainText ? hasBody : (hasBody || hasTitle))
    }

    var hasPublicWelcome: Bool {
        let hasMessageBody = !publicMessageTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasEmbedTitle = !publicEmbedTitleTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return publicWelcomeEnabled &&
            !publicChannelId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (publicMessageFormat == .plainText ? hasMessageBody : (hasMessageBody || hasEmbedTitle))
    }

    var hasDMWelcome: Bool {
        dmWelcomeEnabled &&
            !dmMessageTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasAutoRole: Bool {
        !activeNextStepRules.isEmpty
    }

    var handlesMemberJoin: Bool {
        hasPublicWelcome || hasDMWelcome || hasAutoRole
    }

    var activeNextStepRules: [WelcomeFlowRule] {
        let configuredRules = nextStepRules.filter(\.isRunnable)
        if !configuredRules.isEmpty {
            return configuredRules
        }
        guard autoRoleEnabled, !autoRoleId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }
        return [
            WelcomeFlowRule(
                name: "Auto Role",
                inviteCode: "",
                roleId: autoRoleId,
                isEnabled: true
            )
        ]
    }

    init() {}

    init(legacyBehavior: BotBehaviorSettings) {
        publicWelcomeEnabled = legacyBehavior.memberJoinWelcomeEnabled
        publicChannelId = legacyBehavior.memberJoinWelcomeChannelId
        publicMessageTemplate = legacyBehavior.memberJoinWelcomeTemplate
    }
}

struct WelcomeFlowRule: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String = "New Rule"
    var inviteCode: String = ""
    var roleId: String = ""
    var isEnabled: Bool = true
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var isRunnable: Bool {
        isEnabled &&
            !roleId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var inviteLabel: String {
        let trimmed = inviteCode.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Any invite" : "discord.gg/\(trimmed)"
    }

    func matches(inviteCode detectedCode: String?) -> Bool {
        let expected = inviteCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expected.isEmpty else { return true }
        guard let detectedCode else { return false }
        return expected.caseInsensitiveCompare(detectedCode.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }
}
