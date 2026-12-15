import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ExpressionSource: Codable, Equatable, Sendable {
    let provider: String
    let itemID: String
    let title: String
    let author: String
    let page: String
    let license: String
}

struct ExpressionProviderInfo: Codable, Identifiable, Sendable {
    enum Capability: String, Codable, Sendable {
        case search, browse, pagination, metadata, preview, importing, popular, connectionTest, duration
    }
    let id: String
    let name: String
    let kind: ExpressionVaultStore.Kind
    let logo: String
    let docs: String
    let terms: String
    let keyURL: String?
    let notice: String
    let categories: [String]
    let capabilities: [Capability]
}

struct ExpressionQuery: Hashable, Sendable {
    var text = ""
    var category = ""
    var popular = false
    var page = 1
    enum Duration: String, Sendable {
        case quick, reaction, all
        var seconds: Double {
            switch self {
            case .quick: 2
            case .reaction: 5.2
            case .all: 30
            }
        }
    }
    var duration: Duration = .reaction
    var animated: Bool?
    static let size = 12
}

struct ExpressionCandidate: Sendable {
    let source: ExpressionSource
    let media: URL?
    var duration: Double?
    var animated = false
}

struct ExpressionPage: Sendable {
    let results: [ExpressionCandidate]
    let more: Bool
}

/// Discovery returns metadata inline. Only the host sees the validated media location.
/// A provider can implement either search or browse (or both) via the same query.
protocol ExpressionProvider: Sendable {
    var info: ExpressionProviderInfo { get }
    func results(_ query: ExpressionQuery, key: String?, refresh: Bool) async throws -> ExpressionPage
    func reset() async
}
extension ExpressionProvider {
    func reset() async {}
}

enum DiscoveryFailure: Error {
    case unavailable, invalid, denied, throttle(Int), expired

    var message: String {
        switch self {
        case .unavailable: "Provider unavailable. Check this Mac’s integration settings."
        case .invalid: "The provider returned an unsupported or damaged file or response."
        case .denied: "The provider refused access. Check this Mac’s API credentials."
        case .throttle(let seconds): "Request limit reached. Try again in \(seconds) seconds."
        case .expired: "This preview expired. Search again to refresh it."
        }
    }
}

