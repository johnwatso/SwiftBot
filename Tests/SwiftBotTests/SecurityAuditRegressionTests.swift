import CryptoKit
import Foundation
import XCTest
@testable import SwiftBot

final class SecurityAuditRegressionTests: XCTestCase {

    // MARK: - AUD-04: OutboundURLValidator & WikiBridge SSRF

    func testOutboundURLValidatorBlocksInternalAndAlternateLoopbackTargets() {
        let blocked = [
            "http://example.com/hook",
            "https://127.0.0.1/api",
            "https://127.0.0.2/api",
            "https://127.1/api",
            "https://[::1]/api",
            "https://[::ffff:127.0.0.1]/api",
            "https://localhost/api",
            "https://api.localhost/api",
            "https://10.0.0.5/api",
            "https://172.16.0.10/api",
            "https://192.168.1.1/api",
            "https://169.254.169.254/latest/meta-data/",
            "https://100.64.0.1/api",
            "https://[fc00::1]/api",
            "https://[fe80::1]/api",
            "https://macstudio.local/api",
            "https://user:pass@example.com/hook",
            "https://example.com:8080/hook"
        ]
        for url in blocked {
            XCTAssertThrowsError(
                try OutboundURLValidator.validatePublicHTTPSURL(url, resolveDNS: false),
                "Expected OutboundURLValidator to reject \(url)"
            )
        }

        XCTAssertNoThrow(try OutboundURLValidator.validatePublicHTTPSURL("https://discord.com/api/webhooks/1/abc", resolveDNS: false))
        XCTAssertNoThrow(try OutboundURLValidator.validatePublicHTTPSURL("https://www.thefinals.wiki/w/api.php", resolveDNS: false))
    }

    func testValidatedRelativeURLRejectsHostOverride() throws {
        let base = try OutboundURLValidator.validatePublicHTTPSURL("https://www.thefinals.wiki", resolveDNS: false)
        XCTAssertThrowsError(try OutboundURLValidator.validatedRelativeURL(baseURL: base, relativePath: "http://127.0.0.1:8080/secret"))
        XCTAssertThrowsError(try OutboundURLValidator.validatedRelativeURL(baseURL: base, relativePath: "//127.0.0.1/secret"))
        let ok = try OutboundURLValidator.validatedRelativeURL(baseURL: base, relativePath: "/w/api.php")
        XCTAssertEqual(ok.absoluteString, "https://www.thefinals.wiki/w/api.php")
    }

    func testWikiSourcePatchValidationBlocksSSRF() {
        var source = WikiSource(name: "Local", baseURL: "http://127.0.0.1:9000", apiPath: "/api.php")
        XCTAssertThrowsError(try AdminWebWikiSourcePatch(source: source).validate())

        source.baseURL = "https://192.168.1.50"
        XCTAssertThrowsError(try AdminWebWikiSourcePatch(source: source).validate())

        source.baseURL = "https://www.thefinals.wiki"
        source.apiPath = "http://127.0.0.1:5000/bank"
        XCTAssertThrowsError(try AdminWebWikiSourcePatch(source: source).validate())

        source.apiPath = "/w/api.php"
        XCTAssertNoThrow(try AdminWebWikiSourcePatch(source: source).validate())
    }

    // MARK: - Playlist Import SSRF & Response Limits

    func testPlaylistImportRejectsUnsupportedDestinationsBeforeTransport() async {
        defer { PlaylistImportMockURLProtocol.requestHandler = nil }
        PlaylistImportMockURLProtocol.requestHandler = { request in
            XCTFail("Rejected playlist URL reached transport: \(request.url?.absoluteString ?? "nil")")
            return Self.playlistResponse(for: request, body: Data())
        }
        let service = PlaylistImportService(session: playlistSession(), performsDNSValidation: false)
        let blocked = [
            "http://open.spotify.com/playlist/example",
            "https://user:pass@open.spotify.com/playlist/example",
            "https://open.spotify.com:8443/playlist/example",
            "https://open.spotify.com.evil.example/playlist/example",
            "https://music.apple.com.evil.example/us/playlist/example",
            "https://127.0.0.1/internal",
            "https://2130706433/internal",
            "https://example.com/playlist"
        ]

        for rawURL in blocked {
            let result = await service.importPlaylist(from: URL(string: rawURL)!, limit: 25)
            XCTAssertNil(result.playlistTitle, "Rejected URL must not expose a response title: \(rawURL)")
            XCTAssertTrue(result.tracks.isEmpty, "Rejected URL must not expose response tracks: \(rawURL)")
        }
    }

