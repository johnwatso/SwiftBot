import XCTest
@testable import SwiftBot

/// Guards the license notices that have to ship inside the app bundle. If a
/// dependency is added without re-running
/// `scripts/generate_third_party_notices.py`, this fails rather than shipping an
/// incomplete notice file.
final class ThirdPartyNoticesTests: XCTestCase {

    /// Every package pinned in Package.resolved, by the display name the
    /// generator writes into the notices.
    private static let expectedPackages = [
        "Sparkle",
        "SwiftSoup",
        "Swift WebAuthn",
        "SwiftCBOR",
        "Swift Log",
        "swiftbot-opus",
        "SwiftNIO",
        "SwiftNIO SSL",
        "Swift Crypto",
        "Swift Certificates",
        "Swift ASN.1",
        "Swift Markdown",
        "swift-cmark",
        "Swift Atomics",
        "Swift Collections",
        "Swift System",
        "libdave-swift",
        "Ruru",
        "Swift Argument Parser",
        "CBOR",
        "Kokoro Core ML",
        "Swift BART G2P",
        "cloudflared"
    ]

    func testNoticesShipInsideTheAppBundle() throws {
        let notices = try XCTUnwrap(
            AcknowledgementsView.loadNotices(),
            "THIRD-PARTY-NOTICES.md must be bundled — the licenses require it to accompany the app"
        )
        XCTAssertGreaterThan(notices.count, 10_000, "Notices look truncated")
    }

    func testEveryDependencyHasASection() throws {
        let notices = try XCTUnwrap(AcknowledgementsView.loadNotices())
        for package in Self.expectedPackages {
            XCTAssertTrue(
                notices.contains("## \(package)\n"),
                "No notice section for \(package) — re-run scripts/generate_third_party_notices.py"
            )
        }
    }

    func testApacheLicenceTextIsIncludedInFull() throws {
        let notices = try XCTUnwrap(AcknowledgementsView.loadNotices())
        // Apache-2.0 requires the license text itself to travel with the binary,
        // not just a reference to it.
        XCTAssertTrue(notices.contains("Appendix A: Apache License 2.0"))
        XCTAssertTrue(notices.contains("TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION"))
        // The generator lists Apache users in its package order, so check
        // membership rather than position.
        let appendix = try XCTUnwrap(notices.range(of: "## Appendix A: Apache License 2.0"))
        let appliesLine = try XCTUnwrap(
            notices[appendix.upperBound...]
                .split(separator: "\n")
                .first { $0.hasPrefix("Applies to: ") },
            "Apache appendix has no \"Applies to:\" line"
        )
        let users = appliesLine
            .dropFirst("Applies to: ".count)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .components(separatedBy: ", ")
        XCTAssertTrue(users.contains("SwiftNIO"), "Apache appendix does not cover SwiftNIO: \(appliesLine)")
    }

    func testCloudflaredNoticeMatchesTheBundledBinary() throws {
        let process = Process()
        process.executableURL = try TunnelManager.resolveCloudflaredBinaryURL()
        process.arguments = ["--version"]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()

        let versionLine = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let version = try XCTUnwrap(versionLine.split(separator: " ").dropFirst(2).first)
        let notices = try XCTUnwrap(AcknowledgementsView.loadNotices())
        XCTAssertTrue(
            notices.contains("## cloudflared\n\n* Version: `\(version)`"),
            "Bundled cloudflared is \(version) — re-run scripts/generate_third_party_notices.py"
        )
    }

    func testLibdaveDistinguishesHistoricalAndPinnedFrameworkLicenses() throws {
        let notices = try XCTUnwrap(AcknowledgementsView.loadNotices())
        for name in ["libdave-MIT", "mlspp-BSD-2-Clause", "nlohmann-json-MIT", "OpenSSL-Apache-2.0"] {
            XCTAssertTrue(notices.contains("### \(name).txt"))
        }
        // Preserve the warning about historical, untraceable artifacts.
        XCTAssertTrue(notices.contains("bundled framework's license status is unresolved"))
        XCTAssertTrue(notices.contains("Its own Swift source is MIT licensed"))
        XCTAssertFalse(
            notices.contains("mlspp is licensed"),
            "Include the upstream texts without paraphrasing their terms"
        )
    }

    func testNoticesAreReadableAsPlainText() throws {
        let notices = try XCTUnwrap(AcknowledgementsView.loadNotices())
        // The Acknowledgements window renders this verbatim, so HTML would leak
        // through as literal tags.
        XCTAssertFalse(notices.contains("<details>"))
        XCTAssertFalse(notices.contains("<summary>"))
    }
}