private final class RejectRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum ExpressionTransport {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 16
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: config)
    }()

    // Exact origins and ASCII paths only. Never follow a URL supplied by an administrator.
    static func allowedMedia(_ url: URL) -> Bool {
        let raw = url.absoluteString
        guard raw.utf8.count <= 240 else { return false }
        return raw.wholeMatch(of: /https:\/\/cdn3\.emoji\.gg\/emojis\/[A-Za-z0-9_-]+\.(png|gif)/) != nil ||
            raw.wholeMatch(of: /https:\/\/(cdn\.freesound\.org\/previews|freesound\.org\/data\/previews)\/[0-9]+\/[0-9]+_[A-Za-z0-9_-]+-hq\.mp3/) != nil
    }

    static func load(_ url: URL, key: String? = nil, limit: Int) async throws -> Data {
        let search = url.absoluteString.split(separator: "?").first == "https://freesound.org/apiv2/search/"
        let catalog = url.absoluteString == "https://emoji.gg/api"
        guard search || catalog || allowedMedia(url), key == nil || search else { throw DiscoveryFailure.invalid }
        return try await download(url, key: key, limit: limit)
    }

    // Backups share the stream limits and redirect policy, never provider authorisation.
    static func discordKind(_ raw: String) -> ExpressionVaultStore.Kind? {
        guard raw.utf8.count <= 128 else { return nil }
        if raw.wholeMatch(of: /https:\/\/cdn\.discordapp\.com\/emojis\/[0-9]{1,20}\.(png|gif)\?size=128&quality=lossless/) != nil { return .emoji }
        if raw.wholeMatch(of: /https:\/\/cdn\.discordapp\.com\/soundboard-sounds\/[0-9]{1,20}/) != nil { return .sound }
        return nil
    }

    static func discordAsset(_ raw: String, maxBytes: Int, session: URLSession? = nil) async throws -> (data: Data, mimeType: String) {
        guard let kind = discordKind(raw), let url = URL(string: raw) else { throw DiscoveryFailure.invalid }
        let limit = min(maxBytes, (kind == .emoji ? 256 : 512) * 1024)
        let bytes = try await download(url, key: nil, limit: limit, using: session)
        try Task.checkCancellation()
        if kind == .sound {
            return (bytes, try ExpressionVaultStore.originalSound(bytes).mime)
        }
        let mime = try validate(bytes, kind: kind)
        guard mime == (url.pathExtension == "gif" ? "image/gif" : "image/png") else { throw DiscoveryFailure.invalid }
        return (bytes, mime)
    }

    private static func download(_ url: URL, key: String?, limit: Int, using client: URLSession? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let key { request.setValue("Token " + key, forHTTPHeaderField: "Authorization") }
        let (stream, response) = try await (client ?? session).bytes(for: request, delegate: RejectRedirect())
        defer { stream.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw DiscoveryFailure.invalid }
        switch http.statusCode {
        case 200: break
        case 401, 403: throw DiscoveryFailure.denied
        case 429:
            let seconds = Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 60
            throw DiscoveryFailure.throttle(min(86400, max(1, seconds)))
        default: throw DiscoveryFailure.unavailable
        }
        let encoding = http.value(forHTTPHeaderField: "Content-Encoding")?.lowercased()
        guard encoding == nil || encoding == "identity", response.expectedContentLength <= limit else { throw DiscoveryFailure.invalid }
        var data = Data()
        for try await byte in stream {
            guard data.count < limit else { throw DiscoveryFailure.invalid }
            data.append(byte)
        }
        guard !data.isEmpty else { throw DiscoveryFailure.invalid }
        return data
    }

    // Check the canvas and every frame before materialising pixels, including local editor payloads.
    static func checkImage(_ image: CGImageSource, side: Int) throws {
        let count = CGImageSourceGetCount(image)
        guard (1...180).contains(count), CGImageSourceGetStatus(image) == .statusComplete else { throw DiscoveryFailure.invalid }
        let canvas = CGImageSourceCopyProperties(image, nil) as? [CFString: Any]
        let width = canvas?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = canvas?[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard (0...side).contains(width), (0...side).contains(height) else { throw DiscoveryFailure.invalid }
        var pixels = 0
        for index in 0..<count {
            guard let props = CGImageSourceCopyPropertiesAtIndex(image, index, nil) as? [CFString: Any],
                  let frameWidth = props[kCGImagePropertyPixelWidth] as? Int, (1...side).contains(frameWidth),
                  let frameHeight = props[kCGImagePropertyPixelHeight] as? Int, (1...side).contains(frameHeight) else { throw DiscoveryFailure.invalid }
            pixels += max(frameWidth, width) * max(frameHeight, height)
            guard pixels <= 50_000_000 else { throw DiscoveryFailure.invalid }
        }
    }

    static func validate(_ data: Data, kind: ExpressionVaultStore.Kind) throws -> String {
        if kind == .emoji {
            guard data.count <= 740_000, let image = CGImageSourceCreateWithData(data as CFData, nil),
                  let type = CGImageSourceGetType(image) as String?,
                  [UTType.png.identifier, UTType.gif.identifier].contains(type),
                  type == UTType.gif.identifier || CGImageSourceGetCount(image) == 1 else { throw DiscoveryFailure.invalid }
            try checkImage(image, side: 2048)
            let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            for index in 0..<CGImageSourceGetCount(image) {
                guard CGImageSourceCreateImageAtIndex(image, index, options) != nil,
                      CGImageSourceGetStatusAtIndex(image, index) == .statusComplete else { throw DiscoveryFailure.invalid }
            }
            return type == UTType.gif.identifier ? "image/gif" : "image/png"
        }
        guard data.count > 4, data.count <= 1_500_000,
              data.starts(with: "ID3".utf8) || (data.first == 255 && data[1] & 0xe0 == 0xe0) else { throw DiscoveryFailure.invalid }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp3")
        try data.write(to: temp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temp) }
        let audio = try AVAudioFile(forReading: temp)
        let format = audio.processingFormat
        guard audio.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEGLayer3,
              (1...2).contains(format.channelCount), (8000...48000).contains(format.sampleRate),
              audio.length > 0, Double(audio.length) <= 31 * format.sampleRate,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else { throw DiscoveryFailure.invalid }
        var frames = 0
        repeat {
            try audio.read(into: buffer)
            frames += Int(buffer.frameLength)
            guard Double(frames) <= 31 * format.sampleRate else { throw DiscoveryFailure.invalid }
        // AVAudioFile can report eofErr on a read *after* the final short MP3 buffer.
        } while buffer.frameLength == buffer.frameCapacity && audio.framePosition < audio.length
        guard frames > 0 else { throw DiscoveryFailure.invalid }
        return "audio/mpeg"
    }
}

