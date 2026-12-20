import Foundation
import RecordingsKit

/// Checks each recording folder's availability without blocking the main
/// actor. Network volumes can stall `resourceValues`, so the scan runs on a
/// detached utility task; cancelling the caller cancels that task too.
enum RecordingSourceScanner {
    static func statuses(for sources: [MediaLibrarySource]) async -> [UUID: String] {
        let scan = Task.detached(priority: .utility) { statusesNow(for: sources) }
        return await withTaskCancellationHandler {
            await scan.value
        } onCancel: {
            scan.cancel()
        }
    }

    /// A cancelled scan stops early and returns partial results; callers
    /// discard them by checking their own cancellation after the await.
    static func statusesNow(for sources: [MediaLibrarySource]) -> [UUID: String] {
        var result: [UUID: String] = [:]
        for source in sources {
            if Task.isCancelled { break }
            if !source.isEnabled {
                result[source.id] = "Disabled"
            } else if source.normalizedRootPath.isEmpty {
                result[source.id] = "Choose a folder"
            } else {
                let url = URL(fileURLWithPath: source.normalizedRootPath, isDirectory: true)
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                result[source.id] = isDirectory && FileManager.default.isReadableFile(atPath: url.path)
                    ? "Available" : "Unavailable — check the path, volume, or access permissions"
            }
        }
        return result
    }
}
