@preconcurrency import AVFoundation
import Foundation
import OSLog

/// Produces 48 kHz stereo Float32 PCM buffers from `AVSpeechSynthesizer`,
/// suitable for feeding straight into `VoicePlaybackService.speak(pcm:)`.
///
/// `@unchecked Sendable`: the only stored state is an immutable `let`
/// `AVAudioFormat`, which is never mutated after `init`. Each `render` builds
/// its own synthesizer on the main actor and its own collector.
final class VoiceTTSSource: @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.swiftbot", category: "voice.tts")

    /// The Opus pipeline's input format: 48 kHz stereo interleaved Float32.
    private let targetFormat: AVAudioFormat

    init() throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: OpusFrameEncoder.sampleRate,
            channels: OpusFrameEncoder.channelCount,
            interleaved: true
        ) else {
            throw VoicePipelineError.audioFormatUnsupported
        }
        self.targetFormat = format
    }

    var format: AVAudioFormat { targetFormat }

    /// Pick the best available voice for an English locale.
    /// Prefers Ryan Piper -> any Piper -> Premium -> Enhanced -> Default.
    static func preferredEnglishVoice() -> AVSpeechSynthesisVoice? {
        preferredEnglishVoice(from: AVSpeechSynthesisVoice.speechVoices())
    }

    static func preferredEnglishVoice(from voices: [AVSpeechSynthesisVoice]) -> AVSpeechSynthesisVoice? {
        let englishVoices = voices.filter { $0.language.hasPrefix("en") }
        if let ryanPiper = englishVoices.first(where: isRyanPiperVoice) { return ryanPiper }
        if let piper = englishVoices.first(where: isPiperVoice) { return piper }
        if let premium = englishVoices.first(where: { $0.quality == .premium }) { return premium }
        if let enhanced = englishVoices.first(where: { $0.quality == .enhanced }) { return enhanced }
        return englishVoices.first ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    /// Voices offered in the reading-voice pickers: English Piper, Premium and
    /// Enhanced voices, i.e. the ones the user has actually downloaded. The
    /// built-in compact voices for every locale are left out.
    static func selectableVoiceOptions() -> [(identifier: String, label: String)] {
        let englishVoices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
        let piper = sortedForPicker(englishVoices.filter(isPiperVoice))
        let premium = sortedForPicker(englishVoices.filter { $0.quality == .premium && !isPiperVoice($0) })
        let enhanced = sortedForPicker(englishVoices.filter { $0.quality == .enhanced && !isPiperVoice($0) })

        return piper.map { ($0.identifier, "\($0.name) (Piper · \($0.language))") }
            + premium.map { ($0.identifier, "\($0.name) (Premium · \($0.language))") }
            + enhanced.map { ($0.identifier, "\($0.name) (Enhanced · \($0.language))") }
    }

    private static func sortedForPicker(_ voices: [AVSpeechSynthesisVoice]) -> [AVSpeechSynthesisVoice] {
        voices.sorted { lhs, rhs in
            let lhsIsRyan = isRyanPiperVoice(lhs)
            let rhsIsRyan = isRyanPiperVoice(rhs)
            if lhsIsRyan != rhsIsRyan { return lhsIsRyan }
            return lhs.name.localizedCompare(rhs.name) == .orderedAscending
        }
    }

    static func isPiperVoice(_ voice: AVSpeechSynthesisVoice) -> Bool {
        voice.identifier.localizedCaseInsensitiveContains("piper") ||
            voice.name.localizedCaseInsensitiveContains("piper")
    }

    static func isRyanPiperVoice(_ voice: AVSpeechSynthesisVoice) -> Bool {
        isPiperVoice(voice) &&
            (voice.identifier.localizedCaseInsensitiveContains("ryan") ||
             voice.name.localizedCaseInsensitiveContains("ryan"))
    }

    /// Third-party voices ship as separate app extensions, so they can crash or
    /// fail to launch independently of SwiftBot. Apple's built-in voices are
    /// in-process assets and stay available when that happens.
    static func isSystemVoice(_ voice: AVSpeechSynthesisVoice) -> Bool {
        voice.identifier.hasPrefix("com.apple.")
    }

    /// The voice a failed render retries with. It must be a *different* engine
    /// from `selectedIdentifier`, not merely a different identifier: reusing
    /// `preferredEnglishVoice()` here resolved to the selected voice itself on
    /// a default configuration, so the retry re-entered the engine that had
    /// just failed and the fallback never did anything.
    static func fallbackEnglishVoice(excluding selectedIdentifier: String?) -> AVSpeechSynthesisVoice? {
        fallbackEnglishVoice(from: AVSpeechSynthesisVoice.speechVoices(), excluding: selectedIdentifier)
    }

    static func fallbackEnglishVoice(
        from voices: [AVSpeechSynthesisVoice],
        excluding selectedIdentifier: String?
    ) -> AVSpeechSynthesisVoice? {
        let candidates = voices
            .filter { $0.language.hasPrefix("en") }
            .filter { $0.identifier != selectedIdentifier }
        let systemVoices = candidates.filter(isSystemVoice)
        // Compact (`.default`) voices are bundled with macOS; premium and
        // enhanced ones are downloadable assets that may not be present. The
        // fallback's job is to always work, so quality comes last here.
        if let compact = systemVoices.first(where: { $0.quality == .default }) { return compact }
        if let anySystem = systemVoices.first { return anySystem }
        // No Apple voice installed for English at all; any other engine still
        // beats retrying the one that just failed.
        return candidates.first
    }

    static func kokoroPCM(_ data: Data) throws -> AVAudioPCMBuffer {
        let count = data.count / MemoryLayout<Float>.size
        guard count > 0, count <= KokoroVoice.maximumSamples, data.count == count * MemoryLayout<Float>.size,
              let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let channel = pcm.floatChannelData?[0] else { throw VoicePipelineError.audioFormatUnsupported }
        pcm.frameLength = pcm.frameCapacity
        data.copyBytes(to: UnsafeMutableRawBufferPointer(start: channel, count: data.count))
        guard UnsafeBufferPointer(start: channel, count: count).allSatisfy(\.isFinite) else {
            throw VoicePipelineError.audioRenderInvalid("Invalid Kokoro samples")
        }
        return pcm
    }

    func renderKokoro(_ data: Data) throws -> SendableAudioBuffer {
        let pcm = try Self.kokoroPCM(data)
        return SendableAudioBuffer(buffer: try SynthesisCollector.convert(pcm, to: targetFormat))
    }

    /// Synthesize `text` and return one fully-rendered AVAudioPCMBuffer in the
    /// pipeline's target format (48 kHz, stereo, interleaved Float32).
    func render(text: String, voice: AVSpeechSynthesisVoice?) async throws -> AVAudioPCMBuffer {
        // AVSpeechSynthesizer's internal accessibility setup must run on the
        // main thread. Creating/driving it from a background actor triggers
        // "unsafeForcedSync called from Swift Concurrent context" faults in
        // AXCoreUtilities, so set the synthesizer up on the MainActor.
        let format = targetFormat
        let resolvedVoice = voice ?? Self.preferredEnglishVoice()
        let completion = SynthesisRenderCompletion()
        let rendered: SendableAudioBuffer = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<SendableAudioBuffer, Error>) in
                completion.install(continuation)
                Task { @MainActor in
                    // A render timeout can fire before this MainActor task is
                    // scheduled. Do not start a synthesizer for work that is
                    // already cancelled.
                    guard !completion.isResolved else { return }
                    let utterance = AVSpeechUtterance(string: text)
                    utterance.voice = resolvedVoice
                    utterance.rate = AVSpeechUtteranceDefaultSpeechRate
                    utterance.pitchMultiplier = 1.0
                    utterance.volume = 1.0

                    let session = SpeechRenderSession()
                    guard completion.installCancellationAction({
                        Task { @MainActor in
                            session.cancel()
                        }
                    }) else { return }

                    // The session is retained by `completion`, which releases
                    // every capture the moment it resolves. Keeping it alive
                    // through the collector instead would close a reference
                    // cycle (synthesizer -> write callback -> collector ->
                    // completion closure -> session -> synthesizer) that
                    // leaked one AVSpeechSynthesizer, and every buffer it had
                    // rendered, for the lifetime of the process.
                    completion.retainUntilResolved { Task { @MainActor in _ = session } }
                    let collector = SynthesisCollector(targetFormat: format) { result in
                        completion.resolve(result.map { SendableAudioBuffer(buffer: $0) })
                    }
                    session.synthesizer.write(utterance) { buffer in
                        collector.append(buffer)
                    }
                    // The completion of `write` is signalled by an empty buffer.
                }
            }
        } onCancel: {
            // `AVSpeechSynthesizer.write` can occasionally fail to deliver its
            // terminal empty buffer. Resuming here makes an upstream timeout
            // release the serial announcement queue instead of waiting forever.
            completion.cancel()
        }
        return rendered.buffer
    }
}