// An individual malformed record must not discard the other results. Bound the
// array during decoding, before building a catalogue or ranking any records.
private struct ProviderRows<Row: Decodable>: Decodable {
    let valid: [Row]

    init(from decoder: Decoder) throws {
        var rows = try decoder.unkeyedContainer()
        var records: [Row] = []
        while !rows.isAtEnd {
            guard rows.currentIndex < 12_000 else { throw DiscoveryFailure.invalid }
            let element = try rows.superDecoder()
            if let row = try? Row(from: element) { records.append(row) }
        }
        if rows.currentIndex > 0 && records.isEmpty { throw DiscoveryFailure.invalid }
        valid = records
    }
}

actor EmojiGGProvider: ExpressionProvider {
    static let categories = [1: "Original Style", 18: "Recolors", 2: "TV/Movie", 10: "Gaming", 3: "Meme", 4: "Anime",
                             13: "Pepe", 5: "Celebrity", 21: "Pixel Art", 6: "Blobs", 7: "Thinking", 17: "Animals",
                             15: "Cute", 23: "Aesthetic", 11: "Letters", 22: "Reactions", 14: "Logos", 16: "Utility",
                             19: "Flags", 20: "Hearts", 12: "Other", 8: "Animated"]
    let info = ExpressionProviderInfo(
        id: "emojigg", name: "Emoji.gg", kind: .emoji, logo: "EmojiGGLogo",
        docs: "https://emoji.gg/developer", terms: "https://emoji.gg/licenses", keyURL: nil,
        notice: "Check each emoji’s licence and credit requirements. Basic licences require free access.",
        categories: categories.values.sorted(),
        capabilities: [.search, .browse, .pagination, .metadata, .preview, .importing, .popular, .connectionTest])
    struct Entry: Decodable {
        let id: Int
        let title, slug, image, license, submitted_by: String
        let category, faves: Int

        var candidate: ExpressionCandidate? {
            guard id > 0, !title.isEmpty, title.utf8.count <= 180, submitted_by.utf8.count <= 160,
                  EmojiGGProvider.categories[category] != nil, ["0", "1", "2"].contains(license),
                  slug.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil,
                  let url = URL(string: image), ExpressionTransport.allowedMedia(url),
                  image == "https://cdn3.emoji.gg/emojis/\(slug).\(url.pathExtension)" else { return nil }
            let source = ExpressionSource(
                provider: "Emoji.gg", itemID: String(id), title: title, author: submitted_by,
                page: "https://emoji.gg/emoji/" + slug, license: "Check item licence (code \(license))")
            return ExpressionCandidate(source: source, media: url, animated: url.pathExtension == "gif")
        }
    }
    private var revision = UUID()
    private var entries: [Entry] = []
    private var expiry = Date.distantPast
    func reset() { revision = UUID(); entries = []; expiry = .distantPast }

    func results(_ query: ExpressionQuery, key: String?, refresh: Bool) async throws -> ExpressionPage {
        if refresh || Date() >= expiry {
            let current = revision
            let bytes = try await ExpressionTransport.load(URL(string: "https://emoji.gg/api")!, limit: 4_000_000)
            guard current == revision else { throw DiscoveryFailure.expired }
            entries = try Self.catalogue(bytes)
            expiry = Date().addingTimeInterval(1800)
        }
        return Self.page(entries, query: query)
    }

    static func catalogue(_ data: Data) throws -> [Entry] {
        let rows = try JSONDecoder().decode(ProviderRows<Entry>.self, from: data)
        var seen = Set<Int>()
        let valid = rows.valid.filter { $0.candidate != nil && seen.insert($0.id).inserted }
        guard !valid.isEmpty else { throw DiscoveryFailure.invalid }
        return valid
    }

    static func page(_ entries: [Entry], query: ExpressionQuery) -> ExpressionPage {
        let words = query.text.lowercased().split { !$0.isLetter && !$0.isNumber }.prefix(8)
        var matched = entries.filter { row in
            (query.animated == nil || query.animated == row.image.hasSuffix(".gif")) &&
                (query.category.isEmpty || query.category == Self.categories[row.category]) &&
                words.allSatisfy { row.title.lowercased().contains($0) }
        }
        if query.popular {
            matched.sort { $0.faves == $1.faves ? $0.id > $1.id : $0.faves > $1.faves }
        } else if !words.isEmpty {
            let exact = words.joined(separator: "_")
            func score(_ entry: Entry) -> Int {
                let title = entry.title.lowercased()
                if title == exact { return 0 }
                return title.hasPrefix(exact) ? 1 : 2
            }
            matched.sort { score($0) < score($1) }
        }
        let start = (query.page - 1) * ExpressionQuery.size
        let page = matched.lazy.compactMap(\.candidate).dropFirst(start).prefix(ExpressionQuery.size + 1)
        let items = Array(page)
        return ExpressionPage(results: Array(items.prefix(ExpressionQuery.size)), more: items.count > ExpressionQuery.size)
    }
}

