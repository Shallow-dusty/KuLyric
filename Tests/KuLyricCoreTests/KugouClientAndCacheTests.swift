import XCTest
@testable import KuLyricCore

final class KugouClientAndCacheTests: XCTestCase {
    func testCandidateRankingPrefersExactTitleArtistAndDuration() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let client = KugouLyricClient(cacheDirectory: dir)
        let track = TrackInfo(
            title: "混沌",
            artist: "流月",
            album: "混沌",
            duration: 245,
            bundleIdentifier: TrackInfo.kugouBundleIdentifier
        )

        let candidates = [
            KugouLyricCandidate(id: "1", accesskey: "a", song: "混沌 (DJ版)", singer: "未知", durationMs: 180_000, score: 65),
            KugouLyricCandidate(id: "2", accesskey: "b", song: "混沌", singer: "流月", durationMs: 245_100, score: 60),
            KugouLyricCandidate(id: "3", accesskey: "c", song: "混沌", singer: "翻唱", durationMs: 244_000, score: 58)
        ]

        let ranked = client.rankCandidates(candidates, for: track)
        XCTAssertEqual(ranked.first?.id, "2")
    }

    func testLocalKugouCacheReaderDecodesSimulatedContainerKRC() throws {
        let fakeContainer = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let lyricDir = fakeContainer.appendingPathComponent("Documents/Lyric", isDirectory: true)
        try FileManager.default.createDirectory(at: lyricDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fakeContainer) }

        let sample = """
        [ti:晴天]
        [ar:周杰伦]
        [1000,3000]<0,1000,0>示例的<1000,2000,0>第一行
        """
        let encrypted = try XCTUnwrap(KRCDecoder.encryptKRC(sample))
        let krcFile = lyricDir.appendingPathComponent("周杰伦 - 晴天.krc")
        try encrypted.write(to: krcFile)

        let reader = KugouLocalCacheReader(containerRoot: fakeContainer)
        XCTAssertTrue(reader.hasContainerReadAccess)

        let track = TrackInfo(title: "晴天", artist: "周杰伦", duration: 269, bundleIdentifier: TrackInfo.kugouBundleIdentifier)
        let parsed = try XCTUnwrap(reader.findLocalLyric(for: track))
        XCTAssertEqual(parsed.source, .kugouLocalKRC)
        XCTAssertEqual(parsed.lines.first?.text, "示例的第一行")
        XCTAssertTrue(parsed.hasWordTiming)
    }

    func testStatsStoreEmptyDatabaseAndJSONExportRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ListeningStatsStore(databaseURL: dir.appendingPathComponent("empty.sqlite"))
        let emptySummary = store.summary(range: .allTime)
        XCTAssertEqual(emptySummary.totalPlays, 0)
        XCTAssertEqual(emptySummary.currentStreakDays, 0)

        let now = Date()
        store.recordEvent(
            trackKey: "陈奕迅|富士山下",
            title: "富士山下",
            artist: "陈奕迅",
            album: "What's Going On...?",
            startedAt: now.addingTimeInterval(-200),
            endedAt: now,
            listenedSeconds: 200,
            trackDurationSeconds: 259,
            countedAsPlay: true
        )

        let jsonData = store.exportJSON()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode([PlayEventRecord].self, from: jsonData)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].title, "富士山下")
        XCTAssertEqual(decoded[0].artist, "陈奕迅")
    }

    func testSanitizeSearchTitleAndPauseAutoFlush() {
        XCTAssertEqual(KugouLyricClient.sanitizeSearchTitle("富士山下 (Live)"), "富士山下")
        XCTAssertEqual(KugouLyricClient.sanitizeSearchTitle("晴天（伴奏版）"), "晴天")
        XCTAssertEqual(KugouLyricClient.sanitizeSearchTitle("混沌"), "混沌")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ListeningStatsStore(databaseURL: dir.appendingPathComponent("pause.sqlite"))
        let tracker = ListeningSessionTracker(store: store)
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)

        var track = TrackInfo(title: "混沌", artist: "流月", duration: 245, elapsedTime: 0, playbackRate: 1, timestamp: t0.timeIntervalSince1970, isPlaying: true, bundleIdentifier: TrackInfo.kugouBundleIdentifier)
        tracker.update(track: track, at: t0)
        tracker.update(track: track, at: t0.addingTimeInterval(10))
        tracker.update(track: track, at: t0.addingTimeInterval(20))
        tracker.update(track: track, at: t0.addingTimeInterval(32))

        // Pause and wait 16s -> should auto-flush into SQLite promptly
        track.isPlaying = false
        track.playbackRate = 0
        XCTAssertFalse(tracker.update(track: track, at: t0.addingTimeInterval(33)))
        XCTAssertTrue(tracker.update(track: track, at: t0.addingTimeInterval(49)))

        let events = store.recentEvents(limit: 5)
        XCTAssertEqual(events.count, 1)
        XCTAssertTrue(events[0].countedAsPlay)
        XCTAssertGreaterThanOrEqual(events[0].listenedSeconds, 32)
    }
}
