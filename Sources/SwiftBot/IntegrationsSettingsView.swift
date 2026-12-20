import SwiftUI

/// Companion apps share a list and one sheet selection. Each app supplies
/// its own settings and actions, just as providers supply their descriptors.
enum CompanionApp: String, CaseIterable, Identifiable {
    case highlighter = "Highlighter"
    case swiftMiner = "SwiftMiner"

    var id: Self { self }
    var icon: String { rawValue + "Icon" }

    var summary: String {
        switch self {
        case .highlighter: "Announce new reels and export Discord quotes."
        case .swiftMiner: "Send mining and account notifications by direct message."
        }
    }
}

struct IntegrationsSettingsView: View {
    @EnvironmentObject var app: AppModel
    @State private var editingGitHub = false
    @State private var hasGitHubToken = false
    @State private var editingApp: CompanionApp?
    @State private var configuringProvider: GameProviderID?

    private var providerDescriptors: [GameProviderDescriptor] {
        GameProviderCatalog.descriptors.values.sorted { $0.id.rawValue < $1.id.rawValue }
    }

    var body: some View {
        SettingsForm(
            readOnlyBannerText: app.isFailoverManagedNode
                ? "Game Tracking settings sync from the active Primary. Companion apps, expression providers and the GitHub token are local to this Mac."
                : nil
        ) {
            Section("Companion Apps") {
                ForEach(CompanionApp.allCases) { companion in
                    IntegrationRow(
                        title: companion.rawValue,
                        subtitle: companion.summary,
                        icon: IntegrationIcon(asset: companion.icon),
                        status: status(for: companion)
                    ) {
                        editingApp = companion
                    }
                }
            }

            Section("Game Tracking") {
                ForEach(providerDescriptors, id: \.id) { descriptor in
                    IntegrationRow(
                        title: descriptor.id.displayName,
                        subtitle: descriptor.tagline,
                        icon: IntegrationIcon(provider: descriptor),
                        status: app.integrationStatus(for: descriptor.id)
                    ) {
                        configuringProvider = descriptor.id
                    }
                }
            }
            .preferencesCardDisabled(when: app.isFailoverManagedNode)

            ExpressionProviderSettings()

            Section("Patchy") {
                IntegrationRow(
                    title: "GitHub",
                    subtitle: "Use a personal access token for higher release and commit check limits.",
                    icon: IntegrationIcon(symbol: "chevron.left.forwardslash.chevron.right"),
                    status: hasGitHubToken ? .enabled : .notConfigured
                ) {
                    editingGitHub = true
                }
            }
        }
        .task { hasGitHubToken = await app.patchyGitHub.configured }
        .sheet(isPresented: $editingGitHub) {
            PatchyGitHubSheet(github: app.patchyGitHub, configured: $hasGitHubToken)
        }
        .sheet(item: $editingApp) { companion in
            switch companion {
            case .highlighter:
                HighlighterConfigurationSheet(draft: app.highlighter.settings)
            case .swiftMiner:
                SwiftMinerPairingSheet()
            }
        }
        .sheet(item: $configuringProvider) { providerID in
            if let descriptor = GameProviderCatalog.descriptor(for: providerID) {
                GameProviderConfigurationSheet(
                    descriptor: descriptor,
                    connection: app.settings.gameProviders[providerID],
                    onCancel: { configuringProvider = nil },
                    onConnect: { connection in
                        app.applyGameProviderConnection(connection, for: providerID)
                        configuringProvider = nil
                    }
                )
            }
        }
    }

    private func status(for companion: CompanionApp) -> IntegrationConnectionStatus {
        switch companion {
        case .swiftMiner:
            return .companionApp(isPaired: app.settings.swiftMiner.isPaired, isEnabled: app.settings.swiftMiner.enabled)
        case .highlighter:
            let settings = app.highlighter.settings
            guard settings.configured else { return .notConfigured }
            guard settings.active else { return .disabled }
            guard app.status == .running, app.shouldProcessPrimaryGatewayActions else { return .notConnected }
            guard app.availableTextChannelsByServer[settings.guildID]?.contains(where: { $0.id == settings.channelID }) == true,
                  !settings.quotes || (app.settings.commandsEnabled && app.settings.slashCommandsEnabled)
            else { return .setupRequired }
            if app.highlighterIssue != nil { return .connectionFailed }
            guard settings.notify, app.highlighterChecked else { return .enabled }
            return .connected
        }
    }
}

// MARK: - Shared presentation

struct IntegrationIcon: View {
    private let asset: String?
    private let symbol: String

    init(symbol: String) {
        asset = nil
        self.symbol = symbol
    }

    init(asset: String) {
        self.asset = asset
        symbol = ""
    }

