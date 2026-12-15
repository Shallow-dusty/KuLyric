import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Lightweight SQLite-backed listening history & heatmap analytics engine (zero external dependencies).
public final class ListeningStatsStore: @unchecked Sendable {
    public let databaseURL: URL
    private let queue = DispatchQueue(label: "com.asgard.kulyric.stats.sqlite", qos: .utility)
    private var db: OpaquePointer?
    private var failure: String?
    public var lastError: String? { queue.sync { failure } }

    public init(databaseURL: URL? = nil) {
        if let databaseURL {
            self.databaseURL = databaseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let dir = appSupport.appendingPathComponent("KuLyric", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.databaseURL = dir.appendingPathComponent("listening-stats.sqlite")
        }
        openAndMigrate()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private func openAndMigrate() {
        queue.sync {
            guard db == nil else { return }
            failure = nil
            let dir = databaseURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

            if sqlite3_open(databaseURL.path, &db) != SQLITE_OK {
                failure = db.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库"
                sqlite3_close(db)
                db = nil
                return
            }

            sqlite3_busy_timeout(db, 250)
            var version: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &version, nil) == SQLITE_OK,
                  sqlite3_step(version) == SQLITE_ROW, sqlite3_column_int(version, 0) <= 1 else {
                sqlite3_finalize(version)
                failure = "数据库版本不兼容或不可读"
                sqlite3_close(db); db = nil
                return
            }
            let migrate = sqlite3_column_int(version, 0) == 0
            sqlite3_finalize(version)
            execSQL("PRAGMA journal_mode=WAL;")
            execSQL("PRAGMA synchronous=NORMAL;")
            execSQL("PRAGMA foreign_keys=ON;")
            guard failure == nil, execSQL("BEGIN IMMEDIATE;") else {
                sqlite3_close(db); db = nil
                return
            }
            execSQL("""
            CREATE TABLE IF NOT EXISTS play_events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                track_key TEXT NOT NULL,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                album TEXT NOT NULL DEFAULT '',
                started_at REAL NOT NULL,
                ended_at REAL NOT NULL,
                date_key TEXT NOT NULL,
                weekday INTEGER NOT NULL,
                hour INTEGER NOT NULL,
                listened_seconds REAL NOT NULL,
                track_duration_seconds REAL NOT NULL DEFAULT 0,
                counted_as_play INTEGER NOT NULL DEFAULT 1
            );
            """)
            execSQL("CREATE INDEX IF NOT EXISTS idx_pe_date_key ON play_events(date_key);")
            execSQL("CREATE INDEX IF NOT EXISTS idx_pe_started_at ON play_events(started_at);")
            execSQL("CREATE INDEX IF NOT EXISTS idx_pe_track_key ON play_events(track_key);")
            execSQL("CREATE INDEX IF NOT EXISTS idx_pe_artist ON play_events(artist);")
            execSQL("""
            CREATE TABLE IF NOT EXISTS listening_buckets (
                event_id INTEGER NOT NULL REFERENCES play_events(id) ON DELETE CASCADE,
                date_key TEXT NOT NULL, weekday INTEGER NOT NULL, hour INTEGER NOT NULL,
                listened_seconds REAL NOT NULL, counted_as_play INTEGER NOT NULL,
                PRIMARY KEY(event_id, date_key, hour)
            );
            CREATE INDEX IF NOT EXISTS idx_bucket_day ON listening_buckets(date_key);
            CREATE VIEW IF NOT EXISTS listening_activity AS
                SELECT b.*, e.title, e.track_key, e.artist, e.album, e.started_at, e.ended_at, e.track_duration_seconds
                FROM listening_buckets b JOIN play_events e ON e.id=b.event_id;
            """)
            if migrate {
                // Old rows have no pause boundaries; retain their original attribution.
                execSQL("""
                INSERT OR IGNORE INTO listening_buckets SELECT id,date_key,weekday,hour,listened_seconds,counted_as_play FROM play_events;
                PRAGMA user_version=1;
                """)
            }
            if failure == nil { execSQL("COMMIT;") }
            if failure != nil {
                sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
                sqlite3_close(db); db = nil
            }
        }
    }

    // A crash between committing a replayed event and clearing its retry journal must not double-count it.
    func existingEventID(key: String, start: Date) -> Int64? {
        openAndMigrate()
        return queue.sync {
            guard let db else { return nil }
            var stmt: OpaquePointer?
            let sql = "SELECT id FROM play_events WHERE started_at=? AND track_key=? LIMIT 1;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, start.timeIntervalSince1970)
            bindText(stmt, 2, key)
            return sqlite3_step(stmt) == SQLITE_ROW ? sqlite3_column_int64(stmt, 0) : nil
        }
    }

    @discardableResult
    public func recordEvent(
        trackKey: String,
        title: String,
        artist: String,
        album: String,
        startedAt: Date,
        endedAt: Date,
        listenedSeconds: Double,
        trackDurationSeconds: Double,
        countedAsPlay: Bool,
        intervals: [DateInterval]? = nil,
        replacing eventID: Int64? = nil
    ) -> Int64 {
        guard listenedSeconds.isFinite, listenedSeconds >= 3.0, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return -1
        }
        let calendar = Calendar.current
        let dateKey = Self.formatDateKey(startedAt, calendar: calendar)
        // Convert Apple weekday (1=Sun..7=Sat) -> ISO weekday (1=Mon..7=Sun)
        let rawWeekday = calendar.component(.weekday, from: startedAt)
        let isoWeekday = rawWeekday == 1 ? 7 : rawWeekday - 1
        let hour = calendar.component(.hour, from: startedAt)

        let parts = Self.buckets(for: intervals ?? [DateInterval(start: startedAt, duration: listenedSeconds)], calendar: calendar)
        guard !parts.isEmpty else { return -1 }
        if queue.sync(execute: { db == nil }) { openAndMigrate() }
        return queue.sync {
            guard let db else { return -1 }
            failure = nil
            guard execSQL("BEGIN IMMEDIATE;") else { return -1 }
            var committed = false
            defer {
                if !committed {
                    if failure == nil { failure = String(cString: sqlite3_errmsg(db)) }
                    sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
                }
            }
            let sql = """
            INSERT INTO play_events
            (track_key, title, artist, album, started_at, ended_at, date_key, weekday, hour, listened_seconds, track_duration_seconds, counted_as_play, id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET ended_at=excluded.ended_at, listened_seconds=excluded.listened_seconds,
                track_duration_seconds=excluded.track_duration_seconds, counted_as_play=excluded.counted_as_play;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return -1 }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, 1, trackKey)
            bindText(stmt, 2, title)
            bindText(stmt, 3, artist.isEmpty ? "未知歌手" : artist)
            bindText(stmt, 4, album)
            sqlite3_bind_double(stmt, 5, startedAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 6, endedAt.timeIntervalSince1970)
            bindText(stmt, 7, dateKey)
            sqlite3_bind_int(stmt, 8, Int32(isoWeekday))
            sqlite3_bind_int(stmt, 9, Int32(hour))
            sqlite3_bind_double(stmt, 10, listenedSeconds)
            sqlite3_bind_double(stmt, 11, trackDurationSeconds)
            sqlite3_bind_int(stmt, 12, countedAsPlay ? 1 : 0)

            if let eventID { sqlite3_bind_int64(stmt, 13, eventID) }
            guard sqlite3_step(stmt) == SQLITE_DONE else { return -1 }
            let id = eventID ?? sqlite3_last_insert_rowid(db)
            if eventID != nil, !execSQL("DELETE FROM listening_buckets WHERE event_id=\(id);") { return -1 }
            var part: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT INTO listening_buckets VALUES (?,?,?,?,?,?);", -1, &part, nil) == SQLITE_OK else { return -1 }
            defer { sqlite3_finalize(part) }
            for (i, bucket) in parts.enumerated() {
                sqlite3_reset(part)
                sqlite3_bind_int64(part, 1, id)
                bindText(part, 2, bucket.day)
                sqlite3_bind_int(part, 3, Int32(bucket.weekday))
                sqlite3_bind_int(part, 4, Int32(bucket.hour))
                sqlite3_bind_double(part, 5, bucket.seconds)
                sqlite3_bind_int(part, 6, countedAsPlay && i == 0 ? 1 : 0)
                guard sqlite3_step(part) == SQLITE_DONE else { return -1 }
            }
            committed = execSQL("COMMIT;")
            return committed ? id : -1
        }
    }

    public func summary(range: StatsTimeRange = .allTime, now: Date = Date()) -> ListeningSummary {
        queue.sync {
            guard let db else { return ListeningSummary() }
            let calendar = Calendar.current
            let rangeKey = range.startDate(from: now).map { Self.formatDateKey($0) } ?? ""

            var result = ListeningSummary()

            // Range aggregate
            let sqlRange = """
            SELECT
                COALESCE(SUM(listened_seconds), 0),
                COALESCE(SUM(counted_as_play), 0),
                COUNT(DISTINCT track_key),
                COUNT(DISTINCT artist),
                COUNT(DISTINCT date_key)
            FROM listening_activity
            WHERE date_key >= ?;
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sqlRange, -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, rangeKey)
                if sqlite3_step(stmt) == SQLITE_ROW {
                    result.totalSeconds = sqlite3_column_double(stmt, 0)
                    result.totalPlays = Int(sqlite3_column_int64(stmt, 1))
                    result.uniqueTracks = Int(sqlite3_column_int64(stmt, 2))
                    result.uniqueArtists = Int(sqlite3_column_int64(stmt, 3))
                    result.activeDays = Int(sqlite3_column_int64(stmt, 4))
                }
                sqlite3_finalize(stmt)
            }

