import XCTest
import CryptoKit
@testable import SwiftBot

/// Covers the authentication and authorisation gates on the admin web server.
///
/// Everything here drives raw HTTP bytes through `process` — the same entry
/// point the NIO and Network listeners feed — so the assertions are about what
/// a real client would receive, not about internal state. The server is left
/// unconfigured on purpose: none of these paths need a provider, and a route
/// that reaches its provider returns a distinguishable status, which is what
/// separates "the CSRF gate let me through" from "the gate rejected me".
final class AdminWebServerAuthTests: XCTestCase {

    @MainActor
    func testLocalHTTPSAndTunnelUseOneOriginAndIndependentTransports() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        // Ephemeral test names and certificate. Never read the app's keychain or call ACME.
        func run(_ tool: String, _ arguments: [String]) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/" + tool)
            process.arguments = arguments
            process.currentDirectoryURL = directory
            let output = Pipe()
            process.standardOutput = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, tool)
            return String(decoding: data, as: UTF8.self)
        }
        let cert = directory.appendingPathComponent("cert.pem").path
        let key = directory.appendingPathComponent("key.pem").path
        try """
        [req]
        distinguished_name = dn
        x509_extensions = ext
        [dn]
        [ext]
        subjectAltName=DNS:bot.example.test,DNS:miner.example.test
        """.write(to: directory.appendingPathComponent("test.cnf"), atomically: true, encoding: .utf8)
        _ = try run("openssl", ["req", "-newkey", "rsa:2048", "-nodes", "-x509", "-days", "1",
                                "-subj", "/CN=bot.example.test", "-config", "test.cnf", "-out", cert, "-keyout", key])
        let app = AppModel()
        let server = app.adminWebServer
        let companion = AdminWebServer()
        addTeardownBlock { await server.stop(); await companion.stop() }
        await server.testConfigureSignIn(publicBaseURL: "https://bot.example.test", discordClient: true)
        let origin = try await server.testStartMediaTransport(useNIO: false)
        let miner = try await companion.testStartMediaTransport(useNIO: false)
        let route = AdminWebServer.LocalRoute(hostname: "bot.example.test", address: "127.0.0.1",
                                            miner: .init(hostname: "miner.example.test", port: try XCTUnwrap(miner.port)))
        XCTAssertTrue(route.unresolvedNames { _ in [route.address] }.isEmpty)
        XCTAssertEqual(route.unresolvedNames { _ in [route.address, "2001:db8::1"] }, route.hostnames)
        XCTAssertEqual(route.unresolvedNames { $0 == route.hostname ? [route.address] : [] }, ["miner.example.test"])
        XCTAssertFalse(route.accepts(local: "192.168.1.1", peer: "192.168.1.2"))
        XCTAssertFalse(route.accepts(local: "127.0.0.1", peer: "203.0.113.3"))
        XCTAssertTrue(route.accepts(local: "127.0.0.1", peer: "192.168.1.2"))
        let tls = AdminWebServer.Configuration.HTTPSConfiguration(certificatePath: cert, privateKeyPath: key,
                                                                  hostOverride: route.hostname, reloadToken: "fixture")
        let port = try await server.startLocalHTTPS(tls, route: route, port: 0)
        func get(_ host: String, _ path: String) throws -> String {
            try run("curl", ["-q", "-siS", "--max-time", "5", "--noproxy", "*", "--cacert", cert,
                             "--connect-to", "\(host):443:127.0.0.1:\(port)", "https://\(host)" + path])
        }
        let local = try get(route.hostname, "/api/auth/options")
        XCTAssertTrue(local.hasPrefix("HTTP/1.1 200"))
        XCTAssertTrue(local.contains("Connection: keep-alive"))
        XCTAssertTrue(local.contains("\"passkeysEnabled\":true"))
        let tunnel = try run("curl", ["-q", "-siS", "--max-time", "5", "--noproxy", "*",
                                      "-H", "Host: bot.example.test", "-H", "X-Forwarded-Proto: https",
                                      origin.absoluteString + "/api/auth/options"])
        let proxied = try run("curl", ["-q", "-siS", "--max-time", "5", "--noproxy", "*",
                                       "-H", "X-Forwarded-Host: bot.example.test", "-H", "X-Forwarded-Proto: https",
                                       origin.absoluteString + "/auth/discord/login"])
        XCTAssertTrue(proxied.contains("https://discord.com/oauth2/authorize"))
        XCTAssertTrue(proxied.contains("Secure"))
        XCTAssertTrue(tunnel.contains("Connection: close"))
        XCTAssertTrue(tunnel.contains("\"passkeysEnabled\":true"))
        XCTAssertTrue(try get("miner.example.test", "/health").hasPrefix("HTTP/1.1 200"))
        XCTAssertTrue(try get("miner.example.test", "/api/auth/options").hasPrefix("HTTP/1.1 404"))
        XCTAssertTrue(try get("miner.example.test", "/v1/users").hasPrefix("HTTP/1.1 404"))
        let unknown = try run("curl", ["-q", "-siS", "--max-time", "5", "--noproxy", "*", "--cacert", cert,
                                      "-H", "Host: wrong.example.test", "--connect-to", "bot.example.test:443:127.0.0.1:\(port)",
                                      "https://bot.example.test/health"])
        XCTAssertTrue(unknown.hasPrefix("HTTP/1.1 421"))
        // A second listener cannot take this port until proxy mode retires
        // the first one. Use an ephemeral port to leave the host's 443 alone.
        do {
            try await companion.startLocalHTTPS(tls, route: route, port: port)
            XCTFail("A second server bound the occupied HTTPS port")
        } catch {
            XCTAssertTrue(AdminWebServer.localHTTPSFailureDescription(error).contains("Reverse Proxy"))
        }
        app.settings.adminWebUI.localNetworkEnabled = true
        app.settings.adminWebUI.localSwiftMinerEnabled = true
        app.settings.adminWebUI.internetAccessEnabled = true
        app.settings.adminWebUI.hostname = route.hostname
        app.settings.adminWebUI.reverseProxyEnabled = true
        app.adminWebOriginListening = true
        app.localWebRoute = route
        app.localWebError = "Previous bind error"
        await app.updateAdminWebCertificateRenewalTask()
        XCTAssertNil(app.localWebRoute)
        XCTAssertNil(app.localWebError)
        XCTAssertNil(app.adminWebCertificateRenewalTask)
        XCTAssertEqual(app.adminWebCertificateRenewalConfiguration?.enabled, false)
        XCTAssertNil(app.adminWebCertificateRenewalConfiguration?.miner)
        XCTAssertTrue(app.adminWebIsListening)
        try await companion.startLocalHTTPS(tls, route: route, port: port)
        let (_, response) = try await URLSession.shared.data(from: origin.appendingPathComponent("health"))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    @MainActor
    func testReverseProxyPersistsAndOverridesDirectHTTPSWithoutLosingSettings() throws {
        let app = AppModel()
        var ui = try JSONDecoder().decode(AdminWebUISettings.self, from: Data(
            #"{"localNetworkEnabled":true,"localSwiftMinerEnabled":true,"hostname":"bot.example.test","requireHTTPS":true}"#.utf8
        ))
        XCTAssertFalse(ui.reverseProxyEnabled)
        XCTAssertTrue(ui.httpsEnabled)
        app.settings.adminWebUI = ui
        let original = app.createPreferencesSnapshot()
        ui.reverseProxyEnabled = true
        app.settings.adminWebUI = try JSONDecoder().decode(AdminWebUISettings.self, from: JSONEncoder().encode(ui))
        XCTAssertEqual(app.settings.adminWebUI, ui)
        XCTAssertNotEqual(original, app.createPreferencesSnapshot())
        XCTAssertFalse(ui.httpsEnabled)
        XCTAssertTrue(ui.requireHTTPS)
        XCTAssertEqual(ui.bindHost, "127.0.0.1")
        XCTAssertEqual(ui.port, 38888)
        for tunnel in [false, true] {
            app.settings.adminWebUI.internetAccessEnabled = tunnel
            app.settings.adminWebUI.publicBaseURL = ""
            XCTAssertEqual(app.adminWebLaunchURL()?.absoluteString, "https://bot.example.test")
            XCTAssertEqual(app.adminWebDiscordRedirectURL(), "https://bot.example.test/auth/discord/callback")
            app.settings.adminWebUI.publicBaseURL = "proxy.example.test:8443"
            XCTAssertEqual(app.adminWebBaseURL(), "https://proxy.example.test:8443")
            XCTAssertEqual(app.adminWebDiscordRedirectURL(), "https://proxy.example.test:8443/auth/discord/callback")
        }
        ui.reverseProxyEnabled = false
        XCTAssertTrue(ui.httpsEnabled && ui.localSwiftMinerEnabled)
    }

    @MainActor
    func testLocalDashboardSettingsAndPairedHostname() throws {
        let legacy = try JSONDecoder().decode(AdminWebUISettings.self, from: Data(#"{"httpsEnabled":true}"#.utf8))
        XCTAssertFalse(legacy.localNetworkEnabled)
        let app = AppModel()
        app.settings.adminWebUI = legacy
        app.settings.adminWebUI.localNetworkEnabled = true
        app.settings.adminWebUI.localSwiftMinerEnabled = true
        app.settings.adminWebUI.hostname = "bot.example.test"
        app.settings.adminWebUI.additionalTunnelHostnames = [
            .init(hostname: "miner.example.test", service: "http://localhost:8080", label: "SwiftMiner")
        ]
        let roundTrip = try JSONDecoder().decode(AdminWebUISettings.self, from: JSONEncoder().encode(app.settings.adminWebUI))
        XCTAssertTrue(roundTrip.localNetworkEnabled && roundTrip.localSwiftMinerEnabled)
        for tunnel in [true, false] {
            app.settings.adminWebUI.internetAccessEnabled = tunnel
            XCTAssertEqual(app.adminWebLaunchURL()?.absoluteString, "https://bot.example.test")
            XCTAssertEqual(app.adminWebDiscordRedirectURL(), "https://bot.example.test/auth/discord/callback")
        }
        app.settings.swiftMiner = SwiftMinerSettings()
        XCTAssertNil(app.registeredLocalMiner)
        app.settings.swiftMiner.enabled = true
        app.settings.swiftMiner.apiKey = "fixture"
        app.settings.swiftMiner.webhookSecret = "fixture"
        XCTAssertEqual(app.registeredLocalMiner?.hostname, "miner.example.test")
        app.localWebRoute = .init(hostname: "bot.example.test", address: "192.168.1.42", miner: app.registeredLocalMiner)
        XCTAssertFalse(String(decoding: app.companionTunnelInfoResponse().body, as: UTF8.self).contains("192.168.1.42"))
        XCTAssertTrue(String(decoding: app.companionTunnelInfoResponse(local: true).body, as: UTF8.self).contains("192.168.1.42"))
        app.settings.swiftMiner.baseURL = "http://127.0.0.1:8081"
        XCTAssertNil(app.registeredLocalMiner)
    }

    @MainActor
    func testAnnouncerLiveStatusIsRestrictedAndDistinguishesPendingFromIdle() async {
        let server = AdminWebServer()
        let path = "/api/announcer/live"
        let anonymous = await server.testProcessRequest(makeRequest(path: path))
        XCTAssertEqual(statusCode(from: anonymous), 401)
        let member = await server.testSeedSession(memberRole: true)
        let forbidden = await server.testProcessRequest(makeRequest(path: path, cookie: member.id))
        XCTAssertEqual(statusCode(from: forbidden), 403)
        let admin = await server.testSeedSession()
        let unavailable = await server.testProcessRequest(makeRequest(path: path, cookie: admin.id))
        XCTAssertEqual(statusCode(from: unavailable), 503)

        let app = AppModel()
        for state in [VoiceConnectionStatus.connecting, .disconnecting, .recovering("fixture")] {
            app.voiceConnectionStatus = state
            XCTAssertTrue(app.adminWebAnnouncerLiveState().isTransitioning)
        }
        app.voiceConnectionStatus = .connected
        app.webAnnouncerRejoining = true
        let oldSession = app.adminWebAnnouncerLiveState()
        XCTAssertTrue(oldSession.isConnected && oldSession.isTransitioning)
        XCTAssertEqual(oldSession.connectionLabel, "Reconnecting")
        app.webAnnouncerRejoining = false
        XCTAssertFalse(app.adminWebAnnouncerLiveState().isTransitioning)
        app.voiceConnectionStatus = .idle
        XCTAssertFalse(app.adminWebAnnouncerLiveState().isTransitioning)
        app.voiceConnectionStatus = .failed("fixture")
        XCTAssertTrue(app.adminWebAnnouncerLiveState().hasFailed)
        app.voiceConnectionStatus = .idle
    }

    func testProxyHealthProbesReturnMatchingHeadersWithoutAHeadBody() async throws {
        let server = AdminWebServer()
        let member = await server.testSeedSession(memberRole: true)
        for cookie in [nil, member.id] as [String?] {
            let get = await server.testProcessRequest(makeRequest(path: "/health", cookie: cookie))
            XCTAssertEqual(statusCode(from: get), 200)
            let body = bodyString(from: get)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
            XCTAssertEqual(json["status"] as? String, "ok")
            XCTAssertEqual(json["paired"] as? Bool, false)
            let head = await server.testProcessRequest(makeRequest(method: "HEAD", path: "/health", cookie: cookie))
            XCTAssertEqual(head, get.dropLast(body.utf8.count))
            for path in ["/", "/index.html"] {
                let page = await server.testProcessRequest(makeRequest(method: "HEAD", path: path, cookie: cookie))
                XCTAssertEqual(statusCode(from: page), 200)
                XCTAssertTrue(bodyString(from: page).isEmpty)
            }
        }
    }

    func testProxyConnectionReuseMatchesHTTPTransport() async throws {
        for useNIO in [false, true] {
            let server = AdminWebServer()
            let base = try await server.testStartMediaTransport(useNIO: useNIO)
            let client = URLSession(configuration: .ephemeral)
            defer { client.invalidateAndCancel() }
            do {
                for path in ["js/api.js", "js/lifecycle.js", "js/utils.js"] {
                    let request = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: 5)
                    let (body, response) = try await client.data(for: request)
                    let http = try XCTUnwrap(response as? HTTPURLResponse)
                    XCTAssertEqual(http.statusCode, 200)
                    XCTAssertFalse(body.isEmpty)
                    XCTAssertEqual(http.value(forHTTPHeaderField: "Connection")?.lowercased(),
                                   useNIO ? "keep-alive" : "close", path)
                }
            } catch {
                await server.stop()
                throw error
            }
            await server.stop()
        }
    }

    func testChannelSavesRejectVoiceOverrides() async throws {
        let server = AdminWebServer()
        let admin = await server.testSeedSession()
        let path = "/api/announcer/config/upsert"
        let mix = "kokoro:af_nicole+am_puck@40~110"
        for (channel, members, expected) in [("", [:], "upsert_failed"), (mix, [:], "invalid_payload"),
            ("", ["123": mix], "invalid_payload"), ("", ["name": mix], "invalid_payload"),
            ("", ["123": mix + "~120"], "invalid_payload"), ("", ["123": "kokoro:af_bella~1"], "invalid_payload")] {
            let config = AnnouncerVoiceChannelConfig(id: "one", name: "Lounge", preferredVoiceIdentifier: channel, memberVoices: members)
            let body = try JSONEncoder().encode(AdminWebAnnouncerConfigUpsertPatch(config: config))
            let response = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: admin.id, csrf: admin.csrf, body: body))
            XCTAssertTrue(bodyString(from: response).contains(expected))
        }
    }

    func testCustomVoiceLibraryChecksCSRFAndConcurrentAdminEdits() async throws {
        actor Library {
            var settings = VoiceSettings()
            func apply(_ edit: AnnouncerCustomVoiceEdit) throws -> [String: String] {
                try settings.editCustomVoice(edit)
                return settings.customVoices
            }
        }
        let library = Library()
        let server = AdminWebServer()
        await server.testSetCustomVoiceEditor { try await library.apply($0) }
        let first = await server.testSeedSession(userID: "111")
        let second = await server.testSeedSession(userID: "222")
        let path = "/api/announcer/custom-voice"
        let id = "kokoro:af_nicole+am_puck@40~110"
        let save = AnnouncerCustomVoiceEdit(action: .save, voiceID: id, name: "Night shift")
        let body = try JSONEncoder().encode(save)
        let denied = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: first.id, body: body))
        XCTAssertEqual(statusCode(from: denied), 403)
        let created = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: first.id, csrf: first.csrf, body: body))
        XCTAssertEqual(statusCode(from: created), 200)
        XCTAssertTrue(bodyString(from: created).contains("Night shift"))
        let stale = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: second.id, csrf: second.csrf, body: body))
        XCTAssertEqual(statusCode(from: stale), 409)
        let replacement = "kokoro:af_nicole+am_puck@70"
        let update = AnnouncerCustomVoiceEdit(action: .update, voiceID: id, previousName: "Night shift", replacementID: replacement)
        let updateBody = try JSONEncoder().encode(update)
        let updated = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: first.id, csrf: first.csrf, body: updateBody))
        XCTAssertEqual(statusCode(from: updated), 200)
        XCTAssertTrue(bodyString(from: updated).contains(replacement))
        let conflict = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: second.id, csrf: second.csrf, body: updateBody))
        XCTAssertEqual(statusCode(from: conflict), 409)
        let removal = AnnouncerCustomVoiceEdit(action: .remove, voiceID: replacement, previousName: "Night shift")
        let removeBody = try JSONEncoder().encode(removal)
        let removed = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: second.id, csrf: second.csrf, body: removeBody))
        XCTAssertEqual(statusCode(from: removed), 200)
        let remaining = await library.settings.customVoices
        XCTAssertTrue(remaining.isEmpty)
    }

    func testOnlyAdminsCanPreviewOrChangeAnnouncerVoices() async throws {
        let server = AdminWebServer()
        let mix = "kokoro:af_nicole+am_puck@40"
        let config = AnnouncerVoiceChannelConfig(id: "one", name: "Lounge", memberVoices: ["123": mix])
        let requests = [
            ("voice-preview", try JSONEncoder().encode(["voiceID": mix])),
            ("custom-voice", try JSONEncoder().encode(AnnouncerCustomVoiceEdit(action: .save, voiceID: mix, name: "Night shift"))),
            ("settings", try JSONEncoder().encode(["preferredVoiceIdentifier": mix])),
            ("config/upsert", try JSONEncoder().encode(AdminWebAnnouncerConfigUpsertPatch(config: config)))
        ]
        let viewer = await server.testSeedSession(viewerRole: true)
        let member = await server.testSeedSession(memberRole: true)
        for (route, body) in requests {
            for session in [viewer, member] {
                let request = makeRequest(method: "POST", path: "/api/announcer/" + route, cookie: session.id, csrf: session.csrf, body: body)
                let denied = await server.testProcessRequest(request)
                XCTAssertEqual(statusCode(from: denied), 403, route)
            }
        }
    }

    func testDefaultVoicePatchValidatesMixAndAllowsAutomaticSelection() async throws {
        let server = AdminWebServer()
        let admin = await server.testSeedSession()
        let path = "/api/announcer/settings"
        for id in ["", "kokoro:am_puck+af_nicole@30~95", "kokoro:am_puck+af_nicole@200"] {
            let body = try JSONEncoder().encode(["preferredVoiceIdentifier": id])
            let response = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: admin.id, csrf: admin.csrf, body: body))
            XCTAssertTrue(bodyString(from: response).contains(id.hasSuffix("@200") ? "invalid_payload" : "update_failed"))
        }
    }

    func testVoicePreviewRequiresActiveAdminAndLimitsCustomText() async throws {
        let server = AdminWebServer()
        let admin = await server.testSeedSession()
        let viewer = await server.testSeedSession(viewerRole: true)
        let path = "/api/announcer/voice-preview"
        let body = try JSONEncoder().encode(["voiceID": "kokoro:unknown", "text": String(repeating: "🎵", count: 60)])
        let anonymous = await server.testProcessRequest(makeRequest(method: "POST", path: path, body: body))
        XCTAssertEqual(statusCode(from: anonymous), 401)
        let denied = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: viewer.id, csrf: viewer.csrf, body: body))
        XCTAssertEqual(statusCode(from: denied), 403)
        let missing = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: admin.id, body: body))
        XCTAssertEqual(statusCode(from: missing), 403)
        for fields in [
            ["text": "Missing voice"],
            ["voiceID": "", "text": "Hi", "channel": "123"],
            ["voiceID": "", "scope": "unknown"],
            ["voiceID": "kokoro:af_bella", "scope": "automatic"],
            ["voiceID": "", "text": String(repeating: "a", count: 121)],
            ["voiceID": "", "text": String(repeating: "🎵", count: 61)],
            ["voiceID": "", "text": "One\nTwo"],
            ["voiceID": "", "text": "Test\u{0}"]
        ] {
            let payload = try JSONEncoder().encode(fields)
            let invalid = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: admin.id, csrf: admin.csrf, body: payload))
            XCTAssertEqual(statusCode(from: invalid), 400)
        }
        let raw = makeRequest(method: "POST", path: path, cookie: admin.id, csrf: admin.csrf, body: body)
        let unavailable = await server.testProcessRequest(raw)
        XCTAssertEqual(statusCode(from: unavailable), 422)
        let busy = await server.testProcessRequest(raw)
        XCTAssertEqual(statusCode(from: busy), 429)
        await server.testSetStatusProvider { Self.nodeStatus(managed: true) }
        let passive = await server.testProcessRequest(raw)
        XCTAssertEqual(statusCode(from: passive), 409)
    }

    func testVoicePreviewReturnsRealSystemSpeechAsUncachedWAV() async throws {
        let server = AdminWebServer()
        let admin = await server.testSeedSession()
        guard let voice = VoiceTTSSource.selectableVoiceOptions().first(where: { $0.identifier.hasPrefix("com.apple.") }) else {
            throw XCTSkip("A downloaded English Apple voice is required for this integration test")
        }
        let body = try JSONEncoder().encode(["voiceID": voice.identifier])
        let raw = makeRequest(method: "POST", path: "/api/announcer/voice-preview", cookie: admin.id, csrf: admin.csrf, body: body)
        let response = await server.testProcessRequest(raw)
        XCTAssertEqual(statusCode(from: response), 200)
        let split = try XCTUnwrap(response.range(of: Data("\r\n\r\n".utf8)))
        let headers = String(decoding: response[..<split.lowerBound], as: UTF8.self).lowercased()
        XCTAssertTrue(headers.contains("content-type: audio/wav"))
        XCTAssertTrue(headers.contains("cache-control: no-store"))
        let wav = Data(response[split.upperBound...])
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertGreaterThan(wav.count, 48_000)
        guard wav.count >= 44 else { return }
        XCTAssertEqual(wav.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 40, as: UInt32.self) }, UInt32(wav.count - 44))

        // Use a separate server to avoid depending on the preview throttle's clock.
        let other = AdminWebServer()
        let user = await other.testSeedSession()
        let custom = try JSONEncoder().encode(["voiceID": voice.identifier, "text": "Hello."])
        let request = makeRequest(method: "POST", path: "/api/announcer/voice-preview", cookie: user.id, csrf: user.csrf, body: custom)
        let spoken = await other.testProcessRequest(request)
        XCTAssertEqual(statusCode(from: spoken), 200)
        let separator = try XCTUnwrap(spoken.range(of: Data("\r\n\r\n".utf8)))
        let short = spoken[separator.upperBound...]
        XCTAssertTrue(short.starts(with: "RIFF".utf8))
        XCTAssertGreaterThan(short.count, 10_000)
        XCTAssertLessThan(short.count, wav.count)
    }

    // MARK: - Helpers

    func testRecordingCommentsEnforceIdentityCSRFMemberAccessAndReadOnlyRoles() async throws {
        let server = AdminWebServer()
        let comment = RecordingComment(id: UUID(), recordingKey: "node|clip", authorID: "123", authorName: "John", text: "Existing", createdAt: Date())
        await server.testSetRecordingComments(
            read: { token in token == "allowed" ? [comment] : nil },
            write: { token, id, userID, name, text in
                guard token == "allowed" else { return nil }
                return RecordingComment(id: id, recordingKey: "node|clip", authorID: userID, authorName: name, text: text, createdAt: Date())
            },
            mayPlay: { userID, token in userID == "member" && token == "allowed" }
        )
        let admin = await server.testSeedSession(userID: "admin")
        let viewer = await server.testSeedSession(viewerRole: true)
        let member = await server.testSeedSession(memberRole: true, userID: "member")
        let otherMember = await server.testSeedSession(memberRole: true, userID: "outsider")
        let id = UUID().uuidString
        let body = Data("{\"id\":\"\(id)\",\"text\":\" New comment \",\"authorID\":\"forged\",\"authorName\":\"Forged\"}".utf8)
        let path = "/api/media/comments?id=allowed"
        let anonymous = await server.testProcessRequest(makeRequest(path: path))
        XCTAssertEqual(statusCode(from: anonymous), 401)
        let read = await server.testProcessRequest(makeRequest(path: path, cookie: viewer.id))
        XCTAssertEqual(statusCode(from: read), 200)
        XCTAssertTrue(bodyString(from: read).contains("\"canComment\":false"))
        let viewerWrite = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: viewer.id, csrf: viewer.csrf, body: body))
        XCTAssertEqual(statusCode(from: viewerWrite), 403)
        let noCSRF = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: admin.id, body: body))
        XCTAssertEqual(statusCode(from: noCSRF), 403)
        for method in ["GET", "POST"] {
            let denied = await server.testProcessRequest(makeRequest(method: method, path: path, cookie: otherMember.id, csrf: otherMember.csrf, body: method == "POST" ? body : Data()))
            XCTAssertEqual(statusCode(from: denied), 403)
        }
        for session in [admin, member] {
            let response = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: session.id, csrf: session.csrf, body: body))
            XCTAssertEqual(statusCode(from: response), 200)
            XCTAssertTrue(bodyString(from: response).contains("\"authorName\":\"Audit Fixture\""))
            XCTAssertFalse(bodyString(from: response).contains("forged"))
            XCTAssertTrue(bodyString(from: response).contains("\"text\":\"New comment\""))
        }
        let memberRead = await server.testProcessRequest(makeRequest(path: path, cookie: member.id))
        XCTAssertEqual(statusCode(from: memberRead), 200)
        let missing = await server.testProcessRequest(makeRequest(path: "/api/media/comments?id=missing", cookie: admin.id))
        XCTAssertEqual(statusCode(from: missing), 404)
        let invalid = Data("{\"id\":\"\(id)\",\"text\":\"  \"}".utf8)
        let rejected = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: admin.id, csrf: admin.csrf, body: invalid))
        XCTAssertEqual(statusCode(from: rejected), 400)
        await server.testSetStatusProvider { Self.nodeStatus(managed: true) }
        let passive = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: admin.id, csrf: admin.csrf, body: body))
        XCTAssertEqual(statusCode(from: passive), 409)
    }

    func testRecordingCommentStorageFailuresAreVisibleAndMediaGrantsDoNotAuthorizeComments() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        await server.testSetRecordingComments(read: { _ in throw CocoaError(.fileReadCorruptFile) }, write: { _, _, _, _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        let path = "/api/media/comments?id=clip"
        let read = await server.testProcessRequest(makeRequest(path: path, cookie: session.id))
        XCTAssertEqual(statusCode(from: read), 503)
        let body = Data("{\"id\":\"\(UUID().uuidString)\",\"text\":\"Save\"}".utf8)
        let write = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: session.id, csrf: session.csrf, body: body))
        XCTAssertEqual(statusCode(from: write), 503)
        let token = await server.testMintMediaAccessToken(sessionID: session.id)
        let grantOnly = await server.testProcessRequest(makeRequest(path: path + "&token=" + token))
        XCTAssertEqual(statusCode(from: grantOnly), 401)
    }

    private func makeRequest(
        method: String = "GET",
        path: String,
        cookie: String? = nil,
        bearer: String? = nil,
        userAgent: String? = nil,
        csrf: String? = nil,
        accept: String? = nil,
        body: Data = Data()
    ) -> Data {
        var head = "\(method) \(path) HTTP/1.1\r\nHost: localhost\r\n"
        if let cookie { head += "Cookie: swiftbot_admin_session=\(cookie)\r\n" }
        if let bearer { head += "Authorization: Bearer \(bearer)\r\n" }
        if let userAgent { head += "User-Agent: \(userAgent)\r\n" }
        if let csrf { head += "X-Admin-CSRF: \(csrf)\r\n" }
        if let accept { head += "Accept: \(accept)\r\n" }
        if !body.isEmpty { head += "Content-Length: \(body.count)\r\n" }
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }

    private func statusCode(from response: Data) -> Int {
        guard let text = String(data: response.prefix(64), encoding: .utf8),
              let line = text.split(separator: "\r\n").first else { return -1 }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, let code = Int(parts[1]) else { return -1 }
        return code
    }

    private func bodyString(from response: Data) -> String {
        guard let separator = response.range(of: Data("\r\n\r\n".utf8)) else { return "" }
        return String(data: response[separator.upperBound...], encoding: .utf8) ?? ""
    }

    private let browserUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15"

    // MARK: - Session authentication

    private static func nodeStatus(managed: Bool, configuredMode: String = "Standby") -> AdminWebStatusPayload {
        AdminWebStatusPayload(botStatus: "running", botUsername: "Example Bot", botAvatarURL: nil,
                              connectedServerCount: 1, gatewayEventCount: 5, uptimeText: "1h",
                              webUIEnabled: true, webUIBaseURL: "https://max.example",
                              clusterMode: configuredMode, runtimeState: "idle", isFailoverManagedNode: managed)
    }

    func testBackupPairingRequiresWritableAdminAndCSRF() async throws {
        let server = AdminWebServer()
        let admin = await server.testSeedSession(expiresIn: 86_400)
        let stale = await server.testSeedSession()
        let viewer = await server.testSeedSession(expiresIn: 86_400, viewerRole: true)
        let member = await server.testSeedSession(memberRole: true)
        let path = "/api/swiftmesh/backup"
        for operation in ["start", "status", "close"] {
            let body = try JSONEncoder().encode(["operation": operation])
            let cases: [(String?, String?, Int)] = [
                (nil, nil, 401), (member.id, member.csrf, 403), (viewer.id, viewer.csrf, 403),
                (admin.id, "invalid", 403), (stale.id, stale.csrf, 401), (admin.id, admin.csrf, 503)
            ]
            for (id, csrf, expected) in cases {
                let request = makeRequest(method: "POST", path: path, cookie: id, csrf: csrf, body: body)
                let response = await server.testProcessRequest(request, peerIP: "127.0.0.1")
                XCTAssertEqual(statusCode(from: response), expected)
            }
        }
        await server.testSetStatusProvider { Self.nodeStatus(managed: true) }
        let request = makeRequest(method: "POST", path: path, cookie: admin.id, csrf: admin.csrf,
                                  body: try JSONEncoder().encode(["operation": "start"]))
        let locked = await server.testProcessRequest(request, peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: locked), 409)
    }

    func testStandbyHomepageReplacesDashboardForEverySessionAndKeepsMediaServing() async throws {
        let server = AdminWebServer()
        await server.testSetStatusProvider { Self.nodeStatus(managed: true) }
        let admin = await server.testSeedSession()
        let member = await server.testSeedSession(memberRole: true)
        for cookie in [nil, admin.id, member.id] as [String?] {
            for path in ["/", "/index.html"] {
                let response = await server.testProcessRequest(makeRequest(path: path, cookie: cookie))
                XCTAssertEqual(statusCode(from: response), 200)
                XCTAssertTrue(bodyString(from: response).contains("data-node-page=\"standby\""))
                XCTAssertFalse(bodyString(from: response).contains("id=\"appShell\""))
                let wire = String(decoding: response, as: UTF8.self)
                XCTAssertTrue(wire.contains("script-src 'self' 'nonce-"))
                XCTAssertTrue(wire.contains("<script nonce=\""))
                XCTAssertTrue(wire.contains("Cache-Control: no-store"))
            }
        }
        let head = await server.testProcessRequest(makeRequest(method: "HEAD", path: "/index.html"))
        XCTAssertEqual(statusCode(from: head), 200)
        XCTAssertTrue(bodyString(from: head).isEmpty)
        await server.setRecordingRequestHandler { _, _ in
            Data("HTTP/1.1 206 Partial Content\r\nContent-Type: video/mp4\r\n\r\nfixture-media".utf8)
        }
        let media = await server.testProcessRequest(makeRequest(path: "/v1/media/stream?id=fixture"))
        XCTAssertEqual(statusCode(from: media), 206, "The dedicated media handler still owns authentication and serving")
        XCTAssertEqual(bodyString(from: media), "fixture-media")
        let edit = await server.testProcessRequest(makeRequest(method: "POST", path: "/api/config",
                                                               cookie: admin.id, csrf: admin.csrf))
        XCTAssertEqual(statusCode(from: edit), 409)
        XCTAssertTrue(bodyString(from: edit).contains("failover_managed"))
    }

    func testBrowserSurfaceFollowsRuntimeOwnershipAcrossPromotionAndDemotion() async throws {
        let server = AdminWebServer()
        // A saved Standby can be the active Primary after a takeover.
        await server.testSetStatusProvider { Self.nodeStatus(managed: false) }
        let primary = await server.testProcessRequest(makeRequest(path: "/"))
        XCTAssertTrue(bodyString(from: primary).contains("data-node-page=\"dashboard\""))
        let live = await server.testProcessRequest(makeRequest(path: "/live", accept: "application/json"))
        let primaryJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bodyString(from: live).utf8)) as? [String: Any])
        XCTAssertEqual(primaryJSON["isFailoverManagedNode"] as? Bool, false)
        XCTAssertNil(primaryJSON["webUIBaseURL"], "The public role probe must not expose configured addresses")
        let asset = await server.testProcessRequest(makeRequest(path: "/assets/node-role.js"))
        XCTAssertEqual(statusCode(from: asset), 200)
        // A saved Primary can lose ownership; the homepage and mutation gate
        // must agree even though its configured role did not change.
        await server.testSetStatusProvider { Self.nodeStatus(managed: true, configuredMode: "Leader") }
        let demoted = await server.testProcessRequest(makeRequest(path: "/"))
        XCTAssertTrue(bodyString(from: demoted).contains("data-node-page=\"standby\""))
        let lost = await server.testProcessRequest(makeRequest(path: "/live", accept: "application/json"))
        let lostJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(bodyString(from: lost).utf8)) as? [String: Any])
        XCTAssertEqual(lostJSON["isFailoverManagedNode"] as? Bool, true)
        let admin = await server.testSeedSession()
        let denied = await server.testProcessRequest(makeRequest(method: "POST", path: "/api/config",
                                                                 cookie: admin.id, csrf: admin.csrf))
        XCTAssertEqual(statusCode(from: denied), 409)
    }

    func testStatusPreviewRequiresWritableAdminCSRFAndKnownScene() async {
        let server = AdminWebServer()
        let path = "/api/bot/status/preview"
        let body = Data(#"{"botProfile":{"tone":"playful","customTone":"","dynamicStatusEnabled":false},"scene":"unknown"}"#.utf8)
        let anonymous = await server.testProcessRequest(makeRequest(method: "POST", path: path, body: body))
        XCTAssertEqual(statusCode(from: anonymous), 401)
        let viewer = await server.testSeedSession(viewerRole: true)
        let member = await server.testSeedSession(memberRole: true)
        for session in [viewer, member] {
            let denied = await server.testProcessRequest(makeRequest(
                method: "POST", path: path, cookie: session.id, csrf: session.csrf, body: body
            ))
            XCTAssertEqual(statusCode(from: denied), 403)
        }
        let admin = await server.testSeedSession()
        let noToken = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: admin.id, body: body))
        XCTAssertEqual(statusCode(from: noToken), 403)
        let request = makeRequest(method: "POST", path: path, cookie: admin.id, csrf: admin.csrf, body: body)
        let invalid = await server.testProcessRequest(request)
        XCTAssertEqual(statusCode(from: invalid), 400)
        await server.testSetStatusProvider { Self.nodeStatus(managed: true) }
        let standby = await server.testProcessRequest(request)
        XCTAssertEqual(statusCode(from: standby), 409)
    }

    func testIntegrationsRequireAdministratorAndHighlighterWritesRequireCSRF() async {
        let server = AdminWebServer()
        let path = "/api/integrations"
        let action = path + "/highlighter"
        let anonymous = await server.testProcessRequest(makeRequest(path: path))
        XCTAssertEqual(statusCode(from: anonymous), 401)
        let viewer = await server.testSeedSession(viewerRole: true)
        let member = await server.testSeedSession(memberRole: true)
        for session in [viewer, member] {
            let read = await server.testProcessRequest(makeRequest(path: path, cookie: session.id))
            let write = await server.testProcessRequest(makeRequest(method: "POST", path: action, cookie: session.id, csrf: session.csrf))
            XCTAssertEqual(statusCode(from: read), 403)
            XCTAssertEqual(statusCode(from: write), 403)
        }
        let admin = await server.testSeedSession()
        let missingToken = await server.testProcessRequest(makeRequest(method: "POST", path: action, cookie: admin.id))
        XCTAssertEqual(statusCode(from: missingToken), 403)
        let invalid = await server.testProcessRequest(makeRequest(method: "POST", path: action, cookie: admin.id, csrf: admin.csrf))
        XCTAssertEqual(statusCode(from: invalid), 400)
        await server.testSetStatusProvider { Self.nodeStatus(managed: true) }
        let standby = await server.testProcessRequest(makeRequest(method: "POST", path: action, cookie: admin.id, csrf: admin.csrf))
        XCTAssertEqual(statusCode(from: standby), 409)
    }

    func testModerationActivityRequiresAdministrator() async {
        let server = AdminWebServer()
        let path = "/api/automations?category=moderation"
        let anonymous = await server.testProcessRequest(makeRequest(path: path))
        XCTAssertEqual(statusCode(from: anonymous), 401)
        let viewer = await server.testSeedSession(viewerRole: true)
        let denied = await server.testProcessRequest(makeRequest(path: path, cookie: viewer.id))
        XCTAssertEqual(statusCode(from: denied), 403)
        let admin = await server.testSeedSession(expiresIn: 24 * 60 * 60)
        let allowed = await server.testProcessRequest(makeRequest(path: path, cookie: admin.id))
        XCTAssertEqual(statusCode(from: allowed), 503, "Admin should reach the absent moderation provider")
    }

    func testRemovedSwiftMeshPairingRouteIsNotFound() async {
        let server = AdminWebServer()
        let response = await server.testProcessRequest(makeRequest(method: "POST", path: "/api/swiftmesh/pair"))
        XCTAssertEqual(statusCode(from: response), 404)
    }
    func testUnauthenticatedRequestIsRejected() async {
        let server = AdminWebServer()
        let response = await server.testProcessRequest(makeRequest(path: "/api/me"))
        XCTAssertEqual(statusCode(from: response), 401, "No credentials must not reach a protected route")
    }

    func testUnknownSessionCookieIsRejected() async {
        let server = AdminWebServer()
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/me", cookie: "not-a-real-session-id")
        )
        XCTAssertEqual(statusCode(from: response), 401, "A forged cookie must not authenticate")
    }

    func testValidSessionCookieAuthenticates() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/me", cookie: session.id)
        )
        XCTAssertEqual(statusCode(from: response), 200)
        XCTAssertTrue(bodyString(from: response).contains(session.csrf), "/api/me should hand back the session CSRF token")
    }

    func testBearerTokenIsRejected() async {
        // Bearer sessions existed only for the removed Remote Control app.
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/me", bearer: session.id)
        )
        XCTAssertEqual(statusCode(from: response), 401, "Only the session cookie may authenticate")
    }

    func testSessionTokenIsNotHandedOutOverTheAPI() async {
        // /api/auth/session used to return the session ID for the Remote app,
        // which defeats the HttpOnly cookie.
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/auth/session", cookie: session.id)
        )
        XCTAssertNotEqual(statusCode(from: response), 200)
        XCTAssertFalse(bodyString(from: response).contains(session.id))
    }

    func testExpiredSessionIsRejected() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession(expiresIn: -1)
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/me", cookie: session.id)
        )
        XCTAssertEqual(statusCode(from: response), 401, "A session past its expiry must not authenticate")
    }

    func testRevokedSessionIsRejected() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        await server.testRevokeSession(session.id)
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/me", cookie: session.id)
        )
        XCTAssertEqual(statusCode(from: response), 401, "A revoked session must stop working immediately")
    }

    func testDisablingAllowListRevokesDiscordAdminsButPreservesOtherSessionTypes() async {
        let server = AdminWebServer()
        await server.testApplyAllowedUserIDs(["412378964087275541"])
        let formerListedAdmin = await server.testSeedSession(userID: "412378964087275541")
        let localAdmin = await server.testSeedSession(userID: "local:admin")
        let member = await server.testSeedSession(memberRole: true, userID: "280129381292318720")

        await server.testApplyAllowedUserIDs([" 412378964087275541 ", "412378964087275541"])
        let stillListed = await server.testProcessRequest(makeRequest(path: "/api/me", cookie: formerListedAdmin.id))
        XCTAssertEqual(statusCode(from: stillListed), 200, "Equivalent list formatting must not revoke a still-authorized administrator")

        await server.testApplyAllowedUserIDs([])

        let revoked = await server.testProcessRequest(makeRequest(path: "/api/me", cookie: formerListedAdmin.id))
        XCTAssertEqual(statusCode(from: revoked), 401, "Changing to manager authorization must end sessions granted by the old list")
        for preserved in [localAdmin, member] {
            let response = await server.testProcessRequest(makeRequest(path: "/api/me", cookie: preserved.id))
            XCTAssertEqual(statusCode(from: response), 200, "The policy transition must not revoke unrelated session types")
        }
    }

    // MARK: - Sign-in handoff

    private func rawRequest(_ method: String, _ path: String, host: String, extraHeaders: [String] = [], body: Data = Data()) -> Data {
        var head = "\(method) \(path) HTTP/1.1\r\nHost: \(host)\r\nUser-Agent: \(browserUA)\r\n"
        for header in extraHeaders { head += header + "\r\n" }
        if !body.isEmpty { head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n" }
        var data = Data((head + "\r\n").utf8)
        data.append(body)
        return data
    }

    private func location(from response: Data) -> String? {
        let text = String(decoding: response.prefix(2048), as: UTF8.self)
        return text.components(separatedBy: "\r\n")
            .first { $0.lowercased().hasPrefix("location:") }
            .map { String($0.dropFirst("location:".count)).trimmingCharacters(in: .whitespaces) }
    }

    func testDiscordSignInStartedOnAnotherHostMovesToTheCallbackHost() async {
        // The state cookie must be set on the host Discord returns to.
        let server = AdminWebServer()
        await server.testConfigureSignIn(publicBaseURL: "https://bot.example.com", discordClient: true)
        let response = await server.testProcessRequest(rawRequest("GET", "/auth/discord/login", host: "192.168.1.5:38888"))
        XCTAssertEqual(statusCode(from: response), 302)
        XCTAssertEqual(location(from: response), "https://bot.example.com/auth/discord/login")
        XCTAssertFalse(String(decoding: response, as: UTF8.self).contains("swiftbot_oauth_state"))
    }

    func testDiscordSignInOnTheCallbackHostGoesToDiscord() async {
        let server = AdminWebServer()
        await server.testConfigureSignIn(publicBaseURL: "https://bot.example.com", discordClient: true)
        let response = await server.testProcessRequest(rawRequest("GET", "/auth/discord/login", host: "bot.example.com"))
        XCTAssertEqual(statusCode(from: response), 302)
        XCTAssertTrue(location(from: response)?.hasPrefix("https://discord.com/oauth2/authorize") == true)
        XCTAssertTrue(String(decoding: response, as: UTF8.self).contains("swiftbot_oauth_state="))
    }

    func testLocalProxyPinsHTTPSAndKeepsPasswordLoginPrivate() async throws {
        var settings = AdminWebUISettings()
        for value in ["", "http://bot.example.com", "https://user@bot.example.com", "https://bot.example.com/path"] {
            settings.publicBaseURL = value
            XCTAssertNil(settings.proxyHTTPSOrigin)
        }
        settings.publicBaseURL = "bot.example.com"
        XCTAssertEqual(settings.proxyHTTPSOrigin, "https://bot.example.com")
        let server = AdminWebServer()
        await server.testConfigureSignIn(publicBaseURL: try XCTUnwrap(settings.proxyHTTPSOrigin),
                                         discordClient: true, localPassword: "fixture-pass", requireProxyHTTPS: true)
        let upstream = "host.docker.internal:38888"
        let headers = ["X-Forwarded-Proto: https", "X-Forwarded-Host: bot.example.com:443"]
        func send(_ path: String, _ extra: [String], method: String = "GET", peer: String = "127.0.0.1") async -> Data {
            await server.testProcessRequest(rawRequest(method, path, host: upstream, extraHeaders: extra,
                                                       body: method == "POST" ? passwordBody : Data()), peerIP: peer)
        }
        for fields in [headers, ["X-Forwarded-Proto: https"]] {
            let login = await send("/auth/discord/login", fields)
            let url = try XCTUnwrap(location(from: login))
            XCTAssertTrue(url.hasPrefix("https://discord.com/oauth2/authorize"))
            XCTAssertEqual(URLComponents(string: url)?.queryItems?.first { $0.name == "redirect_uri" }?.value,
                           "https://bot.example.com/auth/discord/callback")
            XCTAssertTrue(String(decoding: login, as: UTF8.self).contains("Secure"))
        }
        let options = await send("/api/auth/options", headers)
        XCTAssertTrue(bodyString(from: options).contains("\"localEnabled\":false"))
        let password = await send("/auth/local/login", headers, method: "POST")
        XCTAssertEqual(statusCode(from: password), 403)
        let spoof = await send("/auth/discord/login", headers, peer: "192.168.1.42")
        XCTAssertEqual(statusCode(from: spoof), 403)
        let wrong = await send("/", ["X-Forwarded-Proto: https", "X-Forwarded-Host: wrong.test"])
        XCTAssertEqual(statusCode(from: wrong), 421)
        let duplicate = await send("/", headers + ["X-Forwarded-Proto: http"])
        XCTAssertEqual(statusCode(from: duplicate), 400)
        let missing = await send("/", ["X-Forwarded-Host: bot.example.com"])
        XCTAssertEqual(statusCode(from: missing), 403)
        let insecure = await send("/auth/local/login", ["X-Forwarded-Proto: http"], method: "POST")
        XCTAssertEqual(statusCode(from: insecure), 403)
        for fields in [[], ["X-Forwarded-Proto: http"]] {
            let redirect = await send("/?a=b%20c", fields)
            XCTAssertEqual(location(from: redirect), "https://bot.example.com/?a=b%20c")
        }
    }

    private var passwordBody: Data { Data(#"{"username":"admin","password":"fixture-pass"}"#.utf8) }

    func testPasswordSignInWorksOnTheLocalNetwork() async {
        let server = AdminWebServer()
        // A configured local password is available in Release builds too.
        await server.testConfigureSignIn(localPassword: "fixture-pass", devFeatures: false)
        let response = await server.testProcessRequest(
            rawRequest("POST", "/auth/local/login", host: "192.168.1.5:38888", body: passwordBody), peerIP: "192.168.1.20")
        XCTAssertEqual(statusCode(from: response), 200)
    }

    func testLocalLoginReportsRemainingWaitWithoutExtendingLockout() async throws {
        let server = AdminWebServer()
        await server.testConfigureSignIn(localPassword: "fixture-pass", devFeatures: false)
        let peer = "192.168.1.20"
        _ = await server.testRegisterFailedLogins(count: 5, peerIP: peer, username: "admin")
        let request = rawRequest("POST", "/auth/local/login", host: "192.168.1.5:38888", body: passwordBody)
        var previous = 900
        for _ in 0..<2 {
            let response = await server.testProcessRequest(request, peerIP: peer)
            XCTAssertEqual(statusCode(from: response), 429)
            let payload = try JSONSerialization.jsonObject(with: Data(bodyString(from: response).utf8)) as? [String: Any]
            let wait = try XCTUnwrap(payload?["retryAfterSeconds"] as? Int)
            XCTAssertTrue((1...previous).contains(wait))
            XCTAssertTrue(String(decoding: response, as: UTF8.self).contains("Retry-After: \(wait)\r\n"))
            previous = wait
        }
    }

    func testAuthOptionsExposeLocalPasswordSignInOutsideDebug() async throws {
        let server = AdminWebServer()
        await server.testConfigureSignIn(localPassword: "fixture-pass", devFeatures: false)
        let response = await server.testProcessRequest(
            rawRequest("GET", "/api/auth/options", host: "localhost:38888"), peerIP: "127.0.0.1")

        XCTAssertEqual(statusCode(from: response), 200)
        let body = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(bodyString(from: response).utf8)) as? [String: Any]
        )
        XCTAssertEqual(body["localEnabled"] as? Bool, true)
        XCTAssertEqual(body["devFeaturesEnabled"] as? Bool, false)
    }

    func testPasswordSignInIsRefusedThroughTheTunnel() async {
        // The sign-in page hides it there; the server must refuse it too.
        let server = AdminWebServer()
        await server.testConfigureSignIn(publicBaseURL: "https://bot.example.com", localPassword: "fixture-pass", devFeatures: false)
        let viaCloudflare = await server.testProcessRequest(
            rawRequest("POST", "/auth/local/login", host: "bot.example.com", extraHeaders: ["CF-Connecting-IP: 203.0.113.9", "CF-Ray: 8abc"], body: passwordBody),
            peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: viaCloudflare), 403)
        XCTAssertTrue(bodyString(from: viaCloudflare).contains("local_auth_local_only"))

        let publicHostOnly = await server.testProcessRequest(
            rawRequest("POST", "/auth/local/login", host: "bot.example.com", body: passwordBody), peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: publicHostOnly), 403)
    }

    // MARK: - SwiftMiner companion routes

    private actor DMLog {
        var sent: [String] = []
        func record(_ id: String) { sent.append(id) }
    }

    private let companionSecret = "fixture-swiftminer-secret"
    private let tunnelHeaders = ["CF-Connecting-IP: 203.0.113.9", "CF-Ray: 8abc"]

    private func swiftMinerSignature(body: Data, secret: String, timestamp: Int = Int(Date().timeIntervalSince1970)) -> [String] {
        let mac = HMAC<SHA256>.authenticationCode(for: Data("\(timestamp).".utf8) + body, using: SymmetricKey(data: Data(secret.utf8)))
        return ["X-SwiftMiner-Timestamp: \(timestamp)", "X-SwiftMiner-Signature: v1=" + mac.map { String(format: "%02x", $0) }.joined()]
    }

    private func companionServer(_ log: DMLog) async -> AdminWebServer {
        let server = AdminWebServer()
        await server.testConfigureSignIn(publicBaseURL: "https://bot.example.com", localPassword: "fixture-pass", devFeatures: false)
        await server.testSetSwiftMinerCompanion(
            secret: companionSecret,
            users: { [AdminWebDiscordUser(discordId: "111", displayName: "Member", username: "member", avatarURL: nil)] },
            sendDM: { _, id in await log.record(id); return true }
        )
        return server
    }

    func testCompanionRoutesRefuseUnsignedRequestsThroughTheTunnel() async {
        let log = DMLog()
        let server = await companionServer(log)

        let users = await server.testProcessRequest(rawRequest("GET", "/v1/users", host: "bot.example.com", extraHeaders: tunnelHeaders), peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: users), 403)
        XCTAssertFalse(bodyString(from: users).contains("Member"))

        // The public hostname alone (no Cloudflare headers) also counts as the tunnel.
        let publicHost = await server.testProcessRequest(rawRequest("GET", "/v1/users", host: "bot.example.com"), peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: publicHost), 403)

        let body = Data(#"{"message_type":"linked","debug":false,"priority_games":[],"activation_url":"https://evil.example"}"#.utf8)
        let dm = await server.testProcessRequest(rawRequest("POST", "/v1/users/111/dm/test", host: "bot.example.com", extraHeaders: tunnelHeaders, body: body), peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: dm), 403)

        let wrongSecret = await server.testProcessRequest(
            rawRequest("POST", "/v1/users/111/dm/test", host: "bot.example.com", extraHeaders: tunnelHeaders + swiftMinerSignature(body: body, secret: "not-the-secret"), body: body),
            peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: wrongSecret), 403)

        let stale = await server.testProcessRequest(
            rawRequest("POST", "/v1/users/111/dm/test", host: "bot.example.com",
                       extraHeaders: tunnelHeaders + swiftMinerSignature(body: body, secret: companionSecret, timestamp: Int(Date().timeIntervalSince1970) - 600), body: body),
            peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: stale), 403)

        let sent = await log.sent
        XCTAssertEqual(sent, [])
    }

    func testCompanionRoutesAcceptSignedTunnelRequestsAndDirectSwiftMiner() async {
        let log = DMLog()
        let server = await companionServer(log)
        let body = Data(#"{"message_type":"linked","debug":false,"priority_games":[]}"#.utf8)

        // Unsigned loopback requests are rejected (AUD-05): even local processes
        // must prove possession of the SwiftMiner pairing secret.
        let unsignedDirectUsers = await server.testProcessRequest(rawRequest("GET", "/v1/users", host: "localhost:38888"), peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: unsignedDirectUsers), 403)
        let unsignedDirectDM = await server.testProcessRequest(rawRequest("POST", "/v1/users/111/dm/test", host: "localhost:38888", body: body), peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: unsignedDirectDM), 403)

        // Signed loopback requests from SwiftMiner on the same Mac succeed.
        let directUsers = await server.testProcessRequest(
            rawRequest("GET", "/v1/users", host: "localhost:38888", extraHeaders: swiftMinerSignature(body: Data(), secret: companionSecret)),
            peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: directUsers), 200)
        XCTAssertTrue(bodyString(from: directUsers).contains("Member"))
        let directDM = await server.testProcessRequest(
            rawRequest("POST", "/v1/users/111/dm/test", host: "localhost:38888", extraHeaders: swiftMinerSignature(body: body, secret: companionSecret), body: body),
            peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: directDM), 200)

        // A remote peer (direct HTTPS, or the LAN) needs a signature whatever
        // Host it claims.
        let remoteUsers = await server.testProcessRequest(rawRequest("GET", "/v1/users", host: "192.168.1.5:38888"), peerIP: "192.168.1.20")
        XCTAssertEqual(statusCode(from: remoteUsers), 403)
        let remoteDM = await server.testProcessRequest(rawRequest("POST", "/v1/users/333/dm/test", host: "anything.example", body: body), peerIP: "203.0.113.7")
        XCTAssertEqual(statusCode(from: remoteDM), 403)

        // Signed with the pairing secret, the tunnel is fine too.
        let signedUsers = await server.testProcessRequest(
            rawRequest("GET", "/v1/users", host: "bot.example.com", extraHeaders: tunnelHeaders + swiftMinerSignature(body: Data(), secret: companionSecret)),
            peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: signedUsers), 200)
        let signedDM = await server.testProcessRequest(
            rawRequest("POST", "/v1/users/222/dm/test", host: "bot.example.com", extraHeaders: tunnelHeaders + swiftMinerSignature(body: body, secret: companionSecret), body: body),
            peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: signedDM), 200)

        // Only Discord IDs reach the DM sender.
        let badID = await server.testProcessRequest(
            rawRequest("POST", "/v1/users/abc/dm/test", host: "localhost:38888", extraHeaders: swiftMinerSignature(body: body, secret: companionSecret), body: body),
            peerIP: "127.0.0.1")
        XCTAssertEqual(statusCode(from: badID), 400)

        let sent = await log.sent
        XCTAssertEqual(sent, ["111", "222"])
    }

    // MARK: - User-agent binding

    func testSessionBoundToUserAgentRejectsADifferentOne() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession(userAgent: browserUA)
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/me", cookie: session.id, userAgent: "curl/8.4.0")
        )
        XCTAssertEqual(statusCode(from: response), 401, "A stolen cookie replayed from another client must be rejected")
    }

    func testSessionBoundToUserAgentAcceptsTheSameOne() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession(userAgent: browserUA)
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/me", cookie: session.id, userAgent: browserUA)
        )
        XCTAssertEqual(statusCode(from: response), 200)
    }

    func testSessionWithoutBoundUserAgentIsNotEnforced() async {
        // A browser that sent no UA at sign-in gets an unbound session.
        let server = AdminWebServer()
        let session = await server.testSeedSession(userAgent: nil)
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/me", cookie: session.id, userAgent: "curl/8.4.0")
        )
        XCTAssertEqual(statusCode(from: response), 200, "An unbound session must not start enforcing binding")
    }

    // MARK: - Role gating

    func testViewerRoleIsForbiddenFromAdminRoute() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession(viewerRole: true)
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/me", cookie: session.id)
        )
        XCTAssertEqual(statusCode(from: response), 403, "A viewer must be refused, not silently upgraded")
    }

    // MARK: - Members

    /// A server member signs in to their own Replay. The gate in `process`
    /// must keep them off every admin route, including the ones that only
    /// check for a signed-in session.
    func testMemberIsKeptOffAdminRoutes() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession(memberRole: true)
        for path in ["/api/overview", "/api/config", "/api/status", "/api/commands", "/api/access", "/api/rewind/replay", "/api/media"] {
            let response = await server.testProcessRequest(makeRequest(path: path, cookie: session.id))
            XCTAssertEqual(statusCode(from: response), 403, "\(path) must be refused to a member")
        }
        let write = await server.testProcessRequest(
            makeRequest(method: "POST", path: "/api/access/members", cookie: session.id, csrf: session.csrf, body: Data(#"{"enabled":true}"#.utf8))
        )
        XCTAssertEqual(statusCode(from: write), 403, "A member must not change who can sign in")
    }

    func testMemberReachesTheirOwnRoutes() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession(memberRole: true)
        let me = await server.testProcessRequest(makeRequest(path: "/api/me", cookie: session.id))
        XCTAssertEqual(statusCode(from: me), 200)
        XCTAssertTrue(bodyString(from: me).contains(#""role":"member""#))
        // No provider in an unconfigured server: 503 means the gate let it through.
        let replay = await server.testProcessRequest(makeRequest(path: "/api/member/replay", cookie: session.id))
        XCTAssertEqual(statusCode(from: replay), 503)
        let page = await server.testProcessRequest(makeRequest(path: "/", cookie: session.id))
        XCTAssertNotEqual(statusCode(from: page), 403)
    }

    /// Members can only play clips they're in. With no clip index (an
    /// unconfigured server), every playback request is refused.
    func testMemberPlaybackNeedsAClipTheyAreIn() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession(memberRole: true)
        for path in ["/api/media/stream?id=abc", "/api/media/thumbnail?id=abc", "/api/media/hls?id=abc", "/api/media/stream"] {
            let response = await server.testProcessRequest(makeRequest(path: path, cookie: session.id))
            XCTAssertEqual(statusCode(from: response), 403, "\(path) must be refused")
        }
        let clips = await server.testProcessRequest(makeRequest(path: "/api/member/clips", cookie: session.id))
        XCTAssertEqual(statusCode(from: clips), 503, "Their own clip list gets through the gate")
    }

    // MARK: - CSRF

    func testMutationWithoutCSRFHeaderIsRejected() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let response = await server.testProcessRequest(
            makeRequest(
                method: "POST",
                path: "/api/settings/prefix",
                cookie: session.id,
                body: Data(#"{"prefix":"!"}"#.utf8)
            )
        )
        XCTAssertEqual(statusCode(from: response), 403)
        XCTAssertTrue(bodyString(from: response).contains("csrf_mismatch"))
    }

    func testMutationWithWrongCSRFTokenIsRejected() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let other = await server.testSeedSession()
        let response = await server.testProcessRequest(
            makeRequest(
                method: "POST",
                path: "/api/settings/prefix",
                cookie: session.id,
                csrf: other.csrf,
                body: Data(#"{"prefix":"!"}"#.utf8)
            )
        )
        XCTAssertEqual(statusCode(from: response), 403, "A CSRF token from another session must not be accepted")
    }

    func testMutationWithCorrectCSRFTokenClearsTheGate() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let response = await server.testProcessRequest(
            makeRequest(
                method: "POST",
                path: "/api/settings/prefix",
                cookie: session.id,
                csrf: session.csrf,
                body: Data(#"{"prefix":"!"}"#.utf8)
            )
        )
        // No updatePrefix provider is wired, so the route fails at the provider
        // rather than the gate. 400 proves the CSRF check passed; 403 would mean
        // it did not.
        XCTAssertEqual(statusCode(from: response), 400, "A matching CSRF token must clear the gate")
        XCTAssertFalse(bodyString(from: response).contains("csrf_mismatch"))
    }

    // MARK: - Media access tokens

    func testMediaTokenMintedForASessionIsAccepted() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let token = await server.testMintMediaAccessToken(sessionID: session.id)
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/media/stream?id=abc&token=\(token)")
        )
        XCTAssertNotEqual(statusCode(from: response), 401, "A freshly minted media token must authorise")
    }

    func testTamperedMediaTokenIsRejected() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let token = await server.testMintMediaAccessToken(sessionID: session.id)
        let parts = token.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2, !parts[1].isEmpty else {
            XCTFail("Expected a payload.signature media token")
            return
        }

        // Mutate the first encoded signature character. Mutating the final
        // character can alter only discarded base64 padding bits and decode
        // back to the original HMAC.
        var signature = parts[1]
        let first = signature.removeFirst()
        signature.insert(first == "A" ? "B" : "A", at: signature.startIndex)
        let tampered = "\(parts[0]).\(signature)"
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/media/stream?id=abc&token=\(tampered)")
        )
        XCTAssertEqual(statusCode(from: response), 401, "A media token with a broken HMAC must be rejected")
    }

    func testMediaTokenStopsWorkingOnceItsSessionIsRevoked() async {
        // The token carries its own expiry, so it must also be checked against
        // the session it was bound to — otherwise logout leaves a live handle.
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let token = await server.testMintMediaAccessToken(sessionID: session.id)
        await server.testRevokeSession(session.id)
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/media/stream?id=abc&token=\(token)")
        )
        XCTAssertEqual(statusCode(from: response), 401, "Revoking a session must invalidate tokens minted from it")
    }

    func testMediaTokenFromAnotherServerIsRejected() async {
        // Signing keys are per-install; a token minted elsewhere must not verify.
        let issuer = AdminWebServer()
        let verifier = AdminWebServer()
        let session = await issuer.testSeedSession()
        let token = await issuer.testMintMediaAccessToken(sessionID: session.id)
        let response = await verifier.testProcessRequest(
            makeRequest(path: "/api/media/stream?id=abc&token=\(token)")
        )
        XCTAssertEqual(statusCode(from: response), 401)
    }

    func testMediaTokenDoesNotCarryTheSessionCookie() async {
        // Media URLs end up in history and logs; decoding one must not yield
        // a value that works as `swiftbot_admin_session`.
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let token = await server.testMintMediaAccessToken(sessionID: session.id)
        let encodedPayload = String(token.split(separator: ".", maxSplits: 1)[0])
        var base64 = encodedPayload.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        let payload = Data(base64Encoded: base64).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        XCTAssertFalse(payload.isEmpty)
        XCTAssertFalse(payload.contains(session.id), "The media token payload must not contain the session ID")
        XCTAssertFalse(token.contains(session.id))
    }

    func testHLSSeekWorkIsBudgetedPerAccountWithoutChargingRetries() async {
        let server = AdminWebServer()
        await server.testSetRecordingComments(
            read: { _ in [] },
            write: { _, _, _, _, _ in nil },
            mayPlay: { _, token in token == "clip" }
        )
        let started = Date(timeIntervalSince1970: 1_000)
        await server.testSetMediaSeekNow { started }
        let member = await server.testSeedSession(memberRole: true, userID: "member")
        let renewedSession = await server.testSeedSession(memberRole: true, userID: "member")
        let otherMember = await server.testSeedSession(memberRole: true, userID: "other")

        func seek(_ offset: Int, sessionID: String, suffix: String = "master.m3u8") async -> Data {
            await server.testProcessRequest(makeRequest(
                path: "/api/media/hls-segment?id=clip&seg=seek-\(offset)-\(suffix)",
                cookie: sessionID
            ))
        }

        for offset in stride(from: 2, through: 16, by: 2) {
            let initial = await seek(offset, sessionID: member.id)
            XCTAssertEqual(statusCode(from: initial), 404)
        }
        let retry = await seek(2, sessionID: member.id, suffix: "low-revision-playlist.m3u8")
        XCTAssertEqual(statusCode(from: retry),
            404,
            "Playlist retries for an admitted offset must not spend another slot"
        )
        let limited = await seek(18, sessionID: renewedSession.id)
        XCTAssertEqual(statusCode(from: limited), 429, "A renewed session must not reset the account budget")
        XCTAssertTrue(String(decoding: limited, as: UTF8.self).contains("Retry-After: 60"))
        let playback = await server.testProcessRequest(makeRequest(
                path: "/api/media/hls-segment?id=clip&seg=low-revision-playlist.m3u8",
                cookie: member.id
            ))
        XCTAssertEqual(statusCode(from: playback),
            404,
            "Ordinary playback must remain available when the seek budget is full"
        )
        let separateAccount = await seek(18, sessionID: otherMember.id)
        XCTAssertEqual(statusCode(from: separateAccount), 404,
                       "One member must not consume another member's seek budget")

        await server.testSetMediaSeekNow { started.addingTimeInterval(61) }
        let afterWindow = await seek(18, sessionID: member.id)
        XCTAssertEqual(statusCode(from: afterWindow), 404,
                       "Fresh seeks must resume after the rolling window")
    }

    // MARK: - Anonymous sign-in budgets

    func testDiscordSignInStartsAreLimitedPerTunnelVisitor() async {
        // Every tunnel visitor arrives from 127.0.0.1; the limit must follow
        // the real client so one visitor can't fill the state table or lock
        // others out.
        let server = AdminWebServer()
        await server.testConfigureSignIn(publicBaseURL: "https://bot.example.com", discordClient: true)
        func start(_ client: String) async -> Int {
            let response = await server.testProcessRequest(
                rawRequest("GET", "/auth/discord/login", host: "bot.example.com", extraHeaders: ["CF-Connecting-IP: \(client)", "CF-Ray: test"]),
                peerIP: "127.0.0.1")
            return statusCode(from: response)
        }
        for _ in 0..<30 {
            let status = await start("203.0.113.7")
            XCTAssertEqual(status, 302)
        }
        let flooded = await start("203.0.113.7")
        XCTAssertEqual(flooded, 429, "One visitor must not start unlimited sign-ins")
        let other = await start("198.51.100.9")
        XCTAssertEqual(other, 302, "Another visitor behind the same tunnel must still be able to sign in")
    }

    func testForwardedClientHeaderIsIgnoredFromNonLoopbackPeers() async {
        // A direct LAN client can't dodge the limit by rotating CF-Connecting-IP.
        let server = AdminWebServer()
        await server.testConfigureSignIn(publicBaseURL: "https://bot.example.com", discordClient: true)
        var last = 0
        for index in 0..<31 {
            let response = await server.testProcessRequest(
                rawRequest("GET", "/auth/discord/login", host: "bot.example.com", extraHeaders: ["CF-Connecting-IP: 203.0.113.\(index)"]),
                peerIP: "192.168.1.20")
            last = statusCode(from: response)
        }
        XCTAssertEqual(last, 429)
    }

    // MARK: - Login rate limiting

    func testLocalLoginLocksOutAfterRepeatedFailures() async {
        let server = AdminWebServer()
        let belowThreshold = await server.testRegisterFailedLogins(
            count: 4, peerIP: "10.0.0.9", username: "admin"
        )
        XCTAssertFalse(belowThreshold, "Four failures must not lock the account out")

        let atThreshold = await server.testRegisterFailedLogins(
            count: 1, peerIP: "10.0.0.9", username: "admin"
        )
        XCTAssertTrue(atThreshold, "The fifth failure must trigger the lockout")
    }

    func testLockoutIsScopedToTheAttemptingIP() async {
        let server = AdminWebServer()
        _ = await server.testRegisterFailedLogins(count: 5, peerIP: "10.0.0.9", username: "admin")
        let otherIP = await server.testRegisterFailedLogins(count: 1, peerIP: "10.0.0.10", username: "admin")
        XCTAssertFalse(otherIP, "One attacker must not be able to lock every other client out")
    }

    // MARK: - Response hardening

    func testProtectedResponsesCarrySecurityHeaders() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let response = await server.testProcessRequest(
            makeRequest(path: "/api/me", cookie: session.id)
        )
        let head = String(data: response.prefix(1_024), encoding: .utf8) ?? ""
        XCTAssertTrue(head.contains("X-Content-Type-Options: nosniff"), "Missing nosniff")
        XCTAssertTrue(head.contains("X-Frame-Options: DENY"), "Missing frame protection")
        XCTAssertTrue(head.contains("Referrer-Policy: no-referrer"), "no-referrer is what keeps ?token= out of Referer")
        XCTAssertTrue(head.contains("Cache-Control: no-store"), "Authenticated payloads must not be cached")
    }

    func testMalformedRequestIsRejected() async {
        let server = AdminWebServer()
        let response = await server.testProcessRequest(Data("not an http request at all".utf8))
        XCTAssertEqual(statusCode(from: response), 400)
    }

    // MARK: - Provider credentials

    private actor CredentialRecorder {
        var calls: [(provider: String, token: String?)] = []
        func record(_ provider: String, _ token: String?) { calls.append((provider, token)) }
    }

    /// A session signed in just now: sessions last a day, so a fresh one
    /// expires 24 hours out.
    private func freshSession(_ server: AdminWebServer) async -> (id: String, csrf: String) {
        await server.testSeedSession(expiresIn: 24 * 60 * 60)
    }

    private func credentialRequest(_ session: (id: String, csrf: String), body: String) -> Data {
        makeRequest(method: "POST", path: "/api/gametracker/credential", cookie: session.id, csrf: session.csrf, body: Data(body.utf8))
    }

    func testCredentialIsRefusedOverPlainHTTPFromTheNetwork() async {
        let server = AdminWebServer()
        let recorder = CredentialRecorder()
        await server.setGameProviderCredentialUpdater { provider, token in await recorder.record(provider, token); return "saved" }
        let session = await freshSession(server)

        let response = await server.testProcessRequest(
            credentialRequest(session, body: #"{"provider":"finalsID","token":"fid_secret_123456789"}"#),
            peerIP: "192.168.1.20"
        )

        XCTAssertEqual(statusCode(from: response), 400)
        XCTAssertTrue(bodyString(from: response).contains("insecure_transport"))
        let calls = await recorder.calls
        XCTAssertTrue(calls.isEmpty, "The key must not reach the updater over plain http")
    }

    func testCredentialNeedsARecentSignIn() async {
        let server = AdminWebServer()
        let recorder = CredentialRecorder()
        await server.setGameProviderCredentialUpdater { provider, token in await recorder.record(provider, token); return "saved" }
        // Signed in about 23 hours ago.
        let session = await server.testSeedSession(expiresIn: 3_600)

        let response = await server.testProcessRequest(
            credentialRequest(session, body: #"{"provider":"finalsID","token":"fid_secret_123456789"}"#),
            peerIP: "127.0.0.1"
        )

        XCTAssertEqual(statusCode(from: response), 401)
        XCTAssertTrue(bodyString(from: response).contains("reauth_required"))
        let calls = await recorder.calls
        XCTAssertTrue(calls.isEmpty)
    }

    func testCredentialIsSavedButNeverEchoed() async {
        let server = AdminWebServer()
        let recorder = CredentialRecorder()
        await server.setGameProviderCredentialUpdater { provider, token in await recorder.record(provider, token); return "saved" }
        let session = await freshSession(server)

        let response = await server.testProcessRequest(
            credentialRequest(session, body: #"{"provider":"finalsID","token":"fid_secret_123456789"}"#),
            peerIP: "127.0.0.1"
        )

        XCTAssertEqual(statusCode(from: response), 200)
        XCTAssertFalse(bodyString(from: response).contains("fid_secret"))
        let calls = await recorder.calls
        XCTAssertEqual(calls.first?.provider, "finalsID")
        XCTAssertEqual(calls.first?.token, "fid_secret_123456789")
    }

    func testRejectedCredentialReportsWithoutEchoingTheKey() async {
        let server = AdminWebServer()
        await server.setGameProviderCredentialUpdater { _, _ in "rejected" }
        let session = await freshSession(server)

        let response = await server.testProcessRequest(
            credentialRequest(session, body: #"{"provider":"finalsID","token":"fid_wrong_123456789"}"#),
            peerIP: "::1"
        )

        XCTAssertEqual(statusCode(from: response), 400)
        XCTAssertTrue(bodyString(from: response).contains("rejected"))
        XCTAssertFalse(bodyString(from: response).contains("fid_wrong"))
    }

    func testRemovingACredentialPassesNil() async {
        let server = AdminWebServer()
        let recorder = CredentialRecorder()
        await server.setGameProviderCredentialUpdater { provider, token in await recorder.record(provider, token); return "saved" }
        let session = await freshSession(server)

        let response = await server.testProcessRequest(
            credentialRequest(session, body: #"{"provider":"finalsID","remove":true}"#),
            peerIP: "127.0.0.1"
        )

        XCTAssertEqual(statusCode(from: response), 200)
        let calls = await recorder.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertNil(calls.first?.token)
    }

    func testEventsRequireAnAdminSession() async {
        let server = AdminWebServer()
        let viewer = await server.testSeedSession(viewerRole: true)
        let admin = await server.testSeedSession()
        for path in ["/api/events", "/api/automations?category=events"] {
            let unauthenticated = await server.testProcessRequest(makeRequest(path: path))
            XCTAssertEqual(statusCode(from: unauthenticated), 401)
            let forbidden = await server.testProcessRequest(makeRequest(path: path, cookie: viewer.id))
            XCTAssertEqual(statusCode(from: forbidden), 403)
            let allowed = await server.testProcessRequest(makeRequest(path: path, cookie: admin.id))
            XCTAssertEqual(statusCode(from: allowed), 503, "Authenticated admins reach the provider, which is absent in this test")
        }
    }

    func testViewersNeverSeeWebhookURLsOrBodies() async throws {
        let server = AdminWebServer()
        let secretURL = "https://hooks.example.com/services/T000/B000/viewer-secret-token"
        let rule = Automations.Rule(id: "hook", name: "Forward", trigger: .init(kind: .messageCreated), steps: [
            .init(kind: .webhook, webhookUrl: secretURL, webhookContent: "private-body {message}", webhookCredentialId: "credential-ref")
        ])
        await server.setAutomationsProviderForTesting { category in
            AdminWebAutomationsPayload(
                category: category.rawValue, rules: [rule], templates: [],
                serverContext: .init(guildName: nil, guildId: nil, textChannels: [], voiceChannels: [], roles: []),
                metrics: .init(total: 1, enabled: 1, triggerKinds: 1))
        }
        let path = "/api/automations?category=automation"
        let viewer = await server.testSeedSession(viewerRole: true)
        let viewed = await server.testProcessRequest(makeRequest(path: path, cookie: viewer.id))
        XCTAssertEqual(statusCode(from: viewed), 200)
        let viewerBody = bodyString(from: viewed)
        XCTAssertTrue(viewerBody.contains("Forward"), "Viewers still see the rule itself")
        XCTAssertFalse(viewerBody.contains("viewer-secret-token"))
        XCTAssertFalse(viewerBody.contains("private-body"))
        XCTAssertFalse(viewerBody.contains("credential-ref"))

        let admin = await server.testSeedSession(expiresIn: 24 * 60 * 60)
        let full = await server.testProcessRequest(makeRequest(path: path, cookie: admin.id))
        XCTAssertTrue(bodyString(from: full).contains("private-body"), "Admins edit the body, so they still receive it")
    }

    func testViewersCannotSetCredentials() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession(expiresIn: 24 * 60 * 60, viewerRole: true)
        let response = await server.testProcessRequest(
            credentialRequest(session, body: #"{"provider":"finalsID","token":"fid_secret_123456789"}"#),
            peerIP: "127.0.0.1"
        )
        XCTAssertEqual(statusCode(from: response), 403)
    }

    func testCredentialHintIsOnlyTheLastFourOfALongKey() {
        var connection = GameProviderConnectionSettings()
        connection.token = "fid_secret_123456789"
        XCTAssertEqual(connection.credentialHint, "6789")
        connection.token = "short"
        XCTAssertNil(connection.credentialHint, "A short key would give too much of itself away")
    }

    func testLoopbackPeerDetection() {
        for peer in ["127.0.0.1", "::1", "::1%lo0", "::ffff:127.0.0.1", "127.0.0.2"] {
            XCTAssertTrue(AdminWebServer.isLoopbackPeer(peer), peer)
        }
        for peer in ["192.168.1.20", "10.0.0.1", "fe80::1", "", "1127.0.0.1"] {
            XCTAssertFalse(AdminWebServer.isLoopbackPeer(peer), peer)
        }
        XCTAssertFalse(AdminWebServer.isLoopbackPeer(nil))
    }
}

extension AdminWebServerAuthTests {
    func testExpressionSubmissionsUseMemberIdentityAndSeparateReviewPermissions() async {
        let server = AdminWebServer()
        await server.testSetCommunityProvider { viewer, action in
            ExpressionCommunity(guildID: viewer.user, allowed: viewer.guildIDs != nil)
        }
        let member = await server.testSeedSession(memberRole: true, userID: "member")
        let viewer = await server.testSeedSession(viewerRole: true)
        let admin = await server.testSeedSession()
        let path = "/api/member/expressions"
        let upload = "/api/expressions/import"
        let submit = Data(#"{"action":"submit","id":"new","guildID":"g","userID":"other"}"#.utf8)
        let review = Data(#"{"action":"approve","id":"new","guildID":"g"}"#.utf8)
        let anonymous = await server.testProcessRequest(makeRequest(path: path))
        XCTAssertEqual(statusCode(from: anonymous), 401)
        let missing = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: member.id, body: submit))
        XCTAssertEqual(statusCode(from: missing), 403)
        let readOnly = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: viewer.id, csrf: viewer.csrf, body: submit))
        XCTAssertEqual(statusCode(from: readOnly), 403)
        let accepted = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: member.id, csrf: member.csrf, body: submit))
        XCTAssertEqual(statusCode(from: accepted), 200)
        XCTAssertTrue(bodyString(from: accepted).contains(#""guildID":"member""#))
        XCTAssertTrue(bodyString(from: accepted).contains(#""allowed":true"#))
        for route in [path, upload, "/api/expressions/action"] {
            let denied = await server.testProcessRequest(makeRequest(method: "POST", path: route, cookie: member.id, csrf: member.csrf, body: review))
            XCTAssertEqual(statusCode(from: denied), 403)
        }
        let approved = await server.testProcessRequest(makeRequest(method: "POST", path: upload, cookie: admin.id, csrf: admin.csrf, body: review))
        XCTAssertEqual(statusCode(from: approved), 200)
        await server.testSetStatusProvider { Self.nodeStatus(managed: true) }
        let passive = await server.testProcessRequest(makeRequest(method: "POST", path: path, cookie: member.id, csrf: member.csrf, body: submit))
        XCTAssertEqual(statusCode(from: passive), 409)
    }
}

extension AdminWebServerAuthTests {
    func testDiscoveryMediaByteRanges() async {
        let server = AdminWebServer()
        let clip = ExpressionProviderHub.Preview(bytes: Data("preview".utf8), mime: "audio/mpeg")
        let probe = await server.discoveryMediaResponse(clip, range: "bytes=0-1")
        XCTAssertEqual(statusCode(from: probe), 206)
        XCTAssertEqual(bodyString(from: probe), "pr")
        XCTAssertTrue(String(decoding: probe, as: UTF8.self).contains("Content-Range: bytes 0-1/7"))
        let beyond = await server.discoveryMediaResponse(clip, range: "bytes=7-8")
        XCTAssertEqual(statusCode(from: beyond), 416)
    }

    func testDiscoveryRequiresActiveAdminAndRejectsInventedSources() async {
        let server = AdminWebServer()
        let member = await server.testSeedSession(memberRole: true, userID: "member")
        let viewer = await server.testSeedSession(viewerRole: true)
        let admin = await server.testSeedSession()
        let path = "/api/expressions/discover"
        for route in [path, path + "/media"] {
            let anonymous = await server.testProcessRequest(makeRequest(path: route))
            XCTAssertEqual(statusCode(from: anonymous), 401)
            for identity in [member, viewer] {
                let refused = await server.testProcessRequest(makeRequest(path: route, cookie: identity.id))
                XCTAssertEqual(statusCode(from: refused), 403)
            }
            let invalid = await server.testProcessRequest(makeRequest(path: route, cookie: admin.id))
            XCTAssertEqual(statusCode(from: invalid), 400)
        }
        let fake = Data(#"{"action":"import","id":"new","guildID":"g","discoveryID":"https://localhost/","rightsConfirmed":true}"#.utf8)
        let rejected = await server.testProcessRequest(makeRequest(method: "POST", path: "/api/expressions/import", cookie: admin.id, csrf: admin.csrf, body: fake))
        XCTAssertEqual(statusCode(from: rejected), 409)
        let stale = Data(#"{"action":"import","id":"new","guildID":"g","kind":"emoji","discoveryID":"expired","rightsConfirmed":true}"#.utf8)
        let noCSRF = await server.testProcessRequest(makeRequest(method: "POST", path: "/api/expressions/import", cookie: admin.id, body: stale))
        XCTAssertEqual(statusCode(from: noCSRF), 403)
        let expired = await server.testProcessRequest(makeRequest(method: "POST", path: "/api/expressions/import", cookie: admin.id, csrf: admin.csrf, body: stale))
        XCTAssertEqual(statusCode(from: expired), 410)
        XCTAssertFalse(bodyString(from: expired).contains("localhost"))
        await server.testSetStatusProvider { Self.nodeStatus(managed: true) }
        let standby = await server.testProcessRequest(makeRequest(path: path, cookie: admin.id))
        XCTAssertEqual(statusCode(from: standby), 403)
    }
}

extension AdminWebServerAuthTests {
    func testSoundUsageReadRequiresDashboardAccess() async {
        let server = AdminWebServer()
        let member = await server.testSeedSession(memberRole: true, userID: "member")
        let viewer = await server.testSeedSession(viewerRole: true)
        let path = "/api/expressions/sound-usage?guildId=g&ids=123%2C456"
        await server.testSetSoundUsageProvider { guild, ids in
            guard guild == "g", ids == ["123", "456"] else { return nil }
            return .init(guildID: guild, online: true, channelName: "Lounge",
                         sounds: ["123": .init(totalUses: 9, uses30d: 4, uses60d: 6, uses90d: 8, lastUsedAt: nil)])
        }
        let anonymous = await server.testProcessRequest(makeRequest(path: path))
        XCTAssertEqual(statusCode(from: anonymous), 401)
        let forbidden = await server.testProcessRequest(makeRequest(path: path, cookie: member.id))
        XCTAssertEqual(statusCode(from: forbidden), 403)
        let invalid = await server.testProcessRequest(makeRequest(path: path + ",abc", cookie: viewer.id))
        XCTAssertEqual(statusCode(from: invalid), 400)
        let allowed = await server.testProcessRequest(makeRequest(path: path, cookie: viewer.id))
        XCTAssertEqual(statusCode(from: allowed), 200)
        XCTAssertTrue(bodyString(from: allowed).contains(#""uses30d":4"#))
    }
}

extension AdminWebServerAuthTests {
    func testSigningFailureDoesNotCacheAnEphemeralKey() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let request = makeRequest(path: "/api/media/access-token", cookie: session.id)
        for _ in 0..<2 {
            let response = await KeychainHelper.$simulatedFailure.withValue({ op, _ in
                op == .write ? errSecInteractionNotAllowed : nil
            }) { await server.testProcessRequest(request) }
            XCTAssertEqual(statusCode(from: response), 503)
        }
        let recovered = await server.testProcessRequest(request)
        XCTAssertEqual(statusCode(from: recovered), 200)
    }

    func testRefusedLogoutPreservesSessionForRetry() async {
        let server = AdminWebServer()
        let session = await server.testSeedSession()
        let logout = makeRequest(method: "POST", path: "/auth/logout", cookie: session.id, csrf: session.csrf)
        let failed = await KeychainHelper.$simulatedFailure.withValue({ op, _ in
            op == .delete ? errSecInteractionNotAllowed : nil
        }) { await server.testProcessRequest(logout) }
        XCTAssertEqual(statusCode(from: failed), 503)
        let probe = makeRequest(path: "/api/media/access-token", cookie: session.id)
        let valid = await server.testProcessRequest(probe)
        XCTAssertEqual(statusCode(from: valid), 200)
        let retried = await server.testProcessRequest(logout)
        XCTAssertEqual(statusCode(from: retried), 200)
        let invalid = await server.testProcessRequest(probe)
        XCTAssertEqual(statusCode(from: invalid), 401)
    }
}

extension AdminWebServerAuthTests {
    func testFeatureRouteAuthenticationContracts() async {
        let server = AdminWebServer()
        let member = await server.testSeedSession(memberRole: true)
        for path in ["/api/commands", "/api/automations", "/api/events", "/api/announcer",
                     "/api/patchy", "/api/gametracker", "/api/sweep"] {
            let anonymous = await server.testProcessRequest(makeRequest(path: path))
            XCTAssertEqual(statusCode(from: anonymous), 401, path)
            let forbidden = await server.testProcessRequest(makeRequest(path: path, cookie: member.id))
            XCTAssertEqual(statusCode(from: forbidden), 403, path)
        }
    }
}

extension AdminWebServerAuthTests {
    func testLegacySessionsSurviveRefusedMigrationAndRetry() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let account = "swiftbot.admin.web.sessions"
        let old = try KeychainHelper.read(account: account)
        defer {
            defaults.removePersistentDomain(forName: suite)
            if let old { KeychainHelper.save(old, account: account) } else { KeychainHelper.delete(account: account) }
        }
        try KeychainHelper.remove(account: account)
        let original = AdminWebServer()
        let session = await original.testSeedSession()
        let snapshot = try await original.testSessionSnapshot()
        defaults.set(snapshot, forKey: account)
        let server = AdminWebServer()
        await KeychainHelper.$simulatedFailure.withValue({ op, key in
            op == .write && key == account ? errSecInteractionNotAllowed : nil
        }) { await server.testRestoreSessions(suite: suite) }
        let request = makeRequest(path: "/api/media/access-token", cookie: session.id)
        let refused = await server.testProcessRequest(request)
        XCTAssertEqual(statusCode(from: refused), 401)
        XCTAssertEqual(defaults.data(forKey: account), snapshot)
        await server.testRestoreSessions(suite: suite)
        XCTAssertNil(defaults.data(forKey: account))
        XCTAssertEqual(try KeychainHelper.read(account: account), String(decoding: snapshot, as: UTF8.self))
        let recovered = await server.testProcessRequest(request)
        XCTAssertEqual(statusCode(from: recovered), 200)
    }
}
