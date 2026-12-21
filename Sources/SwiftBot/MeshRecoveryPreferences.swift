import AppKit
import RuruClient
import SwiftUI

/// Ruru is an independent ownership witness. Its configuration is kept
/// separate from pairing and credential management so reachability is never
/// mistaken for a blanket cluster-health claim.
struct MeshWitnessPreferencesSection: View {
    @EnvironmentObject private var app: AppModel
    @Binding private var showSetup: Bool
    @State private var witness = MeshWitnessSettingsStore.load()
    @State private var showWitnessEditor = false
    @State private var showBackupJoin = false

    init(showSetup: Binding<Bool> = .constant(false)) {
        _showSetup = showSetup
    }

    var body: some View {
        Section {
            ConsoleSettingRow(
                title: witness.isConfigured ? "Ruru" : "Ruru Not Set Up",
                symbol: "shield.lefthalf.filled",
                subtitle: witnessSummary
            ) {
                Button(witness.isConfigured ? "Configure…" : "Set Up Ruru…") {
                    witness = MeshWitnessSettingsStore.load()
                    showWitnessEditor = true
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }

            if !witness.isConfigured && !app.isFailoverManagedNode && !ScreenshotDemo.isEnabled {
                Button("Join as Backup…") { showBackupJoin = true }
            }
            if witness.isConfigured {
                LabeledContent("Ruru Address") {
                    Text(URL(string: witness.endpoint)?.host ?? witness.endpoint)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                LabeledContent("Reachability", value: reachabilityText)
                LabeledContent("Ownership Protection", value: protectionText)
                if app.settings.clusterMode != .standalone {
                    LabeledContent("If Ruru is unreachable", value: "Pause at lease expiry")
                    Text("The Primary can keep working until its current lease expires. A standby must have a new grant from Ruru before it can take over.")
                        .foregroundStyle(.secondary)
                }
                if !app.ruruSyncStatus.isEmpty { LabeledContent("Sync", value: app.ruruSyncStatus) }
                if let deadline = app.meshOwnershipDeadline, app.currentRuruLease != nil {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let seconds = max(0, ContinuousClock.now.duration(to: deadline).components.seconds)
                        LabeledContent("Permission", value: seconds == 0 ? "Suspended" : "\(seconds)s remaining")
                    }
                }
            }
        } header: {
            Text("Ruru")
        } footer: {
            Text(app.settings.clusterMode == .standalone
                 ? "This Mac runs on its own, so Ruru isn’t guarding it. Don’t run the same bot on a second Mac: both would connect to Discord."
                 : "Ruru helps prevent multiple Macs from becoming Primary during network interruptions.")
        }
        .sheet(isPresented: $showBackupJoin, onDismiss: { witness = MeshWitnessSettingsStore.load() }, content: {
            BackupJoinSheet()
        })
        .sheet(isPresented: $showWitnessEditor) {
            MeshWitnessEditor(configuration: witness, nodeID: app.meshLocalNodeID,
                              nodeName: app.settings.clusterNodeName) { saved in
                witness = saved
                if saved.initialSource == nil && !ScreenshotDemo.isEnabled { Task { await app.configureMeshRecovery() } }
            }
        }
        .onChange(of: showSetup) { _, requested in
            guard requested else { return }
            witness = MeshWitnessSettingsStore.load()
            showWitnessEditor = true
            showSetup = false
        }
    }

    private var witnessSummary: String {
        guard witness.isConfigured else {
            return app.settings.clusterMode == .standalone
                ? "Not needed while this Mac runs on its own."
                : "Existing peer deployment: not protected by Ruru."
        }
        guard witness.isValid else { return "The saved Ruru details are incomplete." }
        return "\(URL(string: witness.endpoint)?.host ?? witness.endpoint)"
    }

    private var reachabilityText: String {
        guard witness.isValid else { return "Configuration incomplete" }
        return app.meshWitnessHealth?.displayName ?? "Checking"
    }

    private var protectionText: String {
        guard witness.isValid else {
            return app.settings.clusterMode == .standalone ? "Not active" : "Legacy peer only"
        }
        guard app.settings.clusterMode != .standalone else { return "Not active: this Mac runs on its own" }
        guard app.meshWitnessHealth == .ready else { return "Waiting for Ruru" }
        if app.runtimeClusterMode == .leader, !app.meshOwnershipExpired {
            return "Lease held on this Mac"
        }
        return "No local lease held"
    }
}

struct MeshWitnessEditor: View {
    @EnvironmentObject private var app: AppModel
    @State private var manage = true
    @State private var replaceApproved = false
    @Environment(\.dismiss) private var dismiss
    let existing: MeshWitnessConfiguration
    let nodeID: String
    let nodeName: String
    let onSave: (MeshWitnessConfiguration) -> Void
    @State private var manual: MeshWitnessConfiguration
    @State private var typedCode = ""
    @State private var creating = false
    @State private var proposedService = "SwiftBot"
    @State private var verification = ""
    @State private var address: String
    @State private var waiting: Task<Void, Never>?
    @State private var showAdvanced = false
    @State private var confirmDisconnect = false
    @State private var saved: MeshWitnessConfiguration?
    @State private var error: String?
    @FocusState private var codeFocused: Bool