            // Today aggregate
            let todayKey = Self.formatDateKey(now, calendar: calendar)
            let sqlToday = """
            SELECT COALESCE(SUM(listened_seconds), 0), COALESCE(SUM(counted_as_play), 0)
            FROM listening_activity
            WHERE date_key = ?;
            """
            if sqlite3_prepare_v2(db, sqlToday, -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, todayKey)
                if sqlite3_step(stmt) == SQLITE_ROW {
                    result.todaySeconds = sqlite3_column_double(stmt, 0)
                    result.todayPlays = Int(sqlite3_column_int64(stmt, 1))
                }
                sqlite3_finalize(stmt)
            }

            // Streaks across all time
            let streaks = computeStreaksLocked(now: now, calendar: calendar)
            result.currentStreakDays = streaks.current
            result.longestStreakDays = streaks.longest

            return result
        }
    }

    /// Returns a GitHub-style daily heatmap for a full calendar year (or rolling 365 days when year == nil).
    public func dailyHeatmap(year: Int? = nil, now: Date = Date()) -> [DailyHeatmapCell] {
        queue.sync {
            let calendar = Calendar.current
            let startDate: Date
            let endDate: Date

            if let year {
                var sComp = DateComponents(); sComp.year = year; sComp.month = 1; sComp.day = 1
                var eComp = DateComponents(); eComp.year = year; eComp.month = 12; eComp.day = 31
                startDate = calendar.date(from: sComp) ?? calendar.startOfDay(for: now)
                endDate = calendar.date(from: eComp) ?? calendar.startOfDay(for: now)
            } else {
                endDate = calendar.startOfDay(for: now)
                startDate = calendar.date(byAdding: .day, value: -364, to: endDate) ?? endDate
            }

            let startKey = Self.formatDateKey(startDate, calendar: calendar)
            let endKey = Self.formatDateKey(endDate, calendar: calendar)

            var statsByDay: [String: (seconds: Double, plays: Int)] = [:]
            var topByDay: [String: (title: String, artist: String)] = [:]

            if let db {
                let sql = """
                SELECT date_key, SUM(listened_seconds), SUM(counted_as_play)
                FROM listening_activity
                WHERE date_key >= ? AND date_key <= ?
                GROUP BY date_key;
                """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    bindText(stmt, 1, startKey)
                    bindText(stmt, 2, endKey)
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let dk = columnText(stmt, 0)
                        let sec = sqlite3_column_double(stmt, 1)
                        let cnt = Int(sqlite3_column_int64(stmt, 2))
                        statsByDay[dk] = (sec, cnt)
                    }
                    sqlite3_finalize(stmt)
                }

                // Most-listened track per day
                let sqlTop = """
                SELECT date_key, title, artist FROM (
                    SELECT date_key, title, artist, ROW_NUMBER() OVER (
                        PARTITION BY date_key ORDER BY SUM(listened_seconds) DESC, track_key
                    ) AS position FROM listening_activity
                    WHERE date_key >= ? AND date_key <= ? GROUP BY date_key, track_key
                ) WHERE position = 1;
                """
                if sqlite3_prepare_v2(db, sqlTop, -1, &stmt, nil) == SQLITE_OK {
                    bindText(stmt, 1, startKey)
                    bindText(stmt, 2, endKey)
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let dk = columnText(stmt, 0)
                        if topByDay[dk] == nil {
                            topByDay[dk] = (columnText(stmt, 1), columnText(stmt, 2))
                        }
                    }
                    sqlite3_finalize(stmt)
                }
            }

            let positiveValues = statsByDay.values.map(\.seconds).filter { $0 > 0 }.sorted()
            let thresholds = Self.computeQuartileThresholds(positiveValues)

            var cells: [DailyHeatmapCell] = []
            var cursor = startDate
            while cursor <= endDate {
                let dk = Self.formatDateKey(cursor, calendar: calendar)
                let stat = statsByDay[dk] ?? (0, 0)
                let top = topByDay[dk]
                let level = Self.intensityLevel(for: stat.seconds, thresholds: thresholds)
                cells.append(DailyHeatmapCell(
                    dateKey: dk,
                    date: cursor,
                    totalSeconds: stat.seconds,
                    playCount: stat.plays,
                    topTrackTitle: top?.title,
                    topArtist: top?.artist,
                    level: level
                ))
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }
            return cells
        }
    }

    /// 7 weekdays (Mon=1..Sun=7) x 24 hours matrix for circadian rhythm heatmap.
    public func hourlyHeatmap(range: StatsTimeRange = .allTime, now: Date = Date()) -> [HourlyHeatmapCell] {
        queue.sync {
            let rangeKey = range.startDate(from: now).map { Self.formatDateKey($0) } ?? ""
            var map: [String: (seconds: Double, plays: Int)] = [:]

            if let db {
                let sql = """
                SELECT weekday, hour, SUM(listened_seconds), SUM(counted_as_play)
                FROM listening_activity
                WHERE date_key >= ?
                GROUP BY weekday, hour;
                """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    bindText(stmt, 1, rangeKey)
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let wd = Int(sqlite3_column_int(stmt, 0))
                        let hr = Int(sqlite3_column_int(stmt, 1))
                        let sec = sqlite3_column_double(stmt, 2)
                        let cnt = Int(sqlite3_column_int64(stmt, 3))
                        map["\(wd)-\(hr)"] = (sec, cnt)
                    }
                    sqlite3_finalize(stmt)
                }
            }

            let positives = map.values.map(\.seconds).filter { $0 > 0 }.sorted()
            let thresholds = Self.computeQuartileThresholds(positives)

            var cells: [HourlyHeatmapCell] = []
            cells.reserveCapacity(7 * 24)
            for wd in 1...7 {
                for hr in 0..<24 {
                    let stat = map["\(wd)-\(hr)"] ?? (0, 0)
                    cells.append(HourlyHeatmapCell(
                        weekday: wd,
                        hour: hr,
                        totalSeconds: stat.seconds,
                        playCount: stat.plays,
                        level: Self.intensityLevel(for: stat.seconds, thresholds: thresholds)
                    ))
                }
            }
            return cells
        }
    }

    public func dailyTrend(days: Int = 14, now: Date = Date()) -> [DailyTrendPoint] {
        queue.sync {
            let calendar = Calendar.current
            let endDay = calendar.startOfDay(for: now)
            let startDay = calendar.date(byAdding: .day, value: -(max(1, days) - 1), to: endDay) ?? endDay
            let startKey = Self.formatDateKey(startDay, calendar: calendar)
            let endKey = Self.formatDateKey(endDay, calendar: calendar)

            var map: [String: (seconds: Double, plays: Int)] = [:]
            if let db {
                let sql = """
                SELECT date_key, SUM(listened_seconds), SUM(counted_as_play)
                FROM listening_activity
                WHERE date_key >= ? AND date_key <= ?
                GROUP BY date_key;
                """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    bindText(stmt, 1, startKey)
                    bindText(stmt, 2, endKey)
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        map[columnText(stmt, 0)] = (
                            sqlite3_column_double(stmt, 1),
                            Int(sqlite3_column_int64(stmt, 2))
                        )
                    }
                    sqlite3_finalize(stmt)
                }
            }

            var points: [DailyTrendPoint] = []
            var cursor = startDay
            while cursor <= endDay {
                let dk = Self.formatDateKey(cursor, calendar: calendar)
                let stat = map[dk] ?? (0, 0)
                points.append(DailyTrendPoint(
                    dateKey: dk,
                    date: cursor,
                    totalMinutes: stat.seconds / 60.0,
                    playCount: stat.plays
                ))
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }
            return points
        }
    }

    public func topTracks(range: StatsTimeRange = .allTime, limit: Int = 30, now: Date = Date()) -> [TrackRankingItem] {
        queue.sync {
            guard let db else { return [] }
            let rangeKey = range.startDate(from: now).map { Self.formatDateKey($0) } ?? ""
            let sql = """
            SELECT
                track_key,
                MAX(title),
                MAX(artist),
                MAX(album),
                SUM(counted_as_play) AS plays,
                SUM(listened_seconds) AS total_s,
                MAX(started_at) AS last_at
            FROM listening_activity
            WHERE date_key >= ?
            GROUP BY track_key
            ORDER BY total_s DESC, plays DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, rangeKey)
            sqlite3_bind_int(stmt, 2, Int32(clamping: limit))

            var items: [TrackRankingItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                items.append(TrackRankingItem(
                    trackKey: columnText(stmt, 0),
                    title: columnText(stmt, 1),
                    artist: columnText(stmt, 2),
                    album: columnText(stmt, 3),
                    playCount: Int(sqlite3_column_int64(stmt, 4)),
                    totalSeconds: sqlite3_column_double(stmt, 5),
                    lastPlayedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6))
                ))
            }
            return items
        }
    }

    public func topArtists(range: StatsTimeRange = .allTime, limit: Int = 20, now: Date = Date()) -> [ArtistRankingItem] {
        queue.sync {
            guard let db else { return [] }
            let rangeKey = range.startDate(from: now).map { Self.formatDateKey($0) } ?? ""
            let sql = """
            SELECT
                artist,
                SUM(counted_as_play) AS plays,
                COUNT(DISTINCT track_key) AS tracks,
                SUM(listened_seconds) AS total_s
            FROM listening_activity
            WHERE date_key >= ?
            GROUP BY artist
            ORDER BY total_s DESC, plays DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, rangeKey)
            sqlite3_bind_int(stmt, 2, Int32(clamping: limit))

            var items: [ArtistRankingItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                items.append(ArtistRankingItem(
                    artist: columnText(stmt, 0),
                    playCount: Int(sqlite3_column_int64(stmt, 1)),
                    uniqueTracks: Int(sqlite3_column_int64(stmt, 2)),
                    totalSeconds: sqlite3_column_double(stmt, 3)
                ))
            }
            return items
        }
    }

    public func events(onDateKey dateKey: String) -> [PlayEventRecord] {
        queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT event_id, track_key, title, artist, album, started_at, ended_at, SUM(listened_seconds), track_duration_seconds, SUM(counted_as_play)
            FROM listening_activity
            WHERE date_key = ? GROUP BY event_id
            ORDER BY started_at DESC, event_id DESC;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, dateKey)
            return readEventRows(stmt)
        }
    }

    public func recentEvents(search: String = "", limit: Int = 100) -> [PlayEventRecord] {
        queue.sync {
            guard let db else { return [] }
            let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
            let sql: String
            if trimmed.isEmpty {
                sql = """
                SELECT id, track_key, title, artist, album, started_at, ended_at, listened_seconds, track_duration_seconds, counted_as_play
                FROM play_events
                ORDER BY started_at DESC, id DESC
                LIMIT ?;
                """
            } else {
                sql = """
                SELECT id, track_key, title, artist, album, started_at, ended_at, listened_seconds, track_duration_seconds, counted_as_play
                FROM play_events
                WHERE title LIKE ? OR artist LIKE ? OR album LIKE ?
                ORDER BY started_at DESC, id DESC
                LIMIT ?;
                """
            }

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }

            if trimmed.isEmpty {
                sqlite3_bind_int(stmt, 1, Int32(clamping: limit))
            } else {
                let pattern = "%\(trimmed)%"
                bindText(stmt, 1, pattern)
                bindText(stmt, 2, pattern)
                bindText(stmt, 3, pattern)
                sqlite3_bind_int(stmt, 4, Int32(clamping: limit))
            }
            return readEventRows(stmt)
        }
    }

    public func availableYears(now: Date = Date()) -> [Int] {
        queue.sync {
            let currentYear = Calendar.current.component(.year, from: now)
            var years: Set<Int> = [currentYear]
            if let db {
                let sql = "SELECT DISTINCT SUBSTR(date_key, 1, 4) FROM listening_buckets;"
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        if let y = Int(columnText(stmt, 0)) { years.insert(y) }
                    }
                    sqlite3_finalize(stmt)
                }
            }
            return years.sorted(by: >)
        }
    }

    public func exportCSV() -> String {
        csv(recentEvents(limit: -1))
    }

    private func csv(_ rows: [PlayEventRecord]) -> String {
        var lines = ["id,started_at,ended_at,title,artist,album,listened_seconds,track_duration_seconds,counted_as_play"]
        let iso = ISO8601DateFormatter()
        for r in rows {
            let cols = [
                "\(r.id)",
                iso.string(from: r.startedAt),
                iso.string(from: r.endedAt),
                csvEscape(r.title),
                csvEscape(r.artist),
                csvEscape(r.album),
                String(format: "%.1f", r.listenedSeconds),
                String(format: "%.1f", r.trackDurationSeconds),
                r.countedAsPlay ? "1" : "0"
            ]
            lines.append(cols.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    public func exportJSON() -> Data {
        (try? json(recentEvents(limit: -1))) ?? Data("[]".utf8)
    }

    private func json(_ rows: [PlayEventRecord]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(rows)
    }

    /// Do not replace a backup on a partial read or an encoding failure.
    public func export(to url: URL, asCSV: Bool) throws -> Int {
        let rows = try queue.sync { () throws -> [PlayEventRecord] in
            guard let db else { throw CocoaError(.fileReadUnknown) }
            var stmt: OpaquePointer?
            let sql = """
            SELECT id,track_key,title,artist,album,started_at,ended_at,listened_seconds,track_duration_seconds,counted_as_play
            FROM play_events ORDER BY started_at DESC, id DESC;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
            defer { sqlite3_finalize(stmt) }
            var records: [PlayEventRecord] = []
            while true {
                switch sqlite3_step(stmt) {
                case SQLITE_ROW: records.append(eventRow(stmt))
                case SQLITE_DONE: return records
                default: throw CocoaError(.fileReadUnknown)
                }
            }
        }
        let data = asCSV ? Data(csv(rows).utf8) : try json(rows)
        try data.write(to: url, options: .atomic)
        return rows.count
    }

    // MARK: - Private SQLite Helpers

    private func computeStreaksLocked(now: Date, calendar: Calendar) -> (current: Int, longest: Int) {
        guard let db else { return (0, 0) }
        let sql = "SELECT DISTINCT date_key FROM listening_buckets ORDER BY date_key ASC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return (0, 0) }
        defer { sqlite3_finalize(stmt) }

        var dateKeys: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            dateKeys.append(columnText(stmt, 0))
        }
        guard !dateKeys.isEmpty else { return (0, 0) }

        let fmt = DateFormatter()
        fmt.calendar = calendar
        fmt.dateFormat = "yyyy-MM-dd"
        let dates = dateKeys.compactMap { fmt.date(from: $0) }.map { calendar.startOfDay(for: $0) }
        guard !dates.isEmpty else { return (0, 0) }

        var longest = 1
        var run = 1
        for i in 1..<dates.count {
            let diff = calendar.dateComponents([.day], from: dates[i - 1], to: dates[i]).day ?? 0
            if diff == 1 {
                run += 1
                longest = max(longest, run)
            } else if diff > 1 {
                run = 1
            }
        }

        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        var current = 0
        if let last = dates.last, last == today || last == yesterday {
            current = 1
            var idx = dates.count - 1
            while idx > 0 {
                let diff = calendar.dateComponents([.day], from: dates[idx - 1], to: dates[idx]).day ?? 0
                if diff == 1 {
                    current += 1
                    idx -= 1
                } else {
                    break
                }
            }
        }
        return (current, longest)
    }

    private func readEventRows(_ stmt: OpaquePointer?) -> [PlayEventRecord] {
        var rows: [PlayEventRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append(eventRow(stmt))
        }
        return rows
    }

    private func eventRow(_ stmt: OpaquePointer?) -> PlayEventRecord {
        PlayEventRecord(
            id: sqlite3_column_int64(stmt, 0),
            trackKey: columnText(stmt, 1),
            title: columnText(stmt, 2),
            artist: columnText(stmt, 3),
            album: columnText(stmt, 4),
            startedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)),
            endedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6)),
            listenedSeconds: sqlite3_column_double(stmt, 7),
            trackDurationSeconds: sqlite3_column_double(stmt, 8),
            countedAsPlay: sqlite3_column_int(stmt, 9) != 0
        )
    }

    @discardableResult
    private func execSQL(_ sql: String) -> Bool {
        guard let db, failure == nil else { return false }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            failure = String(cString: sqlite3_errmsg(db))
            return false
        }
        return true
    }

    private struct Bucket {
        let day: String, weekday: Int, hour: Int
        var seconds: Double
    }

    private static func buckets(for intervals: [DateInterval], calendar: Calendar) -> [Bucket] {
        var result: [Bucket] = []
        var indices: [String: Int] = [:]
        for interval in intervals {
            var cursor = interval.start
            while cursor < interval.end {
                guard let hour = calendar.dateInterval(of: .hour, for: cursor), hour.end > cursor else { return [] }
                let end = min(interval.end, hour.end)
                let day = formatDateKey(cursor, calendar: calendar)
                let h = calendar.component(.hour, from: cursor)
                let key = day + ":" + String(h)
                if let index = indices[key] {
                    result[index].seconds += end.timeIntervalSince(cursor)
                } else {
                    indices[key] = result.count
                    let weekday = (calendar.component(.weekday, from: cursor) + 5) % 7 + 1
                    result.append(Bucket(day: day, weekday: weekday, hour: h, seconds: end.timeIntervalSince(cursor)))
                }
                cursor = end
            }
        }
        return result
    }

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
    }

    private func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }

    private func csvEscape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r") {
            return "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return s
    }

    public static func formatDateKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    private static func computeQuartileThresholds(_ sortedPositive: [Double]) -> (Double, Double, Double) {
        guard !sortedPositive.isEmpty else { return (1, 2, 3) }
        func pct(_ p: Double) -> Double {
            let idx = min(sortedPositive.count - 1, max(0, Int(Double(sortedPositive.count - 1) * p)))
            return sortedPositive[idx]
        }
        return (pct(0.25), pct(0.55), pct(0.82))
    }

    private static func intensityLevel(for value: Double, thresholds: (Double, Double, Double)) -> Int {
        guard value > 0 else { return 0 }
        if value <= thresholds.0 { return 1 }
        if value <= thresholds.1 { return 2 }
        if value <= thresholds.2 { return 3 }
        return 4
    }
}
