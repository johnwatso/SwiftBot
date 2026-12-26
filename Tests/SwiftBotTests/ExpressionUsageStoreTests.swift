import AVFoundation
import XCTest
@testable import SwiftBot

final class ExpressionUsageStoreTests: XCTestCase {
    func testExtractsStaticAndAnimatedCustomEmojiIDsFromMessages() {
        let content = "GG <:swiftbot_tf_ruby:123456789012345678> <a:party_parrot:987654321098765432> and <:swiftbot_tf_ruby:123456789012345678> :plain_text:"
        let ids = ExpressionUsageStore.extractCustomEmojiIDs(from: content)
        XCTAssertEqual(ids, [
            "123456789012345678",
            "987654321098765432",
            "123456789012345678"
        ])
    }

    func testRecordsGatewayEventsAndPersistsToDisk() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fileURL = tempDir.appendingPathComponent("expression-usage.json")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let now = Date()
        let store = ExpressionUsageStore(fileURL: fileURL)

        await store.recordGatewayEvent(name: "MESSAGE_CREATE", payload: .object([
            "guild_id": .string("guild-1"),
            "content": .string("Nice <:ruby:111111111111111111>"),
            "author": .object(["id": .string("user-1"), "bot": .bool(false)])
        ]), at: now)

        // Bot messages are ignored.
        await store.recordGatewayEvent(name: "MESSAGE_CREATE", payload: .object([
            "guild_id": .string("guild-1"),
            "content": .string("<:ruby:111111111111111111>"),
            "author": .object(["id": .string("bot-1"), "bot": .bool(true)])
        ]), at: now)

        await store.recordGatewayEvent(name: "MESSAGE_REACTION_ADD", payload: .object([
            "guild_id": .string("guild-1"),
            "emoji": .object(["id": .string("111111111111111111"), "name": .string("ruby")])
        ]), at: now)

        await store.recordGatewayEvent(name: "VOICE_CHANNEL_EFFECT_SEND", payload: .object([
            "guild_id": .string("guild-1"),
            "user_id": .string("user-2"),
            "sound_id": .string("222222222222222222")
        ]), at: now)

        await store.flush()

        let reloaded = ExpressionUsageStore(fileURL: fileURL)
        let usage = await reloaded.usage(forGuild: "guild-1")
        let emoji = try XCTUnwrap(usage.emojis["111111111111111111"])
        XCTAssertEqual(emoji.messageUses, 1)
        XCTAssertEqual(emoji.reactionUses, 1)
        XCTAssertEqual(emoji.totalUses, 2)
        XCTAssertEqual(emoji.uses(inLastDays: 30, now: now), 2)

