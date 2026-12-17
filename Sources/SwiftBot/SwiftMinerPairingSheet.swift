import AppKit
import SwiftUI

struct SwiftMinerPairingSheet: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var pairingMessageOverride: String?
    @State private var pairingSucceededOverride = false
    @State private var isConfirmingDisconnect = false

    private var isPaired: Bool { app.settings.swiftMiner.isPaired }

    var body: some View {
        IntegrationSheet(
            title: CompanionApp.swiftMiner.rawValue,
            subtitle: "Relay account recovery, drop claims and campaign events to Discord.",
            icon: IntegrationIcon(asset: CompanionApp.swiftMiner.icon),
            height: 400
        ) {
            Section {
                LabeledContent("Pairing") {
                    Text(isPaired ? "Paired" : "Not Paired")
                }
                if isPaired {
                    if let contact = app.swiftMinerLastContact {
                        LabeledContent("Last contact", value: contact.formatted(date: .abbreviated, time: .shortened))
                    }
                    Toggle("Relay SwiftMiner events to Discord", isOn: $app.settings.swiftMiner.enabled)
                }
            } footer: {
                Text("Pairing stays on this Mac. Choose notifications in SwiftMiner. This Mac relays them only when it controls Discord.")
            }

            Section {
                HStack {
                    Button(isPaired ? "Pair Again…" : "Pair with SwiftMiner…", action: openSwiftMinerPairing)
                    Button("Paste Link") {
                        applyToken(NSPasteboard.general.string(forType: .string) ?? "")
                    }
                    Spacer()
                    if isPaired {
                        Button("Disconnect…", role: .destructive) { isConfirmingDisconnect = true }
                    }
                }
                if let pairingMessage {
                    Label(pairingMessage, systemImage: pairingSucceeded ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(pairingSucceeded ? .primary : Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } footer: {
                Text("In SwiftMiner, open Integrations and choose Pair with SwiftBot. You can also copy the pairing link and paste it here.")
            }
        } actions: {
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .confirmationDialog(
            "Disconnect SwiftMiner?",
            isPresented: $isConfirmingDisconnect
        ) {
            Button("Disconnect", role: .destructive) {
                app.disconnectSwiftMiner()
                pairingMessageOverride = nil
                pairingSucceededOverride = false
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("SwiftBot will forget the SwiftMiner API key and webhook secret. Pair again to resume relaying events.")
        }
    }

    // MARK: - Pairing state

    private var pairingMessage: String? {
        pairingMessageOverride ?? app.swiftMinerPairingStatusMessage
    }

    private var pairingSucceeded: Bool {
        pairingMessageOverride == nil
            ? app.swiftMinerPairingStatusSucceeded
            : pairingSucceededOverride
    }

    private func openSwiftMinerPairing() {
        guard let url = URL(string: "swiftminer://pair") else { return }
        if NSWorkspace.shared.open(url) {
            pairingSucceededOverride = true
            pairingMessageOverride = "SwiftMiner opened. Click Pair with SwiftBot there to finish."
        } else {
            pairingSucceededOverride = false
            pairingMessageOverride = "I couldn't open SwiftMiner automatically. Open SwiftMiner › Integrations and click Pair with SwiftBot."
        }
    }

    private func applyToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            pairingSucceededOverride = false
            pairingMessageOverride = "Clipboard is empty. Click Pair with SwiftBot in SwiftMiner, or copy its pairing link first."
            return
        }
        let result = app.applySwiftMinerPairingToken(trimmed)
        pairingSucceededOverride = result.ok
        pairingMessageOverride = result.message
    }
}
