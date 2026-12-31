import Foundation
import os

/// Each request captures its generation before spending time in a rate-limit
/// queue. A later grant cannot authorise work queued by an earlier owner.
final class DiscordWritePermit: Sendable {
    // Leave one second for cancellation and scheduling before the client
    // deadline. This REST-only reserve does not change voice eligibility.
    private static let writeReserve: Duration = .seconds(1)

    private struct State {
        var uncertainWrites: UInt64 = 0
        var enabled = false
        var deadline: ContinuousClock.Instant?
        var generation: UInt64 = 0
        var expiry: Task<Void, Never>?
        var pending: [UUID: Task<(Data, URLResponse), Error>] = [:]
        var valid: Bool { enabled && (deadline.map { ContinuousClock.now < $0 } ?? true) }
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func update(enabled: Bool, deadline: ContinuousClock.Instant?) {
        let cancelled = state.withLock { s -> [Task<(Data, URLResponse), Error>] in
            let expired = s.enabled && !s.valid
            let shortened = deadline.map { next in s.deadline.map { next < $0 } ?? true } ?? false
            s.expiry?.cancel()
            s.expiry = nil
            s.enabled = enabled
            s.deadline = deadline
            // Cancellation must run even if the coordinator is blocked and no
            // further lease update arrives. A renewal supersedes its old timer.
            if s.valid, let deadline {
                s.expiry = Task.detached(priority: .userInitiated) { [weak self] in
                    do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                    self?.expire(deadline)
                }
            }
            // Work admitted without a deadline or under a longer lease must
            // never retain that budget when a tighter deadline is installed.
            guard expired || !s.valid || shortened else { return [] }
            s.generation &+= 1
            return Array(s.pending.values)
        }
        cancelled.forEach { $0.cancel() }
    }

    private func expire(_ deadline: ContinuousClock.Instant) {
        let cancelled = state.withLock { s -> [Task<(Data, URLResponse), Error>] in
            guard s.enabled, s.deadline == deadline, !s.valid else { return [] }
            s.expiry = nil
            s.generation &+= 1
            return Array(s.pending.values)
        }
        cancelled.forEach { $0.cancel() }
    }

    deinit { state.withLock { $0.expiry?.cancel() } }

    var uncertainWriteCount: UInt64 { state.withLock { $0.uncertainWrites } }

    // Discord cannot retract a request already handed to the network. Never
    // include URLs, payloads or transport errors in the ambiguity audit.
    private func recordUncertainWrite(_ id: UUID, generation: UInt64) {
        state.withLock { $0.uncertainWrites &+= 1 }
        Logger(subsystem: "SwiftBot", category: "DiscordREST").warning(
            "Unconfirmed Discord write \(id.uuidString, privacy: .public) under output generation \(generation). Check destination before retry."
        )
    }

    func capture() throws -> UInt64 {
        try state.withLock { s in
            guard s.valid else { throw CancellationError() }
            return s.generation
        }
    }

    private func budget(_ request: URLRequest, generation: UInt64) throws -> (URLRequest, ContinuousClock.Instant?) {
        try state.withLock { s in
            guard s.valid, s.generation == generation else { throw CancellationError() }
            guard let deadline = s.deadline else { return (request, nil) }
            let cutoff = deadline - Self.writeReserve
            let remaining = ContinuousClock.now.duration(to: cutoff)
            guard remaining > .zero else { throw CancellationError() }
            let parts = remaining.components
            let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
            var bounded = request
            bounded.timeoutInterval = min(request.timeoutInterval, seconds)
            return (bounded, cutoff)
        }
    }

    private func cancelWrite(_ id: UUID, at cutoff: ContinuousClock.Instant) -> Task<Void, Never> {
        Task.detached(priority: .userInitiated) { [weak self] in
            do { try await Task.sleep(until: cutoff, clock: .continuous) } catch { return }
            let pending = self?.state.withLock { $0.pending[id] }
            pending?.cancel()
        }
    }