    init(provider: GameProviderDescriptor) {
        asset = provider.logoAsset
        symbol = provider.symbolName
    }

    var body: some View {
        Group {
            if let asset {
                Image(asset)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else {
                Image(systemName: symbol).resizable().scaledToFit().foregroundStyle(.tint)
            }
        }
        .accessibilityHidden(true)
    }
}

struct IntegrationRow: View {
    let title: String
    let subtitle: String
    let icon: IntegrationIcon
    let status: IntegrationConnectionStatus
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                icon.frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.medium))
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                IntegrationStatusLabel(status: status)
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isHovering ? .secondary : .tertiary)
            }
            .frame(minHeight: 38)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .background(.primary.opacity(isHovering ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        // Extend the hit target into the insets supplied by ConsoleFormStyle.
        .padding(.horizontal, -12)
        .padding(.vertical, -7)
        .accessibilityLabel(title)
        .accessibilityValue(status.label)
        .accessibilityHint("Opens \(title) settings")
    }
}

struct IntegrationStatusLabel: View {
    let status: IntegrationConnectionStatus

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: status.symbolName)
                .font(.caption)
                .foregroundStyle(status.tint)
                .accessibilityHidden(true)
            Text(status.label)
                .font(.callout)
                .foregroundStyle(status.needsAttention ? .primary : .secondary)
        }
        .fixedSize()
    }
}

/// Keep the identity and actions visible while long settings forms scroll.
struct IntegrationSheet<Content: View, Actions: View>: View {
    let title: String
    let subtitle: String
    let icon: IntegrationIcon
    var height: CGFloat = 440
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                icon.frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            Divider()
            Form { content }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .toggleStyle(.switch)
                .padding(.horizontal, 4)
            Divider()
            HStack(spacing: 10) {
                Spacer()
                actions
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 540, height: height)
    }
}

// MARK: - Patchy

private struct PatchyGitHubSheet: View {
    let github: PatchyGitHub
    @Binding var configured: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var saving = false
    @State private var confirmingRemoval = false
    @State private var issue: String?