        let sound = try XCTUnwrap(usage.sounds["222222222222222222"])
        XCTAssertEqual(sound.playCount, 1)
        XCTAssertEqual(sound.lastUserID, "user-2")
        XCTAssertEqual(sound.plays(inLastDays: 30, now: now), 1)
    }

    func testVaultSavesReloadsDeduplicatesAndDeletesMedia() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let vault = ExpressionVaultStore(folderURL: tempDir)
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
        let first = try await vault.save(
            kind: .emoji, guildID: "guild-1", originalID: "1001",
            name: "pumpkin", animated: false, mimeType: "image/png", mediaData: bytes
        )

        // Saving the same originalID updates in place instead of duplicating.
        let updated = try await vault.save(
            kind: .emoji, guildID: "guild-1", originalID: "1001",
            name: "pumpkin_v2", animated: false, mimeType: "image/png", mediaData: bytes
        )
        XCTAssertEqual(first.id, updated.id)

        let reloaded = ExpressionVaultStore(folderURL: tempDir)
        let items = await reloaded.allItems()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.name, "pumpkin_v2")

        let media = await reloaded.mediaData(for: first.id)
        XCTAssertEqual(media?.data, bytes)
        XCTAssertEqual(media?.mimeType, "image/png")

        let deleted = await reloaded.delete(id: first.id)
        XCTAssertTrue(deleted)
        let remaining = await reloaded.allItems()
        XCTAssertTrue(remaining.isEmpty)
        let dismissed = await reloaded.isDismissed(kind: .emoji, originalID: "1001")
        XCTAssertTrue(dismissed)

        // Explicit save clears the dismissal flag.
        _ = try await reloaded.save(
            kind: .emoji, guildID: "guild-1", originalID: "1001",
            name: "pumpkin_restored", animated: false, mimeType: "image/png", mediaData: bytes
        )
        let dismissedAfterResave = await reloaded.isDismissed(kind: .emoji, originalID: "1001")
        XCTAssertFalse(dismissedAfterResave)

        // Collections, favourites, protection, and content hashes persist.
        let col = try await reloaded.createCollection(name: "THE FINALS", kind: .emoji)
        await reloaded.setFavourite(kind: .emoji, targetID: "1001", value: true)
        await reloaded.setProtected(kind: .emoji, targetID: "1001", value: true)
        await reloaded.setCollections(kind: .emoji, targetID: "1001", collectionIDs: [col.id])

        let reloaded2 = ExpressionVaultStore(folderURL: tempDir)
        let savedOpt = await reloaded2.item(kind: .emoji, discordID: "1001")
        let saved = try XCTUnwrap(savedOpt)
        XCTAssertTrue(saved.isFavourite)
        XCTAssertTrue(saved.isProtected)
        XCTAssertEqual(saved.collectionIDs, [col.id])
        XCTAssertFalse(saved.contentHash.isEmpty)
    }

    func testVaultSelectionAndAdditiveMembership() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = ExpressionVaultStore(folderURL: folder)
        let backup = try await vault.save(kind: .emoji, guildID: "guild", originalID: "123",
                                          name: "crown", animated: false, mimeType: "image/png", mediaData: Data([1]))
        let first = try await vault.createCollection(name: "First")
        let second = try await vault.createCollection(name: "Second")
        let id = backup.id.uuidString
        await vault.addToCollections(kind: .emoji, targetID: "123", collectionIDs: [first.id])
        await vault.addToCollections(kind: .emoji, targetID: id, collectionIDs: [second.id])
        let memberships = await vault.item(id: backup.id)?.collectionIDs
        XCTAssertEqual(Set(memberships ?? []), [first.id, second.id])
        for invalid in [[id, "123"], [id, UUID().uuidString], [id, id], []] {
            let accepted = await vault.deleteSelection(kind: .emoji, itemIDs: invalid)
            XCTAssertFalse(accepted)
        }
        let wrongKind = await vault.deleteSelection(kind: .sound, itemIDs: [id])
        XCTAssertFalse(wrongKind)
        let removed = await vault.deleteCollection(id: first.id)
        XCTAssertTrue(removed)
        let stored = await vault.item(id: backup.id)
        XCTAssertEqual(stored?.collectionIDs, [second.id])
        let accepted = await vault.deleteSelection(kind: .emoji, itemIDs: [id])
        XCTAssertTrue(accepted)
        let remaining = await vault.allItems()
        XCTAssertTrue(remaining.isEmpty)
    }

    func testUsageContinuityMergesStatsAcrossRestoredDiscordIDs() async {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = ExpressionUsageStore(fileURL: tempDir.appendingPathComponent("usage.json"))
        let now = Date()

        await store.recordEmojiMessageUses(guildID: "g1", emojiIDs: ["old-id", "old-id"], at: now)
        await store.linkEmojiID(guildID: "g1", previousID: "old-id", newID: "new-id")
        await store.recordEmojiReaction(guildID: "g1", emojiID: "new-id", at: now)

        let usage = await store.usage(forGuild: "g1")
        let merged = usage.mergedEmojiStats(forIDs: ["new-id"])
        XCTAssertEqual(merged.messageUses, 2)
        XCTAssertEqual(merged.reactionUses, 1)
        XCTAssertEqual(merged.totalUses, 3)
    }

    func testDeterministicSwapRankingAndPoorNameDetection() {
        // Poor-name detector flags garbage/generic names but preserves meaningful community names.
        XCTAssertNotNil(ExpressionIntelligence.poorNameReason(for: "njkfndj_dnljndnd", kind: .emoji))
        XCTAssertNotNil(ExpressionIntelligence.poorNameReason(for: "image_20261214", kind: .emoji))
        XCTAssertNotNil(ExpressionIntelligence.poorNameReason(for: "gif_final_v2", kind: .emoji))
        XCTAssertNotNil(ExpressionIntelligence.poorNameReason(for: "sound_001", kind: .sound))
        XCTAssertNil(ExpressionIntelligence.poorNameReason(for: "swiftbot_tf_ruby", kind: .emoji))
        XCTAssertNil(ExpressionIntelligence.poorNameReason(for: "party_parrot", kind: .emoji))
        XCTAssertNil(ExpressionIntelligence.poorNameReason(for: "Vine Boom", kind: .sound))

        // Swap recommender enforces static/animated parity and skips protected items.
        let active: [ExpressionIntelligence.ActiveCandidateInput] = [
            .init(id: "1", name: "protected_zero", animated: false, managed: false, uses30d: 0, uses60d: 0, uses90d: 0, totalUses: 0, lastUsedAt: nil, isFavourite: false, isProtected: true, isBackedUp: true, collectionIDs: []),
            .init(id: "2", name: "animated_zero", animated: true, managed: false, uses30d: 0, uses60d: 0, uses90d: 0, totalUses: 0, lastUsedAt: nil, isFavourite: false, isProtected: false, isBackedUp: true, collectionIDs: []),
            .init(id: "3", name: "busy_static", animated: false, managed: false, uses30d: 40, uses60d: 80, uses90d: 120, totalUses: 200, lastUsedAt: Date(), isFavourite: false, isProtected: false, isBackedUp: true, collectionIDs: []),
            .init(id: "4", name: "unused_static", animated: false, managed: false, uses30d: 0, uses60d: 0, uses90d: 0, totalUses: 0, lastUsedAt: nil, isFavourite: false, isProtected: false, isBackedUp: true, collectionIDs: [])
        ]
        let recs = ExpressionIntelligence.recommendActiveToSwapOut(
            incomingName: "crown_react", incomingAnimated: false, incomingCollectionIDs: [],
            isEmoji: true, activeItems: active
        )
        XCTAssertEqual(recs.map(\.id), ["4", "3"])
        XCTAssertTrue(recs.first?.isBestMatch == true)
    }
}

