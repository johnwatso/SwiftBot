import XCTest
@testable import UpdateEngine

final class AppleServiceTests: XCTestCase {
    func testProductChannelColorAndStableIdentifier() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AppleReleaseFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        for beta in [true, false] {
            let source = AppleReleasesUpdateSource(product: .iOS, includeBetas: beta, embedColor: 123, session: session)
            let item = try await source.fetchLatest()
            let driver = try XCTUnwrap(item as? DriverUpdateItem)
            XCTAssertEqual(driver.identifier, beta ? "apple:iOS:preview" : "apple:iOS:public")
            XCTAssertEqual(driver.sourceKey, beta ? "apple-ios/beta" : "apple-ios/stable")
            XCTAssertEqual(driver.releaseNotes.color, 123)
        }
    }
}

private final class AppleReleaseFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let xml = """
        <rss><channel>
        <item><title>iPadOS 27</title><guid>tablet</guid></item>
        <item><title>iOS 27 beta</title><guid>preview</guid></item>
        <item><title>iOS 26</title><guid>public</guid></item>
        </channel></rss>
        """
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(xml.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
