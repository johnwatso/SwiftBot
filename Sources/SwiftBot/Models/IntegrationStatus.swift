import SwiftUI

/// Connection state shown on a row in Settings › Integrations.
///
/// Deliberately small and restrained: the overview only answers "is this
/// connected, and does it need attention?". Anything more detailed belongs
/// inside that integration's configuration sheet. An integration that has
/// simply never been set up is *not* an error state — it reports
/// `notConfigured`, never `connectionFailed`.
enum IntegrationConnectionStatus: Hashable, Sendable {
    /// No credentials have ever been supplied.
    case notConfigured
    case disabled
    /// Enabled, with no successful or failed check yet.
    case enabled
    /// Configured but temporarily disconnected.
    case notConnected
    /// Credentials exist, but the connection is still missing something.
    case setupRequired
    case connected
    /// A real connection attempt failed. Only ever set after an attempt.
    case connectionFailed

    var label: String {
        switch self {
        case .notConfigured: return "Not Configured"
        case .disabled: return "Off"
        case .enabled: return "Enabled"
        case .notConnected: return "Not Connected"
        case .setupRequired: return "Setup Required"
        case .connected: return "Connected"
        case .connectionFailed: return "Connection Failed"
        }
    }

    var symbolName: String {
        switch self {
        case .disabled: return "minus.circle"
        case .enabled: return "circle"
        case .notConfigured, .notConnected: return "circle.dashed"
        case .setupRequired: return "exclamationmark.circle"
        case .connected: return "checkmark.circle.fill"
        case .connectionFailed: return "xmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .notConfigured, .notConnected, .disabled, .enabled: return .secondary
        case .setupRequired: return .orange
        case .connected: return .green
        case .connectionFailed: return .red
        }
    }

    /// Whether the row should draw the operator's eye. Keeps "needs attention"
    /// in one place instead of scattering colour comparisons through views.
    var needsAttention: Bool {
        switch self {
        case .setupRequired, .connectionFailed: return true
        case .notConfigured, .notConnected, .connected, .disabled, .enabled: return false
        }
    }
}

extension IntegrationConnectionStatus {
    /// Status for a Game Tracking data provider.
    ///
    /// `lastFailure` is the message from the most recent failed call to this
    /// provider, if any — a provider that has never been contacted can only
    /// report a configuration state, never a failure.
    static func gameProvider(
        connection: GameProviderConnectionSettings,
        descriptor: GameProviderDescriptor,
        lastFailure: String? = nil
    ) -> IntegrationConnectionStatus {
        switch connection.issue(for: descriptor) {
        case .missingCredential:
            return .notConfigured
        case .invalidBaseURL, .missingRankEndpointContract:
            return .setupRequired
        case nil:
            return lastFailure == nil ? .connected : .connectionFailed
        }
    }

    /// Status for a companion app that pairs rather than authenticates.
    static func companionApp(isPaired: Bool, isEnabled: Bool) -> IntegrationConnectionStatus {
        guard isPaired else { return .notConfigured }
        return isEnabled ? .connected : .disabled
    }

    static func expressionProvider(configured: Bool, enabled: Bool, connected: Bool?) -> IntegrationConnectionStatus {
        guard configured else { return enabled ? .setupRequired : .notConfigured }
        guard enabled else { return .disabled }
        guard let connected else { return .enabled }
        return connected ? .connected : .connectionFailed
    }
}
