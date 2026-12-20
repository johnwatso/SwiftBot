import UpdateEngine
import Foundation

struct PatchyFetchResult: Sendable {
    let sourceName: String
    let title: String
    let version: String
    let date: String
    let formattedDescription: String
    let preview: String
    let embedJSON: String
    let debugOutput: String
    let statusSummary: String
    let identifier: String
    let cacheKey: String
}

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
            let token = KeychainHelper.load(account: account)
            client = GitHubService(session: session, token: token)
            if token == nil && configured { throw CredentialError.keychain }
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

enum PatchyRuntime {
    private static let lastPostedDriverVersionKey = "lastPostedDriverVersion"
    private static let lastPostedSteamIdentifierKey = "lastPostedSteamIdentifier"
    private static let lastPostedGitHubIdentifierKey = "lastPostedGitHubIdentifier"

    static func gitHubMode(for target: PatchySourceTarget) -> GitHubWatchMode {
        guard target.githubWatchAllCommits else { return .releases }
        switch target.githubBranchMode {
        case .main: return .commits(branch: "")
        case .specific: return .commits(branch: target.githubBranch.trimmingCharacters(in: .whitespacesAndNewlines))
        case .all: return .allCommits
        }
    }

    static func makeSource(from target: PatchySourceTarget, github: GitHubService? = nil) throws -> any UpdateSource {
        switch target.source {
        case .nvidia:
            return NVIDIAUpdateSource()
        case .amd:
            return AMDUpdateSource()
        case .intel:
            return IntelUpdateSource()
        case .apple:
            return AppleReleasesUpdateSource(
                product: target.appleProduct,
                includeBetas: target.appleIncludeBetas,
                embedColor: PatchyEmbedAccent.discordColorInt(hex: PatchySourceKind.apple.brandAccentColor.hex, source: .apple)
            )
        case .steam:
            let appID = target.steamAppID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !appID.isEmpty else {
                throw NSError(domain: "Patchy", code: 0, userInfo: [NSLocalizedDescriptionKey: "Steam App ID is required."])
            }
            return SteamNewsUpdateSource(appID: appID)
        case .github:
            let parsed = try parseGitHubRepo(target.githubRepo)
            return GitHubUpdateSource(owner: parsed.owner, repo: parsed.repo, mode: gitHubMode(for: target), service: github ?? GitHubService())
        case .swiftMiner:
            throw NSError(domain: "Patchy", code: 0, userInfo: [NSLocalizedDescriptionKey: "SwiftMiner targets are event-driven."])
        }
    }

