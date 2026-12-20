import Foundation

/// The test clock accelerates media only. Gateway and encryption deadlines
/// always use their real monotonic clock.
struct VoicePacketClock: Sendable {
    var now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    var sleepUntil: @Sendable (ContinuousClock.Instant) async throws -> Void = {
        try await ContinuousClock().sleep(until: $0)
    }
}

struct VoiceAudioMetrics: Sendable {
    var normalizedReads = 0
    var clippedInputSamples = 0
    var lastLevel: SpeechLevel?
    var pacingResets = 0
    var latePackets = 0
    var rosterPauses = 0
    var worstDispatchDelay = Duration.zero
    var maxEncodeNanoseconds: UInt64 = 0

    mutating func record(_ level: SpeechLevel) {
        lastLevel = level
        clippedInputSamples += level.clippedSamples
        if level.gain != 1 { normalizedReads += 1 }
    }

    /// Allow at most 2 ms of catch-up. A blocked write must not cause a
    /// burst of packets as the loop works through expired deadlines.
    mutating func nextDeadline(
        scheduled: ContinuousClock.Instant,
        sent: ContinuousClock.Instant,
        completed: ContinuousClock.Instant
    ) -> ContinuousClock.Instant {
        let interval = Duration.milliseconds(20)
        let delay = sent - scheduled
        worstDispatchDelay = max(worstDispatchDelay, delay)
        if delay >= .milliseconds(5) { latePackets += 1 }
        if completed >= scheduled + interval {
            pacingResets += 1
            return completed + interval
        }
        return max(scheduled + interval, sent + .milliseconds(18))
    }
}
