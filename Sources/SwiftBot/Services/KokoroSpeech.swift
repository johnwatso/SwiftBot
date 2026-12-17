import AVFoundation
import Combine
import CryptoKit
import Foundation

/// Only the Mac owner can install the pack. Model files never enter BotSettings or SwiftMesh.
struct KokoroPack: Sendable {
    static let download = URL(string: "https://github.com/Jud/kokoro-coreml/releases/download/models-2026-03-23/kokoro-models.tar.gz")!
    static let digest = "0d24bbf80526456bd8640f9f484cd1c333aee8a936e618ac44e619eafb79aec9"
    let directory: URL

    var exists: Bool { FileManager.default.fileExists(atPath: directory.path) }
    var ready: Bool {
        guard exists, (try? String(contentsOf: directory.appendingPathComponent(".receipt"), encoding: .utf8)) == Self.digest else { return false }
        return Self.requiredFiles.allSatisfy {
            FileManager.default.isReadableFile(atPath: directory.appendingPathComponent($0).path)
        }
    }

    private static let requiredFiles = ["kokoro_frontend.mlmodelc/weights/weight.bin", "kokoro_backend.mlmodelc/weights/weight.bin"]
        + KokoroVoice.voices.map { "voices/\($0).bin" }

    func install(archive: URL) throws {
        let files = FileManager.default
        let bytes = try Data(contentsOf: archive, options: .mappedIfSafe)
        guard bytes.count == 103_394_124,
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == Self.digest else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try Task.checkCancellation()
        let parent = directory.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".install-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: staging) }

        // Extract only the pinned, verified archive. No shell, remote filenames or "latest" lookup.
        let unpack = Process()
        unpack.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        unpack.arguments = ["-xzf", archive.path, "-C", staging.path]
        try unpack.run()
        unpack.waitUntilExit()
        guard unpack.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        try Self.digest.write(to: staging.appendingPathComponent(".receipt"), atomically: true, encoding: .utf8)
        guard KokoroPack(directory: staging).ready else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        try files.moveItem(at: staging, to: directory)
    }

    func remove() throws {
        if exists { try FileManager.default.removeItem(at: directory) }
    }
}

/// Owns only local settings and XPC lifetimes. Inference runs in SwiftBotSpeech.
@MainActor
final class KokoroSpeech: ObservableObject {
    static let shared = KokoroSpeech(pack: KokoroPack(directory: URL.applicationSupportDirectory
        .appending(path: "SwiftBot/Speech/Kokoro", directoryHint: .isDirectory)))
    private let pack: KokoroPack
    private let defaults: UserDefaults
    private static let enabledKey = "swiftbot.kokoro.enabled"
    private static let voiceKey = "swiftbot.kokoro.voice"
    @Published private(set) var installed: Bool
    @Published private(set) var enabled: Bool
    @Published private(set) var needsRemoval: Bool
    @Published private(set) var installing = false
    @Published private(set) var message: String?
    @Published private(set) var defaultVoice: String
    private var installation: Task<Void, Never>?
    private var connection: NSXPCConnection?
    private var idle: Task<Void, Never>?
    private var voiceSessionActive = false
    private let idleDelay: Duration
    var helperProcessID: pid_t? { connection?.processIdentifier }
    private var retryAfter: ContinuousClock.Instant?
    private var pending: [UUID: CheckedContinuation<Data, Error>] = [:]

    init(pack: KokoroPack, defaults: UserDefaults = .standard, idleDelay: Duration = .seconds(120)) {
        self.idleDelay = idleDelay
        self.pack = pack
        self.defaults = defaults
        let ready = pack.ready
        installed = ready
        needsRemoval = !ready && pack.exists
        enabled = ready && defaults.bool(forKey: Self.enabledKey)
        let saved = defaults.string(forKey: Self.voiceKey) ?? ""
        defaultVoice = KokoroVoice(saved) != nil ? saved : "af_heart"
    }

    var options: [(identifier: String, label: String)] {
        guard enabled else { return [] }
        return KokoroVoice.voices.map { (KokoroVoice.prefix + $0, KokoroVoice.label($0)) }
    }

    func choose(_ voice: String) {
        guard KokoroVoice(voice) != nil else { return }
        defaultVoice = voice
        defaults.set(voice, forKey: Self.voiceKey)
    }

    func setEnabled(_ value: Bool) {
        enabled = value && installed
        defaults.set(enabled, forKey: Self.enabledKey)
        retryAfter = nil
        message = nil
        if !enabled { close() }
    }

