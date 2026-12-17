import AVFoundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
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
        var source: ExpressionSource?
        let id: UUID
        let kind: Kind
        let guildID: String
        let originalID: String
        var links: [String: String]?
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
            case source, links, id, kind, guildID, originalID, currentDiscordID, name, previousNames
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
            source = try c.decodeIfPresent(ExpressionSource.self, forKey: .source)
            links = try c.decodeIfPresent([String: String].self, forKey: .links)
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
        var version: Int = 3
        var policies: [String: Policy]?
        var entries: [Entry]?
        var schedules: [Schedule]?
        var revisions: [String: UUID]?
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
            $0.kind == kind && ($0.links?.values.contains(discordID) == true || $0.currentDiscordID == discordID || $0.originalID == discordID)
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
        guard path.lastPathComponent == record.fileName,
              let info = try? path.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size > 0, size == record.byteCount,
              size <= (record.kind == .emoji ? 256 : 512) * 1024,
              let data = try? Data(contentsOf: path), data.count == size,
              record.contentHash.isEmpty || record.contentHash == Self.sha256Hex(data) else { return nil }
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
        prepared: Prepared? = nil,
        source: ExpressionSource? = nil,
        at date: Date = Date()
    ) throws -> Item {
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let existingIndex = document.items.firstIndex {
            $0.kind == kind && ($0.links?.values.contains(originalID) == true || $0.originalID == originalID || $0.currentDiscordID == originalID)
        }
        let existing = existingIndex.map { document.items[$0] }
        let id = existing?.id ?? UUID()
        let ext = Self.fileExtension(for: mimeType, kind: kind, animated: animated)
        let hash = Self.sha256Hex(mediaData)
        let fileName = "\(id.uuidString)-\(hash).\(ext)"
        let fileURL = folderURL.appendingPathComponent(fileName)

        try mediaData.write(to: fileURL, options: .atomic)

        var previousNames = existing?.previousNames ?? []
        if let oldName = existing?.name, oldName != name, !previousNames.contains(oldName) {
            previousNames.append(oldName)
        }

        let liveKey = "\(kind.rawValue):\(originalID)"
        let liveFlag = document.liveFlags?[liveKey]

        var duration = prepared?.duration ?? existing?.durationSeconds
        var peaks = prepared?.peaks ?? existing?.waveformPeaks
        if kind == .sound && prepared == nil && (duration == nil || peaks == nil || existing?.contentHash != hash) {
            let audioMeta = Self.extractAudioMetadata(from: fileURL)
            duration = audioMeta.duration
            peaks = audioMeta.peaks
        }

        var record = Item(
            id: id,
            kind: kind,
            guildID: guildID,
            originalID: existing?.originalID ?? originalID,
            currentDiscordID: currentDiscordID ?? existing?.currentDiscordID ?? (originalID.hasPrefix("import-") ? nil : originalID),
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
        record.source = source ?? existing?.source

        record.links = existing?.links
        try update { doc in
            if let existingIndex {
                doc.items[existingIndex] = record
            } else {
                doc.items.append(record)
            }
            doc.dismissedKeys?.remove(liveKey)
        }
        if let existing, existing.fileName != fileName {
            try? FileManager.default.removeItem(at: folderURL.appendingPathComponent(existing.fileName))
        }
        return record
    }

    func updateCurrentDiscordID(vaultID: UUID, newDiscordID: String?, newName: String? = nil, guild: String? = nil) {
        guard let idx = document.items.firstIndex(where: { $0.id == vaultID }) else { return }
        if let newName, !newName.isEmpty, document.items[idx].name != newName {
            let oldName = document.items[idx].name
            if !document.items[idx].previousNames.contains(oldName) {
                document.items[idx].previousNames.append(oldName)
            }
            document.items[idx].name = newName
        }
        if let guild {
            let item = document.items[idx]
            var links = item.links ?? [:]
            if item.links == nil, let old = item.currentDiscordID, !old.hasPrefix("import-") { links[item.guildID] = old }
            links[guild] = newDiscordID
            document.items[idx].links = links
            document.items[idx].currentDiscordID = newDiscordID ?? links.values.first
        } else { document.items[idx].currentDiscordID = newDiscordID }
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
        if let idx = document.items.firstIndex(where: { $0.kind == kind && ($0.links?.values.contains(targetID) == true || $0.currentDiscordID == targetID || $0.originalID == targetID) }) {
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
        if let idx = document.items.firstIndex(where: { $0.kind == kind && ($0.links?.values.contains(targetID) == true || $0.currentDiscordID == targetID || $0.originalID == targetID) }) {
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
        if let idx = document.items.firstIndex(where: { $0.kind == kind && ($0.links?.values.contains(targetID) == true || $0.currentDiscordID == targetID || $0.originalID == targetID) }) {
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
        document.schedules?.removeAll { $0.collectionID == id }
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
        document.revisions?[id.uuidString] = nil
        if recordDismissal {
            var dismissed = document.dismissedKeys ?? []
            dismissed.insert("\(removed.kind.rawValue):\(removed.originalID)")
            for link in (removed.links ?? [:]).values {
                dismissed.insert("\(removed.kind.rawValue):\(link)")
            }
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
        guard (8_000...192_000).contains(sampleRate), (1...2).contains(audioFile.processingFormat.channelCount),
              totalFrames > 0 else { return (nil, nil) }
        let duration = Double(totalFrames) / sampleRate

        // AVAudioFile requires a buffer matching its processing format, including stereo clips.
        let format = audioFile.processingFormat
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

extension ExpressionVaultStore {
    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    struct Prepared {
        let bytes: Data
        let mime: String
        var animated = false
        var duration: Double?
        var peaks: [Double]?
    }

    // RFC 3533 §6.1 uses the whole page with a zeroed checksum field.
    private static func oggChecksum(_ page: Data) -> UInt32 {
        var crc: UInt32 = 0
        for (index, byte) in page.enumerated() {
            if !(22..<26).contains(index) { crc ^= UInt32(byte) << 24 }
            for _ in 0..<8 { crc = (crc << 1) ^ ((crc >> 31) == 1 ? 0x04c11db7 : 0) }
        }
        return crc
    }

    static let soundTooLong = "This sound exceeds Discord’s 5.2-second limit. Trim it to 5.2 seconds or less and try again."

    // Compatibility for clients using the original admin MP3/Ogg import endpoint.
    // Ogg Opus and Vorbis keep duration in the granule position of the last page.
    static func originalSound(_ bytes: Data, forDiscord: Bool = false) throws -> Prepared {
        let invalid = Problem("Choose an MP3 or Ogg file up to 512 KB and 5.2 seconds.")
        guard bytes.count <= 512 * 1024, bytes.count > 4 else { throw invalid }
        if bytes.starts(with: "OggS".utf8) {
            var offset = 0
            var rate = 0
            var skip = 0
            var last: UInt64 = 0
            var sequence: UInt32 = 0
            var ended = false
            var limitPage: Range<Int>?
            while offset + 27 <= bytes.count {
                let flags = bytes[offset + 5]
                guard !ended, bytes[offset...].starts(with: "OggS".utf8), bytes[offset + 4] == 0, flags <= 7,
                      (flags & 2 != 0) == (offset == 0),
                      bytes[(offset + 14)..<(offset + 18)] == bytes[14..<18],
                      bytes[(offset + 18)..<(offset + 22)].reversed().reduce(UInt32(0), { $0 << 8 | UInt32($1) }) == sequence
                else { throw invalid }
                sequence += 1
                ended = flags & 4 != 0
                let start = offset + 27 + Int(bytes[offset + 26])
                guard start <= bytes.count else { throw invalid }
                let end = bytes[(offset + 27)..<start].reduce(start) { $0 + Int($1) }
                guard end <= bytes.count else { throw invalid }
                let checksum = bytes[(offset + 22)..<(offset + 26)].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
                guard checksum == oggChecksum(bytes[offset..<end]) else { throw invalid }
                if offset == 0 {
                    guard end - start >= 16 else { throw invalid }
                    if bytes[start..<end].starts(with: "OpusHead".utf8) {
                        guard end - start >= 19, (1...2).contains(bytes[start + 9]) else { throw invalid }
                        rate = 48000
                        skip = Int(bytes[start + 10]) + Int(bytes[start + 11]) * 256
                    } else if bytes[start..<end].starts(with: [1] + Array("vorbis".utf8)) {
                        guard end - start >= 30, (1...2).contains(bytes[start + 11]) else { throw invalid }
                        rate = bytes[(start + 12)..<(start + 16)].reversed().reduce(0) { $0 * 256 + Int($1) }
                    }
                }
                let position = bytes[(offset + 6)..<(offset + 14)].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                if position != .max {
                    guard position >= last else { throw invalid }
                    last = position
                    if position == 249_600 && flags == 0 { limitPage = offset..<end }
                } else if ended { throw invalid }
                offset = end
            }
            guard offset == bytes.count, ended, sequence >= 2, (8000...192_000).contains(rate), last > skip else { throw invalid }
            let duration = (Double(last) - Double(skip)) / Double(rate)
            guard duration <= 5.2 else { throw Problem(soundTooLong) }
            // SwiftBot writes one 20 ms Opus packet per page. At the ceiling the
            // lookahead pushes the container past 5.2 s even though playback fits.
            // End the upload on the last complete in-budget page, leaving the Vault intact.
            if forDiscord, last > 249_600, skip == 312, bytes[14..<18].elementsEqual("SBOT".utf8),
               let page = limitPage {
                var upload = Data(bytes.prefix(page.upperBound))
                upload[page.lowerBound + 5] |= 4
                let checksum = oggChecksum(upload[page])
                withUnsafeBytes(of: checksum.littleEndian) {
                    upload.replaceSubrange((page.lowerBound + 22)..<(page.lowerBound + 26), with: $0)
                }
                return Prepared(bytes: upload, mime: "audio/ogg", duration: Double(249_600 - skip) / 48000)
            }
            return Prepared(bytes: bytes, mime: "audio/ogg", duration: duration)
        }
        guard (try? ExpressionTransport.validate(bytes, kind: .sound)) != nil else { throw invalid }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
        defer { try? FileManager.default.removeItem(at: url) }
        try bytes.write(to: url, options: .atomic)
        let metadata = extractAudioMetadata(from: url)
        guard let duration = metadata.duration else { throw invalid }
        guard duration <= 5.2 else { throw Problem(soundTooLong) }
        return Prepared(bytes: bytes, mime: "audio/mpeg", duration: duration, peaks: metadata.peaks)
    }

    func importOriginalSound(_ request: AdminWebExpressionsAction) throws {
        guard let bytes = request.audioBase64.flatMap({ Data(base64Encoded: $0) }) else { throw Problem("Invalid audio data.") }
        var sound = request
        sound.kind = "sound"
        _ = try importMedia(sound, prepared: Self.originalSound(bytes))
    }

    // Accept only bounded, decoded media from the browser. Never serve a client-supplied
    // MIME type or store a member's source video, image metadata or original filename.
    static func prepare(_ request: AdminWebExpressionsAction, kind: Kind) throws -> Prepared {
        guard let encoded = request.mediaBase64, let bytes = Data(base64Encoded: encoded),
              !bytes.isEmpty, bytes.count <= 740_000 else { throw Problem("Choose a smaller file.") }
        if kind == .sound { return try encodeSound(bytes) }
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.gif.identifier, UTType.png.identifier].contains(type),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, (1...4096).contains(width),
              let height = props[kCGImagePropertyPixelHeight] as? Int, (1...4096).contains(height) else {
            throw Problem("Choose a valid image up to 4096 pixels per side.")
        }
        let frames = CGImageSourceGetCount(source)
        guard (try? ExpressionTransport.checkImage(source, side: 4096)) != nil, width * height * frames <= 50_000_000 else {
            throw Problem("Shorten the animation or reduce its dimensions.")
        }
        let animated = frames > 1
        let zoom = min(5, max(1, request.zoom ?? 1))
        let side = Double(min(width, height)) / zoom
        let left = (Double(width) - side) * min(1, max(0, request.cropX ?? 0.5))
        let top = (Double(height) - side) * min(1, max(0, request.cropY ?? 0.5))
        for size in [128, 96, 72, 48, 32] {
            let output = NSMutableData()
            let format = animated ? UTType.gif : UTType.png
            guard let writer = CGImageDestinationCreateWithData(output, format.identifier as CFString, frames, nil) else { break }
            if animated {
                CGImageDestinationSetProperties(writer, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            }
            for i in 0..<frames {
                guard let image = CGImageSourceCreateImageAtIndex(source, i, nil),
                      let crop = image.cropping(to: CGRect(x: left, y: top, width: side, height: side)),
                      let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { throw Problem("Could not read this image.") }
                ctx.interpolationQuality = .high
                ctx.draw(crop, in: CGRect(x: 0, y: 0, width: size, height: size))
                if request.removeBackground == true, let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) {
                    let key = [pixels[0], pixels[1], pixels[2]]
                    for offset in stride(from: 0, to: size * size * 4, by: 4) {
                        if (0..<3).allSatisfy({ abs(Int(pixels[offset + $0]) - Int(key[$0])) < 32 }) {
                            for channel in 0..<4 { pixels[offset + channel] = 0 }
                        }
                    }
                }
                guard let result = ctx.makeImage() else { throw Problem("Could not resize this image.") }
                let metadata = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
                let gif = metadata?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                let delay = gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
                let options = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: max(0.02, delay)]]
                CGImageDestinationAddImage(writer, result, animated ? options as CFDictionary : nil)
            }
            if CGImageDestinationFinalize(writer), output.length <= 256 * 1024 {
                return Prepared(bytes: output as Data, mime: animated ? "image/gif" : "image/png", animated: animated)
            }
        }
        throw Problem("Could not fit this animation into 256 KB. Try fewer frames.")
    }

    // Mono, little-endian 48 kHz Int16. Duplicate into the existing stereo encoder.
    // Ogg uses an unreflected CRC and a granule position in 48 kHz samples.
    static func encodeSound(_ pcm: Data) throws -> Prepared {
        let count = pcm.count / 2
        guard count <= 249_600 else { throw Problem(soundTooLong) }
        guard pcm.count.isMultiple(of: 2), count > 0 else {
            throw Problem("Select up to 5.2 seconds of audio.")
        }
        let encoder = try OpusFrameEncoder(profile: .lowLatency)
        guard let frame = AVAudioPCMBuffer(pcmFormat: encoder.format, frameCapacity: 960),
              let floats = frame.floatChannelData?[0] else { throw Problem("Audio encoder unavailable.") }
        frame.frameLength = 960
        var file = Data()
        var sequence: UInt32 = 0
        func page(_ packet: Data, flags: UInt8, position: UInt64) {
            var bytes = Data("OggS".utf8) + Data([0, flags])
            withUnsafeBytes(of: position.littleEndian) { bytes.append(contentsOf: $0) }
            bytes.append(contentsOf: [83, 66, 79, 84])
            withUnsafeBytes(of: sequence.littleEndian) { bytes.append(contentsOf: $0) }
            sequence += 1
            bytes.append(contentsOf: [0, 0, 0, 0, UInt8(packet.count / 255 + 1)])
            bytes.append(Data(repeating: 255, count: packet.count / 255))
            bytes.append(UInt8(packet.count % 255))
            bytes.append(packet)
            withUnsafeBytes(of: oggChecksum(bytes).littleEndian) { bytes.replaceSubrange(22..<26, with: $0) }
            file.append(bytes)
        }
        // 312 samples of lookahead at 48 kHz, including the final padded packet.
        page(Data("OpusHead".utf8) + Data([1, 2, 56, 1, 128, 187, 0, 0, 0, 0, 0]), flags: 2, position: 0)
        page(Data("OpusTags".utf8) + Data(repeating: 0, count: 8), flags: 0, position: 0)
        var peaks = Array(repeating: 0.0, count: 20)
        let end = count + 312
        for offset in stride(from: 0, to: end, by: 960) {
            for j in 0..<960 {
                let i = offset + j
                var value: Float = 0
                if i < count {
                    let bits = UInt16(pcm[i * 2]) | UInt16(pcm[i * 2 + 1]) << 8
                    value = Float(Int16(bitPattern: bits)) / 32768
                    let index = i * 20 / count
                    peaks[index] = max(peaks[index], abs(Double(value)))
                }
                floats[2 * j] = value
                floats[2 * j + 1] = value
            }
            page(try encoder.encode(frame), flags: offset + 960 >= end ? 4 : 0, position: UInt64(min(end, offset + 960)))
        }
        guard file.count <= 512 * 1024 else { throw Problem("Compressed sound exceeds 512 KB.") }
        return Prepared(bytes: file, mime: "audio/ogg", duration: Double(count) / 48000, peaks: peaks)
    }
}

extension ExpressionVaultStore {
    struct Policy: Codable, Equatable {
        var enabled = false
        var roles: [String] = []
        var dailyLimit = 3
        var publish = false
    }
    struct Entry: Codable {
        let id: UUID
        let guildID: String
        let owner: String
        let author: String
        let kind: Kind
        let name: String
        let volume: Double?
        let emoji: String?
        let created: Date
        let mime: String
        let animated: Bool
        let duration: Double?
        let peaks: [Double]?
        var status = "pending"
        var voters: Set<String> = []
    }
    struct Schedule: Codable {
        let id: UUID
        let guildID: String
        let collectionID: UUID
        let items: [UUID]
        let date: Double
        var result: String?
    }
    private func update(_ edit: (inout IndexDocument) -> Void) throws {
        let before = document
        edit(&document)
        do { try persistIndex() } catch { document = before; throw error }
    }

    func policy(_ guild: String) -> Policy { document.policies?[guild] ?? Policy() }
    func configure(_ guild: String, _ policy: Policy) throws {
        guard (1...20).contains(policy.dailyLimit), policy.roles.count <= 100 else { throw Problem("Choose a daily limit from 1 to 20.") }
        try update {
            if $0.policies == nil { $0.policies = [:] }
            $0.policies?[guild] = policy
        }
    }
    func queue(_ guild: String, user: String? = nil) -> [Entry] {
        (document.entries ?? []).filter { $0.guildID == guild && ($0.status == "pending" || $0.owner == user) }
    }
    private func pendingPath(_ id: UUID) -> URL { folderURL.appendingPathComponent("pending-" + id.uuidString) }
    func pendingMedia(_ guild: String, id: UUID) -> Prepared? {
        guard let entry = queue(guild).first(where: { $0.id == id }),
              let bytes = try? Data(contentsOf: pendingPath(id)) else { return nil }
        return Prepared(bytes: bytes, mime: entry.mime, animated: entry.animated, duration: entry.duration, peaks: entry.peaks)
    }

    func participate(_ request: AdminWebExpressionsAction, user: String, author: String, roles: [String]) throws {
        let guild = request.guildID
        let config = policy(guild)
        guard config.enabled, config.roles.isEmpty || !Set(roles).isDisjoint(with: config.roles) else {
            throw Problem("Submissions are unavailable for this account.")
        }
        if request.action == "vote" {
            guard let id = UUID(uuidString: request.id),
                  let i = document.entries?.firstIndex(where: { $0.guildID == guild && $0.id == id && $0.status == "pending" && $0.owner != user })
            else { throw Problem("You cannot vote on this submission.") }
            try update { doc in
                if request.boolValue == true {
                    doc.entries?[i].voters.insert(user)
                } else {
                    doc.entries?[i].voters.remove(user)
                }
            }
            return
        }
        guard request.action == "submit", let kind = Kind(rawValue: request.kind ?? ""),
              let name = ExpressionIntelligence.sanitizeDiscordName(request.name ?? "", kind: kind) else {
            throw Problem("Enter a valid name.")
        }
        let entries = (document.entries ?? []).filter { $0.guildID == guild }
        guard entries.filter({ $0.owner == user && $0.created.timeIntervalSinceNow > -86400 }).count < config.dailyLimit else {
            throw Problem("You’ve reached this server’s 24-hour submission limit.")
        }
        guard entries.filter({ $0.status == "pending" }).count < 100 else { throw Problem("The review queue is full.") }
        let media = try Self.prepare(request, kind: kind)
        let entry = Entry(id: UUID(), guildID: guild, owner: user, author: author, kind: kind, name: name,
                          volume: min(1, max(0, request.volume ?? 1)), emoji: try Self.soundEmoji(request.emojiName),
                          created: Date(), mime: media.mime, animated: media.animated, duration: media.duration, peaks: media.peaks)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        try media.bytes.write(to: pendingPath(entry.id), options: .atomic)
        do {
            try update {
                if $0.entries == nil { $0.entries = [] }
                $0.entries?.removeAll { $0.status != "pending" && $0.created.timeIntervalSinceNow < -30 * 86400 }
                $0.entries?.insert(entry, at: 0)
            }
        } catch {
            try? FileManager.default.removeItem(at: pendingPath(entry.id))
            throw error
        }
    }

    static func soundEmoji(_ raw: String?) throws -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        guard raw.count == 1, raw.utf8.count <= 64, raw.unicodeScalars.contains(where: { $0.properties.isEmoji && !$0.isASCII })
        else { throw Problem("Choose a single emoji or leave the field blank.") }
        return raw
    }

    func review(_ request: AdminWebExpressionsAction) throws -> Item? {
        guard let id = UUID(uuidString: request.id), let i = document.entries?.firstIndex(where: {
            $0.id == id && $0.guildID == request.guildID && $0.status == "pending"
        }), let entry = document.entries?[i] else { throw Problem("This submission has already been reviewed.") }
        var item: Item?
        if request.action == "approve" {
            guard let media = pendingMedia(request.guildID, id: id) else { throw Problem("Could not read the submission.") }
            var edit = request
            edit.kind = entry.kind.rawValue
            edit.name = request.name ?? entry.name
            edit.volume = request.volume ?? entry.volume
            edit.emojiName = request.emojiName ?? entry.emoji
            edit.targetVaultID = nil
            edit.collectionIDs = nil
            item = try importMedia(edit, prepared: request.mediaBase64 == nil ? media : nil)
        }
        let status = item == nil ? "rejected" : "approved"
        try update {
            $0.entries?[i].status = status
            $0.entries?[i].voters = []
        }
        try? FileManager.default.removeItem(at: pendingPath(id))
        return item
    }

    func importMedia(_ request: AdminWebExpressionsAction, prepared: Prepared? = nil, source: ExpressionSource? = nil) throws -> Item {
        guard let kind = Kind(rawValue: request.kind ?? ""),
              let name = ExpressionIntelligence.sanitizeDiscordName(request.name ?? "", kind: kind) else {
            throw Problem("Enter a valid name of 2–32 characters.")
        }
        let media = try prepared ?? Self.prepare(request, kind: kind)
        let emoji = try Self.soundEmoji(request.emojiName)
        let hash = Self.sha256Hex(media.bytes)
        let previous = request.targetVaultID.flatMap(UUID.init(uuidString:)).flatMap { item(id: $0) }
        if request.targetVaultID != nil && (previous?.kind != .sound || kind != .sound) { throw Problem("Select a saved sound.") }
        let saved: Item
        if previous == nil, let same = document.items.first(where: {
            $0.kind == kind && $0.contentHash == hash && $0.name == name && $0.source == source &&
                (kind == .emoji || ($0.volume == (request.volume ?? 1) && $0.emojiName == emoji)) &&
                mediaData(for: $0.id) != nil
        }) {
            saved = same
        } else {
            saved = try save(kind: kind, guildID: request.guildID, originalID: "import-\(UUID())", name: name,
                             animated: media.animated, volume: min(1, max(0, request.volume ?? 1)), emojiName: emoji,
                             mimeType: media.mime, mediaData: media.bytes, prepared: media, source: previous?.source ?? source)
            if let previous {
                let root = document.revisions?[previous.id.uuidString] ?? previous.id
                try update {
                    if $0.revisions == nil { $0.revisions = [:] }
                    $0.revisions?[saved.id.uuidString] = root
                    $0.revisions?[previous.id.uuidString] = root
                }
            }
        }
        if let ids = request.collectionIDs {
            addToCollections(kind: kind, targetID: saved.id.uuidString, collectionIDs: ids.compactMap(UUID.init(uuidString:)))
        }
        return saved
    }

    func revisions() -> [String: UUID] { document.revisions ?? [:] }

    // Only consolidate independent local copies. Never unlink a Discord backup or a saved revision.
    func consolidate(keep: UUID, ids: [UUID]) throws {
        guard let main = item(id: keep), !main.contentHash.isEmpty, !ids.isEmpty, !ids.contains(keep),
              mediaData(for: keep).map({ Self.sha256Hex($0.data) }) == main.contentHash else { throw Problem("Choose a readable original.") }
        let copies = ids.compactMap { item(id: $0) }
        let scheduled = Set((document.schedules ?? []).filter { $0.result == nil }.flatMap(\.items))
        guard copies.count == ids.count, copies.allSatisfy({
            $0.kind == main.kind && $0.source == main.source && $0.contentHash == main.contentHash && $0.originalID.hasPrefix("import-") &&
            ($0.currentDiscordID == nil || $0.currentDiscordID == $0.originalID) && !$0.isProtected &&
            !scheduled.contains($0.id) && document.revisions?[$0.id.uuidString] == nil
        }) else { throw Problem("Linked, protected, scheduled and versioned items must be kept.") }
        try update { doc in
            doc.items.removeAll { ids.contains($0.id) }
            if let i = doc.items.firstIndex(where: { $0.id == keep }) {
                doc.items[i].collectionIDs = Array(Set(main.collectionIDs + copies.flatMap(\.collectionIDs)))
                doc.items[i].isFavourite = main.isFavourite || copies.contains(where: \.isFavourite)
            }
        }
        for copy in copies { try? FileManager.default.removeItem(at: folderURL.appendingPathComponent(copy.fileName)) }
    }

    func schedules() -> [Schedule] { document.schedules ?? [] }
    func schedule(_ job: Schedule) throws {
        guard job.date > Date().timeIntervalSince1970, !job.items.isEmpty, Set(job.items).count == job.items.count,
              job.items.allSatisfy({ item(id: $0)?.collectionIDs.contains(job.collectionID) == true }) else {
            throw Problem("Choose a future time and a non-empty Vault collection.")
        }
        try update {
            if $0.schedules == nil { $0.schedules = [] }
            $0.schedules?.removeAll { $0.guildID == job.guildID && $0.collectionID == job.collectionID }
            $0.schedules?.append(job)
        }
    }
    func cancelSchedule(_ id: UUID, guild: String) throws {
        try update { $0.schedules?.removeAll { $0.id == id && $0.guildID == guild } }
    }
    func markSchedule(_ id: UUID, result: String, claim: Bool = false) throws {
        guard let i = document.schedules?.firstIndex(where: { $0.id == id && (!claim || $0.result == nil) })
        else { throw Problem("Schedule no longer active.") }
        try update { $0.schedules?[i].result = result }
    }
}