    func send(_ request: URLRequest, session: URLSession, generation: UInt64,
              additionalCheck: (@Sendable () -> Bool)? = nil) async throws -> (Data, URLResponse) {
        let id = UUID()
        let task = try state.withLock { s -> Task<(Data, URLResponse), Error> in
            guard s.valid, s.generation == generation else { throw CancellationError() }
            let task = Task {
                try Task.checkCancellation()
                // Recompute after queueing on every attempt, including 429s.
                // URLSession's idle timeout alone cannot bound a trickling
                // response. A renewal must not extend an in-flight attempt.
                let (bounded, cutoff) = try self.budget(request, generation: generation)
                let timer = cutoff.map { self.cancelWrite(id, at: $0) }
                defer { timer?.cancel() }
                try Task.checkCancellation()
                if let cutoff, ContinuousClock.now >= cutoff { throw CancellationError() }
                guard try self.capture() == generation, additionalCheck?() != false else { throw CancellationError() }
                var confirmed = false
                defer { if !confirmed { self.recordUncertainWrite(id, generation: generation) } }
                let response = try await session.data(for: bounded)
                let status = (response.1 as? HTTPURLResponse)?.statusCode ?? 0
                confirmed = (400..<500).contains(status) && status != 408
                // A suspended process can resume after the deadline, before its
                // timer has run. Never treat an old response as current success.
                try Task.checkCancellation()
                if let cutoff, ContinuousClock.now >= cutoff { throw CancellationError() }
                guard try self.capture() == generation else { throw CancellationError() }
                confirmed = confirmed || (200..<300).contains(status)
                return response
            }
            s.pending[id] = task
            return task
        }
        defer { state.withLock { $0.pending[id] = nil } }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    func drain() async {
        let writes = state.withLock { Array($0.pending.values) }
        for write in writes { _ = await write.result }
    }
}

/// A Discord REST route reduced to its rate-limit identity.
///
/// Discord buckets by route *shape* plus the "major parameter" — the guild,
/// channel or webhook the call acts on. `/channels/111/messages` and
/// `/channels/222/messages` are separate budgets; `/channels/111/messages/A` and
/// `/channels/111/messages/B` are the same one. So major parameters stay literal
/// in the key and every other snowflake collapses to a placeholder.
struct DiscordRoute: Sendable, Hashable {
    let key: String

    /// Interaction callbacks are exempt from Discord's global request limit, and
    /// they carry a hard three-second deadline. Holding one behind the global
    /// window would trade a rate-limit warning for a failed interaction.
    let ignoresGlobalLimit: Bool

    /// Path segments whose *following* segment is a major parameter.
    private static let majorParameterParents: Set<String> = ["channels", "guilds", "webhooks"]

    init(key: String, ignoresGlobalLimit: Bool = false) {
        self.key = key
        self.ignoresGlobalLimit = ignoresGlobalLimit
    }

    /// Derives the route from a prepared request. Falls back to the raw path if
    /// the URL is missing, which only costs us key precision, never correctness.
    init(request: URLRequest) {
        let method = request.httpMethod ?? "GET"
        let segments = Self.normalizedSegments(from: request.url)

        var key = "\(method) /\(segments.joined(separator: "/"))"

        // Deleting a message has its own, much stricter bucket than every other
        // call on the same channel — Discord documents it as a special case.
        if method == "DELETE",
           segments.count == 4,
           segments[0] == "channels",
           segments[2] == "messages" {
            key = "DELETE-MESSAGE " + key
        }

        self.key = key
        self.ignoresGlobalLimit = segments.first == "interactions"
    }

