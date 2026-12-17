import XCTest
@testable import SwiftBot

@MainActor
final class AppUpdaterTests: XCTestCase {
    func testUnattendedInstallRunsOnceAfterStaging() async {
        let updater = AppUpdater()
        updater.setAutomaticallyChecksForUpdates(true)
        defer { updater.setAutomaticallyChecksForUpdates(false) }
        updater.setAutomaticallyDownloadsUpdates(true)
        var count = 0
        updater.stageUpdate(version: "2.2.1", build: "2") { count += 1 }
        XCTAssertTrue(updater.isReadyToInstall)
        XCTAssertFalse(updater.isChecking)
        await Task { @MainActor in }.value
        XCTAssertEqual(count, 1)
        XCTAssertFalse(updater.isReadyToInstall)
        XCTAssertFalse(updater.installPendingUpdate())
    }

    func testDisabledUnattendedInstallAndAbortedDownload() async {
        let updater = AppUpdater()
        updater.setAutomaticallyChecksForUpdates(true)
        defer { updater.setAutomaticallyChecksForUpdates(false) }
        updater.stageUpdate(version: "2.2.1", build: "2") { XCTFail("Unattended install is off") }
        await Task { @MainActor in }.value
        XCTAssertTrue(updater.isReadyToInstall)
        updater.recordAbort(NSError(domain: "SUSparkleErrorDomain", code: 4003))
        XCTAssertNotNil(updater.lastErrorMessage, "Missing installer must be visible")
        XCTAssertNil(updater.availableVersion)
        XCTAssertFalse(updater.installPendingUpdate())
        for code in [1001, 4007] {
            updater.recordAbort(NSError(domain: "SUSparkleErrorDomain", code: code))
            XCTAssertNil(updater.lastErrorMessage)
        }
    }
}
