import Foundation
import KuLyricCore

/// Playback edges and ticks always enter this queue in order, using the time at which
/// they were observed, even if the SQLite connection is busy serving the dashboard.
final class ListeningRecorder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.asgard.kulyric.recording", qos: .utility)
    private let store: ListeningStatsStore
    private let tracker: ListeningSessionTracker
    private var lastError: String?

    init(store: ListeningStatsStore) {
        self.store = store
        tracker = ListeningSessionTracker(store: store)
        lastError = store.lastError
    }

    func submit(_ track: TrackInfo?, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        let date = Date(), tick = ProcessInfo.processInfo.systemUptime
        queue.async { [self] in
            let changed = tracker.update(track: track, at: date, uptime: tick)
            let issue = store.lastError ?? (tracker.pendingCount > 0 ? "有待重试的听歌记录" : nil)
            guard changed || issue != lastError else { return }
            lastError = issue
            DispatchQueue.main.async { completion(changed, issue) }
        }
    }

    func finish() {
        queue.sync {
            tracker.flush()
            if tracker.pendingCount > 0 {
                NSLog("KuLyric: %d unsaved listening events: %@", tracker.pendingCount, store.lastError ?? "SQLite error")
            }
        }
    }
}
