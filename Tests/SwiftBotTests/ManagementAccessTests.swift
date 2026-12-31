import XCTest
import SwiftUI
import os
@testable import SwiftBot

@MainActor
final class ManagementAccessTests: XCTestCase {
    private typealias Inventory = ManagementInventory

    private var inventory: Inventory {
        Inventory(guild: "100", bot: "999", roles: [
            .init(id: "100", name: "@everyone", position: 0, managed: false, permissions: "1024"),
            .init(id: "101", name: "Members", position: 1, managed: false, permissions: "1024"),
            .init(id: "102", name: "Bot", position: 2, managed: true, permissions: "0"),
            .init(id: "103", name: "Admin", position: 3, managed: false, permissions: "8"),
            .init(id: "104", name: "Managers", position: 4, managed: false, permissions: "268435456")
        ], channels: [
            .init(id: "200", name: "General", type: 0, parent_id: nil, permission_overwrites: [
                .init(id: "101", type: 0, allow: "3072", deny: "64")
            ]),
            .init(id: "201", name: "Voice", type: 2, parent_id: nil, permission_overwrites: [])
        ], members: [
            .init(user: .init(id: "301", username: "Test", bot: nil), roles: [])
        ])
    }

    func testHalfHourIsAbsoluteAndOldGrantsCannotRevive() {
        let start = ContinuousClock.now
        let window = ManagementGrant(guild: "100", ownerGeneration: 9, now: start)
        XCTAssertTrue(window.permits(9, now: start + .seconds(1799)))
        XCTAssertFalse(window.permits(9, now: start + .seconds(1800)))
        XCTAssertFalse(window.permits(10, now: start))
        XCTAssertFalse(window.permits(nil, now: start))
        window.revoke()
        XCTAssertFalse(window.permits(9, now: start))
    }

    func testReviewIgnoresListOrderInBothInventoryAndPlannedChanges() throws {
        let original = inventory
        let roles = original.roles + [
            Inventory.Role(id: "105", name: "Music", position: 5, managed: false, permissions: "0"),
            Inventory.Role(id: "106", name: "Games", position: 6, managed: false, permissions: "0")
        ]
        var channels = original.channels
        channels[0].permission_overwrites.append(.init(id: "301", type: 1, allow: "0", deny: "1024"))
        var members = try XCTUnwrap(original.members)
        members[0].roles = ["105", "106"]
        members.append(.init(user: .init(id: "302", username: "Second", bot: false), roles: []))
        var before = Inventory(guild: "100", bot: "999", roles: roles, channels: channels, members: members)
        channels[0].permission_overwrites.reverse()
        members[0].roles.reverse()
        var after = Inventory(guild: "100", bot: "999", roles: roles.reversed(),
                              channels: channels.reversed(), members: members.reversed())
        XCTAssertNotEqual(before, after)
        before.sortForReview()
        after.sortForReview()
        XCTAssertEqual(before, after)
        for words in [["visibility", "200", "101", "hide"], ["member", "add", "301", "101"],
                      ["role", "trim", "101", "1024"], ["role", "rename", "101", "Regulars"]] {
            XCTAssertEqual(try before.plan(words, rules: []), try after.plan(words, rules: []), words.joined(separator: " "))
        }
    }

    func testReviewRetainsPermissionTargetsMembershipsAndRoleDetails() throws {
        var baseline = inventory
        baseline.sortForReview()
        let original = inventory
        var members = try XCTUnwrap(original.members)
        var channels = original.channels
        var roles = original.roles
        func checkDifference() {
            var next = Inventory(guild: "100", bot: "999", roles: roles, channels: channels, members: members)
            next.sortForReview()
            XCTAssertNotEqual(baseline, next)
        }
        members[0].roles = ["101"]
        checkDifference()
        members[0].roles = []
        let entry = channels[0].permission_overwrites[0]
        for entries: [Inventory.Overwrite] in [
            [], [entry, entry], [.init(id: entry.id, type: 1, allow: entry.allow, deny: entry.deny)],
            [.init(id: "103", type: entry.type, allow: entry.allow, deny: entry.deny)],
            [.init(id: entry.id, type: entry.type, allow: "1024", deny: entry.deny)]
        ] {
            channels[0].permission_overwrites = entries
            checkDifference()
        }
        channels = original.channels
        roles[1].mentionable = true
        checkDifference()
        roles[1] = .init(id: "101", name: "Members", position: 2, managed: false, permissions: "1024")
        checkDifference()
    }

