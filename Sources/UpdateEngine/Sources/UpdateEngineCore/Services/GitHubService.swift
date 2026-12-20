import Foundation
import Markdown

public enum GitHubWatchMode: Sendable, Hashable {
    case releases
    case commits(branch: String)
    case allCommits
}

public struct GitHubUpdateInfo: Sendable {
    public let releaseIdentifier: String
    public let displayVersion: String
    public let title: String
    public let author: String
    public let date: String
    public let dateRaw: String
    public let url: String
    public let summary: String
    public let embedJSON: String
    public let rawDebug: String
    public let mode: GitHubWatchMode

    public init(
        releaseIdentifier: String,
        displayVersion: String,
        title: String,
        author: String,
        date: String,
        dateRaw: String = "",
        url: String,
        summary: String,
        embedJSON: String,
        rawDebug: String,
        mode: GitHubWatchMode
    ) {
        self.releaseIdentifier = releaseIdentifier
        self.displayVersion = displayVersion
        self.title = title
        self.author = author
        self.date = date
        self.dateRaw = dateRaw
        self.url = url
        self.summary = summary
        self.embedJSON = embedJSON
        self.rawDebug = rawDebug
        self.mode = mode
    }

    func withMode(_ mode: GitHubWatchMode) -> GitHubUpdateInfo {
        GitHubUpdateInfo(
            releaseIdentifier: releaseIdentifier,
            displayVersion: displayVersion,
            title: title,
            author: author,
            date: date,
            dateRaw: dateRaw,
            url: url,
            summary: summary,
            embedJSON: embedJSON,
            rawDebug: rawDebug,
            mode: mode
        )
    }
}

