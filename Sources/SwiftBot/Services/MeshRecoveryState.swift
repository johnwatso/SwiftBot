import Foundation

/// A durable checkpoint only. ClusterCoordinator owns the live term, lease,
/// peer addresses, and witness requirement and sequences every mutation.
struct MeshRecoveryState: Codable {
    let term: Int
    let leaderAddress: String
    let knownPeers: [String: String]
    /// The owner's Ruru fingerprint when last seen. Absent from older files.
    let leaderWitness: String?

    static func load(from url: URL) throws -> Self {
        try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func save(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