    static func parseGitHubRepo(_ value: String) throws -> (owner: String, repo: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(domain: "Patchy", code: 0, userInfo: [NSLocalizedDescriptionKey: "GitHub repo is required (e.g. owner/repo)."])
        }
        let stripped = trimmed
            .replacingOccurrences(of: "https://github.com/", with: "")
            .replacingOccurrences(of: "http://github.com/", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = stripped.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            throw NSError(domain: "Patchy", code: 0, userInfo: [NSLocalizedDescriptionKey: "GitHub repo must be in 'owner/repo' form."])
        }
        let repo = String(parts[1]).replacingOccurrences(of: ".git", with: "")
        return (String(parts[0]), repo)
    }

    static func map(item: any UpdateItem, change: UpdateChangeResult) -> PatchyFetchResult {
        if let driver = item as? DriverUpdateItem {
            let description = renderSections(driver.releaseNotes.sections)
            let preview = driver.releaseNotes.sections
                .first?.bullets.first?.text
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return PatchyFetchResult(
                sourceName: driver.releaseNotes.author,
                title: driver.releaseNotes.title,
                version: driver.releaseNotes.version,
                date: driver.releaseNotes.date,
                formattedDescription: description,
                preview: preview,
                embedJSON: driver.embedJSON,
                debugOutput: driver.rawDebug,
                statusSummary: "\(driver.releaseNotes.author): \(statusLabel(change))",
                identifier: item.identifier,
                cacheKey: item.sourceKey
            )
        }

        if let gh = item as? GitHubUpdateItem {
            let preview: String
            switch gh.info.mode {
            case .releases:
                preview = gh.info.summary.isEmpty ? gh.info.title : gh.info.summary
            case .commits, .allCommits:
                preview = "\(gh.info.author): \(gh.info.title)"
            }
            return PatchyFetchResult(
                sourceName: gh.info.author,
                title: gh.info.title,
                version: gh.info.displayVersion,
                date: gh.info.date,
                formattedDescription: gh.info.summary,
                preview: String(preview.prefix(500)),
                embedJSON: gh.info.embedJSON,
                debugOutput: gh.info.rawDebug,
                statusSummary: "GitHub: \(statusLabel(change))",
                identifier: gh.identifier,
                cacheKey: gh.sourceKey
            )
        }

        if let steam = item as? SteamUpdateItem {
            let preview = steam.newsItem.contents
                .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return PatchyFetchResult(
                sourceName: steam.newsItem.feedLabel,
                title: steam.newsItem.title,
                version: steam.version,
                date: steam.newsItem.dateFormatted,
                formattedDescription: "",
                preview: String(preview.prefix(500)),
                embedJSON: steam.embedJSON,
                debugOutput: steam.rawDebug,
                statusSummary: "\(steam.newsItem.feedLabel): \(statusLabel(change))",
                identifier: item.identifier,
                cacheKey: item.sourceKey
            )
        }

        return PatchyFetchResult(
            sourceName: "Update",
            title: "Update detected",
            version: item.version,
            date: "-",
            formattedDescription: "",
            preview: "",
            embedJSON: "",
            debugOutput: "",
            statusSummary: statusLabel(change),
            identifier: item.identifier,
            cacheKey: item.sourceKey
        )
    }

    static func fallbackMessage(for result: PatchyFetchResult) -> String {
        if !result.formattedDescription.isEmpty {
            return "\(result.title)\nVersion: \(result.version)\nDate: \(result.date)\n\n\(result.formattedDescription)"
        }

        if !result.preview.isEmpty {
            return "\(result.title)\nVersion: \(result.version)\nDate: \(result.date)\n\n\(result.preview)"
        }

        return "\(result.title)\nVersion: \(result.version)\nDate: \(result.date)"
    }

    static func checkerStoreURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".swiftbot")
            .appendingPathComponent("update-engine")
            .appendingPathComponent("identifiers.json")
    }

    static func lastPostedDriverVersionKey(for sourceKey: String) -> String {
        "\(sourceKey):\(lastPostedDriverVersionKey)"
    }

    static func lastPostedSteamIdentifierKey(for sourceKey: String) -> String {
        "\(sourceKey):\(lastPostedSteamIdentifierKey)"
    }

    static func lastPostedGitHubIdentifierKey(for sourceKey: String) -> String {
        "\(sourceKey):\(lastPostedGitHubIdentifierKey)"
    }

    static func makeSteamOrderingStamp(item: SteamUpdateItem) -> String {
        "\(item.newsItem.date):\(item.newsItem.gid)"
    }

    static func compareSteamOrderingStamp(_ lhs: String, _ rhs: String) -> Int? {
        guard let left = parseSteamOrderingStamp(lhs), let right = parseSteamOrderingStamp(rhs) else {
            return nil
        }

        if left.date != right.date {
            return left.date < right.date ? -1 : 1
        }
        if left.gid != right.gid {
            return left.gid < right.gid ? -1 : 1
        }
        return 0
    }

    static func compareDriverVersions(_ lhs: String, _ rhs: String) -> Int? {
        guard let left = parseDriverVersion(lhs), let right = parseDriverVersion(rhs) else {
            return nil
        }

        let maxCount = max(left.count, right.count)
        for index in 0..<maxCount {
            let leftValue = index < left.count ? left[index] : 0
            let rightValue = index < right.count ? right[index] : 0
            if leftValue != rightValue {
                return leftValue < rightValue ? -1 : 1
            }
        }
        return 0
    }

    private static func parseDriverVersion(_ value: String) -> [Int]? {
        let pattern = #"[0-9]+(?:\.[0-9]+)+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        guard let match = regex.firstMatch(in: value, range: range),
              let matchRange = Range(match.range(at: 0), in: value) else {
            return nil
        }

        let parts = value[matchRange].split(separator: ".").compactMap { Int($0) }
        return parts.isEmpty ? nil : parts
    }

    private static func parseSteamOrderingStamp(_ value: String) -> (date: Int, gid: UInt64)? {
        let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let date = Int(parts[0]), let gid = UInt64(parts[1]) else {
            return nil
        }
        return (date, gid)
    }

    private static func renderSections(_ sections: [ReleaseSection]) -> String {
        let rendered = sections.map { section in
            var lines: [String] = ["\(section.title):"]
            for bullet in section.bullets {
                lines.append("- \(bullet.text)")
                for sub in bullet.subBullets {
                    lines.append("  - \(sub)")
                }
            }
            return lines.joined(separator: "\n")
        }

        return rendered.joined(separator: "\n\n")
    }

    private static func statusLabel(_ result: UpdateChangeResult) -> String {
        switch result {
        case .firstSeen(let id):
            return "firstSeen (\(shortIdentifier(id)))"
        case .changed(let old, let new):
            return "changed (\(shortIdentifier(old)) -> \(shortIdentifier(new)))"
        case .unchanged(let id):
            return "unchanged (\(shortIdentifier(id)))"
        }
    }

    /// "commit:07db1553dd8e…" → "commit:07db155", as git shows it.
    private static func shortIdentifier(_ id: String) -> String {
        let prefix = "commit:"
        guard id.hasPrefix(prefix) else { return id }
        let sha = id.dropFirst(prefix.count)
        guard sha.count > 7, sha.allSatisfy(\.isHexDigit) else { return id }
        return prefix + sha.prefix(7)
    }
}
