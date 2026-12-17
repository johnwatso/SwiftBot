import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Scroll targets on the Web Interface page.
enum WebUISectionID {
    static let adminWebUI = "webui.adminWebUI"
    static let internetAccess = "webui.internetAccess"
    static let authentication = "webui.authentication"
}

struct WebUIPreferencesView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        SettingsForm(
            readOnlyBannerText: app.isFailoverManagedNode
                ? "This Mac keeps its own website, tunnel and local sign-in. Discord sign-in and access policy sync from the active Primary."
                : nil
        ) {
            Section {
                AdminWebServerConfigurationSection()
            } header: {
                ConsoleSectionHeader(title: "Admin Web UI")
                    .id(WebUISectionID.adminWebUI)
            }

            Section {
                LocalNetworkConfigurationSection()
            } header: {
                ConsoleSectionHeader(title: "Local Network")
            }

            Section {
                InternetAccessConfigurationSection()
            } header: {
                ConsoleSectionHeader(title: "Internet Access")
                .id(WebUISectionID.internetAccess)
            }

            Section {
                AdminWebAuthenticationSection()
            } header: {
                ConsoleSectionHeader(title: "Authentication")
                .id(WebUISectionID.authentication)
            }
        }
    }
}

struct AdminWebServerConfigurationSection: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.consolePageScroll) private var scroll
    @State private var isAdvancedExpanded = false
    @State private var showRequireHTTPSDisableConfirm = false

    private var hasAnyAuthConfigured: Bool {
        let s = app.settings.adminWebUI
        func configured(_ p: OAuthProviderSettings) -> Bool {
            p.enabled
                && !p.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !p.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let localReady = s.localAuthEnabled
            && !s.localAuthUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !s.localAuthPassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return configured(s.discordOAuth)
            || localReady
    }

    private var isHTTPSConfigured: Bool {
        app.settings.adminWebUI.internetAccessEnabled || app.settings.adminWebUI.httpsEnabled
            || app.settings.adminWebUI.proxyHTTPSOrigin != nil
    }

    // Rows, not a stack: each becomes its own row in the section card.
    var body: some View {
        ConsoleSettingRow(
            title: "Admin Web UI",
            symbol: "globe",
            subtitle: "Manage this Mac’s dashboard, sign-in and network access.",
            status: ("Always on", .healthy)
        ) {
            EmptyView()
        }

        authenticationRow

        requireHTTPSRow

        if !app.settings.adminWebUI.reverseProxyEnabled {
            ConsoleDisclosureRow(
                title: "Advanced Options",
                symbol: "gearshape",
                isExpanded: $isAdvancedExpanded
            )
            .onAppear {
                isAdvancedExpanded = !app.settings.adminWebUI.publicBaseURL
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }

        if isAdvancedExpanded || app.settings.adminWebUI.reverseProxyEnabled {
            let ui = app.settings.adminWebUI
            let placeholder = ui.reverseProxyEnabled ? ui.proxyHTTPSOrigin ?? "https://example.com" : "https://example.com"
            ConsoleSettingRow(
                title: "Public Base URL",
                symbol: "link",
                subtitle: ui.reverseProxyEnabled
                    ? "Enter your proxy’s HTTPS address or leave blank to use the configured hostname."
                    : "For a custom HTTPS proxy, turn on Reverse Proxy under Local Network."
            ) {
                TextField("Public Base URL", text: $app.settings.adminWebUI.publicBaseURL, prompt: Text(placeholder))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
            }
            .transition(.opacity)
        }
    }

    private var authenticationRow: some View {
        ConsoleSettingRow(
            title: "Authentication",
            symbol: hasAnyAuthConfigured ? "person.badge.key" : "exclamationmark.triangle.fill",
            symbolTint: hasAnyAuthConfigured ? .secondary : .orange,
            subtitle: hasAnyAuthConfigured ? nil : "Add a Discord OAuth client before sharing the Web Interface.",
            status: hasAnyAuthConfigured
                ? ("Sign-in is set up", .healthy)
                : ("No sign-in method configured", .warning)
        ) {
            Button {
                scroll(WebUISectionID.authentication)
            } label: {
                Label("Configure", systemImage: "chevron.right")
                    .labelStyle(TrailingIconLabelStyle())
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
        }
    }

    private var requireHTTPSRow: some View {
        let requireHTTPS = app.settings.adminWebUI.requireHTTPS
        // Off and nothing to protect with yet: it can't be turned on.
        let isUnavailable = !requireHTTPS && !isHTTPSConfigured
        let subtitle: String
        var status: (text: String, health: ServiceHealth)?
        if isUnavailable {
            subtitle = "Set up HTTPS access or enter an HTTPS Public Base URL first."
        } else if requireHTTPS && !isHTTPSConfigured {
            subtitle = "Set up HTTPS access, enter an HTTPS Public Base URL, or turn this off."
            status = ("HTTPS isn't set up, so the Web UI won't start", .warning)
        } else {
            subtitle = "Require HTTPS for network access. Proxies can forward HTTP over loopback on this Mac."
        }

        return ConsoleSettingRow(
            title: "Require HTTPS",
            symbol: "lock",
            subtitle: subtitle,
            status: status
        ) {
            ConsoleRowSwitch(title: "Require HTTPS", isOn: Binding(
                get: { requireHTTPS },
                set: { newValue in
                    if newValue {
                        // Enabling is always safe — apply immediately.
                        app.settings.adminWebUI.requireHTTPS = true
                    } else {
                        // Disabling weakens security; defer until the operator
                        // confirms in the alert below.
                        showRequireHTTPSDisableConfirm = true
                    }
                }
            ))
            .disabled(isUnavailable)
        }
        .help("Only this app can change this; the Web UI can't turn off its own protection.")
        .alert("Disable HTTPS requirement?", isPresented: $showRequireHTTPSDisableConfirm) {
            Button("Cancel", role: .cancel) {
                // No-op: the binding never wrote `false`, so the toggle
                // visually snaps back to ON on its own.
            }
            Button("Disable", role: .destructive) {
                app.settings.adminWebUI.requireHTTPS = false
            }
        } message: {
            Text("Turning this off allows the Admin Web UI to serve over plain HTTP if HTTPS isn't configured. Credentials and session cookies would be visible on the network. Only disable this if you've intentionally moved the admin panel behind a VPN, reverse proxy, or another TLS terminator.")
        }
    }
}

/// "Configure ›": the title first, the glyph after it.
private struct LocalNetworkConfigurationSection: View {
    @EnvironmentObject private var app: AppModel
    @State private var dnsStatus: (text: String, health: ServiceHealth)?
    @State private var dnsRefresh = 0

    private var settings: AdminWebUISettings { app.settings.adminWebUI }
    private var ready: Bool { !settings.normalizedHostname.isEmpty && !settings.cloudflareAPIToken.isEmpty }
    private var status: (text: String, health: ServiceHealth) {
        guard settings.localNetworkEnabled else { return ("Off", .disabled) }
        if let error = app.localWebError { return (error, .error) }
        if let route = app.localWebRoute { return ("Listening on \(route.address):443", .healthy) }
        return ("Preparing HTTPS…", .pending)
    }

    var body: some View {
        ConsoleSettingRow(
            title: "Reverse Proxy", symbol: "arrow.triangle.swap",
            subtitle: "Your proxy handles certificates and port 443. Forward requests to this Mac with X-Forwarded-Proto set to https."
        ) {
            ConsoleRowSwitch(title: "Reverse Proxy", isOn: $app.settings.adminWebUI.reverseProxyEnabled)
        }
        if settings.reverseProxyEnabled {
            ConsoleSettingRow(
                title: "Proxy upstream", symbol: "network",
                subtitle: settings.localSwiftMinerEnabled
                    ? "Route SwiftMiner separately in your proxy. Direct HTTPS settings are paused."
                    : "Direct HTTPS settings are paused until you turn off Reverse Proxy.",
                status: settings.proxyHTTPSOrigin == nil
                    ? ("Enter an HTTPS Public Base URL above", .warning)
                    : (app.adminWebOriginListening ? ("Loopback listening", .healthy) : ("Waiting for loopback", .pending))
            ) {
                Text("http://127.0.0.1:38888").textSelection(.enabled)
            }
        } else {
            directAccessRows
        }
    }

    @ViewBuilder
    private var directAccessRows: some View {
        ConsoleSettingRow(
            title: "Local Network Access", symbol: "network",
            subtitle: ready
                ? "Use https://\(settings.normalizedHostname) at home. SwiftBot manages a Let’s Encrypt certificate using Cloudflare DNS."
                : "Add a Cloudflare token and choose a hostname under Internet Access. The tunnel can stay off.",
            status: status
        ) {
            ConsoleRowSwitch(title: "Local Network Access", isOn: $app.settings.adminWebUI.localNetworkEnabled)
                .disabled(!ready && !settings.localNetworkEnabled)
        }
        if settings.localNetworkEnabled {
            if let miner = app.registeredLocalMiner {
                ConsoleSettingRow(
                    title: "SwiftMiner Dashboard", symbol: "desktopcomputer",
                    subtitle: "Include https://\(miner.hostname) on this Mac’s HTTPS listener."
                ) {
                    ConsoleRowSwitch(title: "SwiftMiner Dashboard", isOn: $app.settings.adminWebUI.localSwiftMinerEnabled)
                }
            } else if app.settings.swiftMiner.isPaired {
                ConsoleSettingRow(title: "SwiftMiner Dashboard", symbol: "desktopcomputer",
                                  subtitle: "Register SwiftMiner’s dashboard on this Mac’s SwiftBot tunnel to include it here.") {
                    EmptyView()
                }
            }
            if let route = app.localWebRoute {
                let names = route.hostnames.joined(separator: " and ")
                ConsoleSettingRow(
                    title: "Home DNS", symbol: "house",
                    subtitle: "Point \(names) to \(route.address) in your home DNS. Reserve this address on your router. Keep public DNS on Cloudflare.",
                    status: dnsStatus
                ) {
                    HStack {
                        Button("Check DNS") { dnsRefresh += 1 }
                        Button("Copy IP") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(route.address, forType: .string)
                        }
                    }
                }
                .task(id: "\(names)-\(route.address)-\(dnsRefresh)") {
                    dnsStatus = ("Checking DNS on this Mac…", .pending)
                    let missing = await Task.detached(priority: .utility) { route.unresolvedNames() }.value
                    guard !Task.isCancelled else { return }
                    dnsStatus = missing.isEmpty
                        ? ("This Mac resolves the dashboard locally", .healthy)
                        : ("Check home DNS for " + missing.joined(separator: ", "), .warning)
                }
            }
        }
    }
}

struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon
                .font(.caption.weight(.semibold))
        }
    }
}