struct FreesoundProvider: ExpressionProvider {
    let info = ExpressionProviderInfo(
        id: "freesound", name: "Freesound", kind: .sound, logo: "FreesoundLogo",
        docs: "https://freesound.org/docs/api/overview.html", terms: "https://freesound.org/help/tos_api/",
        keyURL: "https://freesound.org/apiv2/apply",
        notice: "CC0 MP3 previews only. Commercial API use requires a separate agreement with Freesound.",
        categories: ["Animals", "Applause", "Cartoon", "Impact", "Nature", "Notification", "Voice"],
        capabilities: [.search, .browse, .pagination, .metadata, .preview, .importing, .popular, .connectionTest, .duration])
    struct Response: Decodable {
        let count: Int
        let results: [Sound]

        private enum Keys: CodingKey { case count, results }
        init(count: Int, results: [Sound]) {
            self.count = count
            self.results = results
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            count = try container.decode(Int.self, forKey: .count)
            results = try container.decode(ProviderRows<Sound>.self, forKey: .results).valid
            guard count >= results.count, results.count <= ExpressionQuery.size else { throw DiscoveryFailure.invalid }
        }
    }
    struct Sound: Decodable {
        let id: Int
        let name, username, license: String
        let duration: Double
        let previews: [String: String]
        var candidate: ExpressionCandidate? {
            guard id > 0, (0.1...30).contains(duration), !name.isEmpty, name.utf8.count <= 240,
                  username.utf8.count <= 160,
                  ["https://creativecommons.org/publicdomain/zero/1.0/", "http://creativecommons.org/publicdomain/zero/1.0/",
                   "Creative Commons 0"].contains(license),
                  let raw = previews["preview-hq-mp3"], let url = URL(string: raw),
                  ExpressionTransport.allowedMedia(url), url.pathExtension == "mp3",
                  url.lastPathComponent.hasPrefix("\(id)_") else { return nil }
            let source = ExpressionSource(
                provider: "Freesound", itemID: String(id), title: name, author: username,
                page: "https://freesound.org/s/\(id)/", license: "CC0 1.0")
            return ExpressionCandidate(source: source, media: url, duration: duration)
        }
    }
    static func searchURL(_ query: ExpressionQuery) throws -> URL {
        var url = URLComponents(string: "https://freesound.org/apiv2/search/")!
        var filter = #"license:"Creative Commons 0" duration:[0.1 TO \#(query.duration.seconds)]"#
        if !query.category.isEmpty {
            filter += " tag:" + query.category.lowercased()
        } else if query.text.isEmpty && !query.popular {
            filter += " tag:(applause OR cheer OR laughter OR boo OR gasp OR wow OR fail OR rimshot OR cartoon)"
        }
        url.queryItems = [
            .init(name: "query", value: query.text), .init(name: "filter", value: filter),
            .init(name: "fields", value: "id,name,username,license,duration,previews"),
            .init(name: "sort", value: query.popular || query.text.isEmpty ? "downloads_desc" : "score"),
            .init(name: "page", value: String(query.page)), .init(name: "page_size", value: String(ExpressionQuery.size))
        ]
        guard let endpoint = url.url else { throw DiscoveryFailure.invalid }
        return endpoint
    }