    /// Strips the `/api/v10` prefix and replaces non-major identifiers with
    /// placeholders so one key covers the whole family of calls in a bucket.
    private static func normalizedSegments(from url: URL?) -> [String] {
        guard let url else { return ["unknown"] }

        var segments = url.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        if segments.first == "api" {
            segments.removeFirst()
            if let first = segments.first, first.count > 1, first.hasPrefix("v"), Int(first.dropFirst()) != nil {
                segments.removeFirst()
            }
        }

        return segments.enumerated().map { index, segment in
            let parent = index > 0 ? segments[index - 1] : nil

            // Major parameter — keep it, it is part of the bucket identity.
            if let parent, majorParameterParents.contains(parent) {
                return segment
            }
            if isSnowflake(segment) {
                return "{id}"
            }
            // Webhook and interaction tokens: long opaque strings sitting directly
            // after the ID they belong to. They vary per call, so left alone they
            // would fan the key space out to one bucket per request.
            if let parent, isSnowflake(parent),
               segment.count >= 24,
               segment.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) != nil {
                return "{token}"
            }
            return segment
        }
    }

    private static func isSnowflake(_ segment: String) -> Bool {
        segment.count >= 15 && segment.allSatisfy(\.isNumber)
    }
}

/// The single send path for Discord REST calls.
///
/// Everything routed through here shares one `DiscordRateLimiter`, so the bucket
/// budget learned by a message send is respected by the next audit-log fetch on
/// the same guild. It also absorbs 429s: callers see either a real response or a
/// thrown error, never a rate-limit status they have to retry themselves.
struct DiscordRESTTransport: Sendable {
    /// How many times a single call will be replayed after a 429 before giving up.
    static let maxRateLimitRetries = 3

    let session: URLSession
    let limiter: DiscordRateLimiter
    var writePermit: DiscordWritePermit? = nil
    /// Optional narrower authority for a caller, checked again on every retry.
    var additionalCheck: (@Sendable () -> Bool)?

    /// Sends `request`, waiting for bucket budget first and retrying through 429s.
    ///
    /// Returns `URLResponse` rather than `HTTPURLResponse` so call sites keep their
    /// existing `as? HTTPURLResponse` checks and status-code error paths unchanged.
    ///
    /// - Parameter reserveSlot: Pass `false` for health probes and diagnostics,
    ///   which should report the live state of the API rather than block on our
    ///   own bookkeeping. Their response headers are still folded back in.
    func perform(
        _ request: URLRequest, reserveSlot: Bool = true,
        canSend: (@Sendable () async -> Bool)? = nil
    ) async throws -> (Data, URLResponse) {
        let permit = ["GET", "HEAD"].contains(request.httpMethod ?? "GET") ? nil : writePermit
        let generation = try permit?.capture()
        let route = DiscordRoute(request: request)
        var attempt = 0

        while true {
            if reserveSlot {
                await limiter.waitTurn(route: route)
            }

            if let canSend, !(await canSend()) { throw CancellationError() }
            if additionalCheck?() == false { throw CancellationError() }
            try Task.checkCancellation()
            let (data, response): (Data, URLResponse)
            if let permit, let generation {
                (data, response) = try await permit.send(request, session: session, generation: generation, additionalCheck: additionalCheck)
            } else {
                (data, response) = try await session.data(for: request)
            }
            guard let http = response as? HTTPURLResponse else {
                throw NSError(
                    domain: "DiscordService",
                    code: -1,
                    userInfo: [
                        NSLocalizedDescriptionKey: "Invalid response",
                        "statusCode": -1,
                        "responseBody": ""
                    ]
                )
            }

            let headers = Self.headerFields(from: http)

            guard http.statusCode == 429 else {
                await limiter.update(route: route, headers: headers)
                return (data, http)
            }

            let delay = await limiter.noteRateLimited(route: route, headers: headers, body: data)
            attempt += 1
            guard attempt <= Self.maxRateLimitRetries, let delay else {
                // Out of retries, or Discord did not tell us how long to wait.
                // Hand the 429 back in the shape callers already expect.
                return (data, http)
            }
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }

    private static func headerFields(from response: HTTPURLResponse) -> [String: String] {
        var result: [String: String] = [:]
        result.reserveCapacity(response.allHeaderFields.count)
        for (key, value) in response.allHeaderFields {
            guard let key = key as? String else { continue }
            result[key] = String(describing: value)
        }
        return result
    }
}
