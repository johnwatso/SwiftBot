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