    static func ranked(_ page: Response, query: ExpressionQuery, key: String) -> ExpressionPage {
        var seen = Set<Int>()
        let sounds = page.results.prefix(ExpressionQuery.size).filter { sound in
            sound.duration <= query.duration.seconds && sound.candidate != nil &&
                !sound.name.contains(key) && !sound.username.contains(key) &&
                sound.previews["preview-hq-mp3"]?.contains(key) == false && seen.insert(sound.id).inserted
        }
        // Preserve upstream relevance for ties and download order for explicit Popular.
        func score(_ sound: Sound) -> Int {
            let title = sound.name.lowercased()
            let words = Set(title.split { !$0.isLetter && !$0.isNumber }.map(String.init))
            var points = sound.duration <= 5.2 ? 2 : 0
            if !query.text.isEmpty && title.hasPrefix(query.text) { points += 3 }
            if !words.isDisjoint(with: ["laugh", "laughter", "cheer", "applause", "gasp", "wow", "fail", "boo", "rimshot", "reaction"]) { points += 2 }
            if !words.isDisjoint(with: ["loop", "ambience", "ambient", "drone", "stem", "bpm", "pack"]) { points -= 3 }
            return points
        }
        let ordered = query.popular ? sounds : sounds.sorted { score($0) > score($1) }
        return ExpressionPage(results: ordered.compactMap(\.candidate), more: page.count > query.page * ExpressionQuery.size)
    }

    func results(_ query: ExpressionQuery, key: String?, refresh: Bool) async throws -> ExpressionPage {
        guard let key else { throw DiscoveryFailure.denied }
        let bytes = try await ExpressionTransport.load(Self.searchURL(query), key: key, limit: 256_000)
        let page = try JSONDecoder().decode(Response.self, from: bytes)
        return Self.ranked(page, query: query, key: key)
    }
}