extension VoiceTTSSource {
    static let previewSentence = "Welcome to SwiftBot. This is how your announcements will sound."
    enum PreviewError: Error { case tooLong }

    /// Preview the requested voice itself. A fallback would mislabel the recording.
    /// Keep synthesis separate from the Discord queue and local speaker playback.
    static func browserPreview(identifier: String, text: String = "", kokoro: KokoroSpeech? = nil) async throws -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let sentence = trimmed.isEmpty ? previewSentence : trimmed
        return try await withThrowingTaskGroup(of: Data?.self) { group in
            group.addTask {
                let source = try VoiceTTSSource()
                let speech = await MainActor.run { kokoro ?? KokoroSpeech.shared }
                let pcm: AVAudioPCMBuffer
                if let name = await speech.selection(for: identifier) {
                    let samples = try await speech.samples(text: sentence, voice: name)
                    pcm = try source.renderKokoro(samples).buffer
                } else {
                    let voice: AVSpeechSynthesisVoice?
                    if identifier.isEmpty {
                        voice = preferredEnglishVoice()
                    } else {
                        guard !identifier.hasPrefix(KokoroVoice.prefix),
                              selectableVoiceOptions().contains(where: { $0.identifier == identifier }) else { return nil }
                        voice = AVSpeechSynthesisVoice(identifier: identifier)
                    }
                    guard let voice else { return nil }
                    pcm = try await source.render(text: sentence, voice: voice)
                }
                try Task.checkCancellation()
                return try previewWAV(pcm)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(28))
                throw VoicePipelineError.timeout
            }
            defer { group.cancelAll() }
            guard let response = try await group.next() else { throw VoicePipelineError.timeout }
            return response
        }
    }

    /// Fixed, bounded 48 kHz stereo PCM16 WAV. No temporary file or audio URL.
    static func previewWAV(_ pcm: AVAudioPCMBuffer) throws -> Data {
        guard pcm.frameLength <= 48_000 * 15 else { throw PreviewError.tooLong }
        guard pcm.format.isInterleaved, pcm.stride == 2 else {
            throw VoicePipelineError.audioFormatUnsupported
        }
        let audio = try AnnouncerAudioGuardrails.validateAndRepair(pcm).buffer
        guard let samples = audio.floatChannelData?[0] else { throw VoicePipelineError.audioFormatUnsupported }
        let count = Int(audio.frameLength) * 2
        var output = Data(capacity: 44 + count * 2)
        func write<T: FixedWidthInteger>(_ number: T) {
            withUnsafeBytes(of: number.littleEndian) { output.append(contentsOf: $0) }
        }
        output.append(contentsOf: "RIFF".utf8)
        write(UInt32(36 + count * 2))
        output.append(contentsOf: "WAVEfmt ".utf8)
        write(UInt32(16))
        write(UInt16(1))
        write(UInt16(2))
        write(UInt32(48_000))
        write(UInt32(48_000 * 4))
        write(UInt16(4))
        write(UInt16(16))
        output.append(contentsOf: "data".utf8)
        write(UInt32(count * 2))
        let integers = UnsafeBufferPointer(start: samples, count: count).map {
            Int16((max(-1, min(1, $0)) * 32_767).rounded()).littleEndian
        }
        integers.withUnsafeBytes { output.append(contentsOf: $0) }
        return output
    }
}

