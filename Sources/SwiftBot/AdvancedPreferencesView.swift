import SwiftUI

struct AdvancedPreferencesView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var access: ManagementAccess
    @State private var selectedServer = ""
    @State private var allowChanges = false

    private var guild: String {
        if let grant = access.grant { return grant.guild }
        if app.connectedServers.count == 1 { return app.connectedServers.keys.first ?? "" }
        return app.connectedServers[selectedServer] == nil ? "" : selectedServer
    }

    private var unavailable: String? {
        ManagementAccess.unavailableReason(on: app, guild: guild)
    }

    var body: some View {
        SettingsForm {
            Section {
                Toggle("Allow swiftbotctl for 30 minutes", isOn: Binding(
                    get: { access.grant != nil },
                    set: { enabled in
                        if enabled {
                            access.open(on: app, guild: guild, writable: allowChanges)
                            allowChanges = false
                        } else {
                            access.close()
                        }
                    }
                ))
                .toggleStyle(.switch)
                .disabled(access.grant == nil && unavailable != nil)
                if let grant = access.grant {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let seconds = max(0, ContinuousClock.now.duration(to: grant.deadline).components.seconds)
                        LabeledContent(app.connectedServers[grant.guild] ?? grant.guild) {
                            Text(String(format: "%02lld:%02lld remaining", seconds / 60, seconds % 60))
                                .monospacedDigit()
                        }
                    }
                    session
                } else {
                    if app.isManagementPrimary && !app.connectedServers.isEmpty {
                        Picker("Server", selection: Binding(get: { guild }, set: { selectedServer = $0 })) {
                            if app.connectedServers.count > 1 { Text("Choose a server").tag("") }
                            ForEach(app.connectedServers.keys.sorted(), id: \.self) { id in
                                Text(app.connectedServers[id] ?? id).tag(id)
                            }
                        }
                    }
                    Toggle("Allow changes after review", isOn: $allowChanges)
                        .disabled(unavailable != nil)
                    SettingsSecondaryText(unavailable ?? "Pair one terminal locally or over SSH. Review role, channel and voice alert changes here. Turn off to end the session immediately.")
                    if unavailable == nil, let error = access.error { SettingsSecondaryText(error, tint: .red) }
                }
            } header: {
                Text("Temporary Management Access")
            }
        }
    }

    @ViewBuilder private var session: some View {
        if let number = access.pairingNumber {
            LabeledContent("Match this number in your terminal") {
                Text(number).font(.headline.monospacedDigit())
            }
            HStack {
                Button("Decline", role: .cancel) { access.close() }
                Button("Pair Terminal") { access.approveConnection(number) }
            }
        } else if access.paired {
            if let review = access.review, let id = access.reviewID {
                Text(review).font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                HStack {
                    Button("Reject", role: .cancel) { access.clearPlan() }
                    Button("Approve Change") { access.approvePlan(id) }
                }
            } else {
                Label(access.sessionState, systemImage: "checkmark.shield")
            }
        } else {
            SettingsSecondaryText("Run this command as your Mac account, then match the pairing number here.")
            if let path = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("swiftbotctl").path {
                Text(path).font(.caption.monospaced()).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