    var body: some View {
        IntegrationSheet(
            title: "GitHub",
            subtitle: "Patchy can check public repositories without a token. Adding one raises the hourly request limit.",
            icon: IntegrationIcon(symbol: "chevron.left.forwardslash.chevron.right"),
            height: 400
        ) {
            Section {
                SecureField("Personal access token", text: $draft, prompt: Text(configured ? "Enter a replacement token" : "Enter a token"))
                    .onChange(of: draft) { issue = nil }
                Link("Create a fine-grained token on GitHub", destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
            } footer: {
                Text("Choose Public repositories (read-only). Patchy can post updates from any repository the token can read to Discord. The token stays in this Mac’s Keychain.")
            }
            if let issue {
                Text(issue).foregroundStyle(.red).accessibilityLabel("Error. \(issue)")
            }
        } actions: {
            if configured {
                Button("Remove Token…", role: .destructive) { confirmingRemoval = true }
                    .confirmationDialog("Remove the GitHub token from this Mac?", isPresented: $confirmingRemoval) {
                        Button("Remove Token", role: .destructive) { apply(remove: true) }
                    } message: {
                        Text("Patchy will return to anonymous checks for public repositories.")
                    }
                Spacer()
            }
            if saving { ProgressView().controlSize(.small) }
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Verify and Save") { apply(remove: false) }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
    }

    private func apply(remove: Bool) {
        saving = true
        issue = nil
        Task {
            defer { saving = false }
            do {
                if remove { try await github.remove() } else { try await github.save(draft) }
                configured = !remove
                draft = ""
                dismiss()
            } catch {
                issue = error.localizedDescription
            }
        }
    }
}

// MARK: - Highlighter

private struct HighlighterConfigurationSheet: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var draft: HighlighterSettings
    @State private var checking = false
    @State private var result: String?
    @State private var replyKey = ""

    private var channels: [GuildTextChannel] {
        app.availableTextChannelsByServer[draft.guildID] ?? []
    }

    private var validDestination: Bool {
        app.connectedServers[draft.guildID] != nil && channels.contains { $0.id == draft.channelID }
    }

    var body: some View {
        IntegrationSheet(
            title: CompanionApp.highlighter.rawValue,
            subtitle: "These settings apply when this Mac controls Discord.",
            icon: IntegrationIcon(asset: CompanionApp.highlighter.icon),
            height: 690
        ) {
            Section("Discord Destination") {
                Picker("Server", selection: $draft.guildID) {
                    Text("Choose a server").tag("")
                    ForEach(app.connectedServers.keys.sorted(), id: \.self) { id in
                        Text(app.connectedServers[id] ?? id).tag(id)
                    }
                    if !draft.guildID.isEmpty && app.connectedServers[draft.guildID] == nil {
                        Text("Unavailable server").tag(draft.guildID)
                    }
                }
                .onChange(of: draft.guildID) { draft.channelID = "" }
                Picker("Text channel", selection: $draft.channelID) {
                    Text("Choose a channel").tag("")
                    ForEach(channels) { Text("#\($0.name)").tag($0.id) }
                    if !draft.channelID.isEmpty && !channels.contains(where: { $0.id == draft.channelID }) {
                        Text("Unavailable channel").tag(draft.channelID)
                    }
                }
                .disabled(channels.isEmpty)
                if app.connectedServers.isEmpty {
                    Text("Connect SwiftBot to Discord to choose a server.").foregroundStyle(.secondary)
                } else if (draft.notify || draft.quotes || draft.syncReplies == true) && !validDestination {
                    Text("Choose an available server and channel to save.").foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle("Announce new reels and montages", isOn: $draft.notify)
                TextField("Server address", text: $draft.server, prompt: Text("http://192.168.1.10:8798"))
                    .autocorrectionDisabled()
                    .disabled(checking)
                    .onChange(of: draft.server) { result = nil }
                if draft.jobsURL == nil {
                    Text("Use HTTP with a private IPv4 address and port. Omit paths and credentials.")
                        .foregroundStyle(.orange)
                }
                HStack {
                    Button(checking ? "Checking…" : "Check Highlighter", action: checkServer)
                        .disabled(checking || draft.jobsURL == nil)
                    if checking {
                        ProgressView().controlSize(.small)
                    } else if let message = result ?? (draft.server == app.highlighter.settings.server ? app.highlighterIssue : nil) {
                        Text(message).font(.callout).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Reel Announcements")
            } footer: {
                Text("Use port 8797 on this Mac or Highlighter’s trusted network address. SwiftBot checks about once a minute. Highlighter handles video uploads.")
            }

            Section {
                Toggle("Allow administrators to export quotes", isOn: $draft.quotes)
                if draft.quotes {
                    Toggle("Include author display names", isOn: $draft.credit)
                    if !app.settings.commandsEnabled || !app.settings.slashCommandsEnabled {
                        Text("Enable commands and slash commands to export quotes.").foregroundStyle(.orange)
                    }
                }
            } header: {
                Text("Message Quotes")
            } footer: {
                Text("In the selected channel, choose Apps → Export to Highlighter on a message. Review the quote and enter a source time to receive private JSON for a reel.")
            }
            Section {
                Toggle("Sync Discord replies", isOn: Binding(
                    get: { draft.syncReplies == true }, set: { draft.syncReplies = $0 }))
                if draft.syncReplies == true {
                    TextField("Highlighter reply address", text: Binding(
                        get: { draft.replyServer ?? "http://127.0.0.1:8797" }, set: { draft.replyServer = $0 }))
                        .autocorrectionDisabled()
                    SecureField("Highlighter pairing key", text: $replyKey)
                    Toggle("Suggest messages posted within three minutes", isOn: Binding(
                        get: { draft.nearbyReplies == true }, set: { draft.nearbyReplies = $0 }))
                    Toggle("Include Discord names and avatars", isOn: Binding(
                        get: { draft.replyCredit == true }, set: { draft.replyCredit = $0 }))
                    if let sync = app.highlighterLastReplySync, draft.channelID == app.highlighter.settings.channelID,
                       draft.guildID == app.highlighter.settings.guildID, draft.replyURL == app.highlighter.settings.replyURL {
                        LabeledContent("Last successful sync", value: sync.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let issue = app.highlighterReplyIssue {
                        Text(issue).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Reply Sync and Commands")
            } footer: {
                Text("Choose the webhook’s channel and use a key from Highlighter → Publishing. Use port 8797 on this Mac or the HTTPS address on another Mac. Administrators can use /highlighter in any channel in the selected server.")
            }
        } actions: {
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save") {
                if app.configureHighlighter(draft, replyKey: replyKey.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    dismiss()
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(checking || (draft.notify && draft.jobsURL == nil)
                || ((draft.notify || draft.quotes || draft.syncReplies == true) && !validDestination)
                || (draft.syncReplies == true && draft.replyURL == nil))
        }
    }

    private func checkServer() {
        checking = true
        Task {
            defer { checking = false }
            do {
                let jobs = try await HighlighterJob.fetch(from: draft)
                result = "Connected. Found \(jobs.filter(\.exported).count) completed exports."
            } catch {
                result = "Check the address and trusted network access."
            }
        }
    }
}

// MARK: - Expressions

private extension ExpressionProviderHub.Status {
    var summary: String { info.kind == .emoji ? "Custom emojis" : "Soundboard clips" }

    var connection: IntegrationConnectionStatus {
        .expressionProvider(configured: configured, enabled: enabled, connected: connected)
    }
}

private struct ExpressionProviderSettings: View {
    @EnvironmentObject var app: AppModel
    typealias Status = ExpressionProviderHub.Status
    @State private var rows: [Status] = []
    @State private var editing: Status?

    var body: some View {
        Section {
            ForEach(rows) { row in
                IntegrationRow(
                    title: row.info.name,
                    subtitle: row.summary,
                    icon: IntegrationIcon(asset: row.info.logo),
                    status: row.connection
                ) {
                    editing = row
                }
            }
        } header: {
            Text("Expression Providers")
        } footer: {
            if app.clusterSnapshot.mode == .leader && rows.contains(where: \.enabled) {
                ForEach(app.clusterSnapshot.followerStates.keys.sorted(), id: \.self) { id in
                    if let peer = app.clusterSnapshot.followerStates[id], peer.mode.lowercased() == "standby" {
                        let missing = peer.missingExpressionProviders(rows.filter(\.enabled).map(\.info))
                        if missing?.isEmpty != true {
                            let detail = missing.map { "Missing " + $0.joined(separator: ", ") } ?? "Setup unknown"
                            Text("\(peer.nodeName) · \(detail) · Optional for failover")
                        }
                    }
                }
            }
        }
        .task { rows = await ExpressionProviderHub.shared.statuses() }
        .sheet(item: $editing, onDismiss: {
            Task { rows = await ExpressionProviderHub.shared.statuses() }
        }, content: { row in
            ExpressionProviderSheet(status: row)
        })
    }
}

private struct ExpressionProviderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var status: ExpressionProviderHub.Status
    @State private var key = ""
    @State private var busy = false
    @State private var feedback = ""
    @State private var confirmingRemoval = false
    private var info: ExpressionProviderInfo { status.info }
    private var hub: ExpressionProviderHub { .shared }
    private var hasDraftKey: Bool { !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        IntegrationSheet(
            title: info.name,
            subtitle: "\(status.summary) for Discord on this Mac.",
            icon: IntegrationIcon(asset: info.logo),
            height: info.keyURL == nil ? 400 : 510
        ) {
            Section {
                Toggle("Enable on this Mac", isOn: Binding(get: { status.enabled }, set: { apply(enable: $0) }))
                    .disabled(!status.enabled && !status.configured && !hasDraftKey)
                LabeledContent("Status") {
                    IntegrationStatusLabel(status: status.connection)
                }
                if info.capabilities.contains(.connectionTest) {
                    Button("Test Connection") { apply(enable: true, test: true) }
                        .disabled(!status.enabled || !key.isEmpty)
                }
            } footer: {
                Text("Configure each SwiftMesh host separately.")
            }

            if let address = info.keyURL, let url = URL(string: address) {
                Section {
                    SecureField("API Key", text: $key, prompt: Text(status.configured ? "Enter a replacement key" : "Enter your key"))
                        .onChange(of: key) { if !key.isEmpty { feedback = "" } }
                    HStack {
                        Link("Get an API key", destination: url)
                        Spacer()
                        if status.configured {
                            Button("Remove Key…", role: .destructive) { confirmingRemoval = true }
                                .confirmationDialog("Disable \(info.name) and remove its key from this Mac?", isPresented: $confirmingRemoval) {
                                    Button("Remove Key", role: .destructive) { apply(enable: false, remove: true) }
                                    Button("Cancel", role: .cancel) {}
                                }
                        }
                        Button("Save Key") { apply(enable: status.enabled) }.disabled(!hasDraftKey)
                    }
                }
            }

            Section {
                HStack {
                    if let url = URL(string: info.docs) { Link("Provider Website", destination: url) }
                    Spacer()
                    if let url = URL(string: info.terms) { Link("Usage Terms", destination: url) }
                }
            } footer: {
                Text(info.notice)
            }
        } actions: {
            if busy {
                ProgressView().controlSize(.small)
            } else if !feedback.isEmpty {
                Text(feedback)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .disabled(busy)
        .interactiveDismissDisabled(busy)
    }

    private func apply(enable: Bool, remove: Bool = false, test: Bool = false) {
        busy = true
        feedback = ""
        Task {
            defer { busy = false }
            do {
                if test {
                    try await hub.test(info.id)
                    feedback = "Connected"
                } else {
                    try await hub.configure(info.id, enable: enable, key: key.trimmingCharacters(in: .whitespacesAndNewlines), remove: remove)
                    key = ""
                    feedback = remove ? "Key removed" : "Saved"
                }
            } catch {
                feedback = test ? (error as? DiscoveryFailure)?.message ?? "Connection failed." : "Check the API key and Keychain access."
            }
            if let current = await hub.statuses().first(where: { $0.id == info.id }) { status = current }
        }
    }
}