extension ExpressionUsageStoreTests {
    func testSoundboardUploadIncludesOpusLookaheadInDurationLimit() throws {
        for frames in [80_640, 249_288, 249_289, 249_600] {
            let original = try ExpressionVaultStore.encodeSound(Data(repeating: 13, count: frames * 2))
            let upload = try ExpressionVaultStore.originalSound(original.bytes, forDiscord: true)
            let checked = try ExpressionVaultStore.originalSound(upload.bytes)
            XCTAssertEqual(checked.duration, Double(min(frames, 249_288)) / 48_000)
            XCTAssertEqual(upload.bytes == original.bytes, frames <= 249_288)
            XCTAssertEqual(try ExpressionVaultStore.originalSound(original.bytes).duration, Double(frames) / 48_000)
        }
    }

    func testSoundEncodingAndSizeLimits() throws {
        XCTAssertThrowsError(try ExpressionVaultStore.encodeSound(Data()))
        XCTAssertThrowsError(try ExpressionVaultStore.encodeSound(Data(repeating: 0, count: 499_202))) { error in
            XCTAssertEqual(error.localizedDescription, ExpressionVaultStore.soundTooLong)
        }
        let media = try ExpressionVaultStore.encodeSound(Data(repeating: 13, count: 499_200))
        XCTAssertEqual(media.bytes.prefix(4), Data("OggS".utf8))
        XCTAssertTrue(media.bytes.contains(Data("OpusHead".utf8)))
        XCTAssertLessThanOrEqual(media.bytes.count, 512 * 1024)
        XCTAssertEqual(media.duration, 5.2)
        XCTAssertEqual(try ExpressionVaultStore.originalSound(media.bytes).duration, 5.2)
        XCTAssertEqual(media.peaks?.count, 20)
        var invalid = AdminWebExpressionsAction(action: "import", guildID: "g", id: "import")
        invalid.mediaBase64 = Data("bad".utf8).base64EncodedString()
        XCTAssertThrowsError(try ExpressionVaultStore.prepare(invalid, kind: .emoji))
    }

    func testMemberReviewEligibilityVotesAndPersistence() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = ExpressionVaultStore(folderURL: folder)
        var submit = AdminWebExpressionsAction(action: "submit", guildID: "g", id: "new", kind: "sound", name: "Chime")
        submit.mediaBase64 = Data(repeating: 21, count: 9600).base64EncodedString()
        func rejected(_ action: AdminWebExpressionsAction, roles: [String]) async {
            do {
                try await vault.participate(action, user: "a", author: "Ada", roles: roles)
                XCTFail("Unexpected member write")
            } catch {}
        }
        await rejected(submit, roles: ["r"])
        try await vault.configure("g", .init(enabled: true, roles: ["r"], dailyLimit: 1))
        await rejected(submit, roles: [])
        try await vault.participate(submit, user: "a", author: "Ada", roles: ["r"])
        await rejected(submit, roles: ["r"])
        let queue = await vault.queue("g")
        let entry = try XCTUnwrap(queue.first)
        let unpublished = await vault.allItems()
        XCTAssertTrue(unpublished.isEmpty)
        let forbidden = await vault.pendingMedia("other", id: entry.id)
        XCTAssertNil(forbidden)
        var vote = AdminWebExpressionsAction(action: "vote", guildID: "g", id: entry.id.uuidString, boolValue: true)
        await rejected(vote, roles: ["r"])
        for _ in 1...2 { try await vault.participate(vote, user: "b", author: "Bob", roles: ["r"]) }
        let count = await vault.queue("g").first?.voters.count
        XCTAssertEqual(count, 1)
        vote.boolValue = false
        try await vault.participate(vote, user: "b", author: "Bob", roles: ["r"])
        let reloaded = ExpressionVaultStore(folderURL: folder)
        let approve = AdminWebExpressionsAction(action: "approve", guildID: "g", id: entry.id.uuidString, name: "Edited")
        let saved = try await reloaded.review(approve)
        XCTAssertEqual(saved?.name, "Edited")
        XCTAssertNil(saved?.currentDiscordID)
        let privateStatus = await reloaded.queue("g", user: "a").first?.status
        let publicStatus = await reloaded.queue("g", user: "b")
        XCTAssertEqual(privateStatus, "approved")
        XCTAssertTrue(publicStatus.isEmpty)
        let removed = await reloaded.pendingMedia("g", id: entry.id)
        XCTAssertNil(removed)
        do {
            _ = try await reloaded.review(approve)
            XCTFail("A reviewed item cannot be accepted twice")
        } catch {}
    }

    func testPackScheduleDuplicatesAndLinks() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = ExpressionVaultStore(folderURL: folder)
        let pack = try await vault.createCollection(name: "Seasonal", kind: .emoji)
        var request = AdminWebExpressionsAction(action: "import", guildID: "a", id: "new", kind: "emoji", name: "bell")
        request.mediaBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        let first = try await vault.importMedia(request)
        request.name = "bells"
        request.collectionIDs = [pack.id.uuidString]
        let second = try await vault.importMedia(request)
        try await vault.consolidate(keep: first.id, ids: [second.id])
        let saved = await vault.item(id: first.id)
        XCTAssertEqual(saved?.collectionIDs, [pack.id])
        let job = ExpressionVaultStore.Schedule(id: UUID(), guildID: "a", collectionID: pack.id,
                                               items: [first.id], date: Date().timeIntervalSince1970 + 86400)
        try await vault.schedule(job)
        try await vault.markSchedule(job.id, result: "Started", claim: true)
        do {
            try await vault.markSchedule(job.id, result: "Started", claim: true)
            XCTFail("Duplicate schedule claim")
        } catch {}
        await vault.updateCurrentDiscordID(vaultID: first.id, newDiscordID: "1", guild: "a")
        await vault.updateCurrentDiscordID(vaultID: first.id, newDiscordID: "2", guild: "b")
        let reloaded = ExpressionVaultStore(folderURL: folder)
        let original = await reloaded.item(kind: .emoji, discordID: "1")
        XCTAssertEqual(original?.id, first.id)
        await reloaded.updateCurrentDiscordID(vaultID: first.id, newDiscordID: nil, guild: "a")
        let other = await reloaded.item(kind: .emoji, discordID: "2")
        XCTAssertEqual(other?.id, first.id)
    }
}

