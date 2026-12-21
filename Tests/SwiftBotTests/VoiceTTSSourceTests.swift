import AVFoundation
import XCTest
@testable import SwiftBot

final class VoiceTTSSourceTests: XCTestCase {
    func testPreviewRejectsAudioLongerThanFifteenSeconds() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 720_001))
        buffer.frameLength = buffer.frameCapacity
        XCTAssertThrowsError(try VoiceTTSSource.previewWAV(buffer)) { error in
            XCTAssertEqual(error as? VoiceTTSSource.PreviewError, .tooLong)
        }
    }

    /// Stand-in for an installed voice. `AVSpeechSynthesisVoice` can't be
    /// constructed with arbitrary identifiers, so voice selection is tested
    /// through the `from:` seams against whatever the host actually has.
    private func installedEnglishVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
    }

    // MARK: - Fallback voice

    /// The fallback exists to survive the selected engine failing. It used to
    /// be resolved with `preferredEnglishVoice()`, which returns the selected
    /// voice on a default configuration — so the retry re-entered the engine
    /// that had just failed and did nothing. A crashed third-party voice
    /// extension took every subsequent read down with it.
    func testFallbackVoiceIsNeverTheSelectedVoice() throws {
        let voices = installedEnglishVoices()
        try XCTSkipIf(voices.count < 2, "needs at least two installed English voices")

        for selected in voices {
            let fallback = VoiceTTSSource.fallbackEnglishVoice(
                from: voices,
                excluding: selected.identifier
            )
            XCTAssertNotNil(fallback)
            XCTAssertNotEqual(fallback?.identifier, selected.identifier)
        }
    }

    /// Third-party voices ship as separate app extensions that can crash on
    /// their own; Apple's are in-process assets. The fallback must prefer a
    /// system voice so it stays available when the extension is the problem.
    func testFallbackVoicePrefersASystemVoice() throws {
        let voices = installedEnglishVoices()
        let systemVoices = voices.filter(VoiceTTSSource.isSystemVoice)
        try XCTSkipIf(systemVoices.isEmpty, "needs at least one installed Apple English voice")

        let fallback = VoiceTTSSource.fallbackEnglishVoice(from: voices, excluding: nil)
        let resolved = try XCTUnwrap(fallback)
        XCTAssertTrue(VoiceTTSSource.isSystemVoice(resolved), "fallback resolved to \(resolved.identifier)")
    }

    /// Excluding the only system voice must still yield *something* other than
    /// the failed selection rather than giving up.
    func testFallbackVoiceFallsBackToANonSystemVoiceWhenItMust() throws {
        let voices = installedEnglishVoices()
        let systemVoices = voices.filter(VoiceTTSSource.isSystemVoice)
        try XCTSkipIf(voices.count == systemVoices.count, "needs at least one third-party English voice")

        let onlyThirdParty = voices.filter { !VoiceTTSSource.isSystemVoice($0) }
        let fallback = VoiceTTSSource.fallbackEnglishVoice(
            from: onlyThirdParty,
            excluding: onlyThirdParty[0].identifier
        )
        if onlyThirdParty.count > 1 {
            XCTAssertNotNil(fallback)
            XCTAssertNotEqual(fallback?.identifier, onlyThirdParty[0].identifier)
        } else {
            XCTAssertNil(fallback)
        }
    }

    func testSystemVoiceDetection() {
        for voice in installedEnglishVoices() {
            XCTAssertEqual(
                VoiceTTSSource.isSystemVoice(voice),
                voice.identifier.hasPrefix("com.apple."),
                "unexpected classification for \(voice.identifier)"
            )
        }
    }

    // MARK: - Render lifecycle

    /// Every render used to strand its `AVSpeechSynthesizer` in a reference
    /// cycle (synthesizer -> write callback -> collector -> completion closure
    /// -> session -> synthesizer), leaking the synthesizer and every buffer it
    /// had rendered for the life of the process. Measured at ~1.3 MB per
    /// announcement, which degrades the speech engine over a long session.
    func testRepeatedRendersDoNotGrowTheFootprint() async throws {
        let source = try VoiceTTSSource()
        // Deliberately not `preferredEnglishVoice()`: that ranks third-party
        // voices first, and those are separate app extensions that can take
        // the test host down with them when they misbehave. The cycle under
        // test is in this file's own object graph, so any voice exercises it —
        // pick an in-process Apple one and keep the test deterministic.
        let voice = try XCTUnwrap(
            VoiceTTSSource.fallbackEnglishVoice(excluding: nil),
            "needs an installed Apple English voice"
        )
        try XCTSkipUnless(VoiceTTSSource.isSystemVoice(voice), "no Apple English voice installed")

        // Warm the engine so first-render asset loading isn't counted.
        for _ in 0..<3 {
            _ = try? await source.render(text: "warm up", voice: voice)
        }

        // ASan quarantines freed buffers, so the process footprint includes
        // memory no longer owned by the renderer. Count live allocations in
        // that runtime and retain the physical footprint check elsewhere.
        let liveBytes = try sanitizerAllocationCounter()
        let baselineFootprint = footprintBytes()
        let before = liveBytes?() ?? baselineFootprint
        for index in 0..<12 {
            _ = try? await source.render(text: "announcement number \(index)", voice: voice)
        }
        let finalFootprint = footprintBytes()
        let after = liveBytes?() ?? finalFootprint
        XCTAssertGreaterThan(before, 0)
        XCTAssertGreaterThan(after, 0)

        let growthPerRender = (Int64(after) - Int64(before)) / 12
        if liveBytes != nil {
            let physicalGrowth = (Int64(finalFootprint) - Int64(baselineFootprint)) / 12
            print("ASan speech bytes per render, live allocations=\(growthPerRender), footprint=\(physicalGrowth)")
        }
        // The leak was ~1.3 MB per render and strictly cumulative. A generous
        // ceiling still fails loudly if the cycle comes back, without making
        // the test sensitive to ordinary allocator noise.
        XCTAssertLessThan(
            growthPerRender,
            400_000,
            "Speech memory grew by \(growthPerRender) bytes per render"
        )
    }

    private func sanitizerAllocationCounter() throws -> (@convention(c) () -> UInt64)? {
        let process = try XCTUnwrap(dlopen(nil, RTLD_NOW))
        defer { dlclose(process) }
        guard dlsym(process, "__asan_init") != nil else { return nil }
        let counter = try XCTUnwrap(dlsym(process, "__sanitizer_get_current_allocated_bytes"))
        return unsafeBitCast(counter, to: (@convention(c) () -> UInt64).self)
    }

    private func footprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    // MARK: - Synthesis merge

    private func buffer(
        sampleRate: Double,
        channels: AVAudioChannelCount,
        interleaved: Bool = true,
        frames: AVAudioFrameCount,
        value: Float
    ) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: channels,
            interleaved: interleaved
        ))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try XCTUnwrap(buffer.floatChannelData)
        for channel in 0..<Int(channels) {
            for i in 0..<Int(frames) { data[channel][i * buffer.stride] = value }
        }
        return buffer
    }

    private func merge(_ chunks: [AVAudioPCMBuffer]) throws -> Result<AVAudioPCMBuffer, Error> {
        let target = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000,
            channels: 2,
            interleaved: true
        ))
        var result: Result<AVAudioPCMBuffer, Error>?
        let collector = SynthesisCollector(targetFormat: target) { result = $0 }
        for chunk in chunks { collector.append(chunk) }
        collector.append(try buffer(sampleRate: 48_000, channels: 2, frames: 0, value: 0))
        return try XCTUnwrap(result)
    }

    /// A synthesizer that changes rate mid-utterance used to have its chunks
    /// concatenated under the first chunk's format, so the whole render was
    /// resampled at the wrong ratio and played back stretched and distorted.
    func testChunksThatChangeSampleRateMidRenderAreReconciled() throws {
        let first = try buffer(sampleRate: 22_050, channels: 1, frames: 2_205, value: 0.5)
        let second = try buffer(sampleRate: 48_000, channels: 1, frames: 4_800, value: 0.5)

        let merged = try merge([first, second]).get()

        XCTAssertEqual(merged.format.sampleRate, 48_000)
        XCTAssertEqual(merged.format.channelCount, 2)
        // 0.1s at 22.05k reconciled to 48k, plus 0.1s already at 48k: ~0.2s.
        let seconds = Double(merged.frameLength) / merged.format.sampleRate
        XCTAssertEqual(seconds, 0.2, accuracy: 0.02)
    }

    func testSynthesisMergePreservesStereoAcrossChunkBoundaries() throws {
        for type in [AVAudioCommonFormat.pcmFormatFloat32, .pcmFormatInt16] {
            for interleaved in [false, true] {
                let format = try XCTUnwrap(AVAudioFormat(
                    commonFormat: type, sampleRate: 48_000, channels: 2, interleaved: interleaved
                ))
                let chunks = try [0.25, 0.5].map { value in
                    let chunk = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
                    chunk.frameLength = 480
                    for i in 0..<480 {
                        for channel in 0...1 {
                            let sample = channel == 0 ? value : -value
                            chunk.floatChannelData?[channel][i * chunk.stride] = Float(sample)
                            chunk.int16ChannelData?[channel][i * chunk.stride] = Int16(sample * 32768)
                        }
                    }
                    return chunk
                }
                let output = try merge(chunks).get()
                XCTAssertEqual(output.frameLength, 960)
                let samples = try XCTUnwrap(output.floatChannelData)[0]
                for i in [0, 479, 480, 959] {
                    let value: Float = i < 480 ? 0.25 : 0.5
                    XCTAssertEqual(samples[2 * i], value, accuracy: 0.0001)
                    XCTAssertEqual(samples[2 * i + 1], -value, accuracy: 0.0001)
                }
            }
        }
    }

    func testSpeechResamplingPreservesUpperBandAndDuration() throws {
        let chunk = try buffer(sampleRate: 22_050, channels: 1, frames: 2_205, value: 0)
        let input = try XCTUnwrap(chunk.floatChannelData)[0]
        let frequency = 8_500.0
        for i in 0..<2205 {
            input[i] = Float(0.45 * sin(Double(i) * frequency * 2 * .pi / 22_050))
        }
        let output = try merge([chunk]).get()
        guard output.frameLength == 4800 else { return XCTFail("Expected 100 ms of audio") }
        let samples = try XCTUnwrap(output.floatChannelData)[0]
        // Exclude filter startup and end transients.
        var squaredError = 0.0
        for i in 400..<4400 {
            let reference = 0.45 * sin(Double(i) * frequency * 2 * .pi / 48_000)
            let delta = Double(samples[2 * i]) - reference
            squaredError += delta * delta
        }
        XCTAssertLessThan(sqrt(squaredError / 4000), 0.0001)
    }

    func testUniformChunksMergeToTheExpectedDuration() throws {
        let chunks = try (0..<3).map { _ in
            try buffer(sampleRate: 48_000, channels: 1, frames: 4_800, value: 0.25)
        }

        let merged = try merge(chunks).get()

        let seconds = Double(merged.frameLength) / merged.format.sampleRate
        XCTAssertEqual(seconds, 0.3, accuracy: 0.02)
    }
}