    init(configuration: MeshWitnessConfiguration, nodeID: String, nodeName: String,
         onSave: @escaping (MeshWitnessConfiguration) -> Void) {
        existing = configuration
        self.nodeID = nodeID
        self.nodeName = nodeName
        self.onSave = onSave
        _manual = State(initialValue: configuration)
        _address = State(initialValue: ScreenshotDemo.isEnabled ? "https://ruru.example.invalid" : configuration.endpoint)
        if ScreenshotDemo.isEnabled { _typedCode = State(initialValue: "7KQ4-M2XP") }
    }

    @State private var demoRequest = false
    private var isWaiting: Bool { waiting != nil || demoRequest }
    private var code: String? { RuruPairingCode.normalized(typedCode) }
    private var trimmedAddress: String {
        address.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
    private var canPair: Bool { (!creating || !proposedService.isEmpty) && code != nil && MeshWitnessConfiguration.isValidEndpoint(trimmedAddress) }
    private var stages: [SetupStage] {
        var items = [SetupStage(title: "Ruru service", detail: showAdvanced ? "Manual settings" : "Pairing code")]
        if !showAdvanced { items.append(SetupStage(title: "Approval", detail: "Confirm in Ruru")) }
        items.append(SetupStage(title: "Connection", detail: "Check settings"))
        return items
    }

    var body: some View {
        SetupPanel(title: "Ruru", stages: stages,
                   current: saved != nil ? stages.count - 1 : isWaiting ? 1 : 0, error: error) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Backup setup").font(.headline)
                Text("Managed Macs wait for Ruru before connecting to Discord. A new standby receives approved configuration and credentials over an encrypted connection.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } content: {
            if let saved {
                ConsolePageHeader(title: "Ruru settings saved", subtitle: "Review the connection and sync status in Ruru preferences.")
                Label(URL(string: saved.endpoint)?.host ?? saved.endpoint, systemImage: "checkmark.circle.fill")
                    .font(.headline)
                Text("Use Ruru Services to check the owner and standby readiness.")
                    .foregroundStyle(.secondary)
            } else if isWaiting {
                approvalPage
            } else if showAdvanced {
                manualPage
            } else {
                pairingPage
            }
        } actions: {
            if saved != nil {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
            } else {
                Button("Cancel", role: .cancel) { cancelWaiting(); dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if isWaiting {
                    Button("Stop Waiting") { cancelWaiting() }
                } else if showAdvanced {
                    Button("Save Manual Settings") { commit(manual) }
                        .buttonStyle(.glassProminent)
                        .disabled(!manual.isValid || manual == existing)
                } else {
                    Button("Request Pairing", action: requestPairing)
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.glassProminent)
                        .disabled(!canPair)
                }
            }
        }
        .frame(width: 860, height: 540)
        .onDisappear { cancelWaiting() }
        .onChange(of: typedCode) { _, text in
            error = nil
            guard let invite = RuruPairingInvite(text) else { return }
            address = invite.endpoint.absoluteString
            typedCode = invite.code
        }
        .onChange(of: address) { error = nil }
        .confirmationDialog("Disconnect Ruru from this Mac?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect Ruru", role: .destructive) { commit(.init()) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the saved connection and can interrupt ownership protection for this Mac.")
        }
    }

    @ViewBuilder private var pairingPage: some View {
        ConsolePageHeader(title: "Connect to Ruru", subtitle: "Ruru helps decide which Mac can run your Discord bot.")
        VStack(alignment: .leading, spacing: 10) {
            if existing.isConfigured && app.settings.requiredRuruService == nil && !creating {
                Toggle("Manage this bot and sync via Ruru", isOn: $manage)
            }
            if manage && !creating {
                Toggle("Replace shared settings and bot credentials on this Mac with the active bot’s data", isOn: $replaceApproved)
            }
            Picker("Invitation", selection: $creating) {
                Text("Join Service").tag(false)
                Text("Create Service").tag(true)
            }.pickerStyle(.segmented)
                .disabled(app.settings.requiredRuruService != nil)
                .onChange(of: creating) { _, newValue in
                    if newValue { manage = true }
                    replaceApproved = false
                }
            if creating { TextField("Service name", text: $proposedService) }
            Text("Pairing code").font(.headline)
            TextField("Pairing code", text: $typedCode, prompt: Text("ruru.example.com 7KQ4-M2XP"))
                .font(.body.monospaced())
                .focused($codeFocused)
                .onAppear { codeFocused = true }
                .onSubmit { requestPairing() }
            Text("Ruru address").font(.headline).padding(.top, 4)
            TextField("Ruru address", text: $address, prompt: Text("https://ruru.example.com"))
                .onSubmit { requestPairing() }
            if !typedCode.isEmpty && code == nil {
                Text("Enter the eight-character code or paste the full line from Ruru.")
                    .foregroundStyle(.secondary)
            } else if !address.isEmpty && !MeshWitnessConfiguration.isValidEndpoint(trimmedAddress) {
                Text("Use an HTTPS address such as https://ruru.example.com.").foregroundStyle(.secondary)
            }
        }
        .textFieldStyle(.roundedBorder)
        .controlSize(.large)
        Divider()
        VStack(alignment: .leading, spacing: 12) {
            Text("Where do I find the code?").font(.headline)
            SetupGuideRow(1, creating ? "Open Services in Ruru and choose Invite SwiftBot." : "Open the **SwiftBot** service in Ruru and choose **Pair Another Server**, then **Create Code**.")
            SetupGuideRow(2, "Paste the whole line above to fill both fields. After you request pairing, approve this Mac in Ruru.")
            if existing.isConfigured && app.settings.requiredRuruService == nil && !creating {
                HStack {
                    Button("Enter Details Manually…") { error = nil; showAdvanced = true }
                        .buttonStyle(.link)
                    Spacer()
                    Button("Disconnect Ruru…", role: .destructive) { confirmDisconnect = true }
                }
            }
        }
    }

    @ViewBuilder private var manualPage: some View {
        ConsolePageHeader(title: "Manual Ruru settings", subtitle: "Use the connection details for your SwiftBot service.")
        VStack(alignment: .leading, spacing: 10) {
            Text("HTTPS endpoint").font(.headline)
            TextField("HTTPS endpoint", text: $manual.endpoint)
            Text("Cluster ID").font(.headline)
            TextField("Cluster ID", text: $manual.clusterID)
            Text("Bearer token").font(.headline)
            SecureField("Bearer token", text: $manual.token)
        }
        .textFieldStyle(.roundedBorder)
        .controlSize(.large)
        .onChange(of: manual) { error = nil }
        if !manual.endpoint.isEmpty && !MeshWitnessConfiguration.isValidEndpoint(manual.endpoint) {
            Text("Enter a valid HTTPS address.").foregroundStyle(.secondary)
        } else if !manual.token.isEmpty && manual.token.trimmingCharacters(in: .whitespacesAndNewlines).count < 32 {
            Text("Enter the full bearer token of at least 32 characters.").foregroundStyle(.secondary)
        }
        Label(existing.isConfigured ? "Saving replaces the existing Ruru connection in Keychain." : "SwiftBot saves the connection in Keychain on this Mac.", systemImage: "lock")
            .foregroundStyle(.secondary)
        Button("Use a Pairing Code") { error = nil; showAdvanced = false }
            .buttonStyle(.link)
    }

    @ViewBuilder private var approvalPage: some View {
        ConsolePageHeader(title: "Approve this Mac in Ruru", subtitle: "Check the Mac name and service address before approving the request.")
        VStack(spacing: 14) {
            LabeledContent("Mac", value: nodeName.isEmpty ? "This Mac" : nodeName)
            Divider()
            LabeledContent("Ruru address", value: trimmedAddress)
            if !verification.isEmpty { LabeledContent("Verify in Ruru", value: verification) }
        }
        if demoRequest {
            HStack {
                Button("Decline") {
                    demoRequest = false
                    error = RuruPairing.Failure.rejected.localizedDescription
                }
                Button("Simulate Approval") {
                    demoRequest = false
                    commit(.init(endpoint: trimmedAddress, clusterID: "sample", token: String(repeating: "x", count: 32)))
                }
                .buttonStyle(.glassProminent)
            }
        }
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("Waiting for approval…").font(.headline)
        }
        Text(existing.isConfigured ? "Approval replaces the saved connection on this Mac." : "SwiftBot saves the connection in Keychain when you approve it.")
            .foregroundStyle(.secondary)
    }

