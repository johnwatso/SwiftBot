import CryptoKit
import Foundation

actor MeshCredentialEnrollmentStore {
    private struct State: Codable {
        var local: MeshCredentialEnrollment?
        var grants: [MeshCredentialGrant] = []
    }
    private let account: String
    private var loadedState: State?

    /// Read from the Keychain on first use, on this actor. Reading in `init`
    /// ran on the main thread while AppModel was created, so a Keychain
    /// prompt froze launch before any window appeared.
    private func readState() throws -> State {
        if let loadedState { return loadedState }
        let value = try KeychainHelper.read(account: account).map {
            try JSONDecoder().decode(State.self, from: Data($0.utf8))
        } ?? State()
        loadedState = value
        return value
    }

    init(account: String = "swiftmesh-credential-enrollment") {
        self.account = account
    }

    func loadOrCreateLocalEnrollment() throws -> MeshCredentialEnrollment {
        if let local = try readState().local { return local }
        let enrollment = Self.makeEnrollment()
        try saveLocalEnrollment(enrollment)
        return enrollment
    }

    func saveLocalEnrollment(_ enrollment: MeshCredentialEnrollment) throws {
        guard !enrollment.nodeID.isEmpty, Self.privateKey(enrollment.token) != nil else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        var copy = try readState()
        copy.local = enrollment
        try persist(copy)
    }

    func issueGrant(nodeName: String) throws -> MeshCredentialEnrollment {
        let enrollment = Self.makeEnrollment()
        try authorize(enrollment: enrollment, nodeName: nodeName)
        return enrollment
    }

    func authorize(enrollment: MeshCredentialEnrollment, nodeName: String) throws {
        guard !enrollment.nodeID.isEmpty, let key = Self.privateKey(enrollment.token) else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        let prior = try readState().grants.first { $0.nodeID == enrollment.nodeID }
        if prior?.publicKey == publicKey { return }
        var copy = try readState()
        copy.grants.removeAll { $0.nodeID == enrollment.nodeID }
        copy.grants.append(MeshCredentialGrant(
            nodeID: enrollment.nodeID, nodeName: nodeName,
            publicKey: publicKey, revision: (prior?.revision ?? 0) + 1))
        try persist(copy)
    }

    func authorizedPublicKey(nodeID: String) -> String? { try? readState().grants.first { $0.nodeID == nodeID }?.publicKey }
    func verifiedGrants() throws -> [MeshCredentialGrant] {
        try readState().grants.sorted { $0.nodeID < $1.nodeID }
    }

    func allGrants() -> [MeshCredentialGrant] { (try? verifiedGrants()) ?? [] }

    /// Authoritative full replacement intentionally propagates revocations.
    /// The caller must validate the leader term/config revision first.
    func replaceGrants(_ grants: [MeshCredentialGrant]) throws {
        guard Set(grants.map(\.nodeID)).count == grants.count,
              grants.allSatisfy({ grant in
                  guard !grant.nodeID.isEmpty, grant.revision > 0,
                        let raw = Data(base64Encoded: grant.publicKey) else { return false }
                  return (try? Curve25519.Signing.PublicKey(rawRepresentation: raw)) != nil
              }) else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        var copy = try readState()
        copy.grants = grants
        try persist(copy)
    }

    func revoke(nodeID: String) throws {
        var copy = try readState()
        copy.grants.removeAll { $0.nodeID == nodeID }
        try persist(copy)
    }

    private func persist(_ copy: State) throws {
        let data = try JSONEncoder().encode(copy)
        guard let encoded = String(data: data, encoding: .utf8) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        loadedState = nil // Readback may fail after a successful write.
        try KeychainHelper.storeVerified(encoded, account: account)
        loadedState = copy
    }

    private static func makeEnrollment() -> MeshCredentialEnrollment {
        MeshCredentialEnrollment(
            nodeID: UUID().uuidString,
            token: Curve25519.Signing.PrivateKey().rawRepresentation.base64EncodedString())
    }

    private static func privateKey(_ encoded: String) -> Curve25519.Signing.PrivateKey? {
        guard let raw = Data(base64Encoded: encoded) else { return nil }
        return try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    }
}
