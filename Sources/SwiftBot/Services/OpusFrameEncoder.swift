import AVFoundation
import Foundation
import Opus

/// Encodes 48 kHz stereo PCM frames into Opus packets sized for Discord
/// voice (20 ms frames = 960 samples per channel).
final class OpusFrameEncoder {
    /// Presets tuned for Discord's 48 kHz stereo voice transport. SwiftBot
    /// defaults to `.reliable` because announcements are speech and a small
    /// FEC overhead is preferable to a clipped sentence on a lossy route.
    enum Profile: String, Sendable {
        case lowLatency
        case balanced
        case reliable
        case music

        var configuration: Opus.Encoder.Configuration {
            switch self {
            case .music:
                .init(
                    bitrate: 128_000, complexity: 10, usesVariableBitrate: true,
                    usesConstrainedVariableBitrate: true, usesInbandFEC: false,
                    expectedPacketLossPercentage: 0, signal: .music, maximumBandwidth: .fullband
                )
            case .lowLatency:
                .init(
                    bitrate: 96_000,
                    complexity: 5,
                    usesVariableBitrate: true,
                    usesConstrainedVariableBitrate: true,
                    usesInbandFEC: false,
                    expectedPacketLossPercentage: 0,
                    signal: .voice,
                    maximumBandwidth: .fullband
                )
            case .balanced:
                .init(
                    bitrate: 96_000,
                    complexity: 7,
                    usesVariableBitrate: true,
                    usesConstrainedVariableBitrate: true,
                    usesInbandFEC: true,
                    expectedPacketLossPercentage: 5,
                    signal: .voice,
                    maximumBandwidth: .fullband
                )
            case .reliable:
                .init(
                    bitrate: 96_000,
                    complexity: 8,
                    usesVariableBitrate: true,
                    usesConstrainedVariableBitrate: true,
                    usesInbandFEC: true,
                    expectedPacketLossPercentage: 10,
                    signal: .voice,
                    maximumBandwidth: .fullband
                )
            }
        }
    }

    static let sampleRate: Double = 48_000
    static let channelCount: AVAudioChannelCount = 2
    static let frameDuration: TimeInterval = 0.020
    static let samplesPerFrame: AVAudioFrameCount = 960 // 20 ms @ 48 kHz

    /// One snapshot from the current media transport. Only a fresh, trusted
    /// receiver report may supply loss. Local sends and WS ACKs cannot do so.
    struct Feedback: Sendable {
        let constrained: Bool
        let lossPercent: Int?

        init(constrained: Bool, receiverReport: (lost: Int, expected: Int)? = nil) {
            self.constrained = constrained
            if let report = receiverReport, (100...1_000).contains(report.expected),
               (0...report.expected).contains(report.lost) {
                lossPercent = (report.lost * 100 + report.expected / 2) / report.expected
            } else {
                lossPercent = nil
            }
        }
    }

    struct Settings: Equatable, Sendable {
        let bitrate: Int32
        let fec: Bool
        let expectedLoss: Int

        init(profile: Profile, feedback: Feedback) {
            let base = profile.configuration
            let loss = feedback.lossPercent
            let limited = feedback.constrained || (loss ?? 0) >= 10
            bitrate = limited ? (profile == .music ? 96_000 : 64_000) : (base.bitrate ?? 96_000)
            fec = base.usesInbandFEC == true || (profile != .music && (loss ?? 0) >= 5)
            if let loss, fec {
                expectedLoss = min(25, max(3, loss))
            } else {
                expectedLoss = base.expectedPacketLossPercentage ?? 0
            }
        }
    }

    // This scratch array belongs to one encoder. Only the exact encoded
    // prefix escapes as independently owned Data across asynchronous sends.
    private var packet = [UInt8](repeating: 0, count: Opus.maximumPacketSize)
    private(set) var settings: Settings
    private(set) var feedback = Feedback(constrained: false)

    private let encoder: Opus.Encoder
    let profile: Profile
    let format: AVAudioFormat

    /// PCM frames per channel retained by the codec after its last input.
    var lookahead: AVAudioFrameCount { encoder.lookahead }

    init(profile: Profile = .reliable) throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.sampleRate,
            channels: Self.channelCount,
            interleaved: true
        ) else {
            throw VoicePipelineError.audioFormatUnsupported
        }
        self.format = format
        self.profile = profile
        self.settings = Settings(profile: profile, feedback: Feedback(constrained: false))
        do {
            self.encoder = try Opus.Encoder(format: format, application: profile == .music ? .audio : .voip)
            try encoder.configure(profile.configuration)
        } catch {
            throw VoicePipelineError.opusInitFailed
        }
    }

    /// Change controls only at utterance boundaries, without resetting codec history.
    func adapt(to feedback: Feedback) throws {
        let next = Settings(profile: profile, feedback: feedback)
        if next != settings {
            try encoder.configure(.init(
                bitrate: next.bitrate, usesInbandFEC: next.fec,
                expectedPacketLossPercentage: next.expectedLoss
            ))
            settings = next
        }
        self.feedback = feedback
    }

    /// Encode a 20 ms PCM frame (must be exactly `samplesPerFrame` frames in
    /// the encoder's configured format). Returns the Opus payload bytes.
    func encode(_ buffer: AVAudioPCMBuffer) throws -> Data {
        guard buffer.frameLength == Self.samplesPerFrame else {
            throw VoicePipelineError.audioFormatUnsupported
        }
        let count = try encoder.encode(buffer, to: &packet)
        return Data(packet.prefix(count))
    }
}