    private func requestPairing() {
        guard !isWaiting, canPair, let code, let url = URL(string: trimmedAddress) else { return }
        error = nil
        if ScreenshotDemo.isEnabled {
            demoRequest = true
            return
        }
        guard !nodeID.isEmpty else {
            error = "This Mac’s installation identity isn’t ready yet. Try again in a moment."
            return
        }
        if manage && !creating && !replaceApproved {
            error = "Confirm the data replacement before joining as a standby."
            return
        }
        if manage && creating && app.settings.token.isEmpty {
            error = "Configure the first bot before making it the source."
            return
        }
        waiting = Task {
            do {
                verification = ""
                let key = manage ? try await app.meshCredentialStore.loadOrCreateLocalEnrollment().transferIdentity().publicKey : nil
                let config = try await RuruPairing.request(endpoint: url, code: code, nodeID: nodeID, nodeName: nodeName,
                                                           proposedService: creating ? proposedService.trimmingCharacters(in: .whitespacesAndNewlines) : nil, transferKey: key) { value in
                    await MainActor.run { if !Task.isCancelled { verification = value } }
                }
                try Task.checkCancellation()
                var connection = MeshWitnessConfiguration(
                    endpoint: config.endpoint.absoluteString, clusterID: config.clusterID, token: config.token
                )
                if manage {
                    connection.initialSource = creating
                    try await app.adoptRuruService(connection)
                    saved = connection
                    onSave(connection)
                } else { commit(connection) }
                waiting = nil
            } catch {
                // A late reply must not save credentials or clear a newer request.
                guard !Task.isCancelled else { return }
                waiting = nil
                self.error = error.localizedDescription
            }
        }
    }