/// One host, one registry. No token or enable flag belongs to BotSettings, exports or SwiftMesh.
actor ExpressionProviderHub {
    static let shared = ExpressionProviderHub(providers: [EmojiGGProvider(), FreesoundProvider()])
    struct Status: Identifiable, Sendable {
        let info: ExpressionProviderInfo
        let enabled: Bool
        let configured: Bool
        let connected: Bool?
        var id: String { info.id }
    }
    struct Result: Codable, Sendable {
        let id: String
        let source: ExpressionSource
        let duration: Double?
        let animated: Bool
    }
    struct Page: Codable, Sendable {
        let results: [Result]
        let more: Bool
    }
    struct Preview: Sendable {
        let bytes: Data
        let mime: String
    }
    private struct Ticket {
        let session: String
        let provider: String
        let item: ExpressionCandidate
        let expires: Date
    }
    private struct State {
        var generation = UUID()
        var connected: Bool?
        var cooldown = Date.distantPast
        var nextQuery = Date.distantPast
        var querying = false
        var waiting: [String: UUID] = [:]
        var loading = 0
        var cache: [ExpressionQuery: (Date, ExpressionPage)] = [:]
        var previews: [URL: (Date, Preview)] = [:]
    }
    private let providers: [any ExpressionProvider]
    private let prefix: String
    private let ticketLifetime: TimeInterval
    private var states: [String: State] = [:]
    private var setup: (expires: Date, ids: [String])?
    private var refreshingSetup = false
    private var tickets: [String: Ticket] = [:]

    // No network tests or synchronous Keychain operations on the mesh polling path.
    func meshSetup() -> [String]? {
        let enabled = available()
        if enabled.allSatisfy({ $0.keyURL == nil }) { return enabled.map(\.id) }
        if let setup, setup.expires > Date() { return setup.ids }
        if !refreshingSetup {
            refreshingSetup = true
            let prefix = prefix
            Task.detached(priority: .utility) {
                let ids = enabled.filter { $0.keyURL == nil || KeychainHelper.contains(account: prefix + $0.id) }.map(\.id)
                await self.recordSetup(enabled: enabled.map(\.id), ids: ids)
            }
        }
        return nil
    }

    private func recordSetup(enabled: [String], ids: [String]) {
        refreshingSetup = false
        guard available().map(\.id) == enabled else { return }
        setup = (Date().addingTimeInterval(30), ids)
    }

    init(providers: [any ExpressionProvider], prefix: String = "expression.provider.", ticketLifetime: TimeInterval = 900) {
        self.ticketLifetime = ticketLifetime
        self.providers = providers
        self.prefix = prefix
    }

    private func enabled(_ id: String) -> Bool {
        UserDefaults.standard.bool(forKey: prefix + id + ".enabled")
    }

    func available() -> [ExpressionProviderInfo] { providers.map(\.info).filter { enabled($0.id) } }

    func statuses() -> [Status] {
        providers.map { entry in
            let info = entry.info
            return Status(info: info, enabled: enabled(info.id),
                          configured: info.keyURL == nil || KeychainHelper.contains(account: prefix + info.id),
                          connected: states[info.id]?.connected)
        }
    }

    func configure(_ id: String, enable: Bool, key: String = "", remove: Bool = false) async throws {
        guard let provider = providers.first(where: { $0.info.id == id }) else { throw DiscoveryFailure.unavailable }
        let account = prefix + id
        if provider.info.keyURL != nil {
            if remove {
                guard !enable, KeychainHelper.delete(account: account) else { throw DiscoveryFailure.denied }
            } else if !key.isEmpty {
                guard (12...256).contains(key.utf8.count), key.wholeMatch(of: /[a-zA-Z0-9]+/) != nil,
                      KeychainHelper.save(key, account: account) else { throw DiscoveryFailure.denied }
            } else if enable && !KeychainHelper.contains(account: account) { throw DiscoveryFailure.denied }
        }
        setup = nil
        UserDefaults.standard.set(enable, forKey: account + ".enabled")
        let cooldown = states[id]?.cooldown ?? .distantPast
        states[id] = State(cooldown: cooldown)
        tickets = tickets.filter { $0.value.provider != id }
        await provider.reset()
    }

    private func checkLimit(_ id: String) throws {
        if let until = states[id]?.cooldown, until > Date() {
            throw DiscoveryFailure.throttle(max(1, Int(ceil(until.timeIntervalSinceNow))))
        }
    }

    private func failure(_ error: Error, id: String) -> DiscoveryFailure {
        let problem = error as? DiscoveryFailure ?? .unavailable
        if case let .throttle(seconds) = problem {
            states[id]?.cooldown = Date().addingTimeInterval(Double(seconds))
        }
        return problem
    }

    private func fetch(_ id: String, _ query: ExpressionQuery, test: Bool, session: String = "native") async throws -> ExpressionPage {
        guard let provider = providers.first(where: { $0.info.id == id }), enabled(id) else { throw DiscoveryFailure.unavailable }
        let info = provider.info
        guard (1...500).contains(query.page), query.text.utf8.count <= 320,
              query.category.isEmpty || info.categories.contains(query.category),
              !query.popular || info.capabilities.contains(.popular),
              query.page == 1 || info.capabilities.contains(.pagination),
              info.capabilities.contains(test ? .connectionTest : query.text.isEmpty ? .browse : .search)
        else { throw DiscoveryFailure.invalid }
        if states[id] == nil { states[id] = State() }
        guard let initial = states[id] else { throw DiscoveryFailure.unavailable }
        // A new keystroke can arrive while the first catalogue or previous page is in flight.
        // Keep only the newest waiting read per session. Never retry a provider call.
        if !test, let (expiry, cached) = initial.cache[query], expiry > Date() {
            states[id]?.waiting.removeValue(forKey: session)
            return cached
        }
        try checkLimit(id)
        if initial.querying || initial.nextQuery > Date() {
            guard initial.waiting.count < 8 || initial.waiting[session] != nil else { throw DiscoveryFailure.throttle(2) }
            let waiter = UUID()
            states[id]?.waiting[session] = waiter
            defer {
                if states[id]?.waiting[session] == waiter { states[id]?.waiting.removeValue(forKey: session) }
            }
            let deadline = Date().addingTimeInterval(14)
            while let pending = states[id], pending.querying || pending.nextQuery > Date() {
                guard pending.waiting[session] == waiter else { throw DiscoveryFailure.expired }
                guard Date() < deadline else { throw DiscoveryFailure.throttle(2) }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard states[id]?.waiting[session] == waiter else { throw DiscoveryFailure.expired }
            try checkLimit(id)
            if !test, let (expiry, cached) = states[id]?.cache[query], expiry > Date() { return cached }
        }
        guard let state = states[id], state.generation == initial.generation else { throw DiscoveryFailure.expired }
        states[id]?.waiting.removeValue(forKey: session)
        states[id]?.querying = true
        states[id]?.nextQuery = Date().addingTimeInterval(info.keyURL == nil ? 0.25 : 1.05)
        defer { if states[id]?.generation == state.generation { states[id]?.querying = false } }
        do {
            var key: String?
            if info.keyURL != nil {
                let account = prefix + id
                key = await Task.detached(priority: .userInitiated) { KeychainHelper.load(account: account) }.value
                guard states[id]?.generation == state.generation else { throw DiscoveryFailure.expired }
                guard key != nil else { throw DiscoveryFailure.denied }
            }
            let page = try await provider.results(query, key: key, refresh: test)
            guard states[id]?.generation == state.generation else { throw DiscoveryFailure.expired }
            states[id]?.connected = true
            if state.cache.count >= 24, let oldest = state.cache.min(by: { $0.value.0 < $1.value.0 }) {
                states[id]?.cache.removeValue(forKey: oldest.key)
            }
            states[id]?.cache[query] = (Date().addingTimeInterval(120), page)
            return page
        } catch {
            guard states[id]?.generation == state.generation else { throw DiscoveryFailure.expired }
            states[id]?.connected = false
            if case .denied = error as? DiscoveryFailure {
                states[id]?.cache.removeAll()
                states[id]?.previews.removeAll()
                tickets = tickets.filter { $0.value.provider != id }
            }
            throw failure(error, id: id)
        }
    }

    func test(_ id: String) async throws { _ = try await fetch(id, ExpressionQuery(), test: true) }

    func search(_ id: String, query: ExpressionQuery, session: String) async throws -> Page {
        guard let info = available().first(where: { $0.id == id }) else { throw DiscoveryFailure.unavailable }
        if states[id] == nil { states[id] = State() }
        let generation = states[id]?.generation
        var normalized = query
        normalized.text = query.text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        if !info.capabilities.contains(.duration) { normalized.duration = .reaction }
        if info.kind != .emoji { normalized.animated = nil }
        let page = try await fetch(id, normalized, test: false, session: session)
        guard enabled(id), generation == states[id]?.generation else { throw DiscoveryFailure.expired }
        let now = Date()
        tickets = tickets.filter { $0.value.expires > now }
        while tickets.count > 512 - ExpressionQuery.size, let oldest = tickets.min(by: { $0.value.expires < $1.value.expires }) {
            tickets.removeValue(forKey: oldest.key)
        }
        let results = page.results.prefix(ExpressionQuery.size).map { item in
            let token = UUID().uuidString
            tickets[token] = Ticket(session: session, provider: id, item: item, expires: now.addingTimeInterval(ticketLifetime))
            return Result(id: token, source: item.source, duration: item.duration, animated: item.animated)
        }
        return Page(results: results, more: page.more && query.page < 500)
    }

    func attribution(_ token: String, session: String, kind: String?) throws -> ExpressionSource {
        guard let ticket = tickets[token], ticket.session == session, ticket.expires > Date(),
              let info = available().first(where: { $0.id == ticket.provider }),
              info.kind.rawValue == kind, info.capabilities.contains(.importing) else { throw DiscoveryFailure.expired }
        return ticket.item.source
    }

    func preview(_ token: String, session: String) async throws -> Preview {
        guard let ticket = tickets[token], ticket.session == session, ticket.expires > Date(),
              let info = available().first(where: { $0.id == ticket.provider }), info.capabilities.contains(.preview),
              let url = ticket.item.media, let state = states[info.id] else { throw DiscoveryFailure.expired }
        let id = info.id
        if let (expiry, preview) = state.previews[url], expiry > Date() { return preview }
        try checkLimit(id)
        guard state.loading < (info.kind == .sound ? 3 : 12) else { throw DiscoveryFailure.throttle(2) }
        states[id]?.loading += 1
        defer { if states[id]?.generation == state.generation { states[id]?.loading -= 1 } }
        do {
            let data = try await ExpressionTransport.load(url, limit: info.kind == .emoji ? 740_000 : 1_500_000)
            guard states[id]?.generation == state.generation else { throw DiscoveryFailure.expired }
            let mime = try await Task.detached(priority: .utility) {
                try ExpressionTransport.validate(data, kind: info.kind)
            }.value
            guard states[id]?.generation == state.generation, let live = tickets[token], live.expires > Date() else {
                throw DiscoveryFailure.expired
            }
            let preview = Preview(bytes: data, mime: mime)
            if let cache = states[id]?.previews, cache.count >= 16,
               let oldest = cache.min(by: { $0.value.0 < $1.value.0 }) {
                states[id]?.previews.removeValue(forKey: oldest.key)
            }
            states[id]?.previews[url] = (Date().addingTimeInterval(180), preview)
            return preview
        } catch {
            guard states[id]?.generation == state.generation else { throw DiscoveryFailure.expired }
            throw failure(error, id: id)
        }
    }
}