    func testPlaylistImportPreservesSupportedProviderParsing() async {
        defer { PlaylistImportMockURLProtocol.requestHandler = nil }
        PlaylistImportMockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Encoding"), "identity")
            let body: Data
            switch request.url?.host {
            case "open.spotify.com":
                body = Data(#"{"trackName":"Spotify Song","artistName":"Spotify Artist"}"#.utf8)
            case "music.apple.com":
                body = Data(#"{"name":"Apple Song","artistName":"Apple Artist"}"#.utf8)
            case "www.youtube.com":
                body = Data(#"<meta property="og:title" content="YouTube Song"><meta property="og:description" content="YouTube Artist">"#.utf8)
            default:
                XCTFail("Unexpected supported-provider request: \(request.url?.absoluteString ?? "nil")")
                body = Data()
            }
            return Self.playlistResponse(for: request, body: body)
        }
        let service = PlaylistImportService(session: playlistSession(), performsDNSValidation: false)

        let spotify = await service.importPlaylist(
            from: URL(string: "https://open.spotify.com/playlist/example")!,
            limit: 25
        )
        XCTAssertEqual(spotify.tracks, [PlaylistTrackSeed(title: "Spotify Song", artist: "Spotify Artist")])

        let apple = await service.importPlaylist(
            from: URL(string: "https://music.apple.com/us/playlist/example")!,
            limit: 25
        )
        XCTAssertEqual(apple.tracks, [PlaylistTrackSeed(title: "Apple Song", artist: "Apple Artist")])

        let youtube = await service.importPlaylist(
            from: URL(string: "https://www.youtube.com/watch?v=example")!,
            limit: 25
        )
        XCTAssertEqual(youtube.tracks, [PlaylistTrackSeed(title: "YouTube Song", artist: "YouTube Artist")])

        let youtubeShortLink = await service.importPlaylist(
            from: URL(string: "https://youtu.be/example?list=playlist")!,
            limit: 25
        )
        XCTAssertEqual(youtubeShortLink.tracks, [PlaylistTrackSeed(title: "YouTube Song", artist: "YouTube Artist")])
    }

    func testPlaylistImportRefusesRedirects() async {
        defer { PlaylistImportMockURLProtocol.requestHandler = nil }
        PlaylistImportMockURLProtocol.requestHandler = { request in
            XCTAssertNotEqual(request.url?.host, "127.0.0.1", "Playlist import followed a private redirect")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 302,
                httpVersion: nil,
                headerFields: ["Location": "https://127.0.0.1/internal"]
            )!
            return (response, Data(#"{"trackName":"Redirected Secret"}"#.utf8))
        }
        let service = PlaylistImportService(session: playlistSession(), performsDNSValidation: false)

        let result = await service.importPlaylist(
            from: URL(string: "https://open.spotify.com/playlist/redirect")!,
            limit: 25
        )
        XCTAssertTrue(result.tracks.isEmpty)
    }

    func testPlaylistImportRejectsDeclaredAndStreamedOversizedBodies() async {
        defer { PlaylistImportMockURLProtocol.requestHandler = nil }
        PlaylistImportMockURLProtocol.requestHandler = { request in
            let validPrefix = Data(#"{"trackName":"Oversized Secret"}"#.utf8)
            if request.url?.lastPathComponent == "declared" {
                return Self.playlistResponse(
                    for: request,
                    body: validPrefix,
                    headers: ["Content-Length": String(PlaylistImportService.maximumHTMLBytes + 1)]
                )
            }
            var streamed = validPrefix
            streamed.append(Data(repeating: 0x20, count: PlaylistImportService.maximumHTMLBytes))
            return Self.playlistResponse(for: request, body: streamed)
        }
        let service = PlaylistImportService(session: playlistSession(), performsDNSValidation: false)

        let declared = await service.importPlaylist(
            from: URL(string: "https://open.spotify.com/playlist/declared")!,
            limit: 25
        )
        XCTAssertTrue(declared.tracks.isEmpty)

        let streamed = await service.importPlaylist(
            from: URL(string: "https://open.spotify.com/playlist/streamed")!,
            limit: 25
        )
        XCTAssertTrue(streamed.tracks.isEmpty)
    }

    private func playlistSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PlaylistImportMockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private static func playlistResponse(
        for request: URLRequest,
        body: Data,
        headers: [String: String]? = nil
    ) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: headers
        )!
        return (response, body)
    }

    // MARK: - AUD-02: Companion Tunnel Registration Restrictions

    @MainActor
    func testCompanionTunnelValidationRejectsArbitraryPortsAndExternalDomains() {
        let model = AppModel()
        model.settings.adminWebUI.selectedZoneName = "roon.nz"
        model.settings.adminWebUI.hostname = "bot.roon.nz"
        model.settings.clusterListenPort = 38787
        model.settings.swiftMiner.baseURL = "http://127.0.0.1:8080"
        model.settings.adminWebUI.additionalTunnelHostnames = []

        // Arbitrary local service port (e.g. banking app on 9999) must be rejected.
        XCTAssertThrowsError(try model.validateCompanionTunnelRegistration(hostname: "bank.roon.nz", service: "http://localhost:9999"))
        // SwiftBot's own port and SwiftMesh port must be rejected.
        XCTAssertThrowsError(try model.validateCompanionTunnelRegistration(hostname: "own.roon.nz", service: "http://localhost:\(model.settings.adminWebUI.port)"))
        XCTAssertThrowsError(try model.validateCompanionTunnelRegistration(hostname: "mesh.roon.nz", service: "http://localhost:38787"))
        // External domain must be rejected (prevents SSO allowlist poisoning).
        XCTAssertThrowsError(try model.validateCompanionTunnelRegistration(hostname: "evil.example.com", service: "http://localhost:8080"))
        // Legitimate paired SwiftMiner port on configured domain succeeds.
        let ok = try? model.validateCompanionTunnelRegistration(hostname: "miner.roon.nz", service: "http://127.0.0.1:8080")
        XCTAssertEqual(ok?.hostname, "miner.roon.nz")
        XCTAssertEqual(ok?.service, "http://localhost:8080")
    }

    func testTunnelHostnamesEndpointRejectsPublicTunnelIngress() async {
        let server = AdminWebServer()
        await server.testConfigureSignIn(publicBaseURL: "https://bot.roon.nz")
        let body = Data(#"{"hostname":"bank.roon.nz","service":"http://localhost:9999"}"#.utf8)
        let req = Data(
            "POST /v1/tunnel/hostnames HTTP/1.1\r\nHost: bot.roon.nz\r\nCF-Connecting-IP: 203.0.113.5\r\nCF-Ray: 1234\r\nContent-Length: \(body.count)\r\n\r\n".utf8
        ) + body
        let response = await server.testProcessRequest(req, peerIP: "127.0.0.1")
        let text = String(data: response, encoding: .utf8) ?? ""
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 403"), "Expected 403 for public tunnel POST /v1/tunnel/hostnames, got: \(text)")
    }

    // MARK: - AUD-08 & AUD-22c: Local Login Peer-IP Check & Per-IP Rate Limit

    func testLocalLoginRejectsRemotePeerWithSpoofedLocalHostHeader() async {
        let server = AdminWebServer()
        await server.testConfigureSignIn(publicBaseURL: "https://bot.roon.nz", localPassword: "secret-password-123")
        let body = Data(#"{"username":"admin","password":"secret-password-123"}"#.utf8)
        let req = Data(
            "POST /auth/local/login HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: \(body.count)\r\n\r\n".utf8
        ) + body
        let response = await server.testProcessRequest(req, peerIP: "203.0.113.42")
        let text = String(data: response, encoding: .utf8) ?? ""
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 403"), "Remote internet peer must not bypass local-only login via Host spoofing: \(text)")
    }

    func testLocalLoginPerIPBucketBlocksUsernameRotation() async {
        let server = AdminWebServer()
        await server.testConfigureSignIn(publicBaseURL: "https://bot.roon.nz", localPassword: "correct-password")
        for i in 0..<10 {
            let body = Data("{\"username\":\"user\(i)\",\"password\":\"wrong\"}".utf8)
            let req = Data("POST /auth/local/login HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + body
            _ = await server.testProcessRequest(req, peerIP: "192.168.1.99")
        }
        let nextBody = Data(#"{"username":"another-user","password":"wrong"}"#.utf8)
        let nextReq = Data("POST /auth/local/login HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: \(nextBody.count)\r\n\r\n".utf8) + nextBody
        let response = await server.testProcessRequest(nextReq, peerIP: "192.168.1.99")
        let text = String(data: response, encoding: .utf8) ?? ""
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 429"), "Expected 429 per-IP lockout after username rotation: \(text)")
    }

    // MARK: - AUD-11: /assets/games/* Traversal & Bundle Fallback

    func testAssetsGamesBlocksNonPNGAndArbitraryBundleFiles() async {
        let server = AdminWebServer()
        for path in ["/assets/games/standby.html", "/assets/games/../Info.plist", "/assets/games/index.html", "/assets/games/foo/bar.png"] {
            let req = Data("GET \(path) HTTP/1.1\r\nHost: localhost\r\n\r\n".utf8)
            let response = await server.testProcessRequest(req, peerIP: "127.0.0.1")
            let text = String(data: response, encoding: .utf8) ?? ""
            XCTAssertTrue(text.hasPrefix("HTTP/1.1 404"), "Expected 404 for \(path), got: \(text)")
        }
    }

    // MARK: - AUD-19: Automation Regex ReDoS Guard

    func testAutomationRegexGuardRejectsNestedQuantifiers() {
        XCTAssertFalse(AutomationService.isSafeRegexPattern("(a+)+$"))
        XCTAssertFalse(AutomationService.isSafeRegexPattern("(a|aa)+"))
        XCTAssertFalse(AutomationService.isSafeRegexPattern("([a-zA-Z]+)*"))
        XCTAssertFalse(AutomationService.isSafeRegexPattern(#"(foo)\1"#))
        XCTAssertFalse(AutomationService.isSafeRegexPattern("(?=foo)bar"))
        XCTAssertFalse(AutomationService.isSafeRegexPattern(String(repeating: "a", count: 300)))

        XCTAssertTrue(AutomationService.isSafeRegexPattern(#"^!ping\s+\d+$"#))
        XCTAssertTrue(AutomationService.isSafeRegexPattern(#"(?i)\b(hello|world)\b"#))
    }

    // MARK: - AUD-22d: Logout CSRF Protection

    func testLogoutRequiresCSRFWhenSessionActive() async {
        let server = AdminWebServer()
        let (sid, csrf) = await server.testConfigurePasskeys(origin: "https://bot.roon.nz", oauthSession: .shared)

        let noCSRFReq = Data("POST /auth/logout HTTP/1.1\r\nHost: bot.roon.nz\r\nCookie: swiftbot_admin_session=\(sid)\r\n\r\n".utf8)
        let blocked = await server.testProcessRequest(noCSRFReq, peerIP: "127.0.0.1")
        XCTAssertTrue((String(data: blocked, encoding: .utf8) ?? "").hasPrefix("HTTP/1.1 403"))

        let withCSRFReq = Data("POST /auth/logout HTTP/1.1\r\nHost: bot.roon.nz\r\nCookie: swiftbot_admin_session=\(sid)\r\nX-Admin-CSRF: \(csrf)\r\n\r\n".utf8)
        let allowed = await server.testProcessRequest(withCSRFReq, peerIP: "127.0.0.1")
        XCTAssertTrue((String(data: allowed, encoding: .utf8) ?? "").hasPrefix("HTTP/1.1 200"))
    }
}

private final class PlaylistImportMockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            XCTFail("Missing request handler for PlaylistImportMockURLProtocol.")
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