/// The last Cloudflare token this session verified, and its zones.
@MainActor
private enum CloudflareTokenCheckCache {
    private static var token: String?
    private static var cachedZones: [CloudflareDNSProvider.ZoneSummary] = []

    static func zones(for token: String) -> [CloudflareDNSProvider.ZoneSummary]? {
        token == self.token ? cachedZones : nil
    }

    static func store(_ zones: [CloudflareDNSProvider.ZoneSummary], for token: String) {
        self.token = token
        cachedZones = zones
    }
}

struct InternetAccessConfigurationSection: View {
    @EnvironmentObject var app: AppModel
    @State private var isEnabling = false
    @State private var isDisabling = false
    @State private var setupFeedback: InternetAccessFeedback?
    @State private var setupProgress: InternetAccessSetupProgress?
    @State private var lastError: Error?
    @State private var showingReRunSetupConfirmation = false
    @State private var showingNonPrimaryWarning = false
    @State private var showingSetupStatusWindow = false

    // Cloudflare account state (transient — zones are reloaded from the saved token)
    @State private var availableZones: [CloudflareDNSProvider.ZoneSummary] = []
    @State private var isVerifyingToken = false
    @State private var hasVerifiedToken = false
    @State private var tokenVerificationTask: Task<Void, Never>?
    @State private var tokenDraft = ""
    @State private var isReplacingToken = false
    @State private var tokenError: String?