    func testRevocationWhileQueuedBlocksDeliveryWithoutDisablingTheBot() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementProtocol.self]
        let session = URLSession(configuration: config)
        let permit = DiscordWritePermit()
        permit.update(enabled: true, deadline: nil)
        let generation = try permit.capture()
        let grant = ManagementGrant(guild: "100", ownerGeneration: generation)
        let transport = DiscordRESTTransport(session: session, limiter: DiscordRateLimiter(), writePermit: permit,
                                             additionalCheck: { grant.permits(try? permit.capture()) })
        ManagementProtocol.state.withLock { $0 = .init() }
        var request = URLRequest(url: try XCTUnwrap(URL(string: "https://fixture.invalid/roles/101")))
        request.httpMethod = "PATCH"
        do {
            _ = try await transport.perform(request) {
                grant.revoke()
                return true
            }
            XCTFail("Delivered after revocation")
        } catch is CancellationError {}
        XCTAssertEqual(try permit.capture(), generation)
        XCTAssertTrue(ManagementProtocol.state.withLock { $0.writes.isEmpty })
    }

    func testRoleMetadataAndDeniedChangeUseDiscordPermissions() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementProtocol.self]
        ManagementProtocol.state.withLock { $0 = .init(writeStatus: 403) }
        defer { ManagementProtocol.state.withLock { $0 = .init() } }
        let permit = DiscordWritePermit()
        permit.update(enabled: true, deadline: nil)
        let grant = ManagementGrant(guild: "100", ownerGeneration: try permit.capture(), writable: true)
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = ManagementDiscordClient(grant: grant, bot: "999", token: "synthetic", session: session, permit: permit)
        let data = try await client.snapshot(includeMembers: false)
        let tag = try XCTUnwrap(data.roles.first { $0.id == "101" })
        XCTAssertEqual(tag.mentionable, true)
        XCTAssertEqual(tag.hoist, false)
        do {
            try await client.apply(.rename(tag, "Regulars"))
            XCTFail("Expected Discord to reject this role edit")
        } catch let error as ControlError {
            XCTAssertTrue(error.message.contains("403"))
            XCTAssertTrue(error.message.contains("Manage Roles"))
            XCTAssertTrue(error.message.contains("highest role"))
        }
        XCTAssertEqual(ManagementProtocol.state.withLock { $0.writes }, ["PATCH /api/v10/guilds/100/roles/101"])
    }

    func testOnlyScopedOperationsAndOrdinaryRoles() throws {
        for command in ["role delete 101", "role rename 102 X", "role trim 103 8", "role trim 100 1024",
                        "role rename ../other X", "role rename 101 Members", "role create Admin", "member add 301 104", "member add 301 103",
                        "member add 999 101", "visibility 200 100 show", "visibility 500 101 show", "enable", "shell ls"] {
            XCTAssertThrowsError(try inventory.plan(command.components(separatedBy: " "), rules: []), command)
        }
        XCTAssertEqual(try inventory.plan(["role", "trim", "101", "1024"], rules: []), .trim(inventory.roles[1], 0))
        XCTAssertEqual(try inventory.plan(["role", "create", "Inner", "Circle"], rules: []), .create("Inner Circle"))
        guard case .member(_, _, true) = try inventory.plan(["member", "add", "301", "101"], rules: []) else {
            return XCTFail("Expected an assignment preview")
        }
        guard case .visibility(_, _, let next) = try inventory.plan(["visibility", "200", "101", "hide"], rules: []) else {
            return XCTFail("Expected a visibility preview")
        }
        XCTAssertEqual(next.allow, "2048")
        XCTAssertEqual(next.deny, "1088")
        XCTAssertTrue(try inventory.plan(["visibility", "200", "101", "hide"], rules: []).detail.contains("Deny View Channel"))
        XCTAssertTrue(try inventory.plan(["role", "trim", "101", "1024"], rules: []).detail.contains("View Channels"))
    }

    func testVoiceAlertKeepsOtherFiltersAndRejectsCrossServerChanges() throws {
        var rule = Automations.Rule(
            id: "test", name: "Join", trigger: .init(kind: .userJoinedVoice), filterLogic: .any,
            filters: [.init(kind: .inChannel, channelIds: ["200"]), .init(kind: .inChannel, channelIds: ["201"])],
            steps: [.init(kind: .sendMessage, sendTarget: .specificChannel, channelId: "200", content: "Hello")])
        let command = ["alert", "exclude", "test", "201"]
        guard case .alert(let old, let edited) = try inventory.plan(command, rules: [rule]) else { return XCTFail("Expected edit") }
        XCTAssertEqual(old, rule)
        XCTAssertEqual(edited.filters, [rule.filters[0]])
        XCTAssertThrowsError(try inventory.plan(["alert", "exclude", "test", "200"], rules: [edited]))
        rule.trigger.guildId = "101"
        XCTAssertThrowsError(try inventory.plan(command, rules: [rule]))
        rule.trigger.guildId = nil
        rule.filterLogic = .none
        XCTAssertThrowsError(try inventory.plan(command, rules: [rule]))
    }

    private func temporaryHome() throws -> URL {
        let home = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    private func capture(_ model: AppModel, _ name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["SWIFTBOT_CTL_CAPTURE"] else { return }
        let root = AdvancedPreferencesView(access: model.managementAccess).environmentObject(model)
            .environment(\.colorScheme, .dark).frame(width: 520, height: 305)
        let view = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 520, height: 305), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path + "/" + name + ".png"))
    }

    func testManagementFolderIsPrivateWhenPatchyAlreadyCreatedItsStore() throws {
        let home = try temporaryHome()
        let patchy = home.appendingPathComponent(".swiftbot")
        let store = patchy.appendingPathComponent("update-engine")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: patchy.path)
        let oldPath = patchy.appendingPathComponent("control.sock")
        try Data("untouched".utf8).write(to: oldPath)
        let folder = ControlSocket.managementFolder(in: home)
        let listener = try ManagementListener(folder: folder) { _ in XCTFail() }
        try withExtendedLifetime(listener) {
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int, 0o700)
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: patchy.path)[.posixPermissions] as? Int, 0o755)
            XCTAssertEqual(try Data(contentsOf: oldPath), Data("untouched".utf8))
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("control.sock").path))
        }
    }

    func testListenerRejectsUnsafeFoldersAndCannotReplaceAnActiveSocket() throws {
        let home = try temporaryHome()
        let folder = ControlSocket.managementFolder(in: home)
        let path = folder.appendingPathComponent("control.sock")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        XCTAssertThrowsError(try ManagementListener(folder: folder) { _ in XCTFail() }) { error in
            XCTAssertTrue(error.localizedDescription.contains("0700"))
        }
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int, 0o755)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let link = home.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        XCTAssertThrowsError(try ManagementListener(folder: link) { _ in XCTFail() })
        try Data("keep".utf8).write(to: path)
        XCTAssertThrowsError(try ManagementListener(folder: folder) { _ in XCTFail() })
        XCTAssertEqual(try Data(contentsOf: path), Data("keep".utf8))
        try FileManager.default.removeItem(at: path)
        let listener = try ManagementListener(folder: folder) { _ in XCTFail() }
        try withExtendedLifetime(listener) {
            XCTAssertThrowsError(try ManagementListener(folder: folder) { _ in XCTFail() }) { error in
                XCTAssertTrue(error.localizedDescription.contains("other copy"))
            }
            let mode = try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as? Int
            XCTAssertEqual(mode, 0o600)
        }
    }

    func testOnlySettledPrimaryCanOpenEvenWithDiscordOutputEnabled() async throws {
        let home = try temporaryHome()
        let model = AppModel()
        model.status = .running
        model.connectedServers = ["100": "Test"]
        await model.service.setOutputAllowed(true)
        XCTAssertNotNil(model.service.managementOutputGeneration)
        let access = model.managementAccess
        defer { access.close() }
        func assertBlocked() {
            XCTAssertFalse(model.isManagementPrimary)
            for writable in [false, true] {
                access.open(on: model, guild: "100", writable: writable, folder: home)
                XCTAssertNil(access.grant)
                XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("control.sock").path))
            }
        }

        model.settings.clusterMode = .leader
        for mode in [ClusterMode.standalone, .worker, .standby] {
            model.clusterSnapshot.mode = mode
            model.lastPublishedRole = mode
            assertBlocked()
        }
        try capture(model, "non-primary")
        model.clusterSnapshot.mode = .leader
        assertBlocked() // Runtime role still reports Standby.
        model.lastPublishedRole = .leader
        for state in [ClusterRuntimeState.promoting, .demoting, .recovering, .isolated] {
            model.clusterSnapshot.runtimeState = state
            assertBlocked()
        }
        model.clusterSnapshot.runtimeState = .idle
        model.meshWritesPaused = true
        assertBlocked()
        model.meshWritesPaused = false
        model.meshOwnershipDeadline = .now
        assertBlocked()
        model.meshOwnershipDeadline = nil
        model.settings.requiredRuruService = "test"
        model.ruruSyncState.activation.permitted = true
        assertBlocked()
    }

    func testPrimaryChangeImmediatelyRevokesAccessAndNeverRestoresIt() async throws {
        let home = try temporaryHome()
        let model = AppModel()
        model.settings.clusterMode = .standby
        model.clusterSnapshot.mode = .leader
        model.lastPublishedRole = .leader
        model.connectedServers = ["100": "Test"]
        model.status = .running
        await model.service.setOutputAllowed(true)
        let access = model.managementAccess
        defer { access.close() }
        let generation = try XCTUnwrap(model.service.managementOutputGeneration)

        // Simulate a promoted Standby, then lose and regain ownership in one main actor turn.
        func checkRevocation(_ transition: () -> Void) throws {
            access.open(on: model, guild: "100", writable: true, folder: home)
            let window = try XCTUnwrap(access.grant, access.error ?? "Missing grant")
            transition()
            XCTAssertNil(access.grant)
            XCTAssertEqual(model.service.managementOutputGeneration, generation)
            XCTAssertFalse(window.permits(generation))
        }
        try checkRevocation { model.clusterSnapshot.mode = .standalone }
        model.clusterSnapshot.mode = .leader
        XCTAssertNil(access.grant)
        try checkRevocation { model.clusterSnapshot.leaderTerm += 1 }
        try checkRevocation { model.meshWritesPaused = true }
        model.meshWritesPaused = false
        try checkRevocation { model.lastPublishedRole = .standby }
    }

    func testRequiresRunningOwnerAndRevokesOnDemotion() async throws {
        let home = try temporaryHome()
        let model = AppModel()
        model.clusterSnapshot.mode = .leader
        let access = model.managementAccess
        defer { access.close() }
        model.connectedServers = ["100": "Test"]
        access.open(on: model, guild: "100", writable: true, folder: home)
        XCTAssertNil(access.grant)
        model.status = .running
        await model.service.setOutputAllowed(true)
        access.open(on: model, guild: "101", writable: true, folder: home)
        XCTAssertNil(access.grant)
        access.open(on: model, guild: "100", writable: true, folder: home)
        let grant = try XCTUnwrap(access.grant, access.error ?? "Missing grant")
        await model.service.setOutputAllowed(false)
        await model.service.setOutputAllowed(true)
        XCTAssertFalse(grant.permits(model.service.managementOutputGeneration))
        try await wait { access.grant == nil }
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("control.sock").path))
    }

    private func wait(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(6)
        while !predicate() {
            if ContinuousClock.now >= deadline { throw ControlError("Timed out waiting for the CLI.") }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    func testBundledCLIPairsOnceForMultipleEditsAgainstSyntheticDiscord() async throws {
        try await runClient(.multiple)
    }

    func testBundledCLIRejectsReplayingAnAppliedPreview() async throws {
        try await runClient(.replay)
    }

    func testBundledCLIRejectsChangesInReadOnlyMode() async throws {
        try await runClient(.readOnly)
    }

    func testBundledCLIRefusesStalePreview() async throws {
        try await runClient(.stale)
    }

    func testBundledCLIAcceptsReorderedPermissionOverwrites() async throws {
        try await runClient(.reordered)
    }

    func testBundledCLIBlocksRealPermissionChangeAfterReordering() async throws {
        try await runClient(.changedOverwrite)
    }

    func testBundledCLIRefusesReplacedPreview() async throws {
        try await runClient(.replaced)
    }

    func testPairedCLIAndPendingPreviewAreClearedOnHandover() async throws {
        try await runClient(.handover)
    }

    private enum Attempt { case multiple, replay, readOnly, stale, replaced, handover, reordered, changedOverwrite }

    private func runClient(_ attempt: Attempt) async throws {
        let home = try temporaryHome()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ManagementProtocol.self]
        ManagementProtocol.state.withLock { $0 = .init() }
        let model = AppModel(discordRESTSession: URLSession(configuration: config))
        model.clusterSnapshot.mode = .leader
        model.connectedServers = ["100": "Test"]
        model.status = .running
        await model.service.setOutputAllowed(true)
        await model.service.setBotTokenForTesting("synthetic")
        await model.service.handleGatewayPayloadForTesting(.init(op: 0, d: .object(["user": .object(["id": .string("999")])]), s: nil, t: "READY"))
        let access = model.managementAccess
        try capture(model, "before")
        let folder = ControlSocket.managementFolder(in: home)
        access.open(on: model, guild: "100", writable: attempt != .readOnly, folder: folder)
        defer { access.close() }
        XCTAssertNotNil(access.grant, access.error ?? "Window did not start")
        try capture(model, attempt == .readOnly ? "waiting-read-only" : "waiting")
        let child = Process()
        child.executableURL = try XCTUnwrap(Bundle.main.executableURL).deletingLastPathComponent().appendingPathComponent("swiftbotctl")
        child.environment = ["HOME": home.path, "CFFIXED_USER_HOME": home.path]
        let stdin = Pipe()
        let output = Pipe()
        child.standardInput = stdin
        child.standardOutput = output
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        try await wait { access.pairingNumber != nil || !child.isRunning }
        let number = try XCTUnwrap(access.pairingNumber)
        let cutoff = try XCTUnwrap(access.pairingDeadline)
        XCTAssertGreaterThan(cutoff, ContinuousClock.now)
        XCTAssertLessThanOrEqual(cutoff, ContinuousClock.now + .seconds(60))
        try capture(model, attempt == .readOnly ? "pairing-read-only" : "pairing")
        access.approveConnection("wrong")
        XCTAssertFalse(access.paired)
        XCTAssertEqual(access.pairingDeadline, cutoff)
        access.approveConnection(number)
        XCTAssertTrue(access.paired)
        XCTAssertNil(access.pairingDeadline)
        XCTAssertEqual(access.grant?.writable, attempt != .readOnly)
        try capture(model, attempt == .readOnly ? "paired-read-only" : "paired")
        let input = stdin.fileHandleForWriting
        try input.write(contentsOf: Data("roles\nrole rename 101 Members\n".utf8))
        try await wait { access.previewID != nil || !child.isRunning }
        XCTAssertTrue(ManagementProtocol.state.withLock { $0.writes.isEmpty })
        if let id = access.previewID {
            switch attempt {
            case .multiple:
                try input.write(contentsOf: Data("apply \(id.uuidString)\nrole create Builders\n".utf8))
                try await wait { access.previewID != nil && access.previewID != id }
                let next = try XCTUnwrap(access.previewID)
                XCTAssertEqual(ManagementProtocol.state.withLock { $0.writes.count }, 1)
                try input.write(contentsOf: Data("apply \(next.uuidString)\nquit\n".utf8))
            case .replaced:
                try input.write(contentsOf: Data("role create Builders\napply \(id.uuidString)\n".utf8))
            case .handover:
                model.clusterSnapshot.runtimeState = .demoting
                XCTAssertNil(access.grant)
                XCTAssertNil(access.previewID)
                XCTAssertFalse(access.paired)
                XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("control.sock").path))
                try input.close()
                try await wait { !child.isRunning }
                XCTAssertTrue(ManagementProtocol.state.withLock { $0.writes.isEmpty })
                return
            case .reordered, .changedOverwrite:
                ManagementProtocol.state.withLock {
                    $0.reverseOverwrites = true
                    $0.changedOverwrite = attempt == .changedOverwrite
                }
                try input.write(contentsOf: Data("apply \(id.uuidString)\nquit\n".utf8))
            case .stale, .replay:
                if attempt == .stale { ManagementProtocol.state.withLock { $0.changed = true } }
                try input.write(contentsOf: Data("apply \(id.uuidString)\napply \(id.uuidString)\n".utf8))
            case .readOnly:
                XCTFail("Read-only sessions cannot create previews")
            }
        } else {
            XCTAssertEqual(attempt, .readOnly)
        }
        try await wait { !child.isRunning && access.grant == nil }
        XCTAssertEqual(child.terminationStatus == 0, attempt == .multiple || attempt == .reordered)
        let writes = ManagementProtocol.state.withLock { $0.writes }
        let rename = "PATCH /api/v10/guilds/100/roles/101"
        if attempt == .multiple {
            XCTAssertEqual(writes, [rename, "POST /api/v10/guilds/100/roles"])
        } else {
            XCTAssertEqual(writes, attempt == .replay || attempt == .reordered ? [rename] : [])
        }
        let text = try XCTUnwrap(String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8))
        XCTAssertTrue(text.contains("Friends"))
        XCTAssertEqual(text.components(separatedBy: "Applied.").count - 1, writes.count)
        XCTAssertFalse(text.contains("Settings"))
        XCTAssertFalse(text.contains("Approve"))
        XCTAssertFalse(text.contains("synthetic"))
    }
}

