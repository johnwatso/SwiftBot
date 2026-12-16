import Foundation
import XCTest
@testable import SwiftBot

final class WikiLookupServiceTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.clear()
        super.tearDown()
    }

    func testIndexPageResolvesToQualifiedGameArticle() async {
        MockURLProtocol.setHandler { request in
            let url = try XCTUnwrap(request.url)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let data: Data
            if url.path == "/wiki/Nuketown" {
                data = Data("<h1>Nuketown</h1><p>There are several matches. You may be looking for:</p>".utf8)
            } else if query.contains(URLQueryItem(name: "list", value: "search")) {
                data = Data(#"{"query":{"search":[{"title":"Nuketown (map)"}]}}"#.utf8)
            } else if query.contains(URLQueryItem(name: "page", value: "Nuketown (map)")) {
                data = Data(#"{"parse":{"title":"Nuketown (map)","displaytitle":"Nuketown","text":{"*":"<p>This multiplayer map appears in several editions of the game.</p>"}}}"#.utf8)
            } else {
                data = Data(#"{"query":{"general":{"sitename":"Game Wiki"}}}"#.utf8)
            }
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        let service = WikiLookupService(session: makeSession())
        let game = WikiSource(name: "Game Wiki", baseURL: "https://example.fandom.com")
        let answer = await service.lookupWiki(query: "Nuketown", source: game)
        XCTAssertEqual(answer?.url, "https://example.fandom.com/wiki/Nuketown_(map)")
        XCTAssertTrue(answer?.extract.contains("multiplayer map") == true)
    }

    func testLookupWikiFallsBackToSearchAndSummary() async {
        MockURLProtocol.setHandler { request in
            guard let url = request.url else {
                throw NSError(domain: "WikiLookupServiceTests", code: 1)
            }

            if url.path == "/wiki/AKM" {
                return (
                    HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!,
                    Data()
                )
            }

            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let items = Dictionary(uniqueKeysWithValues: (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") })

            if items["list"] == "search" {
                let body = """
                {"query":{"search":[{"title":"AKM"}]}}
                """
                return (
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data(body.utf8)
                )
            }

            let body = """
            {
              "query": {
                "pages": {
                  "123": {
                    "title": "AKM",
                    "extract": " Reliable rifle. Strong at mid range. ",
                    "fullurl": "https://example.fandom.com/wiki/AKM"
                  }
                }
              }
            }
            """
            return (
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                Data(body.utf8)
            )
        }

        let service = WikiLookupService(session: makeSession())
        let source = WikiSource(name: "Example Wiki", baseURL: "https://example.fandom.com", apiPath: "/api.php")

        let result = await service.lookupWiki(query: "AKM", source: source)

        XCTAssertEqual(result?.title, "AKM")
        XCTAssertEqual(result?.extract, "Reliable rifle. Strong at mid range.")
        XCTAssertEqual(result?.url, "https://example.fandom.com/wiki/AKM")
    }

    func testLookupWikiExtractsImageAndInfoboxFieldsWithSwiftSoup() async {
        MockURLProtocol.setHandler { request in
            let html = """
            <html>
              <head>
                <title>AKM - Example Wiki</title>
                <link rel="canonical" href="https://example.fandom.com/wiki/AKM">
                <meta property="og:image" content="/images/akm.png">
              </head>
              <body>
                <h1 id="firstHeading">AKM</h1>
                <div class="mw-parser-output">
                  <p>The AKM is a reliable automatic rifle built for medium range fights.</p>
                  <table class="infobox">
                    <tr><th>Type</th><td>Assault Rifle</td></tr>
                    <tr><th>Damage</th><td>20</td></tr>
                    <tr><th>Magazine</th><td>36</td></tr>
                  </table>
                </div>
              </body>
            </html>
            """
            return (
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                Data(html.utf8)
            )
        }

        let service = WikiLookupService(session: makeSession())
        let source = WikiSource(name: "Example Wiki", baseURL: "https://example.fandom.com", apiPath: "/api.php")

        let result = await service.lookupWiki(query: "AKM", source: source)

        XCTAssertEqual(result?.title, "AKM")
        XCTAssertEqual(result?.imageURL, "https://example.fandom.com/images/akm.png")
        XCTAssertEqual(result?.pageType, "weapon")
        XCTAssertTrue(result?.fields.contains(WikiResultField(name: "Type", value: "Assault Rifle")) == true)
        XCTAssertTrue(result?.fields.contains(WikiResultField(name: "Magazine", value: "36")) == true)
    }

    func testLookupWikiUsesParseAPIWhenFandomPageHidesInfoboxFields() async throws {
        MockURLProtocol.setHandler { request in
            guard let url = request.url else {
                throw NSError(domain: "WikiLookupServiceTests", code: 1)
            }
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let items = Dictionary(uniqueKeysWithValues: (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") })

            if url.path == "/wiki/MP5" {
                let html = """
                <html>
                  <head><link rel="canonical" href="https://callofduty.fandom.com/wiki/MP5"></head>
                  <body><h1>MP5</h1></body>
                </html>
                """
                return (
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data(html.utf8)
                )
            }

            if items["action"] == "parse" {
                let html = """
                <div class="mw-parser-output">
                  <p>The MP5 is a submachine gun featured in several Call of Duty games.</p>
                  <aside class="portable-infobox">
                    <section class="pi-item pi-data">
                      <h3 class="pi-data-label">Weapon Class</h3>
                      <div class="pi-data-value">Submachine Gun</div>
                    </section>
                    <section class="pi-item pi-data">
                      <h3 class="pi-data-label">Magazine Size</h3>
                      <div class="pi-data-value">30 rounds<br><i>40 with attachments</i></div>
                    </section>
                    <section class="pi-item pi-data">
                      <h3 class="pi-data-label">Damage</h3>
                      <div class="pi-data-value">32-23</div>
                    </section>
                  </aside>
                </div>
                """
                let object: [String: Any] = [
                    "parse": [
                        "title": "MP5",
                        "displaytitle": "MP5",
                        "text": ["*": html]
                    ]
                ]
                return (
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    try JSONSerialization.data(withJSONObject: object)
                )
            }

            throw NSError(domain: "WikiLookupServiceTests", code: 2)
        }

        let service = WikiLookupService(session: makeSession())
        let source = WikiSource(name: "Call of Duty Wiki", baseURL: "https://callofduty.fandom.com", apiPath: "/api.php")

        let result = await service.lookupWiki(query: "MP5", source: source)

        XCTAssertEqual(result?.title, "MP5")
        XCTAssertEqual(result?.extract, "The MP5 is a submachine gun featured in several Call of Duty games.")
        XCTAssertEqual(result?.pageType, "weapon")
        XCTAssertTrue(result?.fields.contains(WikiResultField(name: "Weapon Class", value: "Submachine Gun")) == true)
        XCTAssertTrue(result?.fields.contains(WikiResultField(name: "Magazine Size", value: "30 rounds 40 with attachments")) == true)
        XCTAssertTrue(result?.fields.contains(WikiResultField(name: "Damage", value: "32-23")) == true)
    }

    func testLookupWikiScopesBroadFandomPageToPreferredGameSection() async throws {
        MockURLProtocol.setHandler { request in
            guard let url = request.url else {
                throw NSError(domain: "WikiLookupServiceTests", code: 1)
            }
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let items = Dictionary(uniqueKeysWithValues: (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") })

            if url.path == "/wiki/MP5" {
                let html = """
                <html>
                  <head><link rel="canonical" href="https://callofduty.fandom.com/wiki/MP5"></head>
                  <body><h1>MP5</h1></body>
                </html>
                """
                return (
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    Data(html.utf8)
                )
            }

            if items["action"] == "parse" {
                let html = """
                <div class="mw-parser-output">
                  <h2>Call of Duty 4: Modern Warfare</h2>
                  <p>Older MP5 tuning.</p>
                  <aside class="portable-infobox">
                    <section class="pi-item pi-data">
                      <h3 class="pi-data-label">Damage</h3>
                      <div class="pi-data-value">40-20</div>
                    </section>
                  </aside>
                  <h2>Call of Duty: Modern Warfare</h2>
                  <p>The Modern Warfare MP5 is a close-range SMG.</p>
                  <aside class="portable-infobox">
                    <section class="pi-item pi-data">
                      <h3 class="pi-data-label">Weapon Class</h3>
                      <div class="pi-data-value">Submachine Gun</div>
                    </section>
                    <section class="pi-item pi-data">
                      <h3 class="pi-data-label">Damage</h3>
                      <div class="pi-data-value">34-19</div>
                    </section>
                    <section class="pi-item pi-data">
                      <h3 class="pi-data-label">Magazine Size</h3>
                      <div class="pi-data-value">30 rounds</div>
                    </section>
                  </aside>
                </div>
                """
                let object: [String: Any] = [
                    "parse": [
                        "title": "MP5",
                        "displaytitle": "MP5",
                        "text": ["*": html]
                    ]
                ]
                return (
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                    try JSONSerialization.data(withJSONObject: object)
                )
            }

            throw NSError(domain: "WikiLookupServiceTests", code: 2)
        }

        let service = WikiLookupService(session: makeSession())
        let source = WikiSource(
            name: "Call of Duty Wiki",
            baseURL: "https://callofduty.fandom.com",
            apiPath: "/api.php",
            searchScope: "MW2019"
        )

        let result = await service.lookupWiki(query: "MP5", source: source)

        XCTAssertEqual(result?.title, "MP5")
        XCTAssertEqual(result?.extract, "The Modern Warfare MP5 is a close-range SMG.")
        XCTAssertTrue(result?.fields.contains(WikiResultField(name: "Weapon Class", value: "Submachine Gun")) == true)
        XCTAssertTrue(result?.fields.contains(WikiResultField(name: "Damage", value: "34-19")) == true)
        XCTAssertTrue(result?.fields.contains(WikiResultField(name: "Magazine Size", value: "30 rounds")) == true)
        XCTAssertFalse(result?.fields.contains(WikiResultField(name: "Damage", value: "40-20")) == true)
    }

    func testLookupWikiRefusesRedirectsForEveryGenericFetchPath() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 3
        configuration.protocolClasses = [WikiRedirectURLProtocol.self]
        let source = WikiSource(name: "Example Wiki", baseURL: "https://example.fandom.com", apiPath: "/api.php")

        for scenario in WikiRedirectURLProtocol.Scenario.allCases {
            WikiRedirectURLProtocol.prepare(for: scenario)
            let service = WikiLookupService(session: URLSession(configuration: configuration))

            let result = await service.lookupWiki(query: "AKM", source: source)
            let counts = WikiRedirectURLProtocol.requestCounts()

            XCTAssertNil(result, "Redirected content must not produce a result for \(scenario)")
            XCTAssertGreaterThan(counts.redirects, 0, "Expected the \(scenario) path to receive a redirect")
            XCTAssertEqual(counts.privateRequests, 0, "The \(scenario) path must not request the private destination")
        }
    }

    func testFetchFinalsMetaFromSkycoachParsesSections() async {
        MockURLProtocol.setHandler { request in
            let html = """
            <html>
              <body>
                <h2>Best Light Build</h2>
                <p>Best Weapon: XP-54 Best Specialization: Cloaking Device Best Gadgets: Gateway, Glitch Grenade, Vanishing Bomb</p>
                <h2>Best Heavy Build</h2>
                <ul>
                  <li>Best Weapon: Lewis Gun</li>
                  <li>Best Specialization: Mesh Shield</li>
                  <li>Best Gadgets: Dome Shield, RPG-7, C4</li>
                </ul>
              </body>
            </html>
            """
            return (
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!,
                Data(html.utf8)
            )
        }

        let service = WikiLookupService(session: makeSession())
        let summary = await service.fetchFinalsMetaFromSkycoach()

        XCTAssertNotNil(summary)
        XCTAssertTrue(summary?.contains("Light:") == true)
        XCTAssertTrue(summary?.contains("Best Weapon: XP-54") == true)
        XCTAssertTrue(summary?.contains("Best Specialization: Cloaking Device") == true)
        XCTAssertTrue(summary?.contains("Heavy:") == true)
        XCTAssertTrue(summary?.contains("Best Gadgets: Dome Shield, RPG-7, C4") == true)
    }

    func testFetchRejectsDeclaredResponseOverByteLimit() async {
        MockURLProtocol.setHandler { request in
            let padding = String(repeating: "x", count: WikiLookupService.maximumResponseBytes)
            let html = """
            <html><body><h2>Best Light Build</h2><p>Best Weapon: XP-54</p><script>\(padding)</script></body></html>
            """
            let data = Data(html.utf8)
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Length": String(data.count)]
                )!,
                data
            )
        }

        let service = WikiLookupService(session: makeSession())

        let summary = await service.fetchFinalsMetaFromSkycoach()

        XCTAssertNil(summary)
    }

    func testFetchRejectsChunkedResponseOverByteLimit() async {
        MockURLProtocol.setHandler { request in
            let padding = String(repeating: "x", count: WikiLookupService.maximumResponseBytes)
            let html = """
            <html><body><h2>Best Light Build</h2><p>Best Weapon: XP-54</p><script>\(padding)</script></body></html>
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Transfer-Encoding": "chunked"]
                )!,
                Data(html.utf8)
            )
        }

        let service = WikiLookupService(session: makeSession())

        let summary = await service.fetchFinalsMetaFromSkycoach()

        XCTAssertNil(summary)
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

private final class MockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func setHandler(_ newHandler: @escaping (URLRequest) throws -> (HTTPURLResponse, Data)) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    static func clear() {
        lock.lock()
        handler = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.lock.lock()
        let handler = Self.handler
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: NSError(domain: "WikiLookupServiceTests", code: 2))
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

private final class WikiRedirectURLProtocol: URLProtocol {
    enum Scenario: CaseIterable, Equatable {
        case directPage
        case search
        case parsedPage
        case summary
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var scenario = Scenario.directPage
    nonisolated(unsafe) private static var redirects = 0
    nonisolated(unsafe) private static var privateRequests = 0

    static func prepare(for newScenario: Scenario) {
        lock.lock()
        scenario = newScenario
        redirects = 0
        privateRequests = 0
        lock.unlock()
    }

    static func requestCounts() -> (redirects: Int, privateRequests: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (redirects, privateRequests)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        Self.lock.lock()
        let scenario = Self.scenario
        if url.host == "127.0.0.1" {
            Self.privateRequests += 1
        }
        Self.lock.unlock()

        if url.host == "127.0.0.1" {
            respond(status: 200, body: privateResponse(for: scenario))
            return
        }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let items = Dictionary(uniqueKeysWithValues: (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        if items["meta"] == "siteinfo" {
            respond(status: 200, body: #"{"query":{"general":{"sitename":"Example Wiki"}}}"#)
        } else if url.path == "/wiki/AKM" {
            if scenario == .directPage {
                redirectToPrivateDestination()
            } else {
                respond(status: 404)
            }
        } else if items["list"] == "search" {
            if scenario == .search {
                redirectToPrivateDestination()
            } else if scenario == .parsedPage || scenario == .summary {
                respond(status: 200, body: #"{"query":{"search":[{"title":"AKM"}]}}"#)
            } else {
                respond(status: 404)
            }
        } else if items["action"] == "parse" {
            if scenario == .parsedPage {
                redirectToPrivateDestination()
            } else {
                respond(status: 404)
            }
        } else if items["prop"]?.contains("extracts") == true {
            if scenario == .summary {
                redirectToPrivateDestination()
            } else {
                respond(status: 404)
            }
        } else {
            respond(status: 404)
        }
    }

    override func stopLoading() {}

    private func redirectToPrivateDestination() {
        let privateURL = URL(string: "https://127.0.0.1/internal/wiki-data")!
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 302,
            httpVersion: nil,
            headerFields: ["Location": privateURL.absoluteString]
        )!
        Self.lock.lock()
        Self.redirects += 1
        Self.lock.unlock()
        client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: privateURL), redirectResponse: response)
        // Complete the original stream even when the session refuses the redirect.
        client?.urlProtocolDidFinishLoading(self)
    }

    private func respond(status: Int, body: String = "") {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func privateResponse(for scenario: Scenario) -> String {
        switch scenario {
        case .directPage:
            return "<html><body><h1>Internal Secret</h1><p>This private response must never reach Discord output.</p></body></html>"
        case .search:
            return #"{"query":{"search":[{"title":"Internal Secret"}]}}"#
        case .parsedPage:
            return #"{"parse":{"title":"Internal Secret","text":{"*":"<p>Private parsed content must not escape.</p>"}}}"#
        case .summary:
            return #"{"query":{"pages":{"1":{"title":"Internal Secret","extract":"Private summary must not escape."}}}}"#
        }
    }
}