/// Each credential gets its own in-memory responses, shared across polling cycles.
public actor GitHubService {
    private static let apiSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration, delegate: GitHubRedirectPolicy(), delegateQueue: nil)
    }()

    private let token: String?
    private let responses = NSCache<NSURL, CachedURLResponse>()
    private let session: URLSession
    private let formatter: EmbedFormatter

    public init(session: URLSession? = nil, formatter: EmbedFormatter = EmbedFormatter(), token: String? = nil) {
        self.session = session ?? Self.apiSession
        self.formatter = formatter
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.token = trimmed?.isEmpty == false ? trimmed : nil
        responses.countLimit = 1_024
        responses.totalCostLimit = 16 * 1_024 * 1_024
    }

    /// Check a draft personal access token without caching account details.
    public func verifyToken() async throws {
        guard token != nil else { throw GitHubServiceError.httpError(statusCode: 401) }
        let url = URL(string: "https://api.github.com/user")!
        let (data, response) = try await session.data(for: makeRequest(url: url))
        try validateHTTP(response, data: data)
    }

    public func fetchLatest(owner: String, repo: String, mode: GitHubWatchMode) async throws -> GitHubUpdateInfo {
        let trimmedOwner = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRepo = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard [trimmedOwner, trimmedRepo].allSatisfy({ part in
            !part.isEmpty && part != "." && part != ".." &&
                part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
        }) else {
            throw GitHubServiceError.invalidRepo("\(owner)/\(repo)")
        }

        switch mode {
        case .releases:
            return try await fetchLatestRelease(owner: trimmedOwner, repo: trimmedRepo)
        case .commits(let branch):
            return try await fetchLatestCommit(owner: trimmedOwner, repo: trimmedRepo, branch: branch)
        case .allCommits:
            return try await fetchLatestCommitAcrossBranches(owner: trimmedOwner, repo: trimmedRepo)
        }
    }

    private func fetchLatestRelease(owner: String, repo: String) async throws -> GitHubUpdateInfo {
        let urlString = "https://api.github.com/repos/\(owner)/\(repo)/releases/latest"
        guard let url = URL(string: urlString) else { throw GitHubServiceError.invalidURL }

        let (decoded, data) = try await read(GitHubReleaseResponse.self, from: url)
        let rawJSON = String(data: data, encoding: .utf8) ?? ""

        let tag = decoded.tagName
        let title = decoded.name?.isEmpty == false ? decoded.name! : tag
        let body = (decoded.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let date = formatISODate(decoded.publishedAt ?? decoded.createdAt ?? "")
        let author = decoded.author?.login ?? "\(owner)/\(repo)"

        let sections = makeReleaseSections(body: body)
        let notes = ReleaseNotes(
            title: title,
            author: "\(owner)/\(repo)",
            url: decoded.htmlURL ?? "https://github.com/\(owner)/\(repo)/releases",
            version: tag,
            date: date,
            sections: sections,
            thumbnailURL: "https://github.com/\(owner).png",
            color: 0x24292E
        )

        let embed = formatter.format(releaseNotes: notes)

        return GitHubUpdateInfo(
            releaseIdentifier: "release:\(tag)",
            displayVersion: tag,
            title: title,
            author: author,
            date: date,
            dateRaw: decoded.publishedAt ?? decoded.createdAt ?? "",
            url: notes.url,
            summary: renderReleaseSectionsText(sections),
            embedJSON: embed,
            rawDebug: "GitHub releases/latest:\n\(rawJSON)",
            mode: .releases
        )
    }

    private func fetchLatestCommit(owner: String, repo: String, branch: String, tip: String? = nil) async throws -> GitHubUpdateInfo {
        let trimmedBranch = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        var components = URLComponents(string: "https://api.github.com/repos/\(owner)/\(repo)/commits")
        var items: [URLQueryItem] = [URLQueryItem(name: "per_page", value: "1")]
        let ref = tip ?? trimmedBranch
        if !ref.isEmpty {
            items.append(URLQueryItem(name: "sha", value: ref))
        }
        components?.queryItems = items
        guard let url = components?.url else { throw GitHubServiceError.invalidURL }

        let (decoded, data) = try await read([GitHubCommitResponse].self, from: url, immutable: tip != nil)
        let rawJSON = String(data: data, encoding: .utf8) ?? ""
        guard let commit = decoded.first else {
            responses.removeObject(forKey: url as NSURL)
            throw GitHubServiceError.noCommits
        }

        guard tip == nil || commit.sha == tip else {
            responses.removeObject(forKey: url as NSURL)
            throw GitHubServiceError.invalidResponse
        }
        let sha = commit.sha
        let shortSha = String(sha.prefix(7))
        let message = commit.commit.message.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = message.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? message
        let rest = message.dropFirst(firstLine.count).trimmingCharacters(in: .whitespacesAndNewlines)
        let author = commit.commit.author?.name ?? commit.author?.login ?? "Unknown"
        let date = formatISODate(commit.commit.author?.date ?? "")
        let branchLabel = displayBranchName(trimmedBranch)

        let embed = formatCommitEmbed(
            owner: owner,
            repo: repo,
            branch: branchLabel,
            shortSha: shortSha,
            title: firstLine,
            summary: rest,
            author: author,
            date: commit.commit.author?.date ?? "",
            url: commit.htmlURL
        )

        return GitHubUpdateInfo(
            releaseIdentifier: "commit:\(sha)",
            displayVersion: shortSha,
            title: firstLine,
            author: author,
            date: date,
            dateRaw: commit.commit.author?.date ?? "",
            url: commit.htmlURL,
            summary: rest,
            embedJSON: embed,
            rawDebug: "GitHub commits[0]:\n\(rawJSON)",
            mode: .commits(branch: trimmedBranch)
        )
    }

    private func fetchLatestCommitAcrossBranches(owner: String, repo: String) async throws -> GitHubUpdateInfo {
        var components = URLComponents(string: "https://api.github.com/repos/\(owner)/\(repo)/branches")
        components?.queryItems = [URLQueryItem(name: "per_page", value: "20")]
        guard let url = components?.url else { throw GitHubServiceError.invalidURL }

        let (branches, _) = try await read([GitHubBranchResponse].self, from: url)
        guard !branches.isEmpty else { throw GitHubServiceError.noCommits }

        var newest: (info: GitHubUpdateInfo, date: Date?)?
        // Re-evaluate only current tips, including when a branch disappears or is force-pushed.
        // Fetch by SHA so a concurrent push cannot put the wrong commit under a cached tip.
        var seen = Set<String>()
        for branch in branches where seen.insert(branch.commit.sha).inserted {
            guard !branch.commit.sha.isEmpty else { throw GitHubServiceError.invalidResponse }
            let info = try await fetchLatestCommit(owner: owner, repo: repo, branch: branch.name, tip: branch.commit.sha)
            let parsedDate = parseISODate(info.dateRaw)
            if newest == nil || compareCommitDate(parsedDate, newest?.date) == .orderedDescending {
                newest = (info, parsedDate)
            }
        }

        guard let newest else { throw GitHubServiceError.noCommits }
        return newest.info.withMode(.allCommits)
    }

    private func read<Value: Decodable>(_ type: Value.Type, from url: URL, immutable: Bool = false) async throws -> (Value, Data) {
        let key = url as NSURL
        let cached = responses.object(forKey: key)
        var request = try makeRequest(url: url)
        if let cached, let http = cached.response as? HTTPURLResponse {
            if immutable {
                return (try JSONDecoder().decode(type, from: cached.data), cached.data)
            }
            if let tag = http.value(forHTTPHeaderField: "ETag") {
                request.setValue(tag, forHTTPHeaderField: "If-None-Match")
            } else if let modified = http.value(forHTTPHeaderField: "Last-Modified") {
                request.setValue(modified, forHTTPHeaderField: "If-Modified-Since")
            }
        }

        let (data, response) = try await session.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 304, let cached {
            return (try JSONDecoder().decode(type, from: cached.data), cached.data)
        }
        try validateHTTP(response, data: data)
        let value = try JSONDecoder().decode(type, from: data)
        let entry = CachedURLResponse(response: response, data: data, storagePolicy: .allowedInMemoryOnly)
        responses.setObject(entry, forKey: key, cost: data.count)
        return (value, data)
    }

    private func makeRequest(url: URL) throws -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        if let token {
            guard token.utf8.allSatisfy({ (33...126).contains($0) }) else {
                throw GitHubServiceError.httpError(statusCode: 401)
            }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.timeoutInterval = 30
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("SwiftBot-Patchy", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func validateHTTP(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw GitHubServiceError.invalidResponse }
        if http.statusCode == 403,
           http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" ||
            http.value(forHTTPHeaderField: "Retry-After") != nil ||
            String(data: data.prefix(512), encoding: .utf8)?.localizedCaseInsensitiveContains("rate limit") == true {
            throw GitHubServiceError.rateLimited
        }
        guard (200...299).contains(http.statusCode) else {
            throw GitHubServiceError.httpError(statusCode: http.statusCode)
        }
    }

    private func makeReleaseSections(body: String) -> [ReleaseSection] {
        guard !body.isEmpty else {
            return [ReleaseSection(title: "Release Notes", bullets: [Bullet(text: "No description provided.")])]
        }

        let document = Document(parsing: body)
        var sections: [ReleaseSection] = []
        var currentTitle = "Release Notes"
        var currentBullets: [Bullet] = []

        func flushSection() {
            guard !currentBullets.isEmpty else { return }
            sections.append(ReleaseSection(
                title: currentTitle,
                bullets: Array(currentBullets.prefix(8))
            ))
            currentBullets.removeAll()
        }

        for child in document.children {
            if let heading = child as? Heading {
                flushSection()
                let title = cleanMarkdownText(heading.plainText)
                currentTitle = title.isEmpty ? "Release Notes" : title
                continue
            }

            currentBullets.append(contentsOf: markdownBullets(from: child))
        }

        flushSection()
        let usefulSections = sections.filter { !$0.bullets.isEmpty }
        if !usefulSections.isEmpty {
            return Array(usefulSections.prefix(8))
        }

        let bullets = bulletize(body: body)
        return [ReleaseSection(title: "Release Notes", bullets: bullets)]
    }

    private func displayBranchName(_ branch: String) -> String {
        let trimmed = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Main" }
        switch trimmed.lowercased() {
        case "default", "main", "master":
            return "Main"
        default:
            return trimmed
        }
    }

    private func parseISODate(_ iso: String) -> Date? {
        guard !iso.isEmpty else { return nil }
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        return isoFormatter.date(from: iso)
    }

    private func compareCommitDate(_ lhs: Date?, _ rhs: Date?) -> ComparisonResult {
        switch (lhs, rhs) {
        case let (lhs?, rhs?):
            return lhs.compare(rhs)
        case (.some, .none):
            return .orderedDescending
        case (.none, .some):
            return .orderedAscending
        case (.none, .none):
            return .orderedSame
        }
    }

    private func bulletize(body: String) -> [Bullet] {
        let lines = body
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else {
            return [Bullet(text: "No details available.")]
        }
        return lines.prefix(10).map { line in
            let stripped = line.hasPrefix("- ") ? String(line.dropFirst(2)) : (line.hasPrefix("* ") ? String(line.dropFirst(2)) : line)
            let truncated = stripped.count > 200 ? String(stripped.prefix(197)) + "..." : stripped
            return Bullet(text: truncated)
        }
    }

    private func markdownBullets(from markup: Markup) -> [Bullet] {
        if let unordered = markup as? UnorderedList {
            return unordered.children.compactMap { child in
                guard let item = child as? ListItem else { return nil }
                return markdownBullet(from: item)
            }
        }

        if let ordered = markup as? OrderedList {
            return ordered.children.compactMap { child in
                guard let item = child as? ListItem else { return nil }
                return markdownBullet(from: item)
            }
        }

        let text = cleanMarkdownText(plainText(from: markup))
        guard !text.isEmpty else { return [] }
        return [Bullet(text: truncate(text, limit: 220))]
    }

    private func markdownBullet(from item: ListItem) -> Bullet? {
        var textParts: [String] = []
        var subBullets: [String] = []

        for child in item.children {
            if child is UnorderedList || child is OrderedList {
                let nested = markdownBullets(from: child)
                subBullets.append(contentsOf: nested.map(\.text))
                for bullet in nested {
                    subBullets.append(contentsOf: bullet.subBullets)
                }
            } else {
                let text = cleanMarkdownText(plainText(from: child))
                if !text.isEmpty {
                    textParts.append(text)
                }
            }
        }

        let text = cleanMarkdownText(textParts.joined(separator: " "))
        guard !text.isEmpty else { return nil }
        return Bullet(
            text: truncate(text, limit: 220),
            subBullets: Array(subBullets.map { truncate($0, limit: 180) }.prefix(5))
        )
    }

    private func plainText(from markup: Markup) -> String {
        if let plain = markup as? PlainTextConvertibleMarkup {
            return plain.plainText
        }
        return markup.children.map { plainText(from: $0) }.joined(separator: " ")
    }

    private func cleanMarkdownText(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func renderReleaseSectionsText(_ sections: [ReleaseSection]) -> String {
        sections.map { section in
            var lines = [section.title]
            for bullet in section.bullets {
                lines.append("- \(bullet.text)")
                for sub in bullet.subBullets {
                    lines.append("  - \(sub)")
                }
            }
            return lines.joined(separator: "\n")
        }
        .joined(separator: "\n\n")
    }

    private func formatCommitEmbed(
        owner: String,
        repo: String,
        branch: String,
        shortSha: String,
        title: String,
        summary: String,
        author: String,
        date: String,
        url: String
    ) -> String {
        let repoURL = "https://github.com/\(owner)/\(repo)"
        let details = summary.isEmpty ? "No additional commit details." : truncate(summary, limit: 1_000)
        let dateLabel = formatISODate(date)
        let embed: [String: Any] = [
            "author": ["name": "\(owner)/\(repo) (\(branch))", "url": repoURL],
            "title": truncate(title, limit: 256),
            "url": url,
            "description": "**Author**\n• \(author)\n\n**Details**\n• \(details)\n",
            "color": 0x746FAE,
            "thumbnail": ["url": "https://github.com/\(owner).png"],
            "fields": [
                ["name": "Commit", "value": "[\(shortSha)](\(url))", "inline": true],
                ["name": "Release Date", "value": dateLabel, "inline": true]
            ]
        ]

        let payload: [String: Any] = ["embeds": [embed]]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let json = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return json
    }

    private func truncate(_ value: String, limit: Int) -> String {
        guard value.count > limit else { return value }
        return String(value.prefix(limit - 3)) + "..."
    }

    private func formatISODate(_ iso: String) -> String {
        guard !iso.isEmpty else { return "-" }
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        if let date = isoFormatter.date(from: iso) {
            let out = DateFormatter()
            out.locale = Locale(identifier: "en_US_POSIX")
            out.dateFormat = "MMMM dd, yyyy"
            return out.string(from: date)
        }
        return iso
    }
}

private final class GitHubRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let url = request.url
        let allowed = url?.scheme == "https" && url?.host == "api.github.com" && (url?.port ?? 443) == 443
        completionHandler(allowed ? request : nil)
    }
}

