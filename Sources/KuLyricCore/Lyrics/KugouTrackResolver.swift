import Foundation
import SQLite3

/// KuGou's recording ID, audio file hash and lyric ID have different lifetimes.
/// They must not be substituted for one another or for MediaRemote's opaque UUID.
struct KugouRecording: Sendable {
    struct Link: Sendable {
        let lyricID: String
        let filename: String
    }
    let mixID: String
    let audioHash: String?
    let links: [Link]

    func contains(lyricID: String?) -> Bool {
        guard let lyricID else { return false }
        return links.contains { $0.lyricID == lyricID }
    }
}

/// Short-lived, read-only lookups on track changes. No persistent connection or
/// write transaction against the player's private, version-dependent schema.
struct KugouTrackResolver {
    let directory: URL
    private var catalog: URL { directory.appendingPathComponent("kugou3.sqlite") }
    private var files: URL { directory.appendingPathComponent("filemgr.sqlite") }
    var hasCatalog: Bool { FileManager.default.isReadableFile(atPath: catalog.path) }

    /// Probe the same tables as playback. The container root may be listable
    /// even when macOS denies read access to the database itself.
    var canReadCatalog: Bool {
        let result = Self.query(catalog, """
            SELECT EXISTS (SELECT 1 FROM RecentPlay r JOIN Allmusic a ON a.rowid = r.songid
                           JOIN LyricAdjust l ON l.mixId = a.mixId WHERE l.lyricID IS NOT NULL)
            """, nil) { _ in true }
        return result.first == true
    }

    private struct Record {
        let id: String
        let album: String
        let hash: String?
    }

    func resolve(_ track: TrackInfo) -> KugouRecording? {
        guard track.isKugou, track.isValidTrack, !track.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              track.duration.isFinite, track.duration > 0, !Task.isCancelled else { return nil }
        let name = LyricMatcher.normalized(track.displayArtist + " - " + track.displayTitle)
        let album = LyricMatcher.normalized(track.album)
        let seconds = String(track.duration)
        // RecentPlay can lag a track change. Never trust the newest row alone.
        // Bound the result by duration before comparing the full, unabridged credit.
        func record(_ stmt: OpaquePointer) -> Record? {
            let id = Self.text(stmt, 0)
            guard Self.validID(id), LyricMatcher.normalized(Self.text(stmt, 1)) == name else { return nil }
            return Record(id: id, album: LyricMatcher.normalized(Self.text(stmt, 2)), hash: Self.hash(stmt, 3))
        }
        let recent = Self.query(catalog, """
            SELECT a.mixId, a.musicname, a.albumname, a.musichash
            FROM RecentPlay r JOIN Allmusic a ON a.rowid = r.songid
            WHERE abs(a.musictime - ?1) <= 2 AND a.musictime > 0
            """, seconds, record)
        let candidates: [Record]
        if recent.isEmpty {
            // The file manager sometimes has different display credits. Its duration is in ms.
            candidates = Self.query(files, """
                SELECT mixId, musicname, '', filehash FROM file
                WHERE length(filepath) > 0 AND duration > 0 AND abs(duration / 1000.0 - ?1) <= 2
                """, seconds, record)
        } else {
            let exact = recent.filter { !album.isEmpty && $0.album == album }
            candidates = exact.isEmpty ? recent.filter { album.isEmpty || $0.album.isEmpty } : exact
        }
        guard let chosen = candidates.first, candidates.allSatisfy({ $0.id == chosen.id }), !Task.isCancelled else { return nil }

        // filehash identifies the cached quality; Allmusic.musichash often names a different one.
        let hashes = Self.query(files, """
            SELECT filehash FROM file WHERE mixId = ?1 AND length(filepath) > 0
            ORDER BY lastmotifytime DESC
            """, chosen.id) { Self.hash($0, 0) }
        let audioHash = hashes.first ?? chosen.hash
        let links: [KugouRecording.Link] = Self.query(catalog, """
            SELECT lyricID, LyricFileName FROM LyricAdjust WHERE mixId = ?1
            ORDER BY downloadDate DESC, rowid DESC
            """, chosen.id) { stmt in
                let id = Self.text(stmt, 0)
                guard Self.validID(id) else { return nil }
                return KugouRecording.Link(lyricID: id, filename: Self.text(stmt, 1))
            }
        // Stable sort keeps newest first within the same audio quality.
        let ordered = links.sorted { lhs, rhs in
            guard let audioHash else { return false }
            func matches(_ link: KugouRecording.Link) -> Bool {
                let stem = (link.filename as NSString).deletingPathExtension
                return stem.lowercased().hasSuffix("_" + audioHash)
            }
            return matches(lhs) && !matches(rhs)
        }
        return KugouRecording(mixID: chosen.id, audioHash: audioHash, links: ordered)
    }

    private static func validID(_ value: String) -> Bool {
        guard let id = UInt64(value), id > 0 else { return false }
        return String(id) == value
    }

    private static func hash(_ stmt: OpaquePointer, _ column: Int32) -> String? {
        let hash = text(stmt, column)
        guard hash.utf8.count == 32, hash.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return hash.lowercased()
    }

    private static func text(_ stmt: OpaquePointer, _ column: Int32) -> String {
        guard let value = sqlite3_column_text(stmt, column) else { return "" }
        return String(cString: value)
    }

    /// Missing tables, lock contention and partial reads are all fallback cases.
    private static func query<T>(_ url: URL, _ sql: String, _ parameter: String?,
                                 _ read: (OpaquePointer) -> T?) -> [T] {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        guard !Task.isCancelled, sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let db = connection else { return [] }
        sqlite3_busy_timeout(db, 40)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let stmt = statement else { return [] }
        if let parameter {
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(stmt, 1, parameter, -1, transient) == SQLITE_OK else { return [] }
        }
        var result: [T] = []
        while !Task.isCancelled {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: if let value = read(stmt) { result.append(value) }
            case SQLITE_DONE: return result
            default: return []
            }
        }
        return []
    }
}
