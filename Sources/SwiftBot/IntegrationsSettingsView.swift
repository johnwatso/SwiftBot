import SwiftUI

/// Settings › Integrations.
///
/// This page is an overview, not a configuration surface: it answers what
/// SwiftBot can connect to, what is connected, and what needs attention.
/// Credentials, pairing, and advanced options all live in per-integration
/// sheets, so adding a Game Tracking provider is a `GameProviderCatalog`
/// entry rather than a redesign.
struct IntegrationsSettingsView: View {
    @EnvironmentObject var app: AppModel

    @State private var configuringProvider: GameProviderID?
    @State private var isConfiguringHighlighter = false
    @State private var isConfiguringSwiftMiner = false

    private var providerDescriptors: [GameProviderDescriptor] {
        GameProviderCatalog.descriptors.values.sorted { $0.id.rawValue < $1.id.rawValue }
    }

    var body: some View {
        SettingsForm(
            readOnlyBannerText: app.isFailoverManagedNode
                ? "Game Tracking settings sync from the active Primary. Companion-app pairing belongs to this Mac."
                : nil
        ) {
            IntegrationSection(title: "Game Tracking") {
                ForEach(providerDescriptors, id: \.id) { descriptor in
                    IntegrationRow(
                        title: descriptor.id.displayName,
                        subtitle: descriptor.tagline,
                        status: app.integrationStatus(for: descriptor.id),
                        icon: { IntegrationSymbolIcon(systemName: descriptor.symbolName) },
                        action: { configuringProvider = descriptor.id }
                    )
                }
            }
            .preferencesCardDisabled(when: app.isFailoverManagedNode)

            ExpressionProviderSettings()

            IntegrationSection(title: "Companion Apps") {
                IntegrationRow(
                    title: "SwiftMiner",
                    subtitle: "Mining events and account notifications",
                    status: .companionApp(
                        isPaired: app.settings.swiftMiner.isPaired,
                        isEnabled: app.settings.swiftMiner.enabled
                    ),
                    icon: { SwiftMinerArtworkView(size: 28) },
                    accessory: { swiftMinerEnableToggle },
                    action: { isConfiguringSwiftMiner = true }
                )
                IntegrationRow(
                    title: "Highlighter",
                    subtitle: "Reel notifications and Discord quotes",
                    status: highlighterStatus,
                    icon: { IntegrationSymbolIcon(systemName: "film.stack") },
                    action: { isConfiguringHighlighter = true }
                )
            }
        }
        .onAppear {
            if app.settings.swiftMiner.enabled {
                app.cacheSwiftMinerArtworkIfNeeded()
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
        .sheet(isPresented: $isConfiguringHighlighter) {
            HighlighterConfigurationSheet(draft: app.highlighter.settings)
        }
        .sheet(isPresented: $isConfiguringSwiftMiner) {
            SwiftMinerPairingSheet(onDone: { isConfiguringSwiftMiner = false })
        }
    }

    private var highlighterStatus: IntegrationConnectionStatus {
        let settings = app.highlighter.settings
        guard settings.configured else { return .notConfigured }
        guard settings.active, app.status == .running, app.shouldProcessPrimaryGatewayActions else { return .notConnected }
        guard app.availableTextChannelsByServer[settings.guildID]?.contains(where: { $0.id == settings.channelID }) == true,
              !settings.quotes || (app.settings.commandsEnabled && app.settings.slashCommandsEnabled)
        else { return .setupRequired }
        if app.highlighterIssue != nil { return .connectionFailed }
        if settings.notify && !app.highlighterChecked { return .notConnected }
        return .connected
    }

    /// Only meaningful once a pairing bundle has been applied — before that
    /// there are no credentials to switch on, so no toggle is shown.
    @ViewBuilder
    private var swiftMinerEnableToggle: some View {
        if app.settings.swiftMiner.isPaired {
            Toggle("Enable SwiftMiner integration", isOn: Binding(
                get: { app.settings.swiftMiner.enabled },
                set: { app.settings.swiftMiner.enabled = $0 }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
    }
}

private struct HighlighterConfigurationSheet: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var draft: HighlighterSettings
    @State private var checking = false
    @State private var result: String?

    private var channels: [GuildTextChannel] {
        app.availableTextChannelsByServer[draft.guildID] ?? []
    }

    private var validDestination: Bool {
        app.connectedServers[draft.guildID] != nil && channels.contains { $0.id == draft.channelID }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                IntegrationSymbolIcon(systemName: "film.stack")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Highlighter").font(.title3.weight(.semibold))
                    Text("These settings apply to this Mac when it owns Discord output.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)
            Divider()
            Form {
                Section("Discord destination") {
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
                    }
                }
                Section {
                    Toggle("Announce new reels and montages", isOn: $draft.notify)
                    TextField("Highlighter server", text: $draft.server, prompt: Text("http://192.168.1.10:8798"))
                        .autocorrectionDisabled()
                        .disabled(checking)
                        .onChange(of: draft.server) { result = nil }
                    if draft.jobsURL == nil {
                        Text("Enter an HTTP address with a private IPv4 address and port, without a path or credentials.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    HStack {
                        Button(checking ? "Checking…" : "Check Highlighter") {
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
                        .disabled(checking || draft.jobsURL == nil)
                        if let message = result ?? app.highlighterIssue {
                            Text(message).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("Use Highlighter’s trusted network address on your LAN or port 8797 on this Mac. SwiftBot checks about once a minute. Highlighter handles video uploads.")
                }
                Section {
                    Toggle("Allow administrators to export quotes", isOn: $draft.quotes)
                    if draft.quotes {
                        Toggle("Include author display names", isOn: $draft.credit)
                        if !app.settings.commandsEnabled || !app.settings.slashCommandsEnabled {
                            Text("Enable commands and slash commands to use this action.").foregroundStyle(.orange)
                        }
                    }
                } footer: {
                    Text("In the selected channel, use Apps → Export to Highlighter on a message. Review the quote and enter a source time to receive private JSON for a reel.")
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    app.configureHighlighter(draft)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(checking || draft.jobsURL == nil || ((draft.notify || draft.quotes) && !validDestination))
            }
            .padding(16)
        }
        .frame(width: 540, height: 600)
    }
}

// MARK: - Components

/// One grouped section of the Integrations overview: a titled header with a
/// short explanatory subtitle, wrapping compact integration rows.
struct IntegrationSection<Content: View>: View {
    let title: String
    private let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        Section {
            content
        } header: {
            Text(title)
        }
    }
}

/// Compact row for a single integration: icon, name, description, status, an
/// optional live control, and a disclosure indicator into its sheet.
struct IntegrationRow<Icon: View, Accessory: View>: View {
    private let title: String
    private let subtitle: String
    private let status: IntegrationConnectionStatus
    private let icon: Icon
    private let accessory: Accessory
    private let action: () -> Void

    @State private var isHovering = false

    init(
        title: String,
        subtitle: String,
        status: IntegrationConnectionStatus,
        @ViewBuilder icon: () -> Icon,
        @ViewBuilder accessory: () -> Accessory,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.status = status
        self.icon = icon()
        self.accessory = accessory()
        self.action = action
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: action) {
                HStack(spacing: 10) {
                    icon
                        .frame(width: 28, height: 28)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 12)

                    IntegrationStatusLabel(status: status)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title), \(status.label)")
            .accessibilityHint("Opens \(title) configuration")

            accessory

            Button(action: action) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(isHovering ? 0.055 : 0))
        )
        .padding(.horizontal, -6)
        .onHover { isHovering = $0 }
    }
}

extension IntegrationRow where Accessory == EmptyView {
    init(
        title: String,
        subtitle: String,
        status: IntegrationConnectionStatus,
        @ViewBuilder icon: () -> Icon,
        action: @escaping () -> Void
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            status: status,
            icon: icon,
            accessory: { EmptyView() },
            action: action
        )
    }
}

/// Restrained status pill: one symbol, one word or two, one colour.
struct IntegrationStatusLabel: View {
    let status: IntegrationConnectionStatus

    var body: some View {
        Label(status.label, systemImage: status.symbolName)
            .labelStyle(.titleAndIcon)
            .imageScale(.small)
            .font(.caption)
            .foregroundStyle(status.tint)
            .fixedSize()
    }
}

/// Tinted glyph tile for an integration that ships no artwork of its own.
struct IntegrationSymbolIcon: View {
    let systemName: String
    var tint: Color = .accentColor

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(tint.opacity(0.14))
            .overlay {
                Image(systemName: systemName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(tint)
            }
    }
}

private struct ExpressionProviderSettings: View {
    @EnvironmentObject var app: AppModel
    typealias Status = ExpressionProviderHub.Status
    @State private var rows: [Status] = []
    @State private var editing: Status?

    var body: some View {
        IntegrationSection(title: "Expression Providers") {
            ForEach(rows) { row in
                IntegrationRow(
                    title: row.info.name,
                    subtitle: (row.info.kind == .emoji ? "Custom emojis" : "Soundboard clips") + (row.enabled ? " · Enabled" : " · Disabled"),
                    status: connection(row),
                    icon: { Image(row.info.logo).resizable().scaledToFit().frame(width: 26, height: 26) },
                    action: { editing = row }
                )
            }
            if app.clusterSnapshot.mode == .leader && rows.contains(where: \.enabled) {
                ForEach(app.clusterSnapshot.followerStates.keys.sorted(), id: \.self) { id in
                    if let peer = app.clusterSnapshot.followerStates[id], peer.mode.lowercased() == "standby" {
                        let missing = peer.missingExpressionProviders(rows.filter(\.enabled).map(\.info))
                        if missing?.isEmpty != true {
                            let detail = missing.map { "Missing " + $0.joined(separator: ", ") } ?? "Setup unknown"
                            Text("\(peer.nodeName) · \(detail) · Optional for failover")
                                .font(.callout).foregroundStyle(.secondary)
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

    private func connection(_ row: Status) -> IntegrationConnectionStatus {
        guard row.configured else { return .notConfigured }
        guard row.enabled, let connected = row.connected else { return .notConnected }
        return connected ? .connected : .connectionFailed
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

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Image(info.logo).resizable().scaledToFit().frame(width: 28, height: 28)
                Text(info.name).font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Form {
                Section {
                    if let address = info.keyURL, let url = URL(string: address) {
                        SecureField(status.configured ? "Replace API key" : "API key", text: $key)
                        HStack {
                            Link("Get an API key", destination: url)
                            Spacer()
                            if status.configured {
                                Button("Remove key", role: .destructive) { confirmingRemoval = true }
                                    .confirmationDialog("Disable this provider and remove its key from this Mac?", isPresented: $confirmingRemoval) {
                                        Button("Remove key", role: .destructive) { apply(enable: false, remove: true) }
                                    }
                            }
                            Button("Save key") { apply(enable: status.enabled) }.disabled(key.isEmpty)
                        }
                    }
                    Toggle("Enable on this Mac", isOn: Binding(get: { status.enabled }, set: { apply(enable: $0) }))
                        .disabled(!status.enabled && !status.configured && key.isEmpty)
                    if info.capabilities.contains(.connectionTest) {
                        HStack {
                            Button("Test connection") { apply(enable: true, test: true) }
                                .disabled(!status.enabled || !key.isEmpty)
                            if busy { ProgressView().controlSize(.small) }
                            Text(feedback).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("Settings stay on this Mac. Configure each SwiftMesh host separately.")
                }
                Section {
                    HStack {
                        if let url = URL(string: info.docs) { Link("API documentation", destination: url) }
                        Spacer()
                        if let url = URL(string: info.terms) { Link("Usage terms", destination: url) }
                    }
                    Text(info.notice).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .padding()
        .frame(width: 480, height: info.keyURL == nil ? 360 : 440)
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