public enum GitHubServiceError: LocalizedError, Sendable {
    case rateLimited
    case invalidRepo(String)
    case invalidURL
    case invalidResponse
    case httpError(statusCode: Int)
    case noCommits

    public var errorDescription: String? {
        switch self {
        case .invalidRepo(let value):
            return "Invalid GitHub repo identifier: '\(value)'. Use 'owner/repo'."
        case .invalidURL:
            return "Failed to build GitHub API URL."
        case .invalidResponse:
            return "GitHub API returned an invalid response object."
        case .rateLimited, .httpError(429):
            return "GitHub API rate limit reached. Try again later."
        case .httpError(let code):
            switch code {
            case 401: return "GitHub rejected the access token. Check whether it has expired or been revoked."
            case 403: return "GitHub denied access. Check the token’s permissions and repository access."
            case 404: return "GitHub repository or resource not found."
            default:  return "GitHub API request failed with HTTP \(code)."
            }
        case .noCommits:
            return "GitHub repository has no commits on the selected branch."
        }
    }
}

private struct GitHubReleaseResponse: Codable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String?
    let publishedAt: String?
    let createdAt: String?
    let author: Author?

    struct Author: Codable {
        let login: String
    }

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case publishedAt = "published_at"
        case createdAt = "created_at"
        case author
    }
}

private struct GitHubCommitResponse: Codable {
    let sha: String
    let htmlURL: String
    let commit: Commit
    let author: Author?

    struct Commit: Codable {
        let message: String
        let author: CommitAuthor?
    }

    struct CommitAuthor: Codable {
        let name: String?
        let email: String?
        let date: String?
    }

    struct Author: Codable {
        let login: String
    }

    enum CodingKeys: String, CodingKey {
        case sha
        case htmlURL = "html_url"
        case commit
        case author
    }
}

private struct GitHubBranchResponse: Codable {
    struct Tip: Codable { let sha: String }
    let commit: Tip
    let name: String
}
