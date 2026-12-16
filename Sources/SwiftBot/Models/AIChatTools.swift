import Foundation
import FoundationModels

/// A new instance for each chat turn. The model can name a member or a
/// subject, never a server, a database, an endpoint or the caller's identity.
actor AIChatTools {
    enum Kind: String, Codable, Sendable, CaseIterable {
        case voiceHistory, gameHistory, currentPresence, compareActivity, serverActivity, searchWiki
    }

    enum Query: Codable, Hashable, Sendable {
        case voiceHistory(String)
        case gameHistory(String)
        case currentPresence(String)
        case compareActivity(String, String)
        case serverActivity(String)
        case searchWiki(String)

        var kind: Kind {
            switch self {
            case .voiceHistory: .voiceHistory
            case .gameHistory: .gameHistory
            case .currentPresence: .currentPresence
            case .compareActivity: .compareActivity
            case .serverActivity: .serverActivity
            case .searchWiki: .searchWiki
            }
        }

        var valid: Bool {
            func validText(_ value: String) -> Bool {
                !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= 160
            }
            switch self {
            case .voiceHistory(let name), .gameHistory(let name), .currentPresence(let name), .searchWiki(let name):
                return validText(name)
            case .compareActivity(let first, let second):
                return validText(first) && validText(second)
            case .serverActivity(let metric):
                return ["busyTimes", "inVoice", "mostVoiceTime"].contains(metric)
            }
        }
    }

    typealias Reader = @Sendable (Query) async -> AIChatLookup
    nonisolated let enabled: Set<Kind>
    private let read: Reader?
    private let fallback: (@Sendable () async -> String?)?
    private var fallbackFacts: String?
    private var directReplies: [Query: String] = [:]
    private(set) var requests: [Query] = []
    private var results: [Query: String] = [:]
    static let limit = 4

    /// A worker can only propose typed reads. The owner validates them
    /// against the original conversation before supplying any facts.
    init(enabled: Set<Kind>, fallback: (@Sendable () async -> String?)? = nil, read: Reader? = nil) {
        self.fallback = fallback
        self.enabled = enabled
        self.read = read
    }

    func lookup(_ query: Query) async throws -> String {
        try Task.checkCancellation()
        guard enabled.contains(query.kind), query.valid else { return "That lookup is unavailable." }
        if let result = results[query] { return result }
        guard requests.count < Self.limit else { throw LookupError.limitReached }
        guard !requests.contains(query) else { return "Already requested." }
        requests.append(query)
        guard let read else { throw LookupError.needsOwner }
        let result = await read(query)
        try Task.checkCancellation()
        if let direct = result.deterministicReply { directReplies[query] = direct }
        let text = PromptComposer.clipped(result.deterministicReply ?? result.context, bytes: 1_200)
        results[query] = text
        return text
    }

    enum LookupError: Error { case limitReached, needsOwner }

    var facts: String {
        requests.compactMap { results[$0] }.joined(separator: "\n")
    }

    /// Older workers and models sometimes skip a tool. For clear activity
    /// questions prefer the owner's records to an unsupported model answer.
    func finalReply(_ generated: String?) async -> String? {
        guard !Task.isCancelled else { return nil }
        if !directReplies.isEmpty, directReplies.count == requests.count {
            // No matching data. Don't let the model embellish a missing record.
            return requests.compactMap { directReplies[$0] }.joined(separator: " ")
        }
        if requests.isEmpty { fallbackFacts = await fallback?() }
        if let fallbackFacts { return fallbackFacts }
        if let generated, !generated.isEmpty { return generated }
        return facts.isEmpty ? nil : facts
    }

    var activityFacts: String? {
        if let fallbackFacts { return fallbackFacts }
        let lines = requests.filter { $0.kind != .searchWiki }.compactMap { results[$0] }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    nonisolated var definitions: [any Tool] {
        Kind.allCases.filter(enabled.contains).map { kind in
            switch kind {
            case .voiceHistory:
                MemberTool(name: kind.rawValue, description: "Usual voice join time, last seen, voice hours, recent trend and messages.", query: { .voiceHistory($0) }, tools: self)
            case .gameHistory:
                MemberTool(name: kind.rawValue, description: "Games a member usually plays and recorded playtime in voice over 30 days.", query: { .gameHistory($0) }, tools: self)
            case .currentPresence:
                MemberTool(name: kind.rawValue, description: "Check whether a member is in voice or what game they are playing right now.", query: { .currentPresence($0) }, tools: self)
            case .compareActivity: CompareTool(tools: self)
            case .serverActivity: ServerTool(tools: self)
            case .searchWiki: WikiTool(tools: self)
            }
        }
    }

    struct MemberTool: Tool {
        let name: String
        let description: String
        let query: @Sendable (String) -> Query
        let tools: AIChatTools

        @Generable struct Arguments {
            @Guide(description: "Discord name or mention from the conversation. Use me for the asker.")
            var member: String
        }

        func call(arguments: Arguments) async throws -> String {
            try await tools.lookup(query(arguments.member))
        }
    }

    struct CompareTool: Tool {
        let name = Kind.compareActivity.rawValue
        let description = "Compare two members' voice time and when they are usually in voice together. Use me for the asker."
        let tools: AIChatTools

        @Generable struct Arguments {
            var firstMember: String
            var secondMember: String
        }

        func call(arguments: Arguments) async throws -> String {
            try await tools.lookup(.compareActivity(arguments.firstMember, arguments.secondMember))
        }
    }

    struct ServerTool: Tool {
        let name = Kind.serverActivity.rawValue
        let description = "Server-wide voice stats: busiest times, who's in voice now, or most time in voice."
        let tools: AIChatTools

        @Generable struct Arguments {
            @Guide(.anyOf(["busyTimes", "inVoice", "mostVoiceTime"]))
            var metric: String
        }

        func call(arguments: Arguments) async throws -> String {
            try await tools.lookup(.serverActivity(arguments.metric))
        }
    }

    struct WikiTool: Tool {
        let name = Kind.searchWiki.rawValue
        let description = "Look up an explicitly named game item on configured wikis. Never for people or Discord activity."
        let tools: AIChatTools

        @Generable struct Arguments {
            @Guide(description: "Only the item name as written by the user.")
            var subject: String
        }

        func call(arguments: Arguments) async throws -> String {
            try await tools.lookup(.searchWiki(arguments.subject))
        }
    }
}
