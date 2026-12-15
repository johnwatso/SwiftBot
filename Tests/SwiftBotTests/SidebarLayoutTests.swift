import SwiftUI
import XCTest
@testable import SwiftBot

/// The native sidebar is the mirror of `AdminWebCopyTests`: that suite proves
/// every `SidebarItem` reaches the web UI, this one proves it reaches the app.
///
/// Written after Rewind shipped with an enum case and a detail view but no
/// sidebar row — it compiled, the web UI rendered it, and the section was simply
/// unreachable in the app.
final class SidebarLayoutTests: XCTestCase {
    private var listed: [SidebarItem] { SidebarItem.sidebarSections.flatMap(\.items) }

    func testEveryNativePageIsReachableFromTheSidebar() {
        for item in SidebarItem.allCases {
            XCTAssertTrue(
                listed.contains(item),
                "\(item.rawValue) has no sidebar row — it is unreachable in the app"
            )
        }
    }

    func testNoSidebarItemIsListedTwice() {
        XCTAssertEqual(Set(listed).count, listed.count, "A sidebar item appears in more than one section")
    }

    func testSidebarSectionsArePopulated() {
        XCTAssertFalse(SidebarItem.sidebarSections.isEmpty)
        for section in SidebarItem.sidebarSections {
            XCTAssertFalse(section.items.isEmpty, "Sidebar section \(section.id) has no rows")
        }
    }

    func testConsoleOpensOnOverview() {
        XCTAssertEqual(listed.first, .overview)
    }

    @MainActor
    func testIntegrationsBundleTheirIcons() async {
        let providers = await ExpressionProviderHub.shared.statuses()
        let assets = CompanionApp.allCases.map(\.icon)
            + GameProviderCatalog.descriptors.values.compactMap(\.logoAsset)
            + providers.map(\.info.logo)
        for asset in assets {
            XCTAssertNotNil(Bundle.main.image(forResource: asset), "Missing integration artwork: \(asset)")
        }
    }

    func testIntegrationsDistinguishDisabledFromMissingOrUntested() {
        typealias Status = IntegrationConnectionStatus
        XCTAssertEqual(Status.companionApp(isPaired: false, isEnabled: false), .notConfigured)
        XCTAssertEqual(Status.companionApp(isPaired: true, isEnabled: false), .disabled)
        XCTAssertEqual(Status.companionApp(isPaired: true, isEnabled: true), .connected)
        XCTAssertEqual(Status.expressionProvider(configured: false, enabled: false, connected: nil), .notConfigured)
        XCTAssertEqual(Status.expressionProvider(configured: false, enabled: true, connected: nil), .setupRequired)
        XCTAssertEqual(Status.expressionProvider(configured: true, enabled: false, connected: true), .disabled)
        XCTAssertEqual(Status.expressionProvider(configured: true, enabled: true, connected: nil), .enabled)
        XCTAssertEqual(Status.expressionProvider(configured: true, enabled: true, connected: false), .connectionFailed)
        XCTAssertEqual(Status.expressionProvider(configured: true, enabled: true, connected: true), .connected)
    }

    @MainActor
    func testCustomRowsFollowSidebarSizeAndFitTheColumn() {
        struct SampleRow: View {
            @Namespace var selection
            let item: SidebarItem

            var body: some View {
                SidebarNavigationRow(
                    title: item.rawValue,
                    systemImage: item.icon,
                    isSelected: true,
                    selectionNamespace: selection,
                    badgeCount: item == .recordings ? 99 : 0,
                    action: {}
                )
            }
        }

        for item in listed {
            let sizes = [SidebarRowSize.small, .medium, .large].map { size in
                NSHostingView(rootView: SampleRow(item: item).environment(\.sidebarRowSize, size)).fittingSize
            }
            XCTAssertLessThan(sizes[0].height, sizes[1].height, item.rawValue)
            XCTAssertLessThan(sizes[1].height, sizes[2].height, item.rawValue)
            // The sidebar reserves 8 points on each side of its 220-point column.
            XCTAssertLessThanOrEqual(sizes[2].width, 204, item.rawValue)
        }
    }
}
