import AppKit
import SwiftUI

struct StandaloneSetupView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    var isRerun = false
    @State private var step = SetupStep.bot
    @State private var bot: AppModel.SetupBot?
    @State private var server: AppModel.SetupServerStatus = .unknown
    @State private var token = ""
    @State private var replaceToken = false
    @State private var username = "admin"
    @State private var password = ""
    @State private var changeLogin = false
    @State private var showPassword = false
    @State private var showRuruSetup = false
    @State private var showBackupJoin = false
    @State private var ruruConfigured = false
    @State private var configuringCloudflare = false
    @State private var cloudflare = SetupCloudflareDraft()
    @State private var replaceCloudflareToken = false
    @State private var cloudflareStage: CloudflareSetupStage?
    @State private var verificationTask: Task<Void, Never>?
    private var isBusy: Bool { activity != nil || cloudflareStage != nil }
    @State private var demoInvite = false
    @State private var copied = false
    @State private var awaitingInvite = false
    @State private var error: String?
    @State private var activity: String?
    @FocusState private var focus: Field?

    private enum Field { case token, username, password, cloudflareToken }
    private enum SetupStep: Int { case bot, server, login, remote }

    private var useSavedToken: Bool { isRerun && !replaceToken && !app.settings.token.isEmpty }
    private var keepLogin: Bool { app.settings.adminWebUI.hasSetupLogin && !changeLogin }
    private var canSave: Bool {
        keepLogin || (!username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var stages: [SetupStage] {
        let skipped = server != .joined && (step == .login || step == .remote)
        return [
            .init(title: "Discord bot", detail: bot?.identity.username ?? "Verify your token"),
            .init(title: "Server invite", detail: server == .joined ? "Server found" : skipped ? "Invite later" : "Add your bot", skipped: skipped),
            .init(title: "Web sign-in", detail: "Local dashboard"),
            .init(title: "Remote access", detail: app.settings.adminWebUI.internetAccessEnabled ? "Already configured" : "Optional")
        ]
    }

    var body: some View {
        SetupPanel(title: "SwiftBot", stages: stages, current: step.rawValue,
                   error: app.isFailoverManagedNode ? "Run setup on the active Primary." : error) {
            if !isRerun {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Using multiple Macs?").font(.headline)
                    Text("Joining an existing bot? Pair through the Primary’s WebUI without entering a Discord token.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if ruruConfigured {
                        Button("Manage Ruru…", action: openSwiftMesh)
                            .buttonStyle(.link)
                            .disabled(isBusy || app.isFailoverManagedNode)
                    } else {
                        Button("Join as Backup…") { showBackupJoin = true }
                            .disabled(isBusy || app.isFailoverManagedNode || ScreenshotDemo.isEnabled)
                    }
                }
            }
        } content: {
            if let cloudflareStage {
                CloudflareSetupProgress(stage: cloudflareStage, hostname: cloudflare.hostname)
            } else {
                Group {
                    switch step {
                    case .bot: tokenPage
                    case .server: invitePage
                    case .login: loginPage
                    case .remote: remotePage
                    }
                }
                .disabled(activity != nil || app.isFailoverManagedNode)
            }
        } actions: {
            if isRerun && cloudflareStage == nil {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(activity != nil)
            }
            if let cloudflareStage {
                let steps = cloudflareStage.steps
                let position = steps.firstIndex(of: cloudflareStage) ?? 0
                Text("Cloudflare · \(position + 1) of \(steps.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
                if cloudflareStage.isCheckingAccess {
                    Button("Cancel Check", role: .cancel, action: cancelVerification)
                        .keyboardShortcut(.cancelAction)
                } else {
                    Text("Check tunnel status in Web Interface after setup.")
                        .foregroundStyle(.secondary)
                }
            } else if let activity {
                Spacer()
                ProgressView().controlSize(.small)
                Text(activity).foregroundStyle(.secondary)
            } else {
                actions.disabled(app.isFailoverManagedNode)
            }
        }
        .interactiveDismissDisabled(isBusy)
        .onDisappear { cancelVerification() }
        .onAppear {
            if ScreenshotDemo.isEnabled {
                token = "example-bot-token"
                password = "sample-password"
                cloudflare.token = "sample-api-token"
            }
            if !isRerun { ruruConfigured = MeshWitnessSettingsStore.load().isConfigured }
            cloudflare.subdomain = app.settings.adminWebUI.subdomain
            if app.settings.adminWebUI.hasSetupLogin {
                username = app.settings.adminWebUI.localAuthUsername
            }
        }
        .alert("Invite SwiftBot to Swift Lounge?", isPresented: $demoInvite) {
            Button("Cancel", role: .cancel) {}
            Button("Authorise") {
                server = .joined
                error = nil
                step = .login
            }
        } message: {
            Text("This is a sample server. No request will be sent to Discord.")
        }
        .onChange(of: step) { showPassword = false }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if step == .server && awaitingInvite && activity == nil { checkServer() }
        }
        .sheet(isPresented: $showBackupJoin) { BackupJoinSheet() }
        .sheet(isPresented: $showRuruSetup) {
            MeshWitnessEditor(configuration: MeshWitnessSettingsStore.load(), nodeID: app.meshLocalNodeID,
                              nodeName: app.settings.clusterNodeName) { saved in
                ruruConfigured = saved.isConfigured
                if saved.initialSource == nil && !ScreenshotDemo.isEnabled { Task { await app.configureMeshRecovery() } }
            }
        }
    }

    @ViewBuilder private var tokenPage: some View {
        ConsolePageHeader(title: "Connect your Discord bot", subtitle: "Use a bot token from the Discord Developer Portal.")
        VStack(alignment: .leading, spacing: 12) {
            if useSavedToken {
                HStack {
                    Label("Saved bot token", systemImage: "key.fill").font(.headline)
                    Spacer()
                    Button("Replace…") {
                        error = nil
                        replaceToken = true
                    }
                }
            } else {
                Text("Bot token").font(.headline)
                SecureField("Paste your bot token", text: $token)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .focused($focus, equals: .token)
                    .onAppear { focus = .token }
                    .onSubmit { verifyToken() }
                    .onChange(of: token) { error = nil }
                if replaceToken {
                    Button("Use Saved Token") {
                        token = ""
                        error = nil
                        replaceToken = false
                    }
                    .buttonStyle(.link)
                }
            }
            Label(replaceToken ? "Finishing setup replaces the token and reconnects a running bot."
                  : "SwiftBot saves your token in Keychain when you finish.", systemImage: "lock")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        Divider()
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Where do I find my token?").font(.headline)
                Spacer()
                Link(destination: URL(string: "https://discord.com/developers/applications")!) {
                    Label("Developer Portal", systemImage: "arrow.up.right.square")
                }
            }
            SetupGuideRow(1, "Open or create an application in Discord, then select **Bot**.")
            SetupGuideRow(2, "Under **Privileged Gateway Intents**, enable **Presence**, **Server Members** and **Message Content**. Save your changes.")
            SetupGuideRow(3, "Copy the **bot token**. Using **Reset Token** immediately invalidates the old token.")
        }
    }

    @ViewBuilder private var invitePage: some View {
        ConsolePageHeader(title: "Add your bot to a server", subtitle: "Choose a server you manage and review the permissions in Discord.")
        VStack(alignment: .leading, spacing: 14) {
            Label("Token verified for \(bot?.identity.username ?? "your bot")", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
            if server == .unknown {
                Label("Discord didn’t return a server list. Check again before sending another invite.", systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Discord hasn’t listed a server for this bot yet.")
            }
            if let url = bot?.inviteURL {
                HStack {
                    Button(copied ? "Copied" : "Copy Invite Link", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        if ScreenshotDemo.isEnabled { copied = true; return }
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        awaitingInvite = true
                    }
                    Button("Check Again", systemImage: "arrow.clockwise") { checkServer() }
                }
                .controlSize(.large)
            }
        }
        Divider()
        VStack(alignment: .leading, spacing: 8) {
            Text("After you authorise the invite").font(.headline)
            Text("Return to SwiftBot and we’ll check for your server. You can also invite the bot later from Discord in the sidebar.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var loginPage: some View {
        ConsolePageHeader(title: "Local web sign-in", subtitle: "Use this account to manage your bot in a browser on this Mac or your local network.")
        if keepLogin {
            HStack {
                Label("Keep \(app.settings.adminWebUI.localAuthUsername)’s existing sign-in", systemImage: "person.badge.key")
                Spacer()
                Button("Change…") {
                    changeLogin = true
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Username").font(.headline)
                TextField("Username", text: $username)
                    .textContentType(.username)
                    .focused($focus, equals: .username)
                    .onSubmit { focus = .password }
                Text("Password").font(.headline).padding(.top, 6)
                HStack {
                    Group {
                        if showPassword {
                            TextField("Choose a password", text: $password)
                        } else {
                            SecureField("Choose a password", text: $password)
                        }
                    }
                    .textContentType(.newPassword)
                    .focused($focus, equals: .password)
                    .onAppear { focus = .password }
                    .onSubmit { continueFromLogin() }
                    Button(showPassword ? "Hide Password" : "Show Password", systemImage: showPassword ? "eye.slash" : "eye") {
                        showPassword.toggle()
                        focus = .password
                    }
                    .buttonStyle(.borderless)
                    .labelStyle(.iconOnly)
                    .help(showPassword ? "Hide password" : "Show password")
                }
                if changeLogin {
                    Button("Keep Existing Sign-In") {
                        changeLogin = false
                        username = app.settings.adminWebUI.localAuthUsername
                        password = ""
                    }
                    .buttonStyle(.link)
                }
            }
            .controlSize(.large)
            .textFieldStyle(.roundedBorder)
        }
        Divider()
        VStack(alignment: .leading, spacing: 10) {
            if server != .joined {
                Label("Invite your bot later from Discord in the sidebar.", systemImage: "person.badge.plus")
            }
            Label(app.settings.adminWebUI.internetAccessEnabled
                  ? "Next, review your existing remote access settings."
                  : "Next, choose whether to allow remote access. You can keep the dashboard local.", systemImage: "globe")
        }
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func continueFromLogin() {
        guard step == .login, canSave else { return }
        step = .remote
    }

    @ViewBuilder private var actions: some View {
        if step != .bot {
            Button("Back", systemImage: "chevron.left") {
                error = nil
                awaitingInvite = false
                if step == .remote {
                    if configuringCloudflare {
                        configuringCloudflare = false
                    } else {
                        step = .login
                    }
                } else if step == .login && server != .joined {
                    step = .server
                } else {
                    bot = nil
                    server = .unknown
                    copied = false
                    step = .bot
                }
            }
        }
        switch step {
        case .bot:
            Spacer()
            Button(useSavedToken ? "Verify Saved Token" : token.isEmpty ? "Paste & Verify" : "Verify Token") { verifyToken() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
        case .server:
            Spacer()
            Button("Invite Later") {
                awaitingInvite = false
                error = nil
                step = .login
            }
            if let url = bot?.inviteURL {
                Button("Open Invite", systemImage: "arrow.up.right.square") {
                    if ScreenshotDemo.isEnabled { demoInvite = true; return }
                    awaitingInvite = NSWorkspace.shared.open(url)
                    error = awaitingInvite ? nil : "Couldn’t open your browser. Copy the invite link and paste it into a browser."
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
            } else {
                Button("Check Again") { checkServer() }
            }
        case .login:
            Spacer()
            Button("Continue", action: continueFromLogin)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
                .disabled(!canSave)
        case .remote:
            remoteActions
        }
    }

    private func openSwiftMesh() {
        activity = "Preparing Ruru…"
        Task {
            if !ScreenshotDemo.isEnabled { await app.configureMeshRecovery() }
            activity = nil
            showRuruSetup = true
        }
    }

    private func verifyToken() {
        guard activity == nil else { return }
        if ScreenshotDemo.isEnabled {
            let identity = DiscordService.TokenValidationResult(isValid: true, userId: "123", username: "SwiftBot", discriminator: nil, avatarURL: nil, errorCategory: nil, errorMessage: "")
            bot = .init(token: "sample", identity: identity, clientID: "123", inviteURL: URL(string: "https://example.invalid/invite"))
            server = .missing
            step = .server
            return
        }
        let raw: String
        if useSavedToken {
            raw = app.settings.token
        } else if token.isEmpty {
            // A default-button press must not send unrelated clipboard text to Discord.
            let clipboard = NSPasteboard.general.string(forType: .string) ?? ""
            raw = app.normalizedDiscordToken(from: clipboard)
            guard raw.split(separator: ".", omittingEmptySubsequences: false).count == 3,
                  raw.utf8.count >= 40,
                  raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) })
            else {
                error = "Copy the token from the Bot page in Discord, or paste it into the field above."
                return
            }
        } else {
            raw = token
        }
        error = nil
        activity = "Verifying token…"
        Task {
            switch await app.verifySetupBot(raw) {
            case .failure(let failure):
                activity = nil
                if case .invalidToken = failure {
                    error = useSavedToken ? "Discord rejected the saved token. Choose Replace to verify a new token."
                        : "Check the bot token in Discord. The application ID and client secret won’t work here."
                } else {
                    error = failure.message
                }
            case .success(let verified):
                if !useSavedToken { token = verified.token }
                bot = verified
                checkServer()
            }
        }
    }

    private func checkServer() {
        guard let bot else { return }
        awaitingInvite = false
        error = nil
        if ScreenshotDemo.isEnabled {
            error = "Choose Open Invite to try the demo invitation."
            return
        }
        activity = "Checking server access…"
        Task {
            let rechecking = step == .server
            server = await app.setupServerStatus(for: bot)
            activity = nil
            step = server == .joined ? .login : .server
            if rechecking && server == .missing {
                error = "No server found yet. Finish authorising the invite in Discord, then check again."
            }
        }
    }

    private func finish(enableRemote: Bool = false) {
        guard step == .remote, let bot, canSave, !isBusy, !app.isFailoverManagedNode else { return }
        error = nil
        if enableRemote { cloudflareStage = .address } else { activity = "Saving setup…" }
        Task {
            defer {
                activity = nil
                cloudflareStage = nil
            }
            if ScreenshotDemo.isEnabled {
                if enableRemote, let hostname = cloudflare.hostname {
                    for stage in CloudflareSetupStage.address.steps {
                        cloudflareStage = stage
                        do {
                            try await Task.sleep(for: .seconds(1.2))
                        } catch {
                            return
                        }
                    }
                    app.settings.adminWebUI.internetAccessEnabled = true
                    app.settings.adminWebUI.hostname = hostname
                    app.adminWebPublicAccessStatus = .init(state: .enabled, publicURL: "https://\(hostname)")
                    app.requestedSidebarItem = .webInterface
                }
                if isRerun { dismiss() } else { app.isOnboardingComplete = true }
                return
            }
            var access: SetupRemoteAccess?
            if enableRemote {
                guard !app.settings.adminWebUI.internetAccessEnabled, let zone = cloudflare.zone,
                      let hostname = cloudflare.hostname, let token = cloudflare.verifiedToken else { return }
                do {
                    let tunnel = try await app.provisionCloudflareTunnel(
                        hostname: hostname, apiToken: token, zone: zone, source: .onboarding
                    ) { event in
                        if let next = CloudflareSetupStage.next(for: event) { cloudflareStage = next }
                    }
                    access = SetupRemoteAccess(token: token, zone: zone, subdomain: cloudflare.label, tunnel: tunnel)
                } catch is CloudflareDNSProvider.TunnelDNSConflict {
                    error = "This address already has a DNS record. Choose another subdomain or keep the dashboard local."
                    return
                } catch {
                    showCloudflareError(error)
                    return
                }
            }
            let saved = await app.completeOnboarding(bot: bot, username: username, password: password,
                                                     keepLogin: keepLogin, remoteAccess: access)
            if !saved {
                error = "Couldn’t save setup. Check your sign-in details, Keychain access and available storage, then try again."
            } else {
                if enableRemote { app.requestedSidebarItem = .webInterface }
                if isRerun { dismiss() }
            }
        }
    }
}

// MARK: - Optional remote access

struct SetupCloudflareDraft {
    var token = ""
    var subdomain = AdminWebUISettings.defaultSubdomain
    var zoneID = ""
    private(set) var zones: [CloudflareDNSProvider.ZoneSummary] = []
    private(set) var verifiedToken: String?

    var zone: CloudflareDNSProvider.ZoneSummary? { zones.first { $0.id == zoneID } }
    var label: String { subdomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    var validLabel: Bool {
        (1...63).contains(label.utf8.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
            && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
    var hostname: String? {
        guard validLabel, let zone, !zone.name.isEmpty else { return nil }
        let host = "\(label).\(zone.name.lowercased())"
        return host.utf8.count <= 253 ? host : nil
    }

    mutating func accept(token: String, zones: [CloudflareDNSProvider.ZoneSummary], preferredZoneID: String) {
        self.token = ""
        self.zones = zones
        verifiedToken = zones.isEmpty ? nil : token
        zoneID = zones.contains { $0.id == preferredZoneID } ? preferredZoneID : zones.count == 1 ? zones[0].id : ""
    }

    mutating func changeToken() {
        verifiedToken = nil
        zones = []
        zoneID = ""
        token = ""
    }
}

private extension StandaloneSetupView {
    var useSavedCloudflareToken: Bool {
        !replaceCloudflareToken && !app.settings.adminWebUI.cloudflareAPIToken.isEmpty
    }

    @ViewBuilder var remotePage: some View {
        if app.settings.adminWebUI.internetAccessEnabled {
            ConsolePageHeader(title: "Remote access", subtitle: "This Mac already has a Cloudflare Tunnel configured.")
            Label(app.settings.adminWebUI.normalizedHostname, systemImage: "globe").font(.headline)
            Text("Finishing keeps your current tunnel and address. Manage them in Web Interface under Internet Access.")
                .foregroundStyle(.secondary)
        } else if configuringCloudflare {
            cloudflarePage
        } else {
            ConsolePageHeader(title: "Remote access", subtitle: "Choose how you’ll reach your web dashboard. You can change this later in Web Interface.")
            accessOption("Keep Local", symbol: "desktopcomputer",
                         detail: "Use the dashboard on this Mac. Your bot can connect to Discord without a public address.")
            Divider()
            accessOption("Set Up Cloudflare", symbol: "globe",
                         detail: "Give the dashboard a public HTTPS address using a domain you manage in Cloudflare. You’ll need a Cloudflare API token.")
            remoteSignInNote
        }
        if !isRerun && !configuringCloudflare {
            Label("Finishing starts your bot now and each time SwiftBot opens.", systemImage: "power")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    func accessOption(_ title: String, symbol: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var remoteSignInNote: some View {
        Label("Your local password won’t work through Cloudflare. Set up Discord sign-in under Web Interface › Authentication for remote access.", systemImage: "person.badge.key")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder var cloudflarePage: some View {
        if cloudflare.verifiedToken == nil {
            ConsolePageHeader(title: "Connect to Cloudflare", subtitle: "Verify your token to see which domains you can use.")
            VStack(alignment: .leading, spacing: 12) {
                Text("Cloudflare API token").font(.headline)
                if useSavedCloudflareToken {
                    HStack {
                        Label("Saved in Keychain", systemImage: "lock")
                        Spacer()
                        Button("Replace…") { changeCloudflareToken() }
                    }
                } else {
                    SecureField("Cloudflare API token", text: $cloudflare.token)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.large)
                        .focused($focus, equals: .cloudflareToken)
                        .onAppear { focus = .cloudflareToken }
                        .onChange(of: cloudflare.token) { error = nil }
                        .onSubmit { verifyCloudflare() }
                }
                if replaceCloudflareToken && !app.settings.adminWebUI.cloudflareAPIToken.isEmpty {
                    Button("Use Saved Token") {
                        cloudflare.changeToken()
                        replaceCloudflareToken = false
                        error = nil
                    }
                    .buttonStyle(.link)
                }
                Text("Allow Zone › DNS › Edit and Account › Cloudflare Tunnel › Edit. [Create an API token…](https://dash.cloudflare.com/profile/api-tokens)")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Label("Verification makes no changes. SwiftBot saves a new token in Keychain only when you enable remote access.", systemImage: "lock")
                .foregroundStyle(.secondary)
        } else {
            ConsolePageHeader(title: "Choose a public address", subtitle: "Review the address before SwiftBot creates the DNS route.")
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label {
                        Text("Token verified")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    Spacer()
                    Button("Change Token…", action: changeCloudflareToken)
                }
                Picker("Domain", selection: $cloudflare.zoneID) {
                    if cloudflare.zoneID.isEmpty { Text("Choose a domain").tag("") }
                    ForEach(cloudflare.zones, id: \.id) { zone in
                        Text(zone.name).tag(zone.id)
                    }
                }
                .onChange(of: cloudflare.zoneID) { error = nil }
                LabeledContent("Subdomain") {
                    TextField("Subdomain", text: $cloudflare.subdomain, prompt: Text("swiftbot"))
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: cloudflare.subdomain) { error = nil }
                }
                if let hostname = cloudflare.hostname {
                    Label("https://\(hostname)", systemImage: "link")
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                    Text("Enable & Finish checks the address, configures a tunnel and adds DNS. Existing records won’t be overwritten.")
                        .foregroundStyle(.secondary)
                } else if !cloudflare.validLabel {
                    Text("Use 1–63 letters, digits or hyphens. Start and end with a letter or digit.")
                        .foregroundStyle(.secondary)
                } else if cloudflare.zone != nil {
                    Text("Choose a shorter subdomain for this address.").foregroundStyle(.secondary)
                }
            }
            .controlSize(.large)
        }
        remoteSignInNote
    }

    @ViewBuilder var remoteActions: some View {
        Spacer()
        if app.settings.adminWebUI.internetAccessEnabled {
            Button(isRerun ? "Save Changes" : "Finish & Start Bot") { finish() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
        } else if !configuringCloudflare {
            Button(cloudflare.verifiedToken == nil ? "Set Up Cloudflare…" : "Resume Cloudflare…") {
                configuringCloudflare = true
            }
            Button("Keep Local") { finish() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
        } else {
            Button("Keep Local") { finish() }
            if cloudflare.verifiedToken == nil {
                Button("Verify Token", action: verifyCloudflare)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!useSavedCloudflareToken && cloudflare.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                Button("Enable & Finish") { finish(enableRemote: true) }
                    .buttonStyle(.glassProminent)
                    .disabled(cloudflare.hostname == nil)
            }
        }
    }

    func changeCloudflareToken() {
        cloudflare.changeToken()
        replaceCloudflareToken = true
        error = nil
    }

    func cancelVerification() {
        guard let verificationTask else { return }
        verificationTask.cancel()
        self.verificationTask = nil
        cloudflareStage = nil
    }

    func showCloudflareError(_ failure: Error) {
        let message = app.userFacingAdminWebPublicAccessMessage(for: failure)
        error = cloudflareStage.map { "\($0.title) — \(message)" } ?? message
    }

    func verifyCloudflare() {
        guard !isBusy, !app.isFailoverManagedNode else { return }
        let raw = useSavedCloudflareToken ? app.settings.adminWebUI.cloudflareAPIToken : cloudflare.token
        let token = CloudflareDNSProvider.normalizedAPIToken(from: raw)
        guard !token.isEmpty else {
            error = "Enter a Cloudflare API token."
            return
        }
        cloudflareStage = .token
        error = nil
        verificationTask = Task {
            defer {
                // A cancelled request must not clear a subsequent attempt.
                if !Task.isCancelled {
                    cloudflareStage = nil
                    verificationTask = nil
                }
            }
            do {
                let zones: [CloudflareDNSProvider.ZoneSummary]
                if ScreenshotDemo.isEnabled {
                    try await Task.sleep(for: .seconds(1.2))
                    cloudflareStage = .domains
                    try await Task.sleep(for: .seconds(1.2))
                    zones = [.init(id: "example", name: "example.invalid")]
                } else {
                    zones = try await app.verifyCloudflareTokenAndListZones(token: token) {
                        cloudflareStage = .domains
                    }
                }
                try Task.checkCancellation()
                guard !zones.isEmpty else {
                    error = "No domains found. Check the token’s zone access and try again."
                    return
                }
                cloudflare.accept(token: token, zones: zones, preferredZoneID: app.settings.adminWebUI.selectedZoneID)
            } catch {
                guard !Task.isCancelled else { return }
                showCloudflareError(error)
            }
        }
    }
}
