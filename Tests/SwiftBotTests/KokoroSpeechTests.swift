import AVFoundation
import XCTest
import SwiftUI
@testable import SwiftBot

final class KokoroSpeechTests: XCTestCase {
    func testPackRejectsUnverifiedArchiveAndPreservesOtherData() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let other = root.appendingPathComponent("Other")
        try Data("fixture".utf8).write(to: other)
        let pack = KokoroPack(directory: root.appendingPathComponent("Kokoro"))
        XCTAssertThrowsError(try pack.install(archive: other))
        XCTAssertFalse(pack.ready)
        try FileManager.default.createDirectory(at: pack.directory, withIntermediateDirectories: true)
        XCTAssertFalse(pack.ready)
        try pack.remove()
        XCTAssertEqual(try Data(contentsOf: other), Data("fixture".utf8))
    }

    @MainActor
    func testMissingPackNeverEnablesItself() {
        let pack = KokoroPack(directory: URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let speech = KokoroSpeech(pack: pack, defaults: defaults)
        speech.setEnabled(true)
        XCTAssertFalse(speech.enabled)
        XCTAssertNil(speech.selection(for: "kokoro:af_heart"))
        XCTAssertTrue(speech.options.isEmpty)
        XCTAssertFalse(pack.exists)
    }

    func testSpeechConversion() throws {
        let source = try VoiceTTSSource()
        XCTAssertThrowsError(try source.renderKokoro(Data([0, 1, 2])))
        XCTAssertThrowsError(try source.renderKokoro([Float.nan].withUnsafeBytes { Data($0) }))
        let sine = (0..<2_400).map { Float(sin(Double($0) * 0.15) * 0.4) }
        let output = try source.renderKokoro(sine.withUnsafeBytes { Data($0) })
        XCTAssertEqual(output.buffer.format.sampleRate, 48_000)
        XCTAssertEqual(output.buffer.format.channelCount, 2)
        XCTAssertEqual(output.buffer.frameLength, 4800, accuracy: 2)
        let samples = try XCTUnwrap(output.buffer.floatChannelData?[0])
        for i in 0..<Int(output.buffer.frameLength) {
            XCTAssertEqual(samples[2 * i], samples[2 * i + 1], accuracy: 0.0001)
        }
        _ = try AnnouncerAudioGuardrails.validateAndRepair(output.buffer)
    }

    func testUnavailableRendererRetriesWithSystemVoiceOnlyOnce() async throws {
        let playback = FakeAnnouncementPlayback()
        let service = try VoiceAnnouncementService(playback: playback, renderOverride: { _, id in
            if id == "kokoro:af_heart" { throw VoicePipelineError.timeout }
            guard id?.hasPrefix("com.apple.") == true else { throw VoicePipelineError.audioFormatUnsupported }
            return makeRenderedBuffer()
        })
        await service.setVoice(identifier: "kokoro:af_heart")
        await service.enqueue("One announcement")
        await waitUntil { await service.recentHistory.count == 1 }
        let count = await playback.speakCount
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testLocalModelThroughEmbeddedService() async throws {
        guard let path = ProcessInfo.processInfo.environment["SWIFTBOT_KOKORO_ARCHIVE"] else {
            throw XCTSkip("Set TEST_RUNNER_SWIFTBOT_KOKORO_ARCHIVE to the pinned local archive")
        }
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pack = KokoroPack(directory: root.appendingPathComponent("Kokoro"))
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        try pack.install(archive: URL(fileURLWithPath: path))
        XCTAssertTrue(pack.ready)
        let speech = KokoroSpeech(pack: pack, defaults: defaults)
        XCTAssertFalse(speech.enabled)
        speech.setEnabled(true)
        defer { speech.remove() }
        XCTAssertEqual(speech.options.count, KokoroVoice.voices.count)
        speech.choose("bm_george")
        XCTAssertEqual(speech.selection(for: ""), "bm_george")
        XCTAssertNil(speech.selection(for: "kokoro:unknown"))
        XCTAssertNil(speech.selection(for: "com.apple.voice"))
        let source = try VoiceTTSSource()
        for name in KokoroVoice.voices {
            let data = try await speech.samples(text: "This is a local speech test.", voice: name)
            let pcm = try source.renderKokoro(data)
            let audio = try AnnouncerAudioGuardrails.validateAndRepair(pcm.buffer)
            XCTAssertGreaterThan(audio.buffer.frameLength, 12_000)
        }
        let preview = try await VoiceTTSSource.browserPreview(identifier: "kokoro:bm_george", kokoro: speech)
        let wave = try XCTUnwrap(preview)
        XCTAssertEqual(String(decoding: wave.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertGreaterThan(wave.count, 48_000)
        XCTAssertEqual(wave.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 24, as: UInt32.self) }, 48_000)
        let shortPreview = try await VoiceTTSSource.browserPreview(identifier: "kokoro:bm_george", text: "Hello.", kokoro: speech)
        let short = try XCTUnwrap(shortPreview)
        XCTAssertTrue(short.starts(with: "RIFF".utf8))
        XCTAssertLessThan(short.count, wave.count)
        // Invalidating a live connection must finish pending work exactly once.
        // Start synchronously on the main actor so the request is installed before disable.
        let interrupted = Task.immediate { @MainActor in
            try await speech.samples(text: "Testing interruption", voice: "af_heart")
        }
        speech.setEnabled(false)
        if case .success = await interrupted.result { XCTFail("A disabled voice returned late audio") }
        XCTAssertTrue(pack.ready)
        XCTAssertNil(speech.selection(for: ""))
        XCTAssertTrue(speech.options.isEmpty)
        speech.setEnabled(true)
        // The helper rejects an empty utterance. No model or network fault is needed.
        do {
            _ = try await speech.samples(text: "", voice: "af_heart")
            XCTFail("Expected an invalid render")
        } catch {
            XCTAssertNil(speech.announcementVoice(for: ""))
            XCTAssertNotNil(speech.message)
        }
        speech.remove()
        XCTAssertFalse(pack.exists)
        XCTAssertFalse(KokoroSpeech(pack: pack, defaults: defaults).enabled)
    }

    @MainActor
    func testDownloadAndRemoveOnThisMacOnly() async throws {
        guard ProcessInfo.processInfo.environment["SWIFTBOT_KOKORO_DOWNLOAD"] == "1" else {
            throw XCTSkip("Opt in with TEST_RUNNER_SWIFTBOT_KOKORO_DOWNLOAD=1 to test the official pack download")
        }
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pack = KokoroPack(directory: root.appendingPathComponent("Kokoro"))
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let speech = KokoroSpeech(pack: pack, defaults: defaults)
        try capture(speech, "off")
        speech.install()
        speech.cancelInstall()
        while speech.installing { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(pack.exists)
        speech.install()
        while speech.installing { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(pack.ready, speech.message ?? "Download failed")
        XCTAssertTrue(speech.enabled)
        try capture(speech, "on")
        speech.choose("bf_emma")
        let relaunched = KokoroSpeech(pack: pack, defaults: defaults)
        XCTAssertEqual(relaunched.announcementVoice(for: ""), "bf_emma")
        relaunched.remove()
        XCTAssertFalse(pack.exists)
        XCTAssertNil(relaunched.announcementVoice(for: "kokoro:af_heart"))
    }

    @MainActor
    private func capture(_ speech: KokoroSpeech, _ name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["SWIFTBOT_SPEECH_CAPTURE"] else { return }
        let view = NSHostingView(rootView: SpeechPreferencesView(speech: speech).frame(width: 520, height: 305))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 305), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path + "/" + name + ".png"))
    }
}
