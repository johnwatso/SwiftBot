import Foundation
import UpdateEngine

/// Local to this Mac. Changing the credential also retires its HTTP and commit caches.
actor PatchyGitHub {
    private let account = "patchy-github-token"
    private let session: URLSession?
    private var service: GitHubService?

    init(session: URLSession? = nil) {
        self.session = session
    }

    var configured: Bool { KeychainHelper.contains(account: account) }

    func save(_ draft: String) async throws {
        let token = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = GitHubService(session: session, token: token)
        try await candidate.verifyToken()
        try Task.checkCancellation()
        guard KeychainHelper.save(token, account: account) else { throw CredentialError.keychain }
        service = candidate
    }

    func remove() throws {
        guard KeychainHelper.delete(account: account) else { throw CredentialError.keychain }
        service = nil
    }

    func fetchLatest(for target: PatchySourceTarget) async throws -> any UpdateItem {
        let client: GitHubService
        if let service {
            client = service
        } else {
            let token = try KeychainHelper.read(account: account)
            client = GitHubService(session: session, token: token)
            service = client
        }
        let source = try PatchyRuntime.makeSource(from: target, github: client)
        let item = try await source.fetchLatest()
        guard client === service else { throw CancellationError() }
        return item
    }

    enum CredentialError: LocalizedError {
        case keychain
        var errorDescription: String? { "Couldn’t update the GitHub token. Check Keychain access on this Mac." }
    }
}
