import SwiftUI

struct AdvancedPreferencesView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var access: ManagementAccess
    @State private var selectedServer = ""
    @State private var allowChanges = false

    private var guild: String {
        if app.connectedServers.count == 1 { return app.connectedServers.keys.first ?? "" }
        return app.connectedServers[selectedServer] == nil ? "" : selectedServer
    }

    private var unavailable: String? {
        ManagementAccess.unavailableReason(on: app, guild: guild)
    }

    var body: some View {
        SettingsForm {
            Section {
                if let grant = access.grant {
                    session(grant)
                } else {
                    setup
                }
            } header: {
                Text("Temporary Management Access")
            }
        }
        .onChange(of: guild) { allowChanges = false }
        .onChange(of: unavailable) { allowChanges = false }
        .onDisappear { allowChanges = false }
    }

    @ViewBuilder private var setup: some View {
        if app.isManagementPrimary && !app.connectedServers.isEmpty {
            Picker("Server", selection: Binding(get: { guild }, set: { selectedServer = $0 })) {
                if app.connectedServers.count > 1 { Text("Choose a server").tag("") }
                ForEach(app.connectedServers.keys.sorted(), id: \.self) { id in
                    Text(app.connectedServers[id] ?? id).tag(id)
                }
            }
        }
        Picker("Access", selection: $allowChanges) {
            Text("Read Only").tag(false)
            Text("Allow Changes").tag(true)
        }
        .pickerStyle(.segmented)
        .disabled(unavailable != nil)
        if let unavailable {
            SettingsSecondaryText(unavailable)
        } else {
            SettingsSecondaryText(allowChanges
                ? "Once paired, the terminal can preview and apply changes without asking again."
                : "The paired terminal can inspect this server. Choose Allow Changes to edit.")
            if let error = access.error { SettingsWarningText(error) }
        }
        HStack {
            Label("swiftbotctl", systemImage: "terminal")
                .foregroundStyle(.secondary)
            Spacer()
            Button("Start 30-Minute Session") {
                access.open(on: app, guild: guild, writable: allowChanges)
                if access.grant != nil { allowChanges = false }
            }
            .buttonStyle(.borderedProminent)
            .disabled(unavailable != nil)
        }
    }

    @ViewBuilder private func session(_ grant: ManagementGrant) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(app.connectedServers[grant.guild] ?? grant.guild)
                    .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(grant.accessDescription).foregroundStyle(.secondary)
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let deadline = access.pairingDeadline ?? grant.deadline
                let seconds = max(0, ContinuousClock.now.duration(to: deadline).components.seconds)
                Text(access.pairingDeadline == nil
                     ? String(format: "%02lld:%02lld remaining", seconds / 60, seconds % 60)
                     : "Pair within \(seconds)s")
                    .monospacedDigit().fixedSize()
            }
        }
        if let number = access.pairingNumber {
            LabeledContent("Compare with the terminal") {
                Text(number).font(.title3.weight(.semibold).monospacedDigit())
            }
            SettingsSecondaryText(grant.writable
                ? "Pair only if the numbers match. The terminal will be able to apply changes without further approval."
                : "Pair only if the numbers match. The terminal will have read-only access.")
            HStack {
                Button("Decline", role: .cancel) { access.close() }
                    .settingsActionButton()
                Spacer()
                Button(grant.writable ? "Pair and Allow Changes" : "Pair Read-Only") {
                    access.approveConnection(number)
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            if access.paired {
                Label("Terminal connected", systemImage: "checkmark.shield")
                SettingsSecondaryText(grant.writable
                    ? "You can close Settings. End the session to stop further changes."
                    : "To allow edits, end this session and start a new one with Allow Changes selected.")
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Label("Waiting for a terminal", systemImage: "terminal")
                    SettingsSecondaryText("Run this command on this Mac or over SSH. A pairing number will appear here.")
                    if let path = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("swiftbotctl").path {
                        Text(path).font(.caption.monospaced()).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                Spacer()
                Button("End Session", role: .destructive) { access.close() }
                    .settingsActionButton()
            }
        }
    }
}