    func install() {
        guard !installed, !installing, !needsRemoval else { return }
        installing = true
        message = nil
        installation = Task {
            defer { installing = false; installation = nil }
            do {
                let (archive, response) = try await URLSession.shared.download(from: KokoroPack.download)
                defer { try? FileManager.default.removeItem(at: archive) }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let worker = Task.detached(priority: .utility) { [pack] in try pack.install(archive: archive) }
                try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                installed = true
                setEnabled(!Task.isCancelled)
            } catch {
                needsRemoval = pack.exists
                if !Task.isCancelled {
                    message = "Couldn’t install the verified voice pack. Check your connection and free space, then try again."
                }
            }
        }
    }

    func cancelInstall() { installation?.cancel() }

    func remove() {
        guard !installing else { return }
        setEnabled(false)
        do {
            try pack.remove()
            installed = false
            needsRemoval = false
            message = nil
        } catch {
            installed = pack.ready
            needsRemoval = !installed && pack.exists
            message = "Couldn’t remove the voice pack. Check permissions and try again."
        }
    }

    /// Returns nil when the existing system voice should handle this read.
    func selection(for identifier: String) -> String? {
        guard enabled else { return nil }
        if identifier.isEmpty { return defaultVoice }
        guard identifier.hasPrefix(KokoroVoice.prefix) else { return nil }
        let name = String(identifier.dropFirst(KokoroVoice.prefix.count))
        return KokoroVoice(name) != nil ? name : nil
    }

    func announcementVoice(for identifier: String) -> String? {
        if let retryAfter, retryAfter > .now { return nil }
        return selection(for: identifier)
    }

    private func recordFailure() {
        retryAfter = .now.advanced(by: .seconds(60))
        message = "Kokoro couldn’t generate speech. Announcer will use a system voice for a minute. Preview a voice in the Announcer WebUI to retry now."
    }

    func samples(text: String, voice: String) async throws -> Data {
        guard enabled, KokoroVoice(voice) != nil, pending.count < 2 else {
            throw VoicePipelineError.audioRenderInvalid("Kokoro unavailable")
        }
        try Task.checkCancellation()
        idle?.cancel()
        let id = UUID()
        let deadline = Task {
            try await Task.sleep(for: .seconds(25))
            if pending[id] != nil {
                recordFailure()
                close()
            }
        }
        defer { deadline.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                let service = connection ?? open()
                // NSXPC calls both blocks on its own queue, including on invalidate().
                // Explicit Sendable prevents implicit MainActor isolation at block entry.
                let proxy = service.remoteObjectProxyWithErrorHandler { @Sendable [weak self] _ in
                    Task { @MainActor in self?.complete(id, data: nil) }
                }
                guard let remote = proxy as? KokoroProtocol else { return complete(id, data: nil) }
                remote.render(text, voice: voice, directory: pack.directory) { @Sendable [weak self] data in
                    Task { @MainActor in self?.complete(id, data: data) }
                }
            }
        } onCancel: {
            Task { @MainActor in
                guard let request = self.pending.removeValue(forKey: id) else { return }
                request.resume(throwing: CancellationError())
                if self.pending.isEmpty { self.close() }
            }
        }
    }

    private func open() -> NSXPCConnection {
        let service = NSXPCConnection(serviceName: "com.example.swiftbot.speech")
        service.remoteObjectInterface = NSXPCInterface(with: KokoroProtocol.self)
        service.resume()
        connection = service
        return service
    }

    private func complete(_ id: UUID, data: Data?) {
        guard let request = pending.removeValue(forKey: id) else { return }
        guard let data, !data.isEmpty else {
            recordFailure()
            request.resume(throwing: VoicePipelineError.audioRenderInvalid("Kokoro synthesis failed"))
            if pending.isEmpty { close() }
            return
        }
        retryAfter = nil
        message = nil
        request.resume(returning: data)
        scheduleIdleRelease()
    }

    // Keep the existing helper (and its Core ML engine) across silence and
    // reconnects. Leaving voice restores normal idle cleanup for previews.
    func setVoiceSessionActive(_ active: Bool) {
        voiceSessionActive = active
        scheduleIdleRelease()
    }

    private func scheduleIdleRelease() {
        idle?.cancel()
        idle = nil
        guard !voiceSessionActive, pending.isEmpty, connection != nil else { return }
        idle = Task { [weak self, idleDelay] in
            do { try await Task.sleep(for: idleDelay) } catch { return }
            guard let self, !Task.isCancelled, !voiceSessionActive, pending.isEmpty else { return }
            close()
        }
    }

    private func close() {
        idle?.cancel()
        connection?.invalidate()
        connection = nil
        let requests = pending.values
        pending.removeAll()
        for request in requests {
            request.resume(throwing: VoicePipelineError.audioRenderInvalid("Kokoro service stopped"))
        }
    }
}