private actor FixtureExpressionProvider: ExpressionProvider {
    let info = ExpressionProviderInfo(
        id: "fixture", name: "Fixture", kind: .sound, logo: "", docs: "", terms: "",
        keyURL: "https://example.test/key", notice: "", categories: [],
        capabilities: [.search, .browse, .importing, .connectionTest])
    var requests = 0
    func results(_ query: ExpressionQuery, key: String?, refresh: Bool) async throws -> ExpressionPage {
        guard key == "FixtureTokenOnly" else { throw DiscoveryFailure.denied }
        requests += 1
        let source = ExpressionSource(provider: "Fixture", itemID: "4", title: "Chime", author: "Artist",
                                      page: "https://example.test/4/", license: "CC0 1.0")
        return ExpressionPage(results: [ExpressionCandidate(source: source, media: nil)], more: false)
    }
}

extension ExpressionUsageStoreTests {
    func testProviderHostIsolationCacheAndRevocation() async throws {
        let prefix = UUID().uuidString
        let fixture = FixtureExpressionProvider()
        let hub = ExpressionProviderHub(providers: [fixture], prefix: prefix)
        let id = fixture.info.id
        defer { UserDefaults.standard.removeObject(forKey: prefix + id + ".enabled") }
        let before = await hub.available()
        XCTAssertTrue(before.isEmpty)
        do {
            try await hub.configure(id, enable: true, key: "bad\r\nkey")
            XCTFail("Invalid credential accepted")
        } catch DiscoveryFailure.denied {}
        try await hub.configure(id, enable: true, key: "FixtureTokenOnly")
        let descriptors = await hub.available()
        let first = try await hub.search(id, query: .init(), session: "A")
        let second = try await hub.search(id, query: .init(), session: "B")
        let count = await fixture.requests
        XCTAssertEqual(count, 1)
        let token = try XCTUnwrap(first.results.first?.id)
        XCTAssertNotEqual(token, second.results.first?.id)
        let encoded = try JSONEncoder().encode(descriptors) + JSONEncoder().encode(first)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("FixtureTokenOnly"))
        let source = try await hub.attribution(token, session: "A", kind: "sound")
        XCTAssertEqual(source.author, "Artist")
        for (session, kind) in [("B", "sound"), ("A", "emoji")] {
            do {
                _ = try await hub.attribution(token, session: session, kind: kind)
                XCTFail("Wrong principal or kind")
            } catch DiscoveryFailure.expired {}
        }
        try await hub.configure(id, enable: false, remove: true)
        XCTAssertNil(KeychainHelper.load(account: prefix + id))
        do {
            _ = try await hub.attribution(token, session: "A", kind: "sound")
            XCTFail("Stale result still accepted")
        } catch DiscoveryFailure.expired {}
    }

    func testProviderMediaAndLicenseValidation() throws {
        for raw in ["http://cdn3.emoji.gg/emojis/x.png", "https://cdn3.emoji.gg@127.0.0.1/emojis/x.png",
                    "https://cdn3.emoji.gg:8443/emojis/x.png", "https://cdn3.emoji.gg/emojis/../x.png",
                    "https://cdn3.emoji.gg/emojis/%2e%2e%2fx.png", "https://cdn3.emoji.gg/emojis/x.png?redirect=1",
                    "https://freesound.org/apiv2/search/", "https://[::1]/previews/2/2_1-hq.mp3"] {
            XCTAssertFalse(ExpressionTransport.allowedMedia(try XCTUnwrap(URL(string: raw))))
        }
        let base = "https://www.myinstants.com/media/sounds/"
        XCTAssertTrue(ExpressionTransport.allowedMedia(try XCTUnwrap(URL(string: base + "bell_1-2.mp3"))))
        for path in ["../bell.mp3", "%2Fbell.mp3", "bell.mp3?q=1", "bell.gif", "other/bell.mp3"] {
            XCTAssertFalse(ExpressionTransport.allowedMedia(try XCTUnwrap(URL(string: base + path))))
        }
        let emoji = EmojiGGProvider.Entry(id: 10, title: "bell", slug: "12_bell", image: "https://cdn3.emoji.gg/emojis/12_bell.png",
                                          license: "0", submitted_by: "user", category: 1, faves: 2)
        XCTAssertNotNil(emoji.candidate)
        XCTAssertThrowsError(try ExpressionTransport.validate(Data("<svg/>".utf8), kind: .emoji))
        XCTAssertThrowsError(try ExpressionTransport.validate(Data(repeating: 0, count: 740_001), kind: .emoji))
        XCTAssertThrowsError(try ExpressionTransport.validate(Data("<html/>".utf8), kind: .sound))
        // Silent MPEG-1 Layer III frames at 128 kbps, 44.1 kHz, ending in a short PCM buffer.
        let frame = Data([0xff, 0xfb, 0x90, 0x64]) + Data(repeating: 0, count: 413)
        let clip = Array(repeating: frame, count: 18).reduce(Data(), +)
        XCTAssertEqual(try ExpressionTransport.validate(clip, kind: .sound), "audio/mpeg")
    }

    func testSourcePersistsThroughDeduplicationAndBackup() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = ExpressionVaultStore(folderURL: folder)
        let source = ExpressionSource(provider: "Emoji.gg", itemID: "12", title: "Bell", author: "Artist",
                                      page: "https://emoji.gg/emoji/12_bell", license: "Check item licence (code 0)")
        var action = AdminWebExpressionsAction(action: "import", guildID: "g", id: "new", kind: "emoji", name: "bell")
        action.mediaBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        let bytes = try XCTUnwrap(Data(base64Encoded: action.mediaBase64!))
        XCTAssertEqual(try ExpressionTransport.validate(bytes, kind: .emoji), "image/png")
        let record = try await vault.importMedia(action, source: source)
        let repeated = try await vault.importMedia(action, source: source)
        XCTAssertEqual(record.id, repeated.id)
        let local = try await vault.importMedia(action)
        XCTAssertNotEqual(local.id, record.id)
        _ = try await vault.save(kind: .emoji, guildID: "g", originalID: record.originalID, name: "bell2", mimeType: "image/png", mediaData: bytes)
        let copy = await ExpressionVaultStore(folderURL: folder).item(id: record.id)
        XCTAssertEqual(copy?.source, source)
    }
}

