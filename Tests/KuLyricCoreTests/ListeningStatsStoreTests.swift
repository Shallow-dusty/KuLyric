import XCTest
@testable import KuLyricCore

final class ListeningStatsStoreTests: XCTestCase {
    private func makeTempStore() -> (ListeningStatsStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dbURL = dir.appendingPathComponent("test.sqlite")
        return (ListeningStatsStore(databaseURL: dbURL), dir)
    }

    func testRecordingSummaryHeatmapAndRankings() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cal = Calendar.current
        let today = cal.date(bySettingHour: 21, minute: 30, second: 0, of: Date())!
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        let twoDaysAgo = cal.date(byAdding: .day, value: -2, to: today)!

        // Record events across 3 consecutive days
        store.recordEvent(trackKey: "流月|混沌", title: "混沌", artist: "流月", album: "混沌", startedAt: twoDaysAgo, endedAt: twoDaysAgo.addingTimeInterval(200), listenedSeconds: 200, trackDurationSeconds: 245, countedAsPlay: true)
        store.recordEvent(trackKey: "流月|混沌", title: "混沌", artist: "流月", album: "混沌", startedAt: yesterday, endedAt: yesterday.addingTimeInterval(240), listenedSeconds: 240, trackDurationSeconds: 245, countedAsPlay: true)
        store.recordEvent(trackKey: "周杰伦|晴天", title: "晴天", artist: "周杰伦", album: "叶惠美", startedAt: today, endedAt: today.addingTimeInterval(180), listenedSeconds: 180, trackDurationSeconds: 269, countedAsPlay: true)
        // Too short (< 3s) should be ignored
        let ignoredId = store.recordEvent(trackKey: "x|y", title: "Skip", artist: "X", album: "", startedAt: today, endedAt: today.addingTimeInterval(1.5), listenedSeconds: 1.5, trackDurationSeconds: 200, countedAsPlay: false)
        XCTAssertEqual(ignoredId, -1)

        let summary = store.summary(range: .allTime, now: today)
        XCTAssertEqual(summary.totalPlays, 3)
        XCTAssertEqual(summary.totalSeconds, 620, accuracy: 0.1)
        XCTAssertEqual(summary.uniqueTracks, 2)
        XCTAssertEqual(summary.uniqueArtists, 2)
        XCTAssertEqual(summary.todayPlays, 1)
        XCTAssertEqual(summary.todaySeconds, 180, accuracy: 0.1)
        XCTAssertEqual(summary.currentStreakDays, 3)
        XCTAssertEqual(summary.longestStreakDays, 3)

        let topTracks = store.topTracks(range: .allTime, limit: 10, now: today)
        XCTAssertEqual(topTracks.first?.title, "混沌")
        XCTAssertEqual(topTracks.first?.playCount, 2)

        let topArtists = store.topArtists(range: .allTime, limit: 10, now: today)
        XCTAssertEqual(topArtists.first?.artist, "流月")

        let dailyCells = store.dailyHeatmap(year: nil, now: today)
        XCTAssertGreaterThanOrEqual(dailyCells.count, 365)
        let todayKey = ListeningStatsStore.formatDateKey(today)
        let todayCell = dailyCells.first(where: { $0.dateKey == todayKey })
        XCTAssertEqual(todayCell?.playCount, 1)
        XCTAssertEqual(todayCell?.topTrackTitle, "晴天")
        XCTAssertGreaterThan(todayCell?.level ?? 0, 0)

        let hourly = store.hourlyHeatmap(range: .allTime, now: today)
        XCTAssertEqual(hourly.count, 7 * 24)
        XCTAssertTrue(hourly.contains(where: { $0.hour == 21 && $0.totalSeconds > 0 }))

        let dayEvents = store.events(onDateKey: todayKey)
        XCTAssertEqual(dayEvents.count, 1)
        XCTAssertEqual(dayEvents.first?.title, "晴天")

        let csv = store.exportCSV()
        XCTAssertTrue(csv.contains("混沌"))
        XCTAssertTrue(csv.contains("晴天"))
    }

    func testSessionTrackerAccumulationAndThreshold() {
        let (store, dir) = makeTempStore()
        defer { try? FileManager.default.removeItem(at: dir) }

        let tracker = ListeningSessionTracker(store: store)
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)

        let trackA = TrackInfo(title: "夜曲", artist: "周杰伦", album: "十一月的萧邦", duration: 226, elapsedTime: 0, playbackRate: 1, timestamp: t0.timeIntervalSince1970, isPlaying: true, bundleIdentifier: TrackInfo.kugouBundleIdentifier)
        let trackB = TrackInfo(title: "稻香", artist: "周杰伦", album: "魔杰座", duration: 223, elapsedTime: 0, playbackRate: 1, timestamp: t0.addingTimeInterval(40).timeIntervalSince1970, isPlaying: true, bundleIdentifier: TrackInfo.kugouBundleIdentifier)

        // Simulate 40s of listening in 5s steps
        tracker.update(track: trackA, at: t0)
        for step in 1...8 {
            tracker.update(track: trackA, at: t0.addingTimeInterval(Double(step * 5)))
        }
        // Switch to track B -> flushes track A
        let flushed = tracker.update(track: trackB, at: t0.addingTimeInterval(42))
        XCTAssertTrue(flushed)

        let events = store.recentEvents(limit: 10)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].title, "夜曲")
        XCTAssertEqual(events[0].listenedSeconds, 42, accuracy: 0.5)
        XCTAssertTrue(events[0].countedAsPlay)
    }
}
