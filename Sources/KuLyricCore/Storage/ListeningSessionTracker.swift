import Foundation

/// Owned by the playback coordinator. A pause checkpoints the same event, not a second play.
public final class ListeningSessionTracker {
    private struct Session: Codable {
        let start: Date
        var track: TrackInfo
        var intervals: [DateInterval] = []
        var seconds = 0.0
        var persisted = 0.0
        var rowID: Int64?
        var pausedAt: Date?

        mutating func add(_ seconds: Double, from start: Date) {
            if let last = intervals.last, abs(last.end.timeIntervalSince(start)) < 0.001 {
                intervals[intervals.count - 1].duration += seconds
            } else {
                intervals.append(DateInterval(start: start, duration: seconds))
            }
            self.seconds += seconds
        }

        mutating func persist(in store: ListeningStatsStore) -> Bool {
            guard seconds >= 3, seconds > persisted, let end = intervals.last?.end else { return false }
            let duration = track.duration
            let threshold = duration > 0 ? min(30, max(10, duration * 0.4)) : 30
            let id = store.recordEvent(trackKey: track.trackKey, title: track.displayTitle,
                artist: track.displayArtist, album: track.album, startedAt: start, endedAt: end,
                listenedSeconds: seconds, trackDurationSeconds: duration, countedAsPlay: seconds >= threshold,
                intervals: intervals, replacing: rowID)
            guard id > 0 else { return false }
            rowID = id
            persisted = seconds
            return true
        }
    }

    private let store: ListeningStatsStore
    private var active: Session?
    private var pending: [Session] = []
    private var lastDate: Date?
    private var lastTick: TimeInterval?
    private var retryAfter: Date = .distantPast
    public var currentAccumulatedSeconds: Double { active?.seconds ?? 0 }
    public var activeTrackTitle: String? { active?.track.displayTitle }
    public var pendingCount: Int { pending.count }

    private var pendingURL: URL { store.databaseURL.appendingPathExtension("pending.json") }
    private var journalReadable = true

    public init(store: ListeningStatsStore) {
        self.store = store
        guard FileManager.default.fileExists(atPath: pendingURL.path) else { return }
        do {
            pending = try JSONDecoder().decode([Session].self, from: Data(contentsOf: pendingURL))
            retryPending()
        } catch {
            journalReadable = false
            NSLog("KuLyric: cannot read pending events: %@", error.localizedDescription)
        }
    }

    private func savePending() {
        guard journalReadable else { return }
        do {
            if pending.isEmpty {
                if FileManager.default.fileExists(atPath: pendingURL.path) { try FileManager.default.removeItem(at: pendingURL) }
            } else {
                try JSONEncoder().encode(pending).write(to: pendingURL, options: .atomic)
            }
        } catch { NSLog("KuLyric: cannot save pending events: %@", error.localizedDescription) }
    }

    @discardableResult
    public func retryPending() -> Bool {
        guard !pending.isEmpty else { return false }
        var changed = false
        pending.removeAll { item in
            var copy = item
            copy.rowID = store.existingEventID(key: copy.track.trackKey, start: copy.start)
            let saved = copy.persist(in: store)
            changed = changed || saved
            return saved
        }
        if changed { savePending() }
        return changed
    }

    private func finish() -> Bool {
        guard var session = active else { return false }
        active = nil
        if session.persist(in: store) { return true }
        if session.seconds >= 3 && session.seconds > session.persisted {
            session.track.artworkBase64 = nil
            pending.append(session)
            savePending()
        }
        return false
    }

    /// Explicit dates provide a deterministic clock for replay/tests; live ticks use uptime.
    @discardableResult
    public func update(track: TrackInfo?, at date: Date? = nil, uptime: TimeInterval? = nil) -> Bool {
        let now = date ?? Date()
        let tick = uptime ?? date?.timeIntervalSince1970 ?? ProcessInfo.processInfo.systemUptime
        defer { lastDate = now; lastTick = tick }
        var changed = false
        if !pending.isEmpty && now >= retryAfter {
            changed = retryPending()
            retryAfter = now.addingTimeInterval(10)
        }
        if let lastDate, let lastTick, let old = active?.track, old.isPlaying {
            let delta = tick - lastTick
            if delta > 0, delta < 15, abs(now.timeIntervalSince(lastDate) - delta) < 2 {
                let remaining = old.duration > 0 ? max(0, old.duration - old.interpolatedElapsedTime(at: lastDate)) / max(0.01, old.playbackRate) : delta
                let seconds = min(delta, remaining)
                if seconds > 0 { active?.add(seconds, from: lastDate) }
            }
        }
        guard let track, track.isValidTrack else { return finish() || changed }
        var loopCarry: TimeInterval = 0
        if let session = active {
            let old = session.track
            let elapsed = old.interpolatedElapsedTime(at: now)
            let newPosition = track.interpolatedElapsedTime(at: now)
            let sameRecording = old.recordingKey == track.recordingKey && old.bundleIdentifier == track.bundleIdentifier
            let loop = sameRecording && old.isPlaying && track.isPlaying && old.duration > 0 &&
                track.timestamp > old.timestamp && elapsed >= old.duration - min(4, old.duration * 0.1) &&
                newPosition < min(5, old.duration * 0.25) && session.seconds >= 3
            if loop, let lastDate {
                let delta = now.timeIntervalSince(lastDate)
                if delta > 0 && delta < 15 {
                    let remaining = max(0, old.duration - old.interpolatedElapsedTime(at: lastDate)) / max(0.01, old.playbackRate)
                    loopCarry = min(max(0, delta - remaining), newPosition / max(0.01, track.playbackRate))
                }
            }
            if !sameRecording || loop {
                changed = finish() || changed
            }
        }
        if active == nil, track.isPlaying {
            let from = now.addingTimeInterval(-loopCarry)
            active = Session(start: from, track: track)
            if loopCarry > 0 { active?.add(loopCarry, from: from) }
        }
        guard var session = active else { return changed }
        session.track = track
        if track.isPlaying {
            session.pausedAt = nil
        } else if session.pausedAt == nil {
            session.pausedAt = now
        }
        let paused = session.pausedAt.map { now.timeIntervalSince($0) >= 15 } ?? false
        if (paused || session.seconds - session.persisted >= 60) && now >= retryAfter {
            if session.persist(in: store) { changed = true }
            else if session.seconds > session.persisted { retryAfter = now.addingTimeInterval(10) }
        }
        active = session
        return changed
    }

    @discardableResult
    public func flush(at date: Date? = nil) -> Bool {
        let saved = update(track: nil, at: date)
        return retryPending() || saved
    }
}