private actor UnavailableExpressionProvider: ExpressionProvider {
    let info = (EmojiGGProvider() as any ExpressionProvider).info
    var requests = 0
    func results(_ query: ExpressionQuery, key: String?, refresh: Bool) async throws -> ExpressionPage {
        requests += 1
        throw DiscoveryFailure.throttle(60)
    }
}

extension ExpressionUsageStoreTests {
    func testSoundSearchIsKeylessAndEncodesQuery() throws {
        XCTAssertNil(MyInstantsProvider().info.keyURL)
        let url = try MyInstantsProvider.searchURL(.init(text: "wow & cheer+!", page: 3))
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.host, "www.myinstants.com")
        XCTAssertEqual(parts.path, "/en/search/")
        XCTAssertEqual(parts.queryItems, [.init(name: "name", value: "wow & cheer+!"), .init(name: "page", value: "3")])
        XCTAssertTrue(url.absoluteString.contains("%2B"))
        XCTAssertEqual(try MyInstantsProvider.searchURL(.init()).path, "/en/index/us")
    }

    func testProviderErrorsExpiryAndMeshSetupIsolation() async throws {
        let prefix = UUID().uuidString
        let limited = UnavailableExpressionProvider()
        let sound = FixtureExpressionProvider()
        let hub = ExpressionProviderHub(providers: [limited, sound], prefix: prefix, ticketLifetime: 0)
        let standby = ExpressionProviderHub(providers: [limited, sound], prefix: UUID().uuidString)
        let secret = "FixtureTokenOnly"
        defer {
            for id in [limited.info.id, sound.info.id] {
                UserDefaults.standard.removeObject(forKey: prefix + id + ".enabled")
                _ = KeychainHelper.delete(account: prefix + id)
            }
        }
        try await hub.configure(limited.info.id, enable: true)
        for _ in 0..<2 {
            do {
                try await hub.test(limited.info.id)
                XCTFail("Quota ignored")
            } catch DiscoveryFailure.throttle {}
        }
        let calls = await limited.requests
        XCTAssertEqual(calls, 1)
        try await hub.configure(sound.info.id, enable: true, key: "WrongCredential")
        do {
            try await hub.test(sound.info.id)
            XCTFail("Invalid key accepted")
        } catch DiscoveryFailure.denied {}
        let failed = await hub.statuses().last
        XCTAssertEqual(failed?.connected, false)
        try await hub.configure(sound.info.id, enable: true, key: secret)
        let result = try await hub.search(sound.info.id, query: .init(text: " CHEER "), session: "one")
        _ = try await hub.search(sound.info.id, query: .init(text: "cheer"), session: "two")
        let requests = await sound.requests
        XCTAssertEqual(requests, 1)
        let token = try XCTUnwrap(result.results.first?.id)
        do {
            _ = try await hub.attribution(token, session: "one", kind: "sound")
            XCTFail("Expired import accepted")
        } catch DiscoveryFailure.expired {}
        let local = await hub.available()
        let remote = await standby.meshSetup()
        XCTAssertEqual(remote, [])
        let now = Date()
        var report = FollowerStateSummary(
            nodeName: "Replica", baseURL: "", mode: "Standby", leaderTerm: 0,
            gatewayConnected: false, outputAllowed: false, lastEventAt: nil, recentLogTail: [],
            activeVoiceMembers: 0, collectedAt: now, discordGatewayLatencyMs: nil,
            configuredExpressionProviders: remote
        )
        XCTAssertEqual(report.missingExpressionProviders(local), ["Emoji.gg", "Fixture"])
        XCTAssertNil(report.missingExpressionProviders(local, now: now.addingTimeInterval(90)))
        for _ in 0..<50 {
            if let ids = await hub.meshSetup() { report.configuredExpressionProviders = ids; break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(report.missingExpressionProviders(local), [])
        let encoded = try JSONEncoder().encode(report)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(secret))
        XCTAssertFalse(SwiftBotLogRedactor.redact("Authorization: Token \(secret)").contains(secret))
        report.configuredExpressionProviders = nil
        let legacy = try JSONDecoder().decode(FollowerStateSummary.self, from: JSONEncoder().encode(report))
        XCTAssertNil(legacy.missingExpressionProviders(local))
        let noProviders = await standby.available()
        XCTAssertTrue(noProviders.isEmpty)
    }

    func testAnimatedConcurrentVaultImportsAndIntegrityChecks() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = ExpressionVaultStore(folderURL: folder)
        let gif = "R0lGODlhAQABAIAAAP8AAAAA/yH5BAAKAAAALAAAAAABAAEAAAICRAEAIfkEAAoAAAAsAAAAAAEAAQAAAgJMAQA7"
        let bytes = try XCTUnwrap(Data(base64Encoded: gif))
        XCTAssertEqual(try ExpressionTransport.validate(bytes, kind: .emoji), "image/gif")
        let action = AdminWebExpressionsAction(action: "import", guildID: "g", id: "a", kind: "emoji", name: "wave", mediaBase64: gif)
        let source = ExpressionSource(
            provider: "Emoji.gg", itemID: "1", title: "wave", author: "Artist",
            page: "https://emoji.gg/emoji/wave", license: "Check item licence (code 0)"
        )
        async let first = vault.importMedia(action, source: source)
        async let second = vault.importMedia(action, source: source)
        let (left, right) = try await (first, second)
        XCTAssertTrue(left.animated)
        XCTAssertEqual(left.id, right.id)
        let copy = ExpressionVaultStore(folderURL: folder)
        let saved = await copy.allItems()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.source, source)
        let file = folder.appendingPathComponent(left.fileName)
        try Data(repeating: 0, count: left.byteCount).write(to: file)
        let corrupt = await copy.mediaData(for: left.id)
        XCTAssertNil(corrupt)
        let repaired = try await copy.importMedia(action, source: source)
        XCTAssertNotEqual(left.id, repaired.id)
        let valid = await copy.mediaData(for: repaired.id)
        XCTAssertEqual(valid?.mimeType, "image/gif")
    }
}