    // Hostname drafts. Written straight through while Internet Access is off;
    // held back behind "Apply Changes" while it's on, because the live server
    // derives its public hostname from these settings.
    @State private var draftSubdomain = ""
    @State private var draftZoneID = ""
    @State private var isEditingSubdomain = false
    @State private var subdomainEditorDraft = ""

    // MARK: Derived state

    private var settings: AdminWebUISettings { app.settings.adminWebUI }

    private var isBusy: Bool { isEnabling || isDisabling }

    private var isInternetAccessActive: Bool {
        settings.internetAccessEnabled && app.adminWebPublicAccessStatus.isEnabled
    }

    private var hasSavedToken: Bool {
        !settings.cloudflareAPIToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var draftZoneName: String {
        if let zone = availableZones.first(where: { $0.id == draftZoneID }) {
            return zone.name
        }
        if !draftZoneID.isEmpty, draftZoneID == settings.selectedZoneID {
            return settings.selectedZoneName.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private var draftHostname: String {
        let subdomain = draftSubdomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let zone = draftZoneName.lowercased()
        guard !subdomain.isEmpty, !zone.isEmpty else { return "" }
        return "\(subdomain).\(zone)"
    }

    private var hasPendingHostnameChange: Bool {
        settings.internetAccessEnabled
            && (draftSubdomain != settings.subdomain || draftZoneID != settings.selectedZoneID)
    }

    private var isConfigurationComplete: Bool {
        hasSavedToken && !isReplacingToken && !draftHostname.isEmpty
    }

    private var publicURLString: String {
        if isInternetAccessActive, let url = app.adminWebPublicAccessURL() {
            return url.absoluteString
        }
        let hostname = settings.normalizedHostname
        return hostname.isEmpty ? "" : "https://\(hostname)"
    }

    private var addressPreview: String {
        draftHostname.isEmpty ? "—" : "https://\(draftHostname)"
    }

    private var statusSubtitle: (text: String, color: Color) {
        if isEnabling { return ("Setting up…", .orange) }
        if isDisabling { return ("Turning off…", .secondary) }
        if isInternetAccessActive { return ("Available at \(URL(string: publicURLString)?.host ?? publicURLString)", .secondary) }
        if settings.internetAccessEnabled { return ("Tunnel isn't running", .orange) }
        if !isConfigurationComplete { return ("Connect Cloudflare and choose an address to turn on", .secondary) }
        return ("Off", .secondary)
    }

    private var checklistItems: [CertificateManager.ValidationItem] {
        if let setupProgress {
            return setupProgress.items
        }

        if isInternetAccessActive {
            return [
                .init(id: "cloudflare-access", title: "Verify Cloudflare API", status: .success, detail: "Cloudflare authentication is ready."),
                .init(id: "cloudflare-zone", title: "Detect zone", status: .success, detail: "The hostname is associated with your Cloudflare account."),
                .init(id: "create-tunnel", title: "Detect or create tunnel", status: .success, detail: "The secure tunnel is configured."),
                .init(id: "create-dns", title: "Configure DNS route", status: .success, detail: "Traffic is routed to the tunnel."),
                .init(id: "issue-certificate", title: "Issue HTTPS certificate", status: .success, detail: "Secure communication is enabled."),
                .init(id: "enable-access", title: "Enable Internet Access", status: .success, detail: "SwiftBot is available at \(publicURLString).")
            ]
        }

        return [
            .init(id: "cloudflare-access", title: "Verify Cloudflare API", status: hasSavedToken ? .pending : .warning,
                  detail: hasSavedToken ? "Ready to verify when setup starts." : "Cloudflare authentication required."),
            .init(id: "cloudflare-zone", title: "Detect zone", status: .pending, detail: "SwiftBot will detect the matching Cloudflare zone."),
            .init(id: "create-tunnel", title: "Detect or create tunnel", status: .pending, detail: "Detected or created during setup."),
            .init(id: "create-dns", title: "Configure DNS route", status: .pending, detail: "Configured automatically during setup."),
            .init(id: "issue-certificate", title: "Issue HTTPS certificate", status: .pending, detail: "Issued automatically via Cloudflare Edge."),
            .init(id: "enable-access", title: "Enable Internet Access", status: .pending,
                  detail: isConfigurationComplete ? "Ready to enable Internet Access." : "Complete the fields above to continue.")
        ]
    }

    // MARK: Body

    var body: some View {
        enableRow
            .alert("Re-run Internet Access Setup?", isPresented: $showingReRunSetupConfirmation) {
                Button("Cancel", role: .cancel) {}
                Button("Repair Configuration") {
                    enable()
                }
                Button("Reset and Start Over", role: .destructive) {
                    reset()
                }
            } message: {
                Text("You can attempt to repair the existing configuration, or remove the configuration and start setup again. Resetting also turns off local HTTPS.")
            }
            .sheet(isPresented: $showingSetupStatusWindow) {
                InternetAccessSetupStatusWindow(
                    items: checklistItems,
                    feedback: setupFeedback,
                    isProcessing: isEnabling,
                    currentProcessingItemID: checklistItems.first(where: { $0.status == .warning })?.id
                )
                .interactiveDismissDisabled(isEnabling)
            }
            .alert("Web UI Configuration on Non-Primary Node", isPresented: $showingNonPrimaryWarning) {
                Button("Cancel", role: .cancel) { }
                Button("Continue Anyway") {
                    enable()
                }
            } message: {
                let primaryHost = app.settings.clusterLeaderAddress
                let message = "This SwiftBot instance is running as a Worker node in a SwiftMesh cluster.\n\nWeb UI configuration changes made here will NOT be synchronized to the Primary node.\n\nFor consistent configuration, it is recommended to access the Web UI through the Primary SwiftBot instance instead." // swiftlint:disable:this line_length

                if !primaryHost.isEmpty {
                    Text("\(message)\n\nPrimary node detected at: \(primaryHost)")
                } else {
                    Text(message)
                }
            }
            .onAppear {
                syncDraftsFromSettings()
                if hasSavedToken && !hasVerifiedToken {
                    // Reuse this session's result so revisiting the page
                    // doesn't re-check the token with Cloudflare each time.
                    let token = CloudflareDNSProvider.normalizedAPIToken(from: settings.cloudflareAPIToken)
                    if let zones = CloudflareTokenCheckCache.zones(for: token) {
                        availableZones = zones
                        hasVerifiedToken = true
                    } else {
                        verifySavedToken()
                    }
                }
            }
            .onDisappear {
                tokenVerificationTask?.cancel()
            }
            .onChange(of: settings.internetAccessEnabled) { _, _ in
                syncDraftsFromSettings()
            }
            .onChange(of: settings.subdomain) { _, _ in
                if !settings.internetAccessEnabled { syncDraftsFromSettings() }
            }
            .onChange(of: settings.selectedZoneID) { _, _ in
                if !settings.internetAccessEnabled { syncDraftsFromSettings() }
            }

        tokenRow

        ConsoleSettingRow(title: "Domain", symbol: "globe") {
            domainPicker
        }

        ConsoleSettingRow(title: "Subdomain", symbol: "character.cursor.ibeam") {
            HStack(spacing: 8) {
                Text(draftSubdomain.isEmpty ? "Not configured" : draftSubdomain)
                    .foregroundStyle(.secondary)
                Button(draftSubdomain.isEmpty ? "Add…" : "Edit…") {
                    subdomainEditorDraft = draftSubdomain
                    isEditingSubdomain = true
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .accessibilityLabel("Edit subdomain")
                .disabled(isBusy)
            }
        }
        .sheet(isPresented: $isEditingSubdomain) {
            subdomainEditorSheet
        }

        ConsoleSettingRow(title: "Public Address", symbol: "link") {
            addressValue
        }

        ConsoleSettingRow(
            title: "Auto-repair tunnel",
            symbol: "wrench.and.screwdriver",
            subtitle: "Restarts the tunnel if the address is unreachable for about 30 minutes."
        ) {
            ConsoleRowSwitch(title: "Auto-repair tunnel", isOn: $app.settings.adminWebUI.tunnelHealthCheckEnabled)
                .disabled(!settings.internetAccessEnabled)
        }

        if let actionRow = actionRowContent {
            actionRow
        }
    }

    // MARK: Rows

    private var subdomainEditorSheet: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("Edit Subdomain", systemImage: "globe")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Choose the name used for your public Web Interface address.")
                .foregroundStyle(.secondary)
            TextField("Subdomain", text: subdomainEditorBinding, prompt: Text(AdminWebUISettings.defaultSubdomain))
                .textFieldStyle(.roundedBorder)
            if !draftZoneName.isEmpty {
                Text("https://\(subdomainEditorDraft.isEmpty ? AdminWebUISettings.defaultSubdomain : subdomainEditorDraft).\(draftZoneName)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if settings.internetAccessEnabled {
                Text("After saving, choose Apply Changes to update the tunnel and public address.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { isEditingSubdomain = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    draftSubdomain = subdomainEditorDraft
                    lastError = nil
                    if !settings.internetAccessEnabled { commitDrafts() }
                    isEditingSubdomain = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(subdomainEditorDraft.isEmpty || subdomainEditorDraft == draftSubdomain)
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private var domainPicker: some View {
        Picker("Domain", selection: zoneSelection) {
            if availableZones.isEmpty {
                if !draftZoneName.isEmpty {
                    Text(draftZoneName).tag(draftZoneID)
                } else {
                    Text(isVerifyingToken ? "Loading…" : "None").tag("")
                }
            } else {
                if draftZoneID.isEmpty {
                    Text("Choose…").tag("")
                }
                ForEach(availableZones, id: \.id) { zone in
                    Text(zone.name).tag(zone.id)
                }
            }
        }
        .labelsHidden()
        .fixedSize()
        .disabled(availableZones.isEmpty || isBusy)
    }

    private var addressValue: some View {
            HStack(spacing: 8) {
                Text(addressPreview)
                    .foregroundStyle(draftHostname.isEmpty ? .tertiary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                if isInternetAccessActive && !hasPendingHostnameChange {
                    Button {
                        openURL()
                    } label: {
                        Image(systemName: "safari")
                    }
                    .buttonStyle(.borderless)
                    .help("Open in browser")

                    Button {
                        copyURL()
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Copy address")
                }
            }
    }

    private var enableRow: some View {
        ConsoleSettingRow(
            title: "Cloudflare Tunnel",
            brandAsset: "CloudflareLogo",
            status: (statusSubtitle.text, statusHealth)
        ) {
            ConsoleRowSwitch(title: "Cloudflare Tunnel", isOn: Binding(
                get: { settings.internetAccessEnabled },
                set: { newValue in
                    if newValue {
                        requestEnable()
                    } else {
                        stop()
                    }
                }
            ))
            .disabled(isBusy || (!settings.internetAccessEnabled && !isConfigurationComplete))
        }
    }

    /// The tunnel's state for the row's status line, in the console's colours.
    private var statusHealth: ServiceHealth {
        if isEnabling || isDisabling { return .pending }
        if isInternetAccessActive { return .healthy }
        if settings.internetAccessEnabled { return .error }
        return .disabled
    }

    private var tokenRow: some View {
        ConsoleSettingRow(
            title: "Cloudflare API Token",
            symbol: "key",
            subtitle: hasSavedToken ? "Stored in your Keychain." : "Add a token to set up Internet Access.",
            status: !isReplacingToken ? tokenError.map { ($0, .error) } : nil
        ) {
            HStack(spacing: 8) {
                if isVerifyingToken && !isReplacingToken {
                    ProgressView().controlSize(.small)
                    Text("Verifying…").foregroundStyle(.secondary)
                } else if hasVerifiedToken {
                    Label("Verified", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if hasSavedToken && tokenError != nil && !isReplacingToken {
                    Button("Retry", action: verifySavedToken)
                }
                Button(hasSavedToken ? "Replace…" : "Add…") {
                    tokenDraft = ""
                    tokenError = nil
                    isReplacingToken = true
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .disabled(isVerifyingToken || isBusy)
            }
        }
        .sheet(isPresented: $isReplacingToken, onDismiss: cancelTokenEntry) {
            tokenEntrySheet
        }
    }

    private var tokenEntrySheet: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label(hasSavedToken ? "Replace Cloudflare API Token" : "Add Cloudflare API Token", systemImage: "key.fill")
                .font(.title2.weight(.semibold))
            Text("Needs Zone › DNS › Edit and Account › Cloudflare Tunnel › Edit. [Create a token…](https://dash.cloudflare.com/profile/api-tokens)")
                .font(.callout)
                .foregroundStyle(.secondary)
            RevealableSecretField(text: $tokenDraft, placeholder: "Cloudflare API Token")
                .disabled(isVerifyingToken)
            Text("SwiftBot verifies the token before saving it to your macOS Keychain.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if let tokenError {
                Label(tokenError, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if isVerifyingToken { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) {
                    cancelTokenEntry()
                    isReplacingToken = false
                }
                .keyboardShortcut(.cancelAction)
                Button(isVerifyingToken ? "Verifying…" : "Verify & Save", action: verifyDraftToken)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isVerifyingToken || tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private func cancelTokenEntry() {
        tokenVerificationTask?.cancel()
        isVerifyingToken = false
        tokenDraft = ""
        tokenError = nil
    }

    private var actionRowContent: AnyView? {
        let showsConflict = lastError is CloudflareDNSProvider.TunnelDNSConflict && isConfigurationComplete
        let showsApply = hasPendingHostnameChange && isConfigurationComplete
        let showsRetry = settings.internetAccessEnabled && !isInternetAccessActive && !hasPendingHostnameChange
        let showsRepair = isInternetAccessActive && !hasPendingHostnameChange
        let feedback = setupFeedback

        guard !isBusy, showsConflict || showsApply || showsRetry || showsRepair || feedback != nil else {
            return nil
        }

        return AnyView(
            HStack(spacing: 8) {
                if let feedback {
                    Label(feedback.message, systemImage: feedback.status == .error ? "exclamationmark.octagon.fill" : "info.circle")
                        .font(.callout)
                        .foregroundStyle(feedback.status == .error ? .red : .secondary)
                        .lineLimit(2)
                } else if showsApply {
                    Text("Address changes take effect after setup re-runs.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if showsConflict {
                    Button("Override & Don't Warn Again") {
                        app.dismissDNSConflict(for: draftHostname)
                        commitDrafts()
                        requestEnable(forceReplaceDNS: true)
                    }
                    Button("Override DNS") {
                        commitDrafts()
                        requestEnable(forceReplaceDNS: true)
                    }
                    .buttonStyle(.borderedProminent)
                } else if showsApply {
                    Button("Revert") {
                        syncDraftsFromSettings()
                    }
                    Button("Apply Changes") {
                        commitDrafts()
                        requestEnable()
                    }
                    .buttonStyle(.borderedProminent)
                } else if showsRetry {
                    Button("Retry Setup") {
                        requestEnable()
                    }
                } else if showsRepair {
                    Button("Repair…") {
                        showingReRunSetupConfirmation = true
                    }
                }
            }
        )
    }

    // MARK: Bindings

    private var zoneSelection: Binding<String> {
        Binding(
            get: { draftZoneID },
            set: { newValue in
                draftZoneID = newValue
                lastError = nil
                if !settings.internetAccessEnabled { commitDrafts() }
            }
        )
    }

    private var subdomainEditorBinding: Binding<String> {
        Binding(
            get: { subdomainEditorDraft },
            set: { newValue in
                subdomainEditorDraft = newValue.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
            }
        )
    }

    private func syncDraftsFromSettings() {
        draftSubdomain = settings.subdomain
        draftZoneID = settings.selectedZoneID
    }

    private func commitDrafts() {
        let zoneName = draftZoneName
        app.settings.adminWebUI.subdomain = draftSubdomain
        app.settings.adminWebUI.selectedZoneID = draftZoneID
        app.settings.adminWebUI.selectedZoneName = zoneName
    }

    // MARK: Token verification

    private func verifyDraftToken() {
        let token = CloudflareDNSProvider.normalizedAPIToken(from: tokenDraft)
        guard !token.isEmpty else { return }
        verify(token: token, saveOnSuccess: true)
    }

    private func verifySavedToken() {
        let token = CloudflareDNSProvider.normalizedAPIToken(from: settings.cloudflareAPIToken)
        guard !token.isEmpty else { return }
        verify(token: token, saveOnSuccess: false)
    }

    /// Verifies a token and loads its zones. A replacement token is only saved
    /// once Cloudflare accepts it, so a typo never wipes a working setup.
    private func verify(token: String, saveOnSuccess: Bool) {
        tokenVerificationTask?.cancel()
        isVerifyingToken = true
        tokenError = nil

        tokenVerificationTask = Task { @MainActor in
            do {
                let zones = try await app.verifyCloudflareTokenAndListZones(token: token)
                guard !Task.isCancelled else { return }

                if saveOnSuccess {
                    app.settings.adminWebUI.cloudflareAPIToken = token
                    tokenDraft = ""
                    isReplacingToken = false
                }
                availableZones = zones
                hasVerifiedToken = true
                isVerifyingToken = false
                CloudflareTokenCheckCache.store(zones, for: token)

                if !zones.contains(where: { $0.id == draftZoneID }) {
                    draftZoneID = zones.count == 1 ? zones[0].id : ""
                    if !settings.internetAccessEnabled { commitDrafts() }
                }
            } catch {
                guard !Task.isCancelled else { return }
                if !saveOnSuccess { hasVerifiedToken = false }
                isVerifyingToken = false
                tokenError = app.userFacingAdminWebPublicAccessMessage(for: error)
            }
        }
    }

    // MARK: Actions

    private func requestEnable(forceReplaceDNS: Bool = false) {
        enable(forceReplaceDNS: forceReplaceDNS)
    }

    private func enable(forceReplaceDNS: Bool = false) {
        guard !isEnabling else { return }

        if !settings.internetAccessEnabled { commitDrafts() }
        let fullHostname = settings.normalizedHostname

        guard !fullHostname.isEmpty else {
            setupFeedback = InternetAccessFeedback(status: .warning, message: "Choose a domain and subdomain first.")
            return
        }

        isEnabling = true
        setupFeedback = nil
        lastError = nil
        setupProgress = InternetAccessSetupProgress(hostname: fullHostname)
        showingSetupStatusWindow = true

        // Ensure settings are updated with the chosen hostname before starting
        app.settings.adminWebUI.hostname = fullHostname

        Task { @MainActor in
            do {
                _ = try await app.startInternetAccessSetup(
                    progress: { event in
                        guard var progress = setupProgress else { return }
                        progress.apply(event)
                        setupProgress = progress
                    },
                    forceReplaceDNS: forceReplaceDNS
                )
                guard !Task.isCancelled else { return }

                setupProgress = nil
                setupFeedback = nil
                isEnabling = false
                syncDraftsFromSettings()
            } catch {
                guard !Task.isCancelled else { return }

                lastError = error

                if var progress = setupProgress {
                    progress.markFailed(message: app.userFacingAdminWebPublicAccessMessage(for: error))
                    setupProgress = progress
                }
                setupFeedback = InternetAccessFeedback(
                    status: feedbackStatus(for: error),
                    message: neutralMessage(for: error)
                )
                isEnabling = false
            }
        }
    }

    /// Stops the tunnel at runtime but keeps all configuration intact.
    private func stop() {
        guard !isDisabling else { return }

        isDisabling = true
        setupFeedback = nil
        lastError = nil

        Task { @MainActor in
            await app.stopInternetAccess()
            guard !Task.isCancelled else { return }

            setupProgress = nil
            isDisabling = false
        }
    }

    /// Destructive reset: removes tunnel, DNS record, and clears all stored configuration.
    private func reset() {
        guard !isDisabling else { return }

        isDisabling = true
        setupFeedback = nil
        lastError = nil
        availableZones = []
        hasVerifiedToken = false

        Task { @MainActor in
            await app.resetInternetAccess()
            guard !Task.isCancelled else { return }

            setupProgress = nil
            isDisabling = false
            syncDraftsFromSettings()
            if hasSavedToken { verifySavedToken() }
        }
    }

    private func openURL() {
        guard let url = app.adminWebPublicAccessURL() else { return }
        NSWorkspace.shared.open(url)
    }

    private func copyURL() {
        guard !publicURLString.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(publicURLString, forType: .string)
    }

    private func feedbackStatus(for error: Error) -> CertificateManager.ValidationStatus {
        let userMessage = app.userFacingAdminWebPublicAccessMessage(for: error)
        switch error {
        case CertificateManager.Error.missingCloudflareToken,
             CertificateManager.Error.inactiveCloudflareToken,
             CloudflareDNSProvider.Error.zoneNotFound,
             is CloudflareDNSProvider.TunnelDNSConflict:
            return .warning
        default:
            return userMessage.localizedCaseInsensitiveContains("hostname")
                ? .warning
                : .error
        }
    }

    private func neutralMessage(for error: Error) -> String {
        let userMessage = app.userFacingAdminWebPublicAccessMessage(for: error)
        if let conflict = error as? CloudflareDNSProvider.TunnelDNSConflict {
            return conflict.errorDescription ?? userMessage
        }

        switch error {
        case CertificateManager.Error.missingCloudflareToken,
             CertificateManager.Error.inactiveCloudflareToken:
            return "Cloudflare authentication required."
        case CloudflareDNSProvider.Error.zoneNotFound:
            return "The hostname is not available in the current Cloudflare account."
        default:
            if userMessage.localizedCaseInsensitiveContains("hostname") {
                return "Enter a valid hostname to continue."
            }
            return userMessage
        }
    }
}

private struct InternetAccessSetupProgress {
    private static let orderedStepIDs = [
        "cloudflare-access",
        "cloudflare-zone",
        "create-tunnel",
        "create-dns",
        "issue-certificate",
        "enable-access"
    ]

    private var itemsByID: [String: CertificateManager.ValidationItem]

    init(hostname: String) {
        let normalizedHostname = hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        self.itemsByID = [
            "cloudflare-access": .init(id: "cloudflare-access", title: "Verify Cloudflare API", status: .pending, detail: nil),
            "cloudflare-zone": .init(id: "cloudflare-zone", title: "Detect zone", status: .pending, detail: normalizedHostname.isEmpty ? nil : "Preparing setup for \(normalizedHostname)."),
            "create-tunnel": .init(id: "create-tunnel", title: "Detect or create tunnel", status: .pending, detail: nil),
            "create-dns": .init(id: "create-dns", title: "Configure DNS route", status: .pending, detail: nil),
            "issue-certificate": .init(id: "issue-certificate", title: "Issue HTTPS certificate", status: .pending, detail: nil),
            "enable-access": .init(id: "enable-access", title: "Enable Internet Access", status: .pending, detail: nil)
        ]
    }

    var items: [CertificateManager.ValidationItem] {
        Self.orderedStepIDs.compactMap { itemsByID[$0] }
    }

    mutating func apply(_ event: InternetAccessSetupEvent) {
        switch event {
        case .verifyingCloudflareAccess:
            setItem(id: "cloudflare-access", status: .warning, detail: "Verifying API token…")
        case .cloudflareAccessVerified:
            setItem(id: "cloudflare-access", status: .success, detail: "Cloudflare API verified.")
        case .detectingCloudflareZone(let domain):
            setItem(id: "cloudflare-zone", status: .warning, detail: "Detecting zone for \(domain)…")
        case .cloudflareZoneDetected(let zone):
            setItem(id: "cloudflare-zone", status: .success, detail: "Using Cloudflare zone \(zone).")
        case .creatingTunnel(let hostname):
            setItem(id: "create-tunnel", status: .warning, detail: "Configuring tunnel for \(hostname)…")
        case .tunnelCreated(let name), .tunnelDetected(let name):
            setItem(id: "create-tunnel", status: .success, detail: "Tunnel \(name) is active.")
        case .creatingTunnelDNSRecord(let hostname):
            setItem(id: "create-dns", status: .warning, detail: "Configuring DNS route for \(hostname)…")
        case .tunnelDNSRecordCreated(let hostname):
            setItem(id: "create-dns", status: .success, detail: "DNS route configured for \(hostname).")
        case .issuingHTTPSCertificate(let hostname):
            setItem(id: "issue-certificate", status: .warning, detail: "Issuing certificate for \(hostname)…")
        case .httpsCertificateIssued(let hostname):
            setItem(id: "issue-certificate", status: .success, detail: "HTTPS certificate active for \(hostname).")
        case .startingCloudflareTunnel:
            setItem(id: "enable-access", status: .warning, detail: "Starting Cloudflare tunnel…")
        case .cloudflareTunnelStarted:
            setItem(id: "enable-access", status: .success, detail: "Internet Access enabled.")
        case .internetAccessEnabled:
            break
        }
    }

    mutating func markFailed(message: String) {
        guard let failingStepID = currentStepID else { return }
        setItem(id: failingStepID, status: .error, detail: message)
    }

    private var currentStepID: String? {
        if let warningID = Self.orderedStepIDs.first(where: { itemsByID[$0]?.status == .warning }) {
            return warningID
        }
        return Self.orderedStepIDs.first(where: { itemsByID[$0]?.status == .pending })
    }

    private mutating func setItem(id: String, status: CertificateManager.ValidationStatus, detail: String?) {
        guard let existing = itemsByID[id] else { return }
        itemsByID[id] = .init(id: existing.id, title: existing.title, status: status, detail: detail)
    }
}

private struct InternetAccessFeedback {
    let status: CertificateManager.ValidationStatus
    let message: String
}

private struct InternetAccessSetupStatusWindow: View {
    @Environment(\.dismiss) private var dismiss

    let items: [CertificateManager.ValidationItem]
    let feedback: InternetAccessFeedback?
    let isProcessing: Bool
    let currentProcessingItemID: String?

    private var title: String {
        if isProcessing {
            return "Setting Up Internet Access"
        }

        if feedback?.status == .error {
            return "Setup Needs Attention"
        }

        return "Internet Access Setup"
    }

    private var iconName: String {
        if isProcessing {
            return "network"
        }

        switch feedback?.status {
        case .success:
            return "checkmark.circle.fill"
        case .warning:
            return "exclamationmark.triangle.fill"
        case .error:
            return "exclamationmark.octagon.fill"
        case .pending, .none:
            return "network"
        }
    }

    private var iconColor: Color {
        if isProcessing {
            return .orange
        }

        return feedback?.status.color ?? .accentColor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: iconName)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(iconColor)
                    .symbolRenderingMode(.hierarchical)

                Text(title)
                    .font(.headline.weight(.semibold))

                Spacer()

                if isProcessing {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                ForEach(items) { item in
                    AdminWebStatusRow(
                        title: item.title,
                        detail: item.detail,
                        status: item.status,
                        isProcessing: isProcessing && currentProcessingItemID == item.id
                    )
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.05), lineWidth: 1)
            )

            if let feedback {
                Label(
                    feedback.message,
                    systemImage: feedback.status == .error ? "exclamationmark.octagon.fill" : "info.circle.fill"
                )
                .font(.caption)
                .foregroundStyle(feedback.status == .error ? .red : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(isProcessing ? "Setting Up..." : "Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isProcessing)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}

private struct AdminWebStatusRow: View {
    let title: String
    let detail: String?
    let status: CertificateManager.ValidationStatus
    let isProcessing: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: iconName)
                .font(.body.weight(.semibold))
                .foregroundStyle(iconColor)
                .symbolRenderingMode(.hierarchical)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.medium))

                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var iconName: String {
        if isProcessing { return "arrow.triangle.2.circlepath" }
        switch status {
        case .pending: return "circle"
        case .success: return "checkmark.circle.fill"
        case .warning, .error: return "exclamationmark.triangle"
        }
    }

    private var iconColor: Color {
        if isProcessing { return .orange }
        return status.color
    }
}

struct AdminWebAuthenticationSection: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            OAuthProviderRow(
                name: "Discord",
                icon: "message.fill",
                assetIcon: "DiscordLogo",
                color: .indigo,
                settings: $app.settings.adminWebUI.discordOAuth,
                redirectURL: app.adminWebDiscordRedirectURL()
            )
            .disabled(app.isFailoverManagedNode)

            Divider()

            ConsoleSettingRow(
                title: "Local Sign-In",
                symbol: "lock.shield",
                symbolTint: .orange,
                subtitle: "Password sign-in for this Mac and local network. Unavailable through Cloudflare."
            ) {
                ConsoleRowSwitch(title: "Local Sign-In", isOn: $app.settings.adminWebUI.localAuthEnabled)
            }

            if app.settings.adminWebUI.localAuthEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Username")
                        .font(.caption.weight(.medium))
                    TextField("Username", text: $app.settings.adminWebUI.localAuthUsername, prompt: Text("admin"))
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Password")
                        .font(.caption.weight(.medium))
                    SecretSettingsControl(
                        secret: $app.settings.adminWebUI.localAuthPassword,
                        title: "Local Sign-In Password",
                        onSave: { app.saveSettings() }
                    )
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                Toggle("Only allow specific users", isOn: $app.settings.adminWebUI.restrictAccessToSpecificUsers)
                    .toggleStyle(.switch)

                Text("By default, anyone who owns a connected server or has Administrator or Manage Server can sign in. Turn this on to allow only the users listed, server managers included. Password sign-in isn't affected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if app.settings.adminWebUI.restrictAccessToSpecificUsers,
                   app.settings.adminWebUI.normalizedAllowedUserIDs.isEmpty {
                    Label("Nobody is listed, so server managers can still sign in until you add someone.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                if app.settings.adminWebUI.restrictAccessToSpecificUsers {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Allowed User IDs")
                            .font(.subheadline.weight(.medium))
                        TextField("Comma-separated Discord IDs", text: Binding(
                            get: { app.settings.adminWebUI.allowedUserIDs.joined(separator: ", ") },
                            set: { newValue in
                                app.settings.adminWebUI.allowedUserIDs = newValue
                                    .split(separator: ",")
                                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                    .filter { !$0.isEmpty }
                            }
                        ))
                        .textFieldStyle(.roundedBorder)
                    }
                }
            }
            .disabled(app.isFailoverManagedNode)

        }
    }
}

struct OAuthProviderRow: View {
    let name: String
    let icon: String
    let assetIcon: String?
    let color: Color
    @Binding var settings: OAuthProviderSettings
    let redirectURL: String

    @State private var showingOAuthSetup = false
    @State private var draftClientID = ""
    @State private var draftClientSecret = ""

    private var isConfigured: Bool {
        !settings.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !settings.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ConsoleSettingRow(
            title: "\(name) Sign-In",
            symbol: icon,
            brandAsset: assetIcon,
            symbolTint: color,
            status: settings.enabled ? (isConfigured ? ("Configured", .healthy) : ("OAuth setup required", .warning)) : nil
        ) {
            if settings.enabled {
                Button(isConfigured ? "Replace…" : "Set Up…", action: openOAuthSetup)
                    .buttonStyle(.bordered)
                    .accessibilityLabel(isConfigured ? "Replace \(name) OAuth details" : "Set up \(name) OAuth")
            }
            ConsoleRowSwitch(title: "\(name) Sign-In", isOn: $settings.enabled)
        }
        .sheet(isPresented: $showingOAuthSetup) {
            oauthSetupSheet
        }
        .onChange(of: settings.enabled) { _, newValue in
            if newValue && !isConfigured {
                openOAuthSetup()
            }
        }
    }

    private var oauthSetupSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                providerIcon
                    .frame(width: 18, height: 18)
                Text(isConfigured ? "Replace \(name) OAuth Details" : "Set Up \(name) OAuth")
                    .font(.headline)
            }

            Text("Enter the client ID and client secret from your \(name) developer application. These are used only for Admin Web UI sign-in.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Form {
                TextField("Client ID", text: $draftClientID)
                    .textContentType(.username)
                SecureField("Client Secret", text: $draftClientSecret)
                    .textContentType(.password)
            }
            .formStyle(.grouped)

            VStack(alignment: .leading, spacing: 6) {
                Text("Redirect URL")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TextField("", text: .constant(redirectURL.isEmpty ? "Configure Hostname first" : redirectURL))
                        .textFieldStyle(.roundedBorder)
                        .disabled(true)

                    Button {
                        copyToClipboard(redirectURL)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .disabled(redirectURL.isEmpty)
                    .help("Copy Redirect URL")
                }

                Text("Register this exact URL in your \(name) developer portal.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    showingOAuthSetup = false
                }
                Button("Save") {
                    saveOAuthDetails()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!draftOAuthIsValid)
            }
        }
        .padding(24)
        .frame(width: 430)
    }

    private var draftOAuthIsValid: Bool {
        !draftClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draftClientSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private var providerIcon: some View {
        if let assetIcon {
            Image(assetIcon)
                .resizable()
                .scaledToFit()
        } else {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
        }
    }

    private func openOAuthSetup() {
        draftClientID = settings.clientID
        draftClientSecret = settings.clientSecret
        showingOAuthSetup = true
    }

    private func saveOAuthDetails() {
        settings.clientID = draftClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.clientSecret = draftClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        draftClientID = ""
        draftClientSecret = ""
        showingOAuthSetup = false
    }

    private func copyToClipboard(_ value: String) {
        guard !value.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}

private extension CertificateManager.ValidationStatus {
    var color: Color {
        switch self {
        case .pending: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}
