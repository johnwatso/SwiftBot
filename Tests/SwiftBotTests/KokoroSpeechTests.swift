import AVFoundation
import XCTest
import SwiftUI
@testable import SwiftBot

final class KokoroSpeechTests: XCTestCase {
    func testKokoroNamesAndBlending() throws {
        XCTAssertEqual(Set(KokoroVoice.voices).count, 28)
        for name in KokoroVoice.voices {
            XCTAssertEqual(KokoroVoice(name)?.name, name)
        }
        for invalid in ["af_heart~0", "af_heart~151", "af_heart~100", "af_heart~90~80", "af_heart+am_puck",
                        "af_heart+af_heart@50", "af_heart+am_puck@101", "af_heart+../other@50", "af_heart+am_puck@20+af_bella"] {
            XCTAssertNil(KokoroVoice(invalid), invalid)
        }
        let choice = try XCTUnwrap(KokoroVoice("af_heart+am_puck@30~115"))
        XCTAssertEqual(choice.speed, 115)
        let first = [Float](repeating: 1, count: 256)
        let second = [Float](repeating: 0, count: 256)
        XCTAssertNil(choice.blendedStyle(from: [("af_heart", first)]))
        let blended = try XCTUnwrap(choice.blendedStyle(from: [("af_heart", first), ("am_puck", second)]))
        XCTAssertEqual(blended, [Float](repeating: 0.7, count: 256))
    }