extension ExpressionUsageStoreTests {
    @MainActor
    func testExpressionSecretsStayOutOfSettingsAndDiagnosticReports() async throws {
        let app = AppModel()
        let account = "expression.provider.fixture"
        let secret = "ExampleKeyForTestsOnly"
        let previous = KeychainHelper.load(account: account)
        defer {
            if let previous { _ = KeychainHelper.save(previous, account: account) }
            else { _ = KeychainHelper.delete(account: account) }
        }
        XCTAssertTrue(KeychainHelper.isRunningUnderXCTest)
        XCTAssertTrue(KeychainHelper.save(secret, account: account))
        XCTAssertTrue(KeychainHelper.contains(account: account))
        app.logs.append("Test header: Authorization: Token \(secret)")
        let report = await LogExporter.buildReport(from: app)
        XCTAssertFalse(report.contains(secret))
        XCTAssertTrue(report.contains("Token <redacted>"))
        let settings = try JSONEncoder().encode(app.settings)
        XCTAssertFalse(String(decoding: settings, as: UTF8.self).contains(secret))
        let discovery = await ExpressionProviderHub.shared.available()
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(discovery), as: UTF8.self).contains(secret))
    }
}

extension ExpressionUsageStoreTests {
    func testVerifiedBackupOriginsAndOggIntegrity() throws {
        let cdn = "https://cdn.discordapp.com/"
        let image = cdn + "emojis/123.gif?size=128&quality=lossless"
        XCTAssertEqual(ExpressionTransport.discordKind(image), .emoji)
        XCTAssertEqual(ExpressionTransport.discordKind(cdn + "soundboard-sounds/456"), .sound)
        XCTAssertFalse(ExpressionTransport.allowedMedia(try XCTUnwrap(URL(string: image))))
        for path in [cdn + "emojis/../123.gif?size=128&quality=lossless", image + "&redirect=test", cdn + "soundboard-sounds/12%2F34",
                     cdn + "soundboard-sounds/123#test", "https://cdn.discordapp.com.example.org/soundboard-sounds/123"] {
            XCTAssertNil(ExpressionTransport.discordKind(path))
        }

        let good = try ExpressionVaultStore.encodeSound(Data(repeating: 0, count: 96_000)).bytes
        XCTAssertEqual(try ExpressionVaultStore.originalSound(good).duration, 1)
        var damaged = good
        damaged[damaged.count - 1] ^= 1
        XCTAssertThrowsError(try ExpressionVaultStore.originalSound(damaged))
        XCTAssertThrowsError(try ExpressionVaultStore.originalSound(good + good))
        XCTAssertThrowsError(try ExpressionVaultStore.originalSound(good.dropLast()))
    }