/// Thread-safe, one-shot bridge between an `AVSpeechSynthesizer.write` callback
/// and Swift concurrency. It also lets cancellation finish a render whose
/// synthesizer callback never arrives.
private final class SynthesisRenderCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<SendableAudioBuffer, Error>?
    private var result: Result<SendableAudioBuffer, Error>?
    private var cancellationAction: (() -> Void)?
    private var sessionRelease: (() -> Void)?

    var isResolved: Bool {
        lock.lock()
        defer { lock.unlock() }
        return result != nil
    }

    func install(_ continuation: CheckedContinuation<SendableAudioBuffer, Error>) {
        lock.lock()
        if let result {
            lock.unlock()
            continuation.resume(with: result)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    /// Returns false if the render was already cancelled or completed before
    /// the synthesizer could be created.
    func installCancellationAction(_ action: @escaping () -> Void) -> Bool {
        lock.lock()
        guard result == nil else {
            lock.unlock()
            action()
            return false
        }
        cancellationAction = action
        lock.unlock()
        return true
    }

    /// Holds the render's synthesizer alive until this completion resolves,
    /// then drops it. `release` is expected to hop to the main actor rather
    /// than free the synthesizer inline: the resolve usually happens inside
    /// the synthesizer's own buffer callback, which is no place to release
    /// its last reference.
    func retainUntilResolved(_ release: @escaping () -> Void) {
        lock.lock()
        let alreadyResolved = result != nil
        if !alreadyResolved { sessionRelease = release }
        lock.unlock()
        if alreadyResolved { release() }
    }

    func resolve(_ result: Result<SendableAudioBuffer, Error>) {
        finish(with: result, runCancellationAction: false)
    }

    func cancel() {
        finish(with: .failure(CancellationError()), runCancellationAction: true)
    }

    private func finish(
        with result: Result<SendableAudioBuffer, Error>,
        runCancellationAction: Bool
    ) {
        lock.lock()
        guard self.result == nil else {
            lock.unlock()
            return
        }
        self.result = result
        let continuation = self.continuation
        self.continuation = nil
        let cancellationAction = runCancellationAction ? self.cancellationAction : nil
        self.cancellationAction = nil
        let sessionRelease = self.sessionRelease
        self.sessionRelease = nil
        lock.unlock()

        cancellationAction?()
        continuation?.resume(with: result)
        sessionRelease?()
    }
}

@MainActor
private final class SpeechRenderSession {
    let synthesizer = AVSpeechSynthesizer()

    func cancel() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}

/// Accumulates partial PCM buffers from `AVSpeechSynthesizer.write` and
/// resamples them to the target format on completion.
///
/// Created on the main actor, then fed from the synthesizer's own callback
/// thread. `@unchecked Sendable` because every mutable property is read and
/// written only while holding `lock` (or in `init`, before it is shared), and
/// the completion runs once, under that lock, then is cleared.
final class SynthesisCollector: @unchecked Sendable {
    private static let logger = Logger(subsystem: "com.swiftbot", category: "voice.tts")

    private let targetFormat: AVAudioFormat
    /// Cleared once it has run. `AVSpeechSynthesizer` holds its buffer
    /// callback — and therefore this collector — so anything left in here
    /// outlives the render.
    private var completion: ((Result<AVAudioPCMBuffer, Error>) -> Void)?
    private var sourceFormat: AVAudioFormat?
    private var collected: [AVAudioPCMBuffer] = []
    /// Set when a chunk could not be reconciled with the established source
    /// format. The render fails loudly instead of returning mangled audio.
    private var failure: Error?
    private var finished = false
    private let lock = NSLock()

    init(targetFormat: AVAudioFormat, completion: @escaping (Result<AVAudioPCMBuffer, Error>) -> Void) {
        self.targetFormat = targetFormat
        self.completion = completion
    }

    func append(_ buffer: AVAudioBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }

        guard let pcm = buffer as? AVAudioPCMBuffer else {
            return
        }
        if pcm.frameLength == 0 {
            finishLocked()
            return
        }
        if sourceFormat == nil {
            sourceFormat = pcm.format
            Self.logger.info("Synthesizer output format: \(pcm.format, privacy: .public)")
        }
        guard let sourceFormat else { return }
        if pcm.format == sourceFormat {
            collected.append(pcm)
            return
        }
        // A synthesizer that changes format mid-utterance used to be merged as
        // though it had not: the merge kept the first chunk's format, so the
        // whole render was resampled at the wrong ratio and came out stretched
        // and distorted. Reconcile the chunk instead, and say so.
        Self.logger.error("Synthesizer changed output format mid-render: \(sourceFormat, privacy: .public) -> \(pcm.format, privacy: .public); converting the chunk to keep the merge coherent.")
        do {
            collected.append(try Self.convert(pcm, to: sourceFormat))
        } catch {
            failure = error
            finishLocked()
        }
    }

    private func finishLocked() {
        finished = true
        let completion = self.completion
        self.completion = nil
        defer {
            self.collected.removeAll()
            self.sourceFormat = nil
        }
        guard let completion else { return }
        if let failure {
            completion(.failure(failure))
            return
        }
        guard let sourceFormat = sourceFormat, !collected.isEmpty else {
            completion(.failure(VoicePipelineError.audioFormatUnsupported))
            return
        }

        let count = collected.reduce(0) { $0 + Int($1.frameLength) }
        guard let totalFrames = AVAudioFrameCount(exactly: count),
              let merged = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: totalFrames) else {
            completion(.failure(VoicePipelineError.audioFormatUnsupported))
            return
        }
        merged.frameLength = totalFrames
        var offset: AVAudioFrameCount = 0
        for chunk in collected {
            guard copyFrames(chunk, into: merged, atOffset: offset) else {
                Self.logger.error("Refusing to merge a synthesized chunk that does not fit the render buffer.")
                completion(.failure(VoicePipelineError.audioFormatUnsupported))
                return
            }
            offset += chunk.frameLength
        }

        do {
            let converted = try Self.convert(merged, to: targetFormat)
            completion(.success(converted))
        } catch {
            completion(.failure(error))
        }
    }

    /// Appends one synthesized chunk into the merge buffer. Returns false if the
    /// chunk cannot be placed safely; the copies below index by the destination's
    /// own layout, so anything but an exact format match — or a chunk that runs
    /// past the allocation — would write out of bounds.
    private func copyFrames(
        _ source: AVAudioPCMBuffer,
        into destination: AVAudioPCMBuffer,
        atOffset offset: AVAudioFrameCount
    ) -> Bool {
        guard source.format == destination.format,
              offset <= destination.frameCapacity,
              source.frameLength <= destination.frameCapacity - offset else {
            return false
        }

        // Each planar channel owns a separate contiguous region. Interleaved
        // audio has one region containing all channels in sample order.
        let planes = source.format.isInterleaved ? 1 : Int(source.format.channelCount)
        let start = Int(offset) * source.stride
        let count = Int(source.frameLength) * source.stride
        if let src = source.floatChannelData, let dst = destination.floatChannelData {
            for plane in 0..<planes {
                dst[plane].advanced(by: start).update(from: src[plane], count: count)
            }
        } else if let src = source.int16ChannelData, let dst = destination.int16ChannelData {
            for plane in 0..<planes {
                dst[plane].advanced(by: start).update(from: src[plane], count: count)
            }
        } else {
            return false
        }
        return true
    }

    static func convert(_ source: AVAudioPCMBuffer, to targetFormat: AVAudioFormat) throws -> AVAudioPCMBuffer {
        if source.format == targetFormat { return source }
        guard let converter = AVAudioConverter(from: source.format, to: targetFormat) else {
            throw VoicePipelineError.audioFormatUnsupported
        }
        let ratio = targetFormat.sampleRate / source.format.sampleRate
        if targetFormat.sampleRate != source.format.sampleRate {
            // One offline conversion per utterance, outside the 20 ms send loop.
            converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        }
        guard let capacity = AVAudioFrameCount(exactly: ceil(Double(source.frameLength) * ratio) + 1024),
              let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
            throw VoicePipelineError.audioFormatUnsupported
        }

        // `AVAudioConverter.convert(to:error:withInputFrom:)` calls its input
        // block synchronously on this thread before returning, so the flag is
        // never touched concurrently; the conformance only satisfies the
        // block's `@Sendable` signature.
        final class ConversionState: @unchecked Sendable {
            var sourceConsumed = false
        }
        let state = ConversionState()
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, status in
            if state.sourceConsumed {
                status.pointee = .endOfStream
                return nil
            }
            state.sourceConsumed = true
            status.pointee = .haveData
            return source
        }
        if status == .error {
            throw conversionError ?? VoicePipelineError.audioFormatUnsupported
        }
        return output
    }
}
