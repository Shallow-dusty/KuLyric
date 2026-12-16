import Foundation
import SQLite3
import XCTest
@testable import KuLyricCore

final class RegressionTests: XCTestCase {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let start = Date(timeIntervalSince1970: 1_750_000_000)
    private var dbURL: URL { dir.appendingPathComponent("test.sqlite") }
    private var track: TrackInfo {
        TrackInfo(title: "晴天", artist: "周杰伦", duration: 60, playbackRate: 1,
                  timestamp: start.timeIntervalSince1970, isPlaying: true, bundleIdentifier: TrackInfo.kugouBundleIdentifier)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    private func writeKRC(_ filename: String, title: String) throws {
        let folder = dir.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try XCTUnwrap(KRCDecoder.encryptKRC("[ti:\(title)]\n[ar:周杰伦]\n[0,1000]<0,1000,0>测试"))
        try data.write(to: folder.appendingPathComponent(filename))
    }

    func testSameArtistAndMislabeledKRCDoNotMatch() throws {
        try writeKRC("周杰伦 - 夜曲.krc", title: "夜曲")
        try writeKRC("周杰伦 - 晴天.krc", title: "稻香")
        let reader = KugouLocalCacheReader(containerRoot: dir)
        XCTAssertNil(reader.findLocalLyric(for: track))
        try writeKRC("周杰伦 - 晴天.krc", title: "晴天")
        XCTAssertEqual(reader.findLocalLyric(for: track)?.title, "晴天")
    }

    func testKuGouHashedFilenameWithSoundtrackCredit() throws {
        let folder = dir.appendingPathComponent("Library/Application Support/com.kugou.mac.Music/Caches/kgLyric")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let reader = KugouLocalCacheReader(containerRoot: dir)
        let target = TrackInfo(title: "星际线", artist: "示例歌手", duration: 213.123)
        let krc = try XCTUnwrap(KRCDecoder.encryptKRC("[ti:星际线 (星际漫游主题曲)]\n[ar:示例歌手]\n[19000,4000]<0,4000,0>测试"))
        try krc.write(to: folder.appendingPathComponent("示例歌手 - 星际线_Live.krc"))
        XCTAssertNil(reader.findLocalLyric(for: target))
        try krc.write(to: folder.appendingPathComponent("示例歌手 - 星际线_0123456789abcdef0123456789ABCDEF.krc"))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(3)], ofItemAtPath: folder.path)
        let lyric = try XCTUnwrap(reader.findLocalLyric(for: target))
        XCTAssertEqual(lyric.source, .kugouLocalKRC)
        XCTAssertTrue(lyric.hasWordTiming)
        XCTAssertEqual(lyric.snapshot(atTimeMs: 20000).currentIndex, 0)
    }

    func testTitleCreditMatchingDoesNotAdmitOtherRecordings() {
        XCTAssertTrue(LyricMatcher.matches(title: "晴天（电影《示例》片尾曲）", artist: track.artist, track: track))
        for title in ["晴天 (Live)", "晴天 (Live 主题曲)", "晴天 (伴奏)", "晴天 (Live) (电影主题曲)", "另一首 (主题曲)"] {
            XCTAssertFalse(LyricMatcher.matches(title: title, artist: track.artist, track: track), title)
        }
        XCTAssertFalse(LyricMatcher.matches(title: "晴天 (主题曲)", artist: "其他歌手", track: track))
        let long = KugouLyricCandidate(id: "1", accesskey: "fixture", song: "晴天 (电影主题曲)", singer: track.artist, durationMs: 120000, score: 100)
        XCTAssertFalse(LyricMatcher.accepts(long, for: track))
    }

    func testLocalLRCSourceAndCandidateConfidence() throws {
        let folder = dir.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("[00:00.00]测试".utf8).write(to: folder.appendingPathComponent("周杰伦 - 晴天.lrc"))
        XCTAssertEqual(KugouLocalCacheReader(containerRoot: dir).findLocalLyric(for: track)?.source, .kugouLocalLRC)
        var candidate = KugouLyricCandidate(id: "1", accesskey: "test", song: "晴天", singer: "周杰伦", durationMs: 60000, score: 90)
        XCTAssertTrue(LyricMatcher.accepts(candidate, for: track))
        candidate.durationMs = 80000
        XCTAssertFalse(LyricMatcher.accepts(candidate, for: track))
        candidate.durationMs = 60000
        candidate.song = "晴天 (Live)"
        XCTAssertFalse(LyricMatcher.accepts(candidate, for: track))
    }

    func testSubtitleNeedsArtistAndCloseDurationAndDoesNotEraseEditions() {
        var target = TrackInfo(title: "远航（下一站）", artist: "歌手", duration: 182.4)
        var candidate = KugouLyricCandidate(id: "1", accesskey: "test", song: "远航", singer: "歌手", durationMs: 182000, score: 80)
        XCTAssertTrue(LyricMatcher.accepts(candidate, for: target))
        candidate.durationMs = 176000
        XCTAssertFalse(LyricMatcher.accepts(candidate, for: target))
        candidate.durationMs = 182000
        candidate.song = "远航 (另一站)"
        XCTAssertFalse(LyricMatcher.accepts(candidate, for: target))
        candidate.song = "远航"
        target.artist = ""
        XCTAssertFalse(LyricMatcher.accepts(candidate, for: target))
        target.artist = "歌手"
        for edition in ["Live", "Remix", "DJ版", "翻唱", "纯音乐", "伴奏", "Acoustic", "Demo", "现场"] {
            target.title = "远航 (\(edition))"
            XCTAssertFalse(LyricMatcher.accepts(candidate, for: target), edition)
        }
    }

    func testAliasesAndCollaboratorsMustAccountForEveryCredit() {
        let song = TrackInfo(title: "远航", artist: "示例（海风）、朋友", duration: 182)
        for artist in ["海风/朋友", "朋友 & 示例", "示例（海风），朋友"] {
            XCTAssertTrue(LyricMatcher.matches(title: song.title, artist: artist, track: song), artist)
        }
        for artist in ["海风", "示例", "风、朋友", "别人、朋友", "海风、朋友、第三人"] {
            XCTAssertFalse(LyricMatcher.matches(title: song.title, artist: artist, track: song), artist)
        }
    }

    func testLocalSubtitleLookupChecksFilenameAndEmbeddedCredits() throws {
        let folder = dir.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let song = TrackInfo(title: "远航（下一站）", artist: "示例（海风）", duration: 182)
        func save(_ name: String, _ metadata: String) throws {
            let bytes = try XCTUnwrap(KRCDecoder.encryptKRC(metadata + "[150000,1000]<0,1000,0>测试"))
            try bytes.write(to: folder.appendingPathComponent(name))
        }
        try save("别人 - 远航.krc", "")
        try save("远航.krc", "")
        try save("示例（海风） - 远航.krc", "[ti:远航 (Remix)]\n[ar:海风]\n")
        XCTAssertNil(KugouLocalCacheReader(containerRoot: dir).findLocalLyric(for: song))
        try save("海风 - 远航_0123456789abcdef0123456789abcdef.krc", "")
        let lyric = try XCTUnwrap(KugouLocalCacheReader(containerRoot: dir).findLocalLyric(for: song))
        XCTAssertEqual(lyric.title, song.title)
        XCTAssertEqual(lyric.artist, song.artist)
        XCTAssertTrue(lyric.hasWordTiming)
    }

    func testRecordingIdentitySeparatesVersions() {
        var other = track
        other.duration = 80
        XCTAssertEqual(track.trackKey, other.trackKey)
        XCTAssertNotEqual(track.recordingKey, other.recordingKey)
        other.duration = 60
        other.album = "Live"
        XCTAssertNotEqual(track.recordingKey, other.recordingKey)
    }

    func testInterludeOutroAndOversizedTimestamps() {
        let lyric = KRCDecoder.parseKRCText("[0,1000]第一句\n[12000,1000]第二句\n[9223372036854775807,1000]坏数据")
        XCTAssertEqual(lyric.lines.count, 2)
        XCTAssertNil(lyric.snapshot(atTimeMs: 5000).currentLine)
        XCTAssertEqual(lyric.snapshot(atTimeMs: 5000).nextLine?.text, "第二句")
        XCTAssertNil(lyric.snapshot(atTimeMs: 16000).currentLine)
        XCTAssertNil(lyric.snapshot(atTimeMs: 16000).nextLine)
    }

    func testExpansionLimit() throws {
        let compressed = try XCTUnwrap(KRCDecoder.encryptKRC(String(repeating: "a", count: 4 * 1024 * 1024 + 1)))
        XCTAssertThrowsError(try KRCDecoder.decryptKRC(compressed))
    }

    func testLegacyConfigAndCorruptFilePreservation() throws {
        let store = ConfigStore(baseDirectory: dir)
        try Data(#"{"fontName":"Songti SC","fontSize":500,"isLocked":true}"#.utf8).write(to: store.configURL)
        let config = store.loadConfig()
        XCTAssertTrue(config.isLocked)
        XCTAssertEqual(config.fontName, "Songti SC")
        XCTAssertEqual(config.fontSize, 72)
        XCTAssertTrue(config.onlyShowForKugou)
        XCTAssertFalse(config.allowOtherPlayerSearch)
        let bad = Data("invalid".utf8)
        try bad.write(to: store.configURL)
        store.saveConfig(store.loadConfig())
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first { $0.pathExtension == "bak" })
        XCTAssertEqual(try Data(contentsOf: backup), bad)
    }

    func testPauseResumeCheckpointsOnePlay() {
        let store = ListeningStatsStore(databaseURL: dbURL)
        let tracker = ListeningSessionTracker(store: store)
        var playing = track
        playing.duration = 300
        for t in stride(from: 0, through: 40, by: 5) { tracker.update(track: playing, at: start.addingTimeInterval(Double(t))) }
        var paused = playing
        paused.isPlaying = false
        tracker.update(track: paused, at: start.addingTimeInterval(40))
        XCTAssertTrue(tracker.update(track: paused, at: start.addingTimeInterval(56)))
        playing.timestamp = start.timeIntervalSince1970 + 60
        playing.elapsedTime = 40
        for t in stride(from: 60, through: 100, by: 5) { tracker.update(track: playing, at: start.addingTimeInterval(Double(t))) }
        tracker.flush(at: start.addingTimeInterval(100))
        XCTAssertEqual(store.recentEvents().count, 1)
        XCTAssertEqual(store.summary().totalPlays, 1)
        XCTAssertEqual(store.summary().totalSeconds, 80, accuracy: 0.001)
    }

    func testThreeLoopsWithSparseMediaRemoteProgress() {
        let store = ListeningStatsStore(databaseURL: dbURL)
        let tracker = ListeningSessionTracker(store: store)
        for cycle in 0..<3 {
            var playing = track
            playing.timestamp = start.timeIntervalSince1970 + Double(cycle * 60)
            for t in stride(from: 0, to: 60, by: 5) {
                tracker.update(track: playing, at: start.addingTimeInterval(Double(cycle * 60 + t)))
            }
        }
        tracker.flush(at: start.addingTimeInterval(180))
        XCTAssertEqual(store.summary().totalPlays, 3)
        XCTAssertEqual(store.summary().totalSeconds, 180, accuracy: 0.001)
    }

    func testSeekAndDisconnectDoNotCreateGhostPlays() {
        let store = ListeningStatsStore(databaseURL: dbURL)
        let tracker = ListeningSessionTracker(store: store)
        var playing = track
        for t in stride(from: 0, through: 35, by: 5) { tracker.update(track: playing, at: start.addingTimeInterval(Double(t))) }
        playing.timestamp = start.timeIntervalSince1970 + 35
        tracker.update(track: playing, at: start.addingTimeInterval(35))
        tracker.update(track: nil, at: start.addingTimeInterval(40))
        tracker.update(track: nil, at: start.addingTimeInterval(500))
        XCTAssertEqual(store.summary().totalPlays, 1)
        XCTAssertEqual(store.summary().totalSeconds, 40, accuracy: 0.001)
    }

    func testSleepAndStalePlayingFlagAreBounded() {
        let store = ListeningStatsStore(databaseURL: dbURL)
        let tracker = ListeningSessionTracker(store: store)
        for t in 0...120 { tracker.update(track: track, at: start.addingTimeInterval(Double(t))) }
        tracker.flush(at: start.addingTimeInterval(600))
        XCTAssertEqual(store.summary().totalSeconds, 60, accuracy: 0.001)
    }

    func testMidnightBucketsKeepSingleSessionAndCorrectDayTotals() throws {
        let store = ListeningStatsStore(databaseURL: dbURL)
        let midnight = Calendar.current.startOfDay(for: Date())
        let before = midnight.addingTimeInterval(-60), end = midnight.addingTimeInterval(180)
        store.recordEvent(trackKey: "a", title: "test", artist: "artist", album: "", startedAt: before, endedAt: end,
                          listenedSeconds: 240, trackDurationSeconds: 300, countedAsPlay: true)
        XCTAssertEqual(store.summary(now: end).todaySeconds, 180, accuracy: 0.001)
        XCTAssertEqual(store.summary(range: .today, now: end).totalSeconds, 180, accuracy: 0.001)
        XCTAssertEqual(store.summary(now: end).totalPlays, 1)
        XCTAssertEqual(store.recentEvents().count, 1)
        let events = store.events(onDateKey: ListeningStatsStore.formatDateKey(end))
        XCTAssertEqual(try XCTUnwrap(events.first).listenedSeconds, 180, accuracy: 0.001)
        XCTAssertEqual(store.hourlyHeatmap().filter { $0.hour == 23 }.reduce(0) { $0 + $1.totalSeconds }, 60, accuracy: 0.001)
        for offset in 0...6 { XCTAssertEqual(store.dailyHeatmap(now: end.addingTimeInterval(Double(offset * 86400))).count, 365) }
    }

    func testFailedWriteRetriedExactlyOnce() throws {
        let store = ListeningStatsStore(databaseURL: dbURL)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TRIGGER fail BEFORE INSERT ON listening_buckets BEGIN SELECT RAISE(ABORT,'test'); END;", nil, nil, nil), SQLITE_OK)
        let tracker = ListeningSessionTracker(store: store)
        tracker.update(track: track, at: start)
        tracker.update(track: nil, at: start.addingTimeInterval(10))
        XCTAssertEqual(tracker.pendingCount, 1)
        XCTAssertNotNil(store.lastError)
        XCTAssertTrue(store.recentEvents().isEmpty)
        XCTAssertEqual(sqlite3_exec(db, "DROP TRIGGER fail;", nil, nil, nil), SQLITE_OK)
        XCTAssertTrue(tracker.retryPending())
        XCTAssertFalse(tracker.retryPending())
        XCTAssertEqual(store.recentEvents().count, 1)
        XCTAssertNil(store.lastError)
    }

    func testPendingWriteSurvivesRestartAndReplayIsIdempotent() throws {
        let store = ListeningStatsStore(databaseURL: dbURL)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TRIGGER fail BEFORE INSERT ON play_events BEGIN SELECT RAISE(ABORT,'test'); END;", nil, nil, nil), SQLITE_OK)
        let tracker = ListeningSessionTracker(store: store)
        tracker.update(track: track, at: start)
        tracker.flush(at: start.addingTimeInterval(10))
        let url = dbURL.appendingPathExtension("pending.json")
        let journal = try Data(contentsOf: url)
        XCTAssertEqual(sqlite3_exec(db, "DROP TRIGGER fail;", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(ListeningSessionTracker(store: store).pendingCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try journal.write(to: url)
        XCTAssertEqual(ListeningSessionTracker(store: store).pendingCount, 0)
        XCTAssertEqual(store.recentEvents().count, 1)
    }

    func testLegacyMigrationAndFullExport() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        let schema = """
        CREATE TABLE play_events(id INTEGER PRIMARY KEY,track_key TEXT,title TEXT,artist TEXT,album TEXT,started_at REAL,ended_at REAL,
          date_key TEXT,weekday INTEGER,hour INTEGER,listened_seconds REAL,track_duration_seconds REAL,counted_as_play INTEGER);
        WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<201)
        INSERT INTO play_events SELECT i,'t','Title','Artist','',i,i+40,'2025-01-01',3,12,40,180,1 FROM n;
        """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let store = ListeningStatsStore(databaseURL: dbURL)
        XCTAssertEqual(store.events(onDateKey: "2025-01-01").count, 201)
        XCTAssertEqual(store.summary().totalPlays, 201)
        let url = dir.appendingPathComponent("backup.json")
        XCTAssertEqual(try store.export(to: url, asCSV: false), 201)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [Any])?.count, 201)
        XCTAssertThrowsError(try store.export(to: dir, asCSV: true))
        XCTAssertEqual(ListeningStatsStore(databaseURL: dbURL).summary().totalPlays, 201)
    }
}