    func testCatalogueSkipsBadRecordsAndFiltersAnimationBeforePaging() throws {
        func entry(_ id: Int, _ ext: String) -> [String: Any] {
            ["id": id, "title": "cheer_\(id)", "slug": "item_\(id)", "license": "0", "submitted_by": "fixture",
             "image": "https://cdn3.emoji.gg/emojis/item_\(id).\(ext)", "category": 1, "faves": 1]
        }
        let rows = (1...ExpressionQuery.size).map { entry($0, "png") } + [
            ["title": "incomplete"], entry(1, "png"), entry(42, "gif")
        ]
        let catalogue = try EmojiGGProvider.catalogue(JSONSerialization.data(withJSONObject: rows))
        XCTAssertEqual(catalogue.count, ExpressionQuery.size + 1)
        let animated = EmojiGGProvider.page(catalogue, query: .init(text: "cheer", animated: true))
        XCTAssertEqual(animated.results.map(\.source.itemID), ["42"])
        XCTAssertFalse(animated.more)
        XCTAssertFalse(EmojiGGProvider.page(catalogue, query: .init(animated: false)).more)
        XCTAssertTrue(EmojiGGProvider.page(catalogue, query: .init()).more)
        XCTAssertThrowsError(try EmojiGGProvider.catalogue(Data("[null,{}]".utf8)))
    }

    func testMyInstantsAACPreviewIsSeparateFromDiscordBackups() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1
            ])
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192))
            buffer.frameLength = buffer.frameCapacity
            buffer.floatChannelData?[0].update(repeating: 0, count: Int(buffer.frameLength))
            try file.write(from: buffer)
        }
        let data = try Data(contentsOf: url)
        XCTAssertEqual(try ExpressionTransport.validate(data, kind: .sound, isM4A: true), "audio/mp4")
        XCTAssertThrowsError(try ExpressionTransport.validate(data, kind: .sound))
    }

    func testMyInstantsCategoryBrowsing() throws {
        let url = try MyInstantsProvider.searchURL(.init(category: "Anime & Manga", page: 2))
        XCTAssertEqual(url.absoluteString, "https://www.myinstants.com/en/categories/anime%20%26%20manga/us/?page=2")
        XCTAssertThrowsError(try MyInstantsProvider.searchURL(.init(category: "../search")))
        XCTAssertThrowsError(try MyInstantsProvider.searchURL(.init(text: "oof", category: "Games")))
    }

    func testMyInstantsRejectsForeignAndMismatchedClips() throws {
        let row = """
        <button onclick="play('/media/sounds/roblox_1.mp3', 'loader-123', 'roblox-oof')"></button>
        <a href="/en/instant/roblox-oof/" class="instant-link link-secondary">Oof &amp; friends</a>
        """
        let root = "<div id=\"instants_container\">"
        let foreign = row.replacingOccurrences(of: "/media", with: "https://example.test/media")
        let mismatch = row.replacingOccurrences(of: "instant/roblox", with: "instant/other")
        XCTAssertThrowsError(try MyInstantsProvider.page(root + foreign + mismatch))
        let aac = row.replacingOccurrences(of: ".mp3", with: ".m4a")
        XCTAssertEqual(try MyInstantsProvider.page(root + aac).results.first?.media?.pathExtension, "m4a")
        let page = try MyInstantsProvider.page(root + foreign + row + row)
        XCTAssertEqual(page.results.map(\.source.title), ["Oof & friends"])
        XCTAssertEqual(page.results.first?.media?.absoluteString, "https://www.myinstants.com/media/sounds/roblox_1.mp3")
        XCTAssertFalse(page.more)
        XCTAssertTrue(try MyInstantsProvider.page(root + String(repeating: row, count: 36)).more)
    }

    func testLiveEmojiSearchValidatesOriginAndFiltersAnimation() throws {
        let card = """
        <div class="card asset-card eg-card"><a href="https://emoji.gg/emoji/123-cat"></a>
        <img data-src="https://cdn3.emoji.gg/emojis/123-cat.gif" alt="Cat Emoji">
        <span class="tw-text-xs eg-card-creator">Artist</span></div>
        """
        let foreign = card.replacingOccurrences(of: "cdn3.emoji.gg", with: "example.test")
        let result = EmojiGGProvider.searchPage(foreign + card + card + "<a class=\"next-page btn\">", animated: true)
        XCTAssertEqual(result.results.map(\.source.author), ["Artist"])
        XCTAssertTrue(result.more)
        XCTAssertTrue(EmojiGGProvider.searchPage(card, animated: false).results.isEmpty)
        XCTAssertTrue(EmojiGGProvider.searchPage(foreign, animated: nil).results.isEmpty)
        XCTAssertNil(EmojiGGProvider.searchURL(.init(text: "../cat")))
        XCTAssertEqual(EmojiGGProvider.searchURL(.init(text: "sad cat")), EmojiGGProvider.searchURL(.init(text: "sadcat")))
        XCTAssertNil(EmojiGGProvider.searchURL(.init(text: "cat", category: "Cute")))
        XCTAssertEqual(EmojiGGProvider.searchURL(.init(text: "cat", popular: true, page: 2))?.absoluteString,
                       "https://emoji.gg/emojis/cat&page=1&sort=downloads")
    }

    func testLiveDiscoveryWhenRequested() async throws {
        guard ProcessInfo.processInfo.environment["SWIFTBOT_CHECK_DISCOVERY"] == "1" else {
            throw XCTSkip("Opt in to public provider requests with TEST_RUNNER_SWIFTBOT_CHECK_DISCOVERY=1")
        }
        let sound = MyInstantsProvider()
        let popular = try await sound.results(.init(), key: nil, refresh: true)
        XCTAssertFalse(popular.results.isEmpty)
        let page = try await sound.results(.init(text: "oof"), key: nil, refresh: false)
        let clip = try XCTUnwrap(page.results.first { $0.source.title.lowercased().contains("oof") }?.media)
        let data = try await ExpressionTransport.load(clip, limit: 1_500_000)
        XCTAssertEqual(try ExpressionTransport.validate(data, kind: .sound), "audio/mpeg")
        let emoji = try await EmojiGGProvider().results(.init(text: "pepe"), key: nil, refresh: false)
        let image = try XCTUnwrap(emoji.results.first { Int($0.source.itemID) == nil }?.media)
        let bytes = try await ExpressionTransport.load(image, limit: 740_000)
        XCTAssertTrue(try ExpressionTransport.validate(bytes, kind: .emoji).hasPrefix("image/"))
        print("Discovery: \(page.results.count) oof results, \(emoji.results.count) pepe results")
    }
}

