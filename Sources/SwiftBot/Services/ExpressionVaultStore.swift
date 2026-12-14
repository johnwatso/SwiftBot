import AVFoundation
import CryptoKit
import Foundation

/// Local archive ("Vault") for backed-up Discord custom emojis and soundboard sounds.
/// Preserves original media bytes, content hashes (for duplicate detection & AI cache keys),
/// collections, favourites, rotation protection, and Discord ID lineage across restores/swaps.
actor ExpressionVaultStore {
    enum Kind: String, Codable, Sendable {
        case emoji
        case sound
    }

    struct Collection: Codable, Equatable, Identifiable, Sendable {
        let id: UUID
        var name: String
        /// Optional scoping (`emoji` or `sound`); nil means mixed.
        /// Structured so future soundboard presets can reference a collection ID directly.
        var kind: Kind?
        var createdAt: Date
    }

    struct Item: Codable, Equatable, Identifiable, Sendable {
        let id: UUID
        let kind: Kind
        let guildID: String
        let originalID: String
        var currentDiscordID: String?
        var name: String
        var previousNames: [String]
        var animated: Bool
        var volume: Double?
        var emojiID: String?
        var emojiName: String?
        let mimeType: String
        let fileName: String
        let byteCount: Int
        var contentHash: String
        var durationSeconds: Double?
        var waveformPeaks: [Double]?
        var isFavourite: Bool
        var isProtected: Bool
        var collectionIDs: [UUID]
        var archivedAt: Date

        init(
            id: UUID,
            kind: Kind,
            guildID: String,
            originalID: String,
            currentDiscordID: String? = nil,
            name: String,
            previousNames: [String] = [],
            animated: Bool = false,
            volume: Double? = nil,
            emojiID: String? = nil,
            emojiName: String? = nil,
            mimeType: String,
            fileName: String,
            byteCount: Int,
            contentHash: String = "",
            durationSeconds: Double? = nil,
            waveformPeaks: [Double]? = nil,
            isFavourite: Bool = false,
            isProtected: Bool = false,
            collectionIDs: [UUID] = [],
            archivedAt: Date
        ) {
            self.id = id
            self.kind = kind
            self.guildID = guildID
            self.originalID = originalID
            self.currentDiscordID = currentDiscordID
            self.name = name
            self.previousNames = previousNames
            self.animated = animated
            self.volume = volume
            self.emojiID = emojiID
            self.emojiName = emojiName
            self.mimeType = mimeType
            self.fileName = fileName
            self.byteCount = byteCount
            self.contentHash = contentHash
            self.durationSeconds = durationSeconds
            self.waveformPeaks = waveformPeaks
            self.isFavourite = isFavourite
            self.isProtected = isProtected
            self.collectionIDs = collectionIDs
            self.archivedAt = archivedAt
        }

        enum CodingKeys: String, CodingKey {
            case id, kind, guildID, originalID, currentDiscordID, name, previousNames
            case animated, volume, emojiID, emojiName, mimeType, fileName, byteCount
            case contentHash, durationSeconds, waveformPeaks
            case isFavourite, isProtected, collectionIDs, archivedAt
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            kind = try c.decode(Kind.self, forKey: .kind)
            guildID = try c.decode(String.self, forKey: .guildID)
            originalID = try c.decode(String.self, forKey: .originalID)
            currentDiscordID = try c.decodeIfPresent(String.self, forKey: .currentDiscordID)
            name = try c.decode(String.self, forKey: .name)
            previousNames = try c.decodeIfPresent([String].self, forKey: .previousNames) ?? []
            animated = try c.decodeIfPresent(Bool.self, forKey: .animated) ?? false
            volume = try c.decodeIfPresent(Double.self, forKey: .volume)
            emojiID = try c.decodeIfPresent(String.self, forKey: .emojiID)
            emojiName = try c.decodeIfPresent(String.self, forKey: .emojiName)
            mimeType = try c.decode(String.self, forKey: .mimeType)
            fileName = try c.decode(String.self, forKey: .fileName)
            byteCount = try c.decode(Int.self, forKey: .byteCount)
            contentHash = try c.decodeIfPresent(String.self, forKey: .contentHash) ?? ""
            durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
            waveformPeaks = try c.decodeIfPresent([Double].self, forKey: .waveformPeaks)
            isFavourite = try c.decodeIfPresent(Bool.self, forKey: .isFavourite) ?? false
            isProtected = try c.decodeIfPresent(Bool.self, forKey: .isProtected) ?? false
            collectionIDs = try c.decodeIfPresent([UUID].self, forKey: .collectionIDs) ?? []
            archivedAt = try c.decode(Date.self, forKey: .archivedAt)
        }
    }

    /// Lightweight preferences for live Discord expressions that may not yet be in the Vault,
    /// keyed by `"\(kind.rawValue):\(discordID)"`.
    struct LiveFlags: Codable, Equatable, Sendable {
        var isFavourite: Bool = false
        var isProtected: Bool = false
        var collectionIDs: [UUID] = []
    }

    private struct IndexDocument: Codable {
        var version: Int = 2
        var items: [Item] = []
        var collections: [Collection]?
        var dismissedKeys: Set<String>?
        var dismissedRenameKeys: Set<String>?
        var liveFlags: [String: LiveFlags]?
        var lastSyncedByGuild: [String: Date]?
    }

    private let folderURL: URL
    private let indexURL: URL
    private var document: IndexDocument

    init(folderURL: URL? = nil) {
        let resolvedFolder = folderURL ?? SwiftBotStorage.folderURL().appendingPathComponent("expression-vault", isDirectory: true)
        self.folderURL = resolvedFolder
        self.indexURL = resolvedFolder.appendingPathComponent("index.json")
        if let data = try? Data(contentsOf: self.indexURL),
           let decoded = try? JSONDecoder().decode(IndexDocument.self, from: data) {
            self.document = decoded
        } else {
            self.document = IndexDocument()
        }
    }

    func allItems() -> [Item] {
        document.items.sorted { $0.archivedAt > $1.archivedAt }
    }

    func allCollections() -> [Collection] {
        (document.collections ?? []).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func item(id: UUID) -> Item? {
        document.items.first { $0.id == id }
    }

    func item(kind: Kind, discordID: String) -> Item? {
        document.items.first {
            $0.kind == kind && ($0.currentDiscordID == discordID || $0.originalID == discordID)
        }
    }

    func hasBackup(kind: Kind, originalID: String) -> Bool {
        item(kind: kind, discordID: originalID) != nil
    }

    func isDismissed(kind: Kind, originalID: String) -> Bool {
        (document.dismissedKeys ?? []).contains("\(kind.rawValue):\(originalID)")
    }

    func isRenameDismissed(key: String) -> Bool {
        (document.dismissedRenameKeys ?? []).contains(key)
    }

    func dismissRename(key: String) {
        var set = document.dismissedRenameKeys ?? []
        set.insert(key)
        document.dismissedRenameKeys = set
        try? persistIndex()
    }

    func lastSynced(forGuild guildID: String) -> Date? {
        document.lastSyncedByGuild?[guildID]
    }

    func markSynced(guildID: String, at date: Date = Date()) {
        var map = document.lastSyncedByGuild ?? [:]
        map[guildID] = date
        document.lastSyncedByGuild = map
        try? persistIndex()
    }

    func flags(kind: Kind, discordID: String) -> LiveFlags {
        if let vaulted = item(kind: kind, discordID: discordID) {
            return LiveFlags(isFavourite: vaulted.isFavourite, isProtected: vaulted.isProtected, collectionIDs: vaulted.collectionIDs)
        }
        return document.liveFlags?["\(kind.rawValue):\(discordID)"] ?? LiveFlags()
    }

    func mediaData(for id: UUID) -> (data: Data, mimeType: String)? {
        guard let record = item(id: id) else { return nil }
        let path = folderURL.appendingPathComponent(record.fileName)
        guard let data = try? Data(contentsOf: path) else { return nil }
        return (data, record.mimeType)
    }

    func duplicateHashGroups() -> [[Item]] {
        let grouped = Dictionary(grouping: document.items.filter { !$0.contentHash.isEmpty }, by: \.contentHash)
        return grouped.values.filter { $0.count > 1 }
    }

    @discardableResult
    func save(
        kind: Kind,
        guildID: String,
        originalID: String,
        currentDiscordID: String? = nil,
        name: String,
        animated: Bool = false,
        volume: Double? = nil,
        emojiID: String? = nil,
        emojiName: String? = nil,
        mimeType: String,
        mediaData: Data,
        at date: Date = Date()
    ) throws -> Item {
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let existingIndex = document.items.firstIndex {
            $0.kind == kind && ($0.originalID == originalID || $0.currentDiscordID == originalID)
        }
        let existing = existingIndex.map { document.items[$0] }
        let id = existing?.id ?? UUID()
        let ext = Self.fileExtension(for: mimeType, kind: kind, animated: animated)
        let fileName = "\(id.uuidString).\(ext)"
        let fileURL = folderURL.appendingPathComponent(fileName)

        if let existing, existing.fileName != fileName {
            try? FileManager.default.removeItem(at: folderURL.appendingPathComponent(existing.fileName))
        }

        try mediaData.write(to: fileURL, options: .atomic)

        let hash = Self.sha256Hex(mediaData)
        var previousNames = existing?.previousNames ?? []
        if let oldName = existing?.name, oldName != name, !previousNames.contains(oldName) {
            previousNames.append(oldName)
        }

        let liveKey = "\(kind.rawValue):\(originalID)"
        let liveFlag = document.liveFlags?[liveKey]

        var duration = existing?.durationSeconds
        var peaks = existing?.waveformPeaks
        if kind == .sound && (duration == nil || peaks == nil || existing?.contentHash != hash) {
            let audioMeta = Self.extractAudioMetadata(from: fileURL)
            duration = audioMeta.duration
            peaks = audioMeta.peaks
        }

        let record = Item(
            id: id,
            kind: kind,
            guildID: guildID,
            originalID: existing?.originalID ?? originalID,
            currentDiscordID: currentDiscordID ?? existing?.currentDiscordID ?? originalID,
            name: name,
            previousNames: previousNames,
            animated: animated,
            volume: volume ?? existing?.volume,
            emojiID: emojiID ?? existing?.emojiID,
            emojiName: emojiName ?? existing?.emojiName,
            mimeType: mimeType,
            fileName: fileName,
            byteCount: mediaData.count,
            contentHash: hash,
            durationSeconds: duration,
            waveformPeaks: peaks,
            isFavourite: existing?.isFavourite ?? liveFlag?.isFavourite ?? false,
            isProtected: existing?.isProtected ?? liveFlag?.isProtected ?? false,
            collectionIDs: existing?.collectionIDs ?? liveFlag?.collectionIDs ?? [],
            archivedAt: date
        )

        if let existingIndex {
            document.items[existingIndex] = record
        } else {
            document.items.append(record)
        }
        document.dismissedKeys?.remove(liveKey)
        try persistIndex()
        return record
    }

    func updateCurrentDiscordID(vaultID: UUID, newDiscordID: String?, newName: String? = nil) {
        guard let idx = document.items.firstIndex(where: { $0.id == vaultID }) else { return }
        if let newName, !newName.isEmpty, document.items[idx].name != newName {
            let oldName = document.items[idx].name
            if !document.items[idx].previousNames.contains(oldName) {
                document.items[idx].previousNames.append(oldName)
            }
            document.items[idx].name = newName
        }
        document.items[idx].currentDiscordID = newDiscordID
        try? persistIndex()
    }

    func renameVaultItem(id: UUID, newName: String) {
        guard let idx = document.items.firstIndex(where: { $0.id == id }) else { return }
        let oldName = document.items[idx].name
        if oldName != newName, !document.items[idx].previousNames.contains(oldName) {
            document.items[idx].previousNames.append(oldName)
        }
        document.items[idx].name = newName
        try? persistIndex()
    }

    func setFavourite(kind: Kind, targetID: String, value: Bool) {
        if let uuid = UUID(uuidString: targetID), let idx = document.items.firstIndex(where: { $0.id == uuid }) {
            document.items[idx].isFavourite = value
            try? persistIndex()
            return
        }
        if let idx = document.items.firstIndex(where: { $0.kind == kind && ($0.currentDiscordID == targetID || $0.originalID == targetID) }) {
            document.items[idx].isFavourite = value
        }
        let key = "\(kind.rawValue):\(targetID)"
        var map = document.liveFlags ?? [:]
        var flag = map[key] ?? LiveFlags()
        flag.isFavourite = value
        map[key] = flag
        document.liveFlags = map
        try? persistIndex()
    }

    func setProtected(kind: Kind, targetID: String, value: Bool) {
        if let uuid = UUID(uuidString: targetID), let idx = document.items.firstIndex(where: { $0.id == uuid }) {
            document.items[idx].isProtected = value
            try? persistIndex()
            return
        }
        if let idx = document.items.firstIndex(where: { $0.kind == kind && ($0.currentDiscordID == targetID || $0.originalID == targetID) }) {
            document.items[idx].isProtected = value
        }
        let key = "\(kind.rawValue):\(targetID)"
        var map = document.liveFlags ?? [:]
        var flag = map[key] ?? LiveFlags()
        flag.isProtected = value
        map[key] = flag
        document.liveFlags = map
        try? persistIndex()
    }

    // Bulk additions can address either a live Discord ID or a backup UUID.
    // Resolve and merge inside the actor so concurrent edits cannot lose memberships.
    func addToCollections(kind: Kind, targetID: String, collectionIDs: [UUID]) {
        let existing: [UUID]
        if let uuid = UUID(uuidString: targetID) {
            guard let backup = item(id: uuid), backup.kind == kind else { return }
            existing = backup.collectionIDs
        } else {
            existing = flags(kind: kind, discordID: targetID).collectionIDs
        }
        setCollections(kind: kind, targetID: targetID, collectionIDs: Array(Set(existing + collectionIDs)))
    }

    // Validate the complete review before removing any backup. The Vault is
    // shared across guilds, so the selected server is not an ownership filter.
    func deleteSelection(kind: Kind, itemIDs: [String]) -> Bool {
        let ids = Set(itemIDs.compactMap(UUID.init(uuidString:)))
        guard !ids.isEmpty, ids.count == itemIDs.count,
              ids.allSatisfy({ item(id: $0)?.kind == kind }) else { return false }
        for id in ids { _ = delete(id: id) }
        return true
    }

    func setCollections(kind: Kind, targetID: String, collectionIDs: [UUID]) {
        let validIDs = Set((document.collections ?? []).map(\.id))
        let filtered = collectionIDs.filter { validIDs.contains($0) }
        if let uuid = UUID(uuidString: targetID), let idx = document.items.firstIndex(where: { $0.id == uuid }) {
            document.items[idx].collectionIDs = filtered
            try? persistIndex()
            return
        }
        if let idx = document.items.firstIndex(where: { $0.kind == kind && ($0.currentDiscordID == targetID || $0.originalID == targetID) }) {
            document.items[idx].collectionIDs = filtered
        }
        let key = "\(kind.rawValue):\(targetID)"
        var map = document.liveFlags ?? [:]
        var flag = map[key] ?? LiveFlags()
        flag.collectionIDs = filtered
        map[key] = flag
        document.liveFlags = map
        try? persistIndex()
    }

    @discardableResult
    func createCollection(name: String, kind: Kind? = nil) throws -> Collection {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = document.collections ?? []
        if let existing = list.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame && $0.kind == kind }) {
            return existing
        }
        let created = Collection(id: UUID(), name: trimmed, kind: kind, createdAt: Date())
        list.append(created)
        document.collections = list
        try persistIndex()
        return created
    }

    @discardableResult
    func deleteCollection(id: UUID) -> Bool {
        var list = document.collections ?? []
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return false }
        list.remove(at: idx)
        document.collections = list
        for i in document.items.indices {
            document.items[i].collectionIDs.removeAll { $0 == id }
        }
        if var flags = document.liveFlags {
            for key in flags.keys {
                flags[key]?.collectionIDs.removeAll { $0 == id }
            }
            document.liveFlags = flags
        }
        try? persistIndex()
        return true
    }

    @discardableResult
    func delete(id: UUID, recordDismissal: Bool = true) -> Bool {
        guard let idx = document.items.firstIndex(where: { $0.id == id }) else { return false }
        let removed = document.items.remove(at: idx)
        if recordDismissal {
            var dismissed = document.dismissedKeys ?? []
            dismissed.insert("\(removed.kind.rawValue):\(removed.originalID)")
            if let current = removed.currentDiscordID {
                dismissed.insert("\(removed.kind.rawValue):\(current)")
            }
            document.dismissedKeys = dismissed
        }
        try? FileManager.default.removeItem(at: folderURL.appendingPathComponent(removed.fileName))
        try? persistIndex()
        return true
    }

    private func persistIndex() throws {
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(document)
        try data.write(to: indexURL, options: .atomic)
    }

    nonisolated static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Computes audio duration and 20 normalized waveform bars for soundboard previews.
    /// Fails gracefully (returns nil) on unsupported codecs so playback/management never break.
    nonisolated static func extractAudioMetadata(from fileURL: URL, barCount: Int = 20) -> (duration: Double?, peaks: [Double]?) {
        guard let audioFile = try? AVAudioFile(forReading: fileURL) else { return (nil, nil) }
        let sampleRate = audioFile.fileFormat.sampleRate
        let totalFrames = Int(audioFile.length)
        guard sampleRate > 0, totalFrames > 0 else { return (nil, nil) }
        let duration = Double(totalFrames) / sampleRate

        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)
        guard let format else { return (duration, nil) }
        let maxReadFrames = min(totalFrames, Int(sampleRate * 15))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(maxReadFrames)) else {
            return (duration, nil)
        }
        do {
            try audioFile.read(into: buffer, frameCount: AVAudioFrameCount(maxReadFrames))
        } catch {
            return (duration, nil)
        }
        guard let channelData = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
            return (duration, nil)
        }
        let frameCount = Int(buffer.frameLength)
        let bucketSize = max(1, frameCount / max(1, barCount))
        var rawPeaks: [Double] = []
        rawPeaks.reserveCapacity(barCount)
        for bar in 0..<barCount {
            let start = bar * bucketSize
            if start >= frameCount { rawPeaks.append(0.1); continue }
            let end = min(frameCount, start + bucketSize)
            var peak: Float = 0
            for i in start..<end {
                let v = abs(channelData[i])
                if v > peak { peak = v }
            }
            rawPeaks.append(Double(peak))
        }
        let maxPeak = max(rawPeaks.max() ?? 1, 0.001)
        let normalized = rawPeaks.map { max(0.08, min(1.0, ($0 / maxPeak))) }
        return (duration, normalized)
    }

    private static func fileExtension(for mimeType: String, kind: Kind, animated: Bool) -> String {
        let lower = mimeType.lowercased()
        if lower.contains("gif") { return "gif" }
        if lower.contains("png") { return "png" }
        if lower.contains("jpeg") || lower.contains("jpg") { return "jpg" }
        if lower.contains("webp") { return "webp" }
        if lower.contains("ogg") || lower.contains("opus") { return "ogg" }
        if lower.contains("mpeg") || lower.contains("mp3") { return "mp3" }
        if lower.contains("wav") { return "wav" }
        if kind == .sound { return "ogg" }
        return animated ? "gif" : "png"
    }
}
