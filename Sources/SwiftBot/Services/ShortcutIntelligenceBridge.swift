import AppKit
import Foundation

/// Runs SwiftBot's bundled Shortcuts workflows as a system-owned bridge to the
/// Apple Intelligence Cloud model. Results return through Apple's documented
/// x-callback-url flow because the macOS 27 command-line runner can leave its
/// background runner alive after a successful Use Model action.
actor ShortcutIntelligenceBridge {
    static let shared = ShortcutIntelligenceBridge()

    enum Profile: String, CaseIterable, Sendable, Hashable, Identifiable {
        case gamingPatch
        case softwareUpdate
        case generalPatch

        var id: String { rawValue }

        var shortcutName: String {
            switch self {
            case .gamingPatch: "SwiftBot Gaming Patch Update v2"
            case .softwareUpdate: "SwiftBot Software Update v2"
            case .generalPatch: "SwiftBot General Patch v2"
            }
        }

        var title: String {
            switch self {
            case .gamingPatch: "Gaming Patch Update"
            case .softwareUpdate: "Software Update"
            case .generalPatch: "General Patch"
            }
        }

        var detail: String {
            switch self {
            case .gamingPatch:
                "Balance, gameplay, modes, progression, fixes, and regressions."
            case .softwareUpdate:
                "Drivers, operating systems, apps, compatibility, security, and upgrade advice."
            case .generalPatch:
                "User-visible changes, breaking behaviour, migrations, fixes, and known issues."
            }
        }

        var symbolName: String {
            switch self {
            case .gamingPatch: "gamecontroller.fill"
            case .softwareUpdate: "gearshape.2.fill"
            case .generalPatch: "doc.text.fill"
            }
        }
    }

    struct Status: Sendable, Equatable {
        let isSupported: Bool
        let installedProfiles: Set<Profile>
        let readyProfiles: Set<Profile>

        var isInstalled: Bool { installedProfiles.count == Profile.allCases.count }
        var isReady: Bool { readyProfiles.count == Profile.allCases.count }
        var nextMissingProfile: Profile? {
            Profile.allCases.first { !installedProfiles.contains($0) }
        }

        var detail: String {
            if !isSupported { return "Requires macOS 27 or later." }
            if !isInstalled {
                return "Add SwiftBot’s three signed Shortcuts (\(installedProfiles.count)/\(Profile.allCases.count) installed)."
            }
            if !isReady {
                return "Installed. Test each Shortcut once to approve unattended access (\(readyProfiles.count)/\(Profile.allCases.count) ready)."
            }
            return "All three Shortcuts are ready for unattended Private Cloud Compute summaries."
        }
    }

    enum BridgeError: Error, LocalizedError {
        case unsupported
        case shortcutNotInstalled(Profile)
        case bundledShortcutMissing(Profile)
        case installationNotConfirmed(Profile)
        case launchFailed(String)
        case requestInProgress
        case timedOut
        case cancelled
        case executionFailed(String)
        case emptyResponse

        var errorDescription: String? {
            switch self {
            case .unsupported:
                return "SwiftBot's Apple Intelligence Shortcuts require macOS 27 or later."
            case .shortcutNotInstalled(let profile):
                return "The \(profile.shortcutName) Shortcut is not installed."
            case .bundledShortcutMissing(let profile):
                return "SwiftBot's bundled \(profile.title) Shortcut could not be found."
            case .installationNotConfirmed(let profile):
                return "\(profile.title) was not added within five minutes. You can restart setup to try again."
            case .launchFailed(let message):
                return "The Shortcuts runner could not start: \(message)"
            case .requestInProgress:
                return "Another Private Cloud Compute summary is already running."
            case .timedOut:
                return "The Private Cloud Compute request timed out."
            case .cancelled:
                return "The Private Cloud Compute request was cancelled."
            case .executionFailed(let message):
                return message.isEmpty ? "The shortcut failed." : "The shortcut failed: \(message)"
            case .emptyResponse:
                return "The shortcut returned no text."
            }
        }
    }

    struct CommandResult: Sendable {
        let terminationStatus: Int32
        let standardOutput: String
        let standardError: String
        let timedOut: Bool
    }

    // Older workflows dropped the notes. Never reuse their authorization check.
    private static let readinessRevision = 3
    private static let errorPrefix = "SWIFTBOT_BRIDGE_ERROR:"
    private static let maximumPromptCharacters = 60_000
    private static let maximumResponseCharacters = 16_000
    private let defaults: UserDefaults
    private var pendingRequest: PendingRequest?

    private struct PendingRequest {
        let id: String
        let continuation: CheckedContinuation<String, Error>
        var timeoutTask: Task<Void, Never>?
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func status() async -> Status {
        let supported = Self.isSupported
        guard supported else {
            return Status(isSupported: false, installedProfiles: [], readyProfiles: [])
        }
        let installed = await installedProfiles()
        let ready = Set(installed.filter {
            defaults.integer(forKey: Self.readinessKey(for: $0)) == Self.readinessRevision
        })
        return Status(isSupported: true, installedProfiles: installed, readyProfiles: ready)
    }

    /// Opens the signed shortcut in Shortcuts. Apple intentionally requires the
    /// user to review and add it; SwiftBot never edits the user's library.
    func openInstaller(for profile: Profile) async throws {
        guard Self.isSupported else { throw BridgeError.unsupported }
        guard let url = Self.bundledShortcutURL(for: profile) else {
            throw BridgeError.bundledShortcutMissing(profile)
        }
        let opened = await MainActor.run { NSWorkspace.shared.open(url) }
        guard opened else { throw BridgeError.launchFailed("Shortcuts did not open the installer.") }
    }

    /// Runs a small Cloud-model request. The first run is where macOS can ask
    /// the user to allow model access; a successful response marks this bridge
    /// ready for later headless runs.
    @discardableResult
    func testAndAuthorize(profile: Profile) async throws -> String {
        // A disconnected Shortcut Input can still yield convincing, unrelated prose.
        let prompt = "Juniperfall 1.2.3 restores offline saves in Juniperfall and fixes a crash on startup."
        let reply = try await generate(prompt: prompt, profile: profile, timeout: 90)
        guard Self.matchesTestNotes(reply) else {
            throw BridgeError.executionFailed("The summary omitted the test product. Check the Shortcut Input and retry.")
        }
        defaults.set(Self.readinessRevision, forKey: Self.readinessKey(for: profile))
        return "\(profile.title) is ready."
    }

    nonisolated static func matchesTestNotes(_ reply: String) -> Bool {
        reply.localizedCaseInsensitiveContains("Juniperfall")
    }

    func generate(
        prompt: String,
        profile: Profile,
        timeout: TimeInterval = 120
    ) async throws -> String {
        guard Self.isSupported else { throw BridgeError.unsupported }
        let installed = await installedProfiles()
        try Task.checkCancellation()
        guard installed.contains(profile) else {
            throw BridgeError.shortcutNotInstalled(profile)
        }
        guard pendingRequest == nil else { throw BridgeError.requestInProgress }

        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw BridgeError.emptyResponse }
        let boundedPrompt = String(trimmed.prefix(Self.maximumPromptCharacters))
        let requestID = UUID().uuidString
        guard let runURL = Self.runURL(prompt: boundedPrompt, requestID: requestID, profile: profile) else {
            throw BridgeError.launchFailed("Could not construct the Shortcuts request URL.")
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pendingRequest = PendingRequest(
                    id: requestID,
                    continuation: continuation,
                    timeoutTask: nil
                )
                pendingRequest?.timeoutTask = Task { [weak self] in
                    let nanoseconds = UInt64(max(1, timeout) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: nanoseconds)
                    guard !Task.isCancelled else { return }
                    await self?.finish(requestID: requestID, result: .failure(BridgeError.timedOut))
                }

                Task { [weak self] in
                    let opened = await MainActor.run { NSWorkspace.shared.open(runURL) }
                    guard !opened else { return }
                    await self?.finish(
                        requestID: requestID,
                        result: .failure(BridgeError.launchFailed("Shortcuts did not accept the request."))
                    )
                }
            }
        } onCancel: {
            Task { [weak self] in
                await self?.finish(requestID: requestID, result: .failure(BridgeError.cancelled))
            }
        }
    }

    /// Receives the result appended by Shortcuts to SwiftBot's x-callback URL.
    /// Unknown or stale request IDs are ignored so external URLs cannot satisfy
    /// a different generation request.
    func handleCallback(_ url: URL) {
        guard url.scheme == "swiftbot",
              url.host == "intelligence-bridge",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let requestID = components.queryItems?.first(where: { $0.name == "request" })?.value,
              pendingRequest?.id == requestID else { return }

        switch url.path {
        case "/success":
            let raw = components.queryItems?.first(where: { $0.name == "result" })?.value ?? ""
            let response = String(raw.prefix(Self.maximumResponseCharacters))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !response.isEmpty else {
                finish(requestID: requestID, result: .failure(BridgeError.emptyResponse))
                return
            }
            if response.hasPrefix(Self.errorPrefix) {
                let message = response
                    .dropFirst(Self.errorPrefix.count)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                finish(
                    requestID: requestID,
                    result: .failure(BridgeError.executionFailed(message))
                )
                return
            }
            finish(requestID: requestID, result: .success(response))
        case "/error":
            let message = components.queryItems?
                .first(where: { $0.name == "errorMessage" })?.value ?? ""
            finish(requestID: requestID, result: .failure(BridgeError.executionFailed(message)))
        case "/cancel":
            finish(requestID: requestID, result: .failure(BridgeError.cancelled))
        default:
            break
        }
    }

    private func finish(requestID: String, result: Result<String, Error>) {
        guard let request = pendingRequest, request.id == requestID else { return }
        pendingRequest = nil
        request.timeoutTask?.cancel()
        request.continuation.resume(with: result)
    }

    private func installedProfiles() async -> Set<Profile> {
        guard let result = try? await Self.runCommand(arguments: ["list"], timeout: 10),
              !result.timedOut,
              result.terminationStatus == 0 else {
            return []
        }
        let names = Set(result.standardOutput
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        return Set(Profile.allCases.filter { names.contains($0.shortcutName) })
    }

    private nonisolated static var isSupported: Bool {
        if #available(macOS 27.0, *) { return true }
        return false
    }

    private nonisolated static func readinessKey(for profile: Profile) -> String {
        "swiftbot.intelligenceBridge.\(profile.rawValue).readinessRevision"
    }

    private nonisolated static func bundledShortcutURL(for profile: Profile) -> URL? {
        Bundle.main.url(
            forResource: profile.shortcutName,
            withExtension: "shortcut",
            subdirectory: "Shortcuts"
        )
    }

    private nonisolated static func runURL(
        prompt: String,
        requestID: String,
        profile: Profile
    ) -> URL? {
        func callbackURL(path: String) -> String? {
            var callback = URLComponents()
            callback.scheme = "swiftbot"
            callback.host = "intelligence-bridge"
            callback.path = path
            callback.queryItems = [URLQueryItem(name: "request", value: requestID)]
            return callback.url?.absoluteString
        }

        guard let success = callbackURL(path: "/success"),
              let error = callbackURL(path: "/error"),
              let cancel = callbackURL(path: "/cancel") else { return nil }

        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "x-callback-url"
        components.path = "/run-shortcut"
        components.queryItems = [
            URLQueryItem(name: "name", value: profile.shortcutName),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: prompt),
            URLQueryItem(name: "x-success", value: success),
            URLQueryItem(name: "x-error", value: error),
            URLQueryItem(name: "x-cancel", value: cancel)
        ]
        return components.url
    }

    nonisolated static func runCommand(
        arguments: [String],
        timeout: TimeInterval,
        executable: URL = URL(fileURLWithPath: "/usr/bin/shortcuts")
    ) async throws -> CommandResult {
        try Task.checkCancellation()
        let execution = ShortcutProcessExecution()
        let result = try await withTaskCancellationHandler {
            try await execution.run(executable: executable, arguments: arguments, timeout: timeout)
        } onCancel: {
            execution.cancel()
        }
        try Task.checkCancellation()
        return result
    }
}