extension ExpressionUsageStoreTests {
    @MainActor
    func testSoundboardGatewayToLiveCounts() async throws {
        let app = AppModel()
        let guild = UUID().uuidString
        let sound = "1423796211589218361"
        app.connectedServers = [guild: "Test server"]
        app.botUserId = "100"
        app.status = .running
        app.activeVoice = [.init(id: "bot", userId: "100", username: "SwiftBot", guildId: guild,
                                 channelId: "123", channelName: "Lounge", joinedAt: Date())]
        let decoder = DiscordGatewayConnection.Dependencies().decodePayload
        func effect(_ id: String) throws -> GatewayPayload {
            try XCTUnwrap(decoder(#"{"op":0,"t":"VOICE_CHANNEL_EFFECT_SEND","s":7,"d":{"channel_id":"123","guild_id":"\#(guild)","user_id":"99887766","emoji":{"name":"wave"},"sound_id":\#(id),"sound_volume":0.8}}"#))
        }
        try await app.handlePayload(effect("\"\(sound)\""))
        try await app.handlePayload(effect(sound))
        try await app.handlePayload(effect("null"))
        try await app.handlePayload(effect("3"))
        try await app.makeGatewayEventDispatcher().dispatch(effect(sound), shouldProcessPrimaryGatewayActions: false)
        let result = await app.adminWebSoundUsage(guildID: guild, soundIDs: [sound, "3"])
        let usage = try XCTUnwrap(result)
        XCTAssertEqual(usage.channelName, "Lounge")
        XCTAssertEqual(usage.sounds[sound]?.uses30d, 2)
        XCTAssertEqual(usage.sounds[sound]?.totalUses, 2)
        XCTAssertNotNil(usage.sounds[sound]?.lastUsedAt)
        XCTAssertEqual(usage.sounds["3"]?.totalUses, 1)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(usage), as: UTF8.self).contains("99887766"))
        app.status = .stopped
        let offline = await app.adminWebSoundUsage(guildID: guild, soundIDs: [sound])
        XCTAssertNil(offline?.channelName)
        XCTAssertEqual(offline?.sounds[sound]?.uses30d, 2)
        let other = await app.adminWebSoundUsage(guildID: "other", soundIDs: [sound])
        XCTAssertNil(other)
    }

    func testRepeatedVaultRestoresPreserveSoundPlaysAcrossRestart() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("usage.json")
        let store = ExpressionUsageStore(fileURL: url)
        for id in ["first", "second", "third"] {
            await store.linkSoundID(guildID: "g", previousID: "original", newID: id)
            await store.recordSoundboardPlay(guildID: "g", soundID: id)
        }
        await store.recordSoundboardPlay(guildID: "other", soundID: "first")
        await store.recordSoundboardPlay(guildID: "g", soundID: "unrelated")
        await store.flush()
        var usage = await ExpressionUsageStore(fileURL: url).usage(forGuild: "g")
        XCTAssertEqual(usage.mergedSoundStats(forIDs: ["third", "original"]).plays(inLastDays: 30), 3)
        usage.soundAliases = ["first": "second", "second": "third", "third": "fourth", "fourth": "second"]
        XCTAssertEqual(usage.mergedSoundStats(forIDs: ["fourth"]).playCount, 3)
    }

    /// Files saved before months were kept still count towards that year.
    func testReactionsAreKeptByMonth() async throws {
        let december = Date(timeIntervalSince1970: 1_798_200_000) // 2026-12-25
        let january = december.addingTimeInterval(14 * 86_400)
        let old = ExpressionUsageStore.EmojiStats(reactionUses: 17, lastUsedAt: december)
        XCTAssertEqual(old.reactions(inMonths: ["2026-12"]), 17)
        XCTAssertEqual(old.reactions(inMonths: ["2027-01"]), 0)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = """
        {"version":1,"guilds":{"g1":{"sounds":{},"emojis":{"e":{"messageUses":0,"reactionUses":17,"dailyCounts":{},"lastUsedAt":\(december.timeIntervalSinceReferenceDate)}}}}}
        """
        try Data(saved.utf8).write(to: url)
        let store = ExpressionUsageStore(fileURL: url)
        await store.recordEmojiReaction(guildID: "g1", emojiID: "e", at: january)
        let stats = await store.usage(forGuild: "g1").emojis["e"]
        XCTAssertEqual(stats?.reactionsByMonth, ["2026-12": 17, "2027-01": 1])
        XCTAssertEqual(stats?.reactionUses, 18)
        await store.flush()
    }
}