    func testMemberVoicesRoundTripAndLegacyDefault() throws {
        let json = Data(#"{"id":"one","name":"Gaming","preferredVoiceIdentifier":"kokoro:bm_fable"}"#.utf8)
        var channel = try JSONDecoder().decode(AnnouncerVoiceChannelConfig.self, from: json)
        XCTAssertTrue(channel.memberVoices.isEmpty)
        channel.memberVoices["123"] = "kokoro:af_nicole+am_puck@40~110"
        let saved = try JSONEncoder().encode(channel)
        let restored = try JSONDecoder().decode(AnnouncerVoiceChannelConfig.self, from: saved)
        XCTAssertEqual(restored.memberVoices, channel.memberVoices)
        XCTAssertEqual(restored.preferredVoiceIdentifier, "kokoro:bm_fable")
    }

    func testCustomVoiceRenameAndRemovalPreserveAssignments() throws {
        let legacy = try JSONDecoder().decode(VoiceSettings.self, from: Data("{}".utf8))
        XCTAssertTrue(legacy.customVoices.isEmpty)
        let id = "kokoro:af_nicole+am_puck@40~110"
        var source = BotSettings()
        source.voice.preferredVoiceIdentifier = id
        source.voice.announcerConfigs = [
            .init(id: "lounge", name: "Lounge", preferredVoiceIdentifier: id, memberVoices: ["123": id])
        ]
        try source.voice.editCustomVoice(.init(action: .save, voiceID: id, name: "  Night shift  "))
        let encoder = JSONEncoder()
        let shared = try MeshBotConfiguration.sharedData(from: encoder.encode(source))
        let merged = try MeshBotConfiguration.mergingSharedData(shared, into: encoder.encode(BotSettings()))
        var destination = try JSONDecoder().decode(BotSettings.self, from: merged).voice
        XCTAssertEqual(destination.customVoices, [id: "Night shift"])
        XCTAssertTrue(destination.preferredVoiceIdentifier.isEmpty)
        try destination.editCustomVoice(.init(action: .save, voiceID: id, name: "After hours", previousName: "Night shift"))
        try destination.editCustomVoice(.init(action: .remove, voiceID: id, previousName: "After hours"))
        XCTAssertTrue(destination.customVoices.isEmpty)
        XCTAssertEqual(destination.announcerConfigs.first?.preferredVoiceIdentifier, id)
        XCTAssertEqual(destination.announcerConfigs.first?.memberVoices["123"], id)
    }

    func testUpdatingActiveVoicePreservesLegacyDataAndRejectsStaleSelections() throws {
        let old = "kokoro:af_nicole+am_puck@40~110"
        let new = "kokoro:af_heart+bm_lewis@50~115"
        let other = "kokoro:af_nicole+am_puck@40"
        var settings = VoiceSettings()
        settings.preferredVoiceIdentifier = old
        settings.announcerConfigs = [
            .init(id: "1", name: "Lounge", preferredVoiceIdentifier: old, memberVoices: ["1": old, "2": other]),
            .init(id: "2", name: "Games", memberVoices: ["3": old], enabled: false),
            .init(id: "3", name: "Music", preferredVoiceIdentifier: other)
        ]
        try settings.editCustomVoice(.init(action: .save, voiceID: old, name: "Night"))
        try settings.editCustomVoice(.init(action: .save, voiceID: other, name: "Day"))
        let before = settings
        for replacement in [old, other, "kokoro:af_nicole", "bad"] {
            XCTAssertThrowsError(try settings.editCustomVoice(.init(action: .update, voiceID: old,
                previousName: "Night", replacementID: replacement)))
            XCTAssertEqual(settings, before)
        }
        try settings.checkVoiceLinks([old: "Night"])
        let edit = AnnouncerCustomVoiceEdit(action: .update, voiceID: old, previousName: "Night", replacementID: new)
        try settings.editCustomVoice(edit)
        XCTAssertThrowsError(try settings.editCustomVoice(edit))
        XCTAssertThrowsError(try settings.checkVoiceLinks([old: "Night"]))
        try settings.checkVoiceLinks([new: "Night", other: "Day"])
        let saved = try JSONDecoder().decode(VoiceSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(saved.customVoices, [new: "Night", other: "Day"])
        XCTAssertEqual(saved.preferredVoiceIdentifier, new)
        XCTAssertEqual(saved.announcerConfigs, before.announcerConfigs)
        try settings.editCustomVoice(.init(action: .update, voiceID: other, previousName: "Day", replacementID: old))
        XCTAssertEqual(settings.preferredVoiceIdentifier, new, "Editing an inactive blend must not switch voices")
    }

    func testCustomVoiceRejectsInvalidBlendsAndConflicts() throws {
        var settings = VoiceSettings()
        let id = "kokoro:af_nicole+am_puck@40"
        for invalid in ["af_nicole", "kokoro:af_nicole", "kokoro:af_nicole+am_puck@100", id + "~500", "kokoro:af_other+am_puck@40"] {
            XCTAssertThrowsError(try settings.editCustomVoice(.init(action: .save, voiceID: invalid, name: "Invalid")))
        }
        for name in [" ", "Two\nlines", String(repeating: "A", count: 49)] {
            XCTAssertThrowsError(try settings.editCustomVoice(.init(action: .save, voiceID: id, name: name)))
        }
        try settings.editCustomVoice(.init(action: .save, voiceID: id, name: "Lounge"))
        try settings.editCustomVoice(.init(action: .save, voiceID: id + "~110", name: "Faster"))
        XCTAssertThrowsError(try settings.editCustomVoice(.init(action: .save, voiceID: id + "~90", name: "LOUNGE")))
        XCTAssertThrowsError(try settings.editCustomVoice(.init(action: .remove, voiceID: id, previousName: "Stale")))
        XCTAssertEqual(settings.customVoices, [id: "Lounge", id + "~110": "Faster"])
    }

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
        let speech = KokoroSpeech(pack: pack, defaults: defaults, idleDelay: .milliseconds(150))
        XCTAssertFalse(speech.enabled)
        speech.setEnabled(true)
        defer { speech.remove() }
        XCTAssertEqual(speech.options.count, KokoroVoice.voices.count)
        speech.choose("bm_george")
        XCTAssertEqual(speech.selection(for: ""), "bm_george")
        XCTAssertNil(speech.selection(for: "kokoro:unknown"))
        XCTAssertNil(speech.selection(for: "com.apple.voice"))
        let source = try VoiceTTSSource()
        speech.setVoiceSessionActive(true)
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
        let mix = "af_nicole+am_puck@40"
        speech.choose(mix + "~120")
        XCTAssertEqual(speech.selection(for: ""), mix + "~120")
        let slow = try await VoiceTTSSource.browserPreview(identifier: "kokoro:" + mix + "~85", kokoro: speech)
        let fast = try await VoiceTTSSource.browserPreview(identifier: "", kokoro: speech)
        XCTAssertGreaterThan(try XCTUnwrap(slow).count, try XCTUnwrap(fast).count)
        if let path = ProcessInfo.processInfo.environment["SWIFTBOT_SPEECH_CAPTURE"] {
            for (label, voice) in [("Nicole", "af_nicole"), ("Puck", "am_puck"), ("Nicole-Puck", mix)] {
                let sample = try await VoiceTTSSource.browserPreview(identifier: "kokoro:" + voice, kokoro: speech)
                try XCTUnwrap(sample).write(to: URL(fileURLWithPath: path).appendingPathComponent(label + ".wav"))
            }
            try capture(speech, "blend")
        }
        let helper = try XCTUnwrap(speech.helperProcessID)
        XCTAssertGreaterThan(helper, 0)
        if ProcessInfo.processInfo.environment["SWIFTBOT_KOKORO_IDLE_CHECK"] == "1" {
            try await Task.sleep(for: .seconds(125))
            let start = ContinuousClock.now
            _ = try await speech.samples(text: "Hello.", voice: "bm_george")
            print("Kokoro render after 125 seconds of silence took \(start.duration(to: .now))")
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(speech.helperProcessID, helper, "Silence must not unload a voice session")
        speech.setVoiceSessionActive(false)
        speech.setVoiceSessionActive(true)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(speech.helperProcessID, helper, "Rejoining cancels a pending idle release")
        speech.setVoiceSessionActive(false)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertNil(speech.helperProcessID)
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