private final class ManagementProtocol: URLProtocol {
    struct State {
        var writes: [String] = []
        var writeStatus = 200
        var changed = false
        var reverseOverwrites = false
        var changedOverwrite = false
    }
    static let state = OSAllocatedUnfairLock(initialState: State())
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        var result = "[]"
        var status = 200
        if request.httpMethod != "GET" {
            let method = request.httpMethod ?? ""
            status = Self.state.withLock {
                $0.writes.append("\(method) \(url.path)")
                return $0.writeStatus
            }
            result = "{}"
        } else if url.path.hasSuffix("/roles") {
            result = """
            [{"id":"100","name":"@everyone","position":0,"managed":false,"permissions":"0"},
             {"id":"101","name":"Friends","position":1,"managed":false,"permissions":"0","mentionable":true,"hoist":false}]
            """
            if Self.state.withLock({ $0.changed }) {
                result = result.replacingOccurrences(of: "Friends", with: "Friends 2")
            }
        } else if url.path.hasSuffix("/channels") {
            let state = Self.state.withLock { $0 }
            var entries = [
                #"{"id":"100","type":0,"allow":"0","deny":"1024"}"#,
                #"{"id":"101","type":0,"allow":"1024","deny":"0"}"#,
                #"{"id":"301","type":1,"allow":"0","deny":"\#(state.changedOverwrite ? "3072" : "2048")"}"#
            ]
            if state.reverseOverwrites { entries.reverse() }
            result = """
            [{"id":"200","name":"General","type":0,"permission_overwrites":[\(entries.joined(separator: ","))]}]
            """
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(result.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
