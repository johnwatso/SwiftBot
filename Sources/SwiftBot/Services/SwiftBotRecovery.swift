import Foundation
import RuruClient

/// Observes the active application only. Never called from a lease callback.
@MainActor
final class SwiftBotRecovery {
    struct Evidence {
        var verifiedTerm: Int64?
        var gatewayRunning: Bool
        var applicationReady: Bool
        var activeOwner: Bool
        var outputAllowed: Bool
        var transferring: Bool

        func permitsConfirmation(term: Int64) -> Bool {
            term > 0 && verifiedTerm == term && gatewayRunning && applicationReady
                && activeOwner && outputAllowed && !transferring
        }
    }

    private struct Grant: Equatable {
        let connection: UUID
        let term: Int64
    }
    private var acknowledged: Grant?
    private var unsupported: Grant?
    private var inFlight = false

    /// Retry transient failures only on another live Gateway acknowledgement.
    /// A disconnected Gateway or replacement grant invalidates the observation.
    func heartbeatAcknowledged(client: RuruLeaseClient, lease: RuruLease, serviceID: String, connection: UUID,
                               evidence: () async -> Evidence?) async -> Bool {
        let grant = Grant(connection: connection, term: lease.term)
        guard !inFlight, acknowledged != grant, unsupported != grant,
              lease.isValid, lease.isSessionBound, lease.leaseID != nil else { return false }
        inFlight = true
        defer { inFlight = false }
        do {
            let configuration = await client.configuration
            guard configuration.clusterID == serviceID, configuration.nodeID == lease.ownerNodeID else { return false }
            let info = try await client.describe()
            guard info.supports("applicationConfirmation") else {
                unsupported = grant
                return false
            }
            guard info.clusterID == serviceID,
                  let active = info.lease, active.term == lease.term,
                  active.ownerNodeID == lease.ownerNodeID, active.remainingSeconds > 0,
                  let current = await evidence(), current.permitsConfirmation(term: lease.term),
                  !Task.isCancelled, lease.isValid else { return false }
            try await client.confirmApplicationReady(for: lease)
            acknowledged = grant
            return true
        } catch {
            // An ambiguous reply is safe to retry. Ruru deduplicates per grant.
        }
        return false
    }
}
