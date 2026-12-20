import Foundation
import Observation
import RecordingsKit

/// Playback heartbeats affect the recording counters only. Web snapshots
/// read these on the main actor without invalidating the entire console.
@MainActor @Observable
final class MediaActivity {
    var exportJobs: [MediaExportJob] = []
    private(set) var totalSeconds = 0
    var starts: Int { started.count }
    var completedViews: Int { completed.count }
    var uniqueItemCount: Int { viewed.count }

    private var started: Set<String> = []
    private var completed: Set<String> = []
    private var viewed: Set<String> = []
    private var lastSeconds: [String: Int] = [:]

    func record(_ patch: AdminWebMediaPlaybackPatch) {
        let event = patch.event.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        viewed.insert(patch.itemID)
        if event == "started" { started.insert(patch.sessionID) }
        if event == "completed" { completed.insert(patch.sessionID) }
        guard event == "progress" || event == "completed" else { return }
        let previous = lastSeconds[patch.sessionID] ?? 0
        guard let seconds = patch.watchedSeconds, seconds > previous else { return }
        totalSeconds += seconds - previous
        lastSeconds[patch.sessionID] = seconds
    }
}