/// All Process access, output collection, and continuation state are confined
/// to one serial queue. Both pipes are nonblocking so a burst on either one
/// cannot stall progress on the other or prevent cancellation.
private final class ShortcutProcessExecution: @unchecked Sendable {
    private typealias CommandResult = ShortcutIntelligenceBridge.CommandResult
    private let queue = DispatchQueue(label: "com.swiftbot.shortcuts.list", qos: .utility)
    private let process = Process()
    private let output = Pipe()
    private let errors = Pipe()
    private var sources: [ObjectIdentifier: DispatchSourceRead] = [:]
    private var stdout = Data()
    private var stderr = Data()
    private var continuation: CheckedContinuation<CommandResult, Error>?
    private var cancelled = false
    private var timedOut = false

    func run(executable: URL, arguments: [String], timeout: TimeInterval) async throws -> ShortcutIntelligenceBridge.CommandResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard !cancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.continuation = continuation
                process.executableURL = executable
                process.arguments = arguments
                process.standardOutput = output
                process.standardError = errors
                process.standardInput = FileHandle.nullDevice
                process.terminationHandler = { [self] _ in queue.async { self.finish() } }
                do {
                    try monitor(output)
                    try monitor(errors)
                    try process.run()
                } catch {
                    cleanUp()
                    continuation.resume(throwing: ShortcutIntelligenceBridge.BridgeError.launchFailed(error.localizedDescription))
                    return
                }
                queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    self?.stop(timeout: true)
                }
            }
        }
    }

    private func monitor(_ pipe: Pipe) throws {
        let reader = pipe.fileHandleForReading
        let descriptor = reader.fileDescriptor
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.drain(pipe) }
        source.setCancelHandler { reader.closeFile() }
        sources[ObjectIdentifier(pipe)] = source
        source.resume()
    }

    private func drain(_ pipe: Pipe) {
        let key = ObjectIdentifier(pipe)
        guard sources[key] != nil else { return }
        var bytes = [UInt8](repeating: 0, count: 16_384)
        let descriptor = pipe.fileHandleForReading.fileDescriptor
        // Limit work per event so continuous output cannot starve the timer.
        for _ in 0..<64 {
            let count = Darwin.read(descriptor, &bytes, bytes.count)
            if count < 0, errno == EINTR { continue }
            if count == 0 { sources.removeValue(forKey: key)?.cancel() }
            guard count > 0 else { break }
            if pipe === output {
                stdout.append(contentsOf: bytes.prefix(count))
            } else {
                stderr.append(contentsOf: bytes.prefix(count))
            }
        }
    }

    func cancel() {
        queue.async { [self] in
            cancelled = true
            stop(timeout: false)
        }
    }

    private func stop(timeout: Bool) {
        guard continuation != nil, process.isRunning else { return }
        timedOut = timedOut || timeout
        process.terminate()
        queue.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in
            guard let self, continuation != nil, process.isRunning else { return }
            kill(process.processIdentifier, SIGKILL)
        }
    }

    private func cleanUp() {
        process.terminationHandler = nil
        sources.values.forEach { $0.cancel() }
        sources.removeAll()
        continuation = nil
    }

    private func finish() {
        guard let continuation else { return }
        // Child exit can be delivered before the final readability events.
        // Drain only bytes already available, never wait for a descendant's EOF.
        drain(output)
        drain(errors)
        let result = CommandResult(
            terminationStatus: process.terminationStatus,
            standardOutput: String(data: stdout, encoding: .utf8) ?? "",
            standardError: String(data: stderr, encoding: .utf8) ?? "",
            timedOut: timedOut
        )
        cleanUp()
        continuation.resume(returning: result)
    }
}
