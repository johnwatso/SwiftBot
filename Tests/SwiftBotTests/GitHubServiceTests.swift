import UpdateEngine
import XCTest
@testable import SwiftBot

final class GitHubServiceTests: XCTestCase {
    override func tearDown() {
        GitHubMockURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testLatestReleaseParsesMarkdownSections() async throws {
        let body = """
        ## Highlights
        - Added release-note section parsing.
        - Improved summaries with nested details:
          - Preserves child bullet content.

        ## Fixes
        - Fixed vague GitHub summaries.
        """

        GitHubMockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.github.com/repos/acme/widget/releases/latest")
            let payload: [String: Any] = [
                "tag_name": "v1.2.3",
                "name": "Widget 1.2.3",
                "body": body,
                "html_url": "https://github.com/acme/widget/releases/tag/v1.2.3",
                "published_at": "2026-06-01T12:00:00Z",
                "author": ["login": "release-bot"]
            ]
            let data = try JSONSerialization.data(withJSONObject: payload)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, data)
        }

        let service = GitHubService(session: mockedSession())
        let info = try await service.fetchLatest(owner: "acme", repo: "widget", mode: .releases)

        XCTAssertEqual(info.displayVersion, "v1.2.3")
        XCTAssertTrue(info.summary.contains("Highlights"))
        XCTAssertTrue(info.summary.contains("- Added release-note section parsing."))
        XCTAssertTrue(info.summary.contains("  - Preserves child bullet content."))
        XCTAssertTrue(info.summary.contains("Fixes"))
        XCTAssertTrue(info.embedJSON.contains("Highlights"))
        XCTAssertTrue(info.embedJSON.contains("Fixes"))
    }

    func testAuthenticatedReleaseReusesETagAndRefreshesOnChange() async throws {
        var calls = 0
        GitHubMockURLProtocol.requestHandler = { request in
            calls += 1
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer example")
            XCTAssertFalse(request.url!.absoluteString.contains("example"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), calls == 1 ? nil : "W/\"v1\"")
            if calls == 2 { return Self.reply(request, status: 304) }
            let tag = calls == 1 ? "v1" : "v2"
            return Self.reply(request, headers: ["ETag": "W/\"\(tag)\""], body: #"{"tag_name":"\#(tag)"}"#)
        }
        let service = GitHubService(session: mockedSession(), token: " example\n")
        for version in ["v1", "v1", "v2"] {
            let result = try await service.fetchLatest(owner: "acme", repo: "widget", mode: .releases)
            XCTAssertEqual(result.displayVersion, version)
            XCTAssertFalse(result.rawDebug.contains("example"))
        }
        XCTAssertEqual(calls, 3)
    }

    func testSingleBranchValidatorsAreScopedToTheFullURL() async throws {
        var calls = 0
        GitHubMockURLProtocol.requestHandler = { request in
            calls += 1
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            let modified = "Tue, 01 Dec 2026 12:00:00 GMT"
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-Modified-Since"), calls == 3 ? modified : nil)
            if calls == 3 { return Self.reply(request, status: 304) }
            return Self.reply(request, headers: ["Last-Modified": modified], body: Self.commit(String(calls)))
        }
        let service = GitHubService(session: mockedSession(), token: "  ")
        for (branch, sha) in [("main", "1"), ("fix/one", "2"), ("main", "1")] {
            let result = try await service.fetchLatest(owner: "acme", repo: "widget", mode: .commits(branch: branch))
            XCTAssertEqual(result.releaseIdentifier, "commit:\(sha)")
        }
        XCTAssertEqual(calls, 3)
    }

    func testAllBranchesOnlyFetchesNewDistinctTipsAndDropsDeletedBranches() async throws {
        var polls = 0
        var lookups: [String] = []
        GitHubMockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer example")
            if request.url?.lastPathComponent == "branches" {
                polls += 1
                if polls == 2 {
                    XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"first\"")
                    return Self.reply(request, status: 304)
                }
                if polls == 4 {
                    return Self.reply(request, body: #"[{"name":"renamed","commit":{"sha":"1"}}]"#)
                }
                let tip = polls == 1 ? "2" : "3"
                return Self.reply(request, headers: ["ETag": "\"first\""], body: """
                [{"name":"main","commit":{"sha":"1"}},{"name":"duplicate","commit":{"sha":"1"}},{"name":"topic","commit":{"sha":"\(tip)"}}]
                """)
            }
            XCTAssertEqual(request.url?.lastPathComponent, "commits")
            let sha = try XCTUnwrap(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "sha" }?.value)
            lookups.append(sha)
            return Self.reply(request, body: Self.commit(sha))
        }
        let service = GitHubService(session: mockedSession(), token: "example")
        for (sha, count) in [("2", 2), ("2", 2), ("3", 3), ("1", 3)] {
            let item = try await service.fetchLatest(owner: "acme", repo: "widget", mode: .allCommits)
            XCTAssertEqual(item.mode, .allCommits)
            XCTAssertEqual(item.releaseIdentifier, "commit:\(sha)")
            XCTAssertTrue(item.embedJSON.contains(sha == "1" ? "(renamed)" : "(topic)"))
            XCTAssertEqual(lookups.count, count)
        }
        XCTAssertEqual(polls, 4)
        XCTAssertEqual(lookups, ["1", "2", "3"])
    }

    func testFailedTipIsRetriedAfterUnchangedBranchList() async throws {
        var polls = 0
        var lookups = 0
        GitHubMockURLProtocol.requestHandler = { request in
            if request.url?.lastPathComponent == "branches" {
                polls += 1
                if polls > 1 { return Self.reply(request, status: 304) }
                return Self.reply(request, headers: ["ETag": "\"tip\""], body: #"[{"name":"main","commit":{"sha":"1"}}]"#)
            }
            lookups += 1
            if lookups == 1 { return Self.reply(request, status: 403) }
            return Self.reply(request, body: Self.commit("1"))
        }
        let service = GitHubService(session: mockedSession())
        do {
            _ = try await service.fetchLatest(owner: "acme", repo: "widget", mode: .allCommits)
            XCTFail("Expected a permissions error")
        } catch GitHubServiceError.httpError(403) {
            XCTAssertFalse(GitHubServiceError.httpError(statusCode: 403).localizedDescription.contains("rate limit"))
        }
        let item = try await service.fetchLatest(owner: "acme", repo: "widget", mode: .allCommits)
        XCTAssertEqual(item.releaseIdentifier, "commit:1")
        XCTAssertEqual(lookups, 2)
    }

    private static func commit(_ sha: String) -> String {
        """
        [{"sha":"\(sha)","html_url":"https://github.com/acme/widget/commit/\(sha)","commit":{"message":"Update","author":{"date":"2026-12-0\(sha)T00:00:00Z"}}}]
        """
    }

    private static func reply(_ request: URLRequest, status: Int = 200, headers: [String: String] = [:], body: String = "") -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!, Data(body.utf8))
    }

    func testPatchyCredentialLifecycleAndCacheIsolation() async throws {
        let account = "patchy-github-token"
        defer { KeychainHelper.delete(account: account) }
        let session = mockedSession()
        let github = PatchyGitHub(session: session)
        let target = PatchySourceTarget(source: .github, githubRepo: "acme/widget")
        var checks: [String] = []
        var validators: [String?] = []
        GitHubMockURLProtocol.requestHandler = { request in
            let authorization = request.value(forHTTPHeaderField: "Authorization")
            if request.url?.path == "/user" {
                XCTAssertNotNil(authorization)
                return Self.reply(request, status: authorization == "Bearer rejected" ? 401 : 200, body: #"{"login":"sample"}"#)
            }
            checks.append(authorization ?? "anonymous")
            validators.append(request.value(forHTTPHeaderField: "If-None-Match"))
            return Self.reply(request, headers: ["ETag": "\"test\""], body: #"{"tag_name":"v1"}"#)
        }
        _ = try await github.fetchLatest(for: target)
        try await github.save(" first\n")
        XCTAssertEqual(KeychainHelper.load(account: account), "first")
        _ = try await github.fetchLatest(for: target)
        do {
            try await github.save("rejected")
            XCTFail("An invalid replacement must fail verification")
        } catch GitHubServiceError.httpError(401) {
            XCTAssertEqual(KeychainHelper.load(account: account), "first")
        }
        _ = try await github.fetchLatest(for: target)
        try await github.save("second")
        _ = try await github.fetchLatest(for: target)
        let restored = PatchyGitHub(session: session)
        _ = try await restored.fetchLatest(for: target)
        try await restored.remove()
        XCTAssertNil(KeychainHelper.load(account: account))
        _ = try await restored.fetchLatest(for: target)
        XCTAssertEqual(checks, ["anonymous", "Bearer first", "Bearer first", "Bearer second", "Bearer second", "anonymous"])
        XCTAssertEqual(validators, [nil, nil, "\"test\"", nil, nil, nil])
    }

    func testGitHubPermissionAndRateLimitDiagnostics() async throws {
        for (status, headers, isLimited) in [(403, [:], false), (403, ["X-RateLimit-Remaining": "0"], true), (429, [:], true)] {
            GitHubMockURLProtocol.requestHandler = { request in
                Self.reply(request, status: status, headers: headers)
            }
            do {
                try await GitHubService(session: mockedSession(), token: "example").verifyToken()
                XCTFail("Expected a GitHub HTTP error")
            } catch {
                XCTAssertEqual(error.localizedDescription.contains("rate limit"), isLimited)
            }
        }
    }

    private func mockedSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GitHubMockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    func testPatchyReleasesOnlyIgnoresSavedCommitBranchSettings() throws {
        for branchMode in PatchyGitHubBranchMode.allCases {
            let target = PatchySourceTarget(source: .github, githubRepo: "acme/widget", githubBranch: "development", githubWatchAllCommits: false, githubBranchMode: branchMode)
            let saved = try JSONDecoder().decode(PatchySourceTarget.self, from: JSONEncoder().encode(target))
            let source = try XCTUnwrap(try PatchyRuntime.makeSource(from: saved) as? GitHubUpdateSource)
            XCTAssertEqual(source.mode, .releases)
        }
        let legacy = try JSONDecoder().decode(PatchySourceTarget.self, from: Data(#"{"source":"GitHub","githubRepo":"acme/widget"}"#.utf8))
        let source = try XCTUnwrap(try PatchyRuntime.makeSource(from: legacy) as? GitHubUpdateSource)
        XCTAssertEqual(source.mode, .releases)
    }

    func testPatchyCommitSelectionPreservesBranchModesAndSeparateBaseline() throws {
        for (branchMode, expected) in [(PatchyGitHubBranchMode.main, GitHubWatchMode.commits(branch: "")), (.specific, .commits(branch: "development")), (.all, .allCommits)] {
            var target = PatchySourceTarget(source: .github, githubRepo: "acme/widget", githubBranch: "development", githubWatchAllCommits: true, githubBranchMode: branchMode)
            let commits = try XCTUnwrap(try PatchyRuntime.makeSource(from: target) as? GitHubUpdateSource)
            XCTAssertEqual(commits.mode, expected)
            target.githubWatchAllCommits = false
            let releases = try XCTUnwrap(try PatchyRuntime.makeSource(from: target) as? GitHubUpdateSource)
            XCTAssertNotEqual(commits.sourceKey, releases.sourceKey)
        }
    }

    func testMissingReleaseDoesNotFallBackToCommits() async {
        GitHubMockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/repos/acme/widget/releases/latest")
            return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data(#"{"message":"Not Found"}"#.utf8))
        }
        do {
            _ = try await GitHubService(session: mockedSession()).fetchLatest(owner: "acme", repo: "widget", mode: .releases)
            XCTFail("A repository without a published release must not return a commit")
        } catch {
            // No commit fallback: releases-only remains releases-only.
        }
    }
}

private final class GitHubMockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            XCTFail("Missing request handler for GitHubMockURLProtocol.")
            return
        }

        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
