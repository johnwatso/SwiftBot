import AVFoundation
import Accelerate
import Foundation

enum VoiceAnnouncerPhase: String, Codable, Sendable, Equatable {
    case idle
    case queued
    case rendering
    case sending
    case paused
    case recovering
    case failed

    var displayLabel: String {
        switch self {
        case .idle: return "Idle"
        case .queued: return "Queued"
        case .rendering: return "Rendering"
        case .sending: return "Sending"
        case .paused: return "Paused"
        case .recovering: return "Recovering"
        case .failed: return "Failed"
        }
    }
}

struct VoiceAnnouncerHealth: Sendable, Equatable {
    var phase: VoiceAnnouncerPhase = .idle
    var queueDepth: Int = 0
    var recentCount: Int = 0
    var retryStreak: Int = 0
    var lastQueuedAt: Date?
    var lastSpokenAt: Date?
    var lastFailureAt: Date?
    var lastFailureReason: String?
    var lastRecoveryAt: Date?
    var activeStartedAt: Date?
    var activeCharacterCount: Int?
    /// When the in-flight read's own deadline expires, plus the announcer's
    /// grace. Past this point the announcer's bounded retry path has provably
    /// failed to fire and the read is genuinely wedged. A read is legitimately
    /// as long as its audio, so a fixed threshold can't judge one.
    var activeExpiresAt: Date?
    var lastBatchSize: Int = 0
    var isPaused: Bool = false
    var isDraining: Bool = false

    func isStalled(now: Date = Date(), threshold: TimeInterval = 60) -> Bool {
        switch phase {
        case .rendering, .sending:
            guard !isPaused else { return false }
            // Prefer the read's own deadline; a long message can legitimately
            // outlast `threshold` and must not be reconnected out from under
            // itself, while a short one shouldn't get a free 60 seconds.
            if let activeExpiresAt { return now >= activeExpiresAt }
            guard let activeStartedAt else { return false }
            return now.timeIntervalSince(activeStartedAt) >= threshold
        case .queued:
            guard !isPaused else { return false }
            guard queueDepth > 0, let lastQueuedAt else { return false }
            return now.timeIntervalSince(lastQueuedAt) >= threshold
        case .failed:
            return true
        case .recovering:
            // A short DAVE media re-key is expected, but a recovery with
            // queued reads must be bounded. Previously this state was
            // considered healthy forever. Recovery deliberately pauses the
            // queue, so `isPaused` must not suppress this check; otherwise a
            // lost media-ready callback leaves the bot connected but silent.
            guard queueDepth > 0 else { return false }
            let recoveryStartedAt = lastFailureAt ?? lastRecoveryAt ?? lastQueuedAt
            guard let recoveryStartedAt else { return false }
            return now.timeIntervalSince(recoveryStartedAt) >= threshold
        case .idle, .paused:
            // `.paused` is only ever an owner-requested hold (a handshake in
            // progress, the empty-channel grace period), and the owner lifts
            // it. A pause the announcer imposed on itself after a failure
            // reports `.recovering` above, which is bounded.
            return false
        }
    }
}

enum AnnouncerSpeechSanitizer {
    /// A backstop for everything that reaches the queue — join/leave lines,
    /// intros, direct enqueues — not a second opinion on the announcer's own
    /// reading cap. Keep it above `TextChannelAnnouncer`'s limit plus the
    /// author prefix and cue, or it silently re-trims reads that the announcer
    /// already sized deliberately.
    static let maxCharacters = 1100

    static func sanitized(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        text = replace(pattern: "```[\\s\\S]*?```", in: text, with: " code block ")
        text = replace(pattern: "`([^`\\n]{1,100})`", in: text, with: "$1")
        text = replace(pattern: "\\[([^\\]\\n]{1,120})\\]\\(([^\\)\\n]+)\\)", in: text, with: "$1")
        text = replaceCustomEmoji(in: text)
        text = replace(pattern: "<@!?\\d+>", in: text, with: "user")
        text = replace(pattern: "<@&\\d+>", in: text, with: "role")
        text = replace(pattern: "<#\\d+>", in: text, with: "channel")
        text = replace(pattern: "<t:\\d+(?::[A-Za-z])?>", in: text, with: "time")
        text = replace(pattern: "(https?://|www\\.)\\S+", in: text, with: "link")
        text = replace(pattern: "(^|\\n)>\\s*", in: text, with: "$1")
        text = replace(pattern: "[*_~]{1,3}", in: text, with: "")
        text = replace(pattern: "[\\r\\n\\t]+", in: text, with: ". ")
        text = replace(pattern: "[\\p{Cc}\\p{Cf}]", in: text, with: "")
        text = collapseEmojiRuns(in: text)
        text = replace(pattern: "\\s+", in: text, with: " ")
        text = replace(pattern: "\\s+([,.;:!?])", in: text, with: "$1")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else { return nil }
        return truncate(text, to: maxCharacters)
    }