    private func cancelWaiting() {
        demoRequest = false
        waiting?.cancel()
        waiting = nil
    }

    private func commit(_ value: MeshWitnessConfiguration) {
        guard app.settings.requiredRuruService == nil else {
            error = "Managed instances must re-pair with their service."
            return
        }
        guard MeshWitnessSettingsStore.save(value) else {
            error = "The Ruru settings could not be saved to Keychain. Your previous settings are unchanged."
            return
        }
        error = nil
        onSave(value)
        if value.isConfigured { saved = value } else { dismiss() }
    }
}

struct BackupJoinSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var request: BackupJoin?
    @State private var copied = false
    @State private var reply = ""
    @State private var check = ""
    @State private var replace = false
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        SetupPanel(title: "Join as Backup", stages: [
            .init(title: "This Mac", detail: "Copy pairing request"),
            .init(title: "Primary WebUI", detail: "Approve the backup"),
            .init(title: "Encrypted sync", detail: "Verify and join")
        ], current: reply.isEmpty ? (copied ? 1 : 0) : 2, error: problem) {
            Text("This Mac stays read-only until it has verified the Primary’s data and Ruru grants ownership. No Discord token is needed.")
                .foregroundStyle(.secondary)
        } content: {
            ConsolePageHeader(title: "Pair with the Primary", subtitle: "Keep this window open. The request expires after 15 minutes.")
            if let request {
                SetupGuideRow(1, "On the active Primary, open **SwiftMesh → Add Backup** in the WebUI.")
                HStack {
                    Button(copied ? "Copy Again" : "Copy Request") {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(request.text, forType: .string)
                    }
                    Text("Request check").foregroundStyle(.secondary)
                    Text(BackupJoin.fingerprint(request.text)).monospaced().textSelection(.enabled)
                }
                SetupGuideRow(2, "Paste the request and enter the check above. Ask the operator to approve this Mac.")
                SetupGuideRow(3, "Paste the encrypted reply and enter the reply check shown in the trusted Primary WebUI.")
                TextField("Encrypted reply", text: $reply)
                TextField("Reply check", text: $check)
                Toggle("Replace this Mac’s shared settings and bot credentials with the Primary’s data", isOn: $replace)
            } else if problem == nil {
                ProgressView("Preparing this Mac’s identity…")
            }
        } actions: {
            Button("Cancel", role: .cancel) { dismiss() }.disabled(busy)
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            Button("Join as Backup") { Task { await join() } }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
                .disabled(busy || request == nil || reply.isEmpty || check.isEmpty || !replace)
        }
        .frame(width: 860, height: 560)
        .interactiveDismissDisabled(busy)
        .task {
            do {
                let enrollment = try await app.meshCredentialStore.loadOrCreateLocalEnrollment()
                request = try BackupJoin(enrollment: enrollment, name: app.settings.clusterNodeName)
            } catch {
                problem = "Could not load this Mac’s identity. Check Keychain access and try again."
            }
        }
    }

    @MainActor private func join() async {
        guard !busy, replace, let request, !app.isFailoverManagedNode else { return }
        busy = true
        defer { busy = false }
        do {
            let local = try await app.meshCredentialStore.loadOrCreateLocalEnrollment()
            let connection = try request.open(reply.trimmingCharacters(in: .whitespacesAndNewlines),
                                              check: check.trimmingCharacters(in: .whitespacesAndNewlines), enrollment: local)
            guard MeshWitnessSettingsStore.canInherit(connection, existing: try MeshWitnessSettingsStore.read()),
                  let config = connection.toRuruConfiguration(nodeID: local.nodeID, nodeName: app.settings.clusterNodeName) else {
                problem = "This Mac is configured for a different service. Review its Ruru settings first."
                return
            }
            // Verify the approved identity at the authority before stopping or changing this Mac.
            let directory = try await RuruLeaseClient(configuration: config).relayDirectory()
            guard directory.keys[local.nodeID] == (try local.transferIdentity().publicKey),
                  directory.owner != local.nodeID, !app.isFailoverManagedNode else { throw RuruError.invalidRequest }
            try await app.adoptRuruService(connection)
            dismiss()
        } catch {
            problem = app.settings.requiredRuruService == nil
                ? "Check the reply and verification number, confirm the Primary is online and retry. If the request expired, start again."
                : app.ruruSyncStatus
        }
    }
}
