import SwiftUI

/// Configuration sheet for one Game Tracking data provider.
///
/// Driven entirely by the provider's descriptor — the credential label, the
/// explanation, whether a rank endpoint contract even applies — so a second
/// provider gets this sheet for free with no branching added here.
struct GameProviderConfigurationSheet: View {
    let descriptor: GameProviderDescriptor
    let onCancel: () -> Void
    let onConnect: (GameProviderConnectionSettings) -> Void

    @State private var draft: GameProviderConnectionSettings
    @State private var isTokenRevealed = false
    @State private var isShowingAdvanced: Bool
    /// Populated only by a failed Connect attempt. A provider that has never
    /// been configured must not be greeted with a validation error.
    @State private var validationMessage: String?

    init(
        descriptor: GameProviderDescriptor,
        connection: GameProviderConnectionSettings,
        onCancel: @escaping () -> Void,
        onConnect: @escaping (GameProviderConnectionSettings) -> Void
    ) {
        self.descriptor = descriptor
        self.onCancel = onCancel
        self.onConnect = onConnect
        _draft = State(initialValue: connection)
        // Open Advanced up front only when it is the thing standing in the way.
        _isShowingAdvanced = State(
            initialValue: connection.hasCredential
                && connection.issue(for: descriptor) != nil
        )
    }

    var body: some View {
        IntegrationSheet(
            title: descriptor.id.displayName,
            subtitle: descriptor.capabilitySummary,
            icon: IntegrationIcon(provider: descriptor),
            height: isShowingAdvanced ? 490 : 350
        ) {
            Section {
                LabeledContent(descriptor.auth.credentialLabel) {
                    credentialField
                }
            } footer: {
                Text("SwiftBot stores credentials in the macOS Keychain.")
            }

            Section {
                DisclosureGroup("Advanced API Settings", isExpanded: $isShowingAdvanced) {
                    advancedFields.padding(.top, 6)
                }
            }
        } actions: {
            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Cancel", role: .cancel, action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button("Connect", action: connect)
                .keyboardShortcut(.defaultAction)
        }
        .onChange(of: draft) { validationMessage = nil }
    }

    // MARK: - Fields

    private var credentialField: some View {
        HStack(spacing: 8) {
            let prompt = Text("Provided by \(descriptor.id.displayName)")
            Group {
                if isTokenRevealed {
                    TextField(descriptor.auth.credentialLabel, text: $draft.token, prompt: prompt)
                } else {
                    SecureField(descriptor.auth.credentialLabel, text: $draft.token, prompt: prompt)
                }
            }
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(width: 280)

            Button {
                isTokenRevealed.toggle()
            } label: {
                Image(systemName: isTokenRevealed ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .help(isTokenRevealed ? "Hide \(descriptor.auth.credentialLabel)" : "Show \(descriptor.auth.credentialLabel)")
            .accessibilityLabel(isTokenRevealed ? "Hide credential" : "Show credential")
        }
    }

    @ViewBuilder
    private var advancedFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Base URL") {
                TextField("Base URL", text: $draft.baseURL, prompt: Text(descriptor.defaultBaseURL))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 300)
            }

            if descriptor.requiresRankEndpointTemplate {
                LabeledContent("Rank Endpoint") {
                    let template = descriptor.defaultRankEndpointTemplate
                    TextField("Rank Endpoint", text: $draft.rankEndpointTemplate, prompt: Text(template.isEmpty ? "/v1/players/{playerID}/rank" : template))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 300)
                }
                Text(descriptor.defaultRankEndpointTemplate.isEmpty
                     ? "The endpoint must contain {playerID}."
                     : "Leave blank to use \(descriptor.id.displayName)'s documented endpoint. A custom endpoint must contain {playerID}.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(descriptor.auth.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Actions

    private func connect() {
        var candidate = draft
        candidate.normalize()
        if let issue = candidate.issue(for: descriptor) {
            validationMessage = issue.message(for: descriptor)
            // Surface the section that actually needs the operator's input.
            if issue != .missingCredential {
                isShowingAdvanced = true
            }
            return
        }
        validationMessage = nil
        onConnect(candidate)
    }
}