    private static func replace(pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }

    private static func replaceCustomEmoji(in text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<a?:([A-Za-z0-9_]+):\\d+>") else {
            return text
        }
        var result = text
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)).reversed()
        for match in matches {
            guard match.numberOfRanges > 1,
                  let fullRange = Range(match.range(at: 0), in: result),
                  let nameRange = Range(match.range(at: 1), in: text) else {
                continue
            }
            let name = text[nameRange].replacingOccurrences(of: "_", with: " ")
            result.replaceSubrange(fullRange, with: name)
        }
        return result
    }

    private static func collapseEmojiRuns(in text: String) -> String {
        var result = ""
        var emojiRun = 0
        for character in text {
            let isEmoji = character.unicodeScalars.contains { $0.properties.isEmojiPresentation }
            if isEmoji {
                emojiRun += 1
                if emojiRun == 1 {
                    result.append(character)
                } else if emojiRun == 4 {
                    result.append(" emoji")
                }
            } else {
                emojiRun = 0
                result.append(character)
            }
        }
        return result
    }

    /// Ends with a cue that is actually spoken; a trailing ellipsis is silent,
    /// so a trimmed read is indistinguishable from the announcer cutting out.
    private static func truncate(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let slice = String(text.prefix(limit))
        var head = slice
        if let lastSpace = slice.lastIndex(of: " ") {
            let candidate = String(slice[..<lastSpace]).trimmingCharacters(in: .whitespaces)
            if !candidate.isEmpty { head = candidate }
        }
        head = head
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: ",.;:-–—…"))
            .trimmingCharacters(in: .whitespaces)
        return head + ", message continues"
    }
}

enum AnnouncerAudioGuardrails {
    static func validateAndRepair(_ buffer: AVAudioPCMBuffer) throws -> SendableAudioBuffer {
        guard buffer.frameLength > 0 else {
            throw VoicePipelineError.audioRenderInvalid("speech rendered no audio frames")
        }
        guard abs(buffer.format.sampleRate - OpusFrameEncoder.sampleRate) < 0.5,
              buffer.format.channelCount == OpusFrameEncoder.channelCount,
              let channelData = buffer.floatChannelData else {
            throw VoicePipelineError.audioRenderInvalid("speech rendered in an unsupported audio format")
        }

        // Use one gain for the entire utterance and both channels. Ignore
        // pauses below -40 dBFS when estimating active 20 ms speech energy.
        // This is a gated RMS estimate, not a perceptual LUFS measurement.
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        let planes = buffer.format.isInterleaved ? 1 : channels
        let width = buffer.stride
        let window = Int(OpusFrameEncoder.samplesPerFrame)
        var peak: Float = 0
        var clipped = 0
        var energy = 0.0
        var activeSamples = 0
        for start in stride(from: 0, to: frames, by: window) {
            let length = min(window, frames - start)
            var sum = 0.0
            for plane in 0..<planes {
                let samples = channelData[plane].advanced(by: start * width)
                for index in 0..<(length * width) {
                    let value = samples[index]
                    guard value.isFinite else {
                        throw VoicePipelineError.audioRenderInvalid("speech rendered invalid samples")
                    }
                    peak = max(peak, abs(value))
                    if abs(value) >= 1 { clipped += 1 }
                    sum += Double(value) * Double(value)
                }
            }
            let count = length * channels
            if sum >= 0.0001 * Double(count) {
                energy += sum
                activeSamples += count
            }
        }
        guard peak >= 0.000_01 else {
            throw VoicePipelineError.audioRenderInvalid("speech rendered silence")
        }
        // Aim for -20 dBFS active RMS. Bound leveling to ±6 dB, always
        // reserve peak headroom and never boost a noise-only utterance.
        let rms = activeSamples > 0 ? Float(sqrt(energy / Double(activeSamples))) : 0
        let gain = min(0.92 / peak, rms > 0 ? min(2, max(0.5, 0.1 / rms)) : 1)
        if gain != 1 {
            var factor = gain
            for plane in 0..<planes {
                let samples = channelData[plane]
                vDSP_vsmul(samples, 1, &factor, samples, 1, vDSP_Length(frames * width))
            }
        }
        return SendableAudioBuffer(
            buffer: buffer,
            speechLevel: SpeechLevel(inputPeak: peak, gain: gain, clippedSamples: clipped)
        )
    }
}
