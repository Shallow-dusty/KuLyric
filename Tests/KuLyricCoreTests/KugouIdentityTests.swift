import Foundation
import SQLite3
import XCTest
@testable import KuLyricCore

private final class IdentityEndpoint: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { fields.first { $0.name == name }?.value }
        let body: [String: Any]
        if url.path == "/search" {
            let exact = value("album_audio_id") == "101" && value("hash") == String(repeating: "a", count: 32)
            let plain = value("album_audio_id") == nil && value("hash") == nil
            let id = exact ? "901" : (plain ? "902" : "903")
            body = ["candidates": [["id": id, "accesskey": "fixture", "song": "航线", "singer": "歌手", "duration": 180000]]]
        } else {
            let id = value("id") ?? ""
            let title = id == "902" ? "航线" : "track 5"
            let data = KRCDecoder.encryptKRC("[ti:\(title)]\n[ar:歌手]\n[0,2000]<0,2000,0>\(id)")!
            body = ["content": data.base64EncodedString()]
        }
        let http = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class KugouIdentityTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var folder: URL { root.appendingPathComponent("Library/Application Support/com.kugou.mac.Music") }
    private var lyrics: URL { folder.appendingPathComponent("Caches/kgLyric") }
    private var reader: KugouLocalCacheReader { KugouLocalCacheReader(containerRoot: root) }
    private let audioHash = String(repeating: "a", count: 32)
    private let track = TrackInfo(title: "航线", artist: "歌手", album: "海", duration: 180.2, bundleIdentifier: TrackInfo.kugouBundleIdentifier)

    private func client() -> KugouLyricClient {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [IdentityEndpoint.self]
        return KugouLyricClient(cacheDirectory: root.appendingPathComponent("own"), localReader: reader, session: URLSession(configuration: cfg))
    }

    private func sql(_ sql: String, database: String = "kugou3.sqlite") throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(folder.appendingPathComponent(database).path, &db) == SQLITE_OK,
              sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }

    private func file(_ filename: String, _ text: String, start: Int = 0) throws {
        let content = "[ti:track 5]\n[ar:旧艺名]\n[\(start),1000]<0,1000,0>\(text)"
        try XCTUnwrap(KRCDecoder.encryptKRC(content)).write(to: lyrics.appendingPathComponent(filename))
    }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: lyrics, withIntermediateDirectories: true)
        try sql("""
            CREATE TABLE Allmusic(mixId TEXT, musicname TEXT, albumname TEXT, musictime REAL, musichash TEXT);
            CREATE TABLE RecentPlay(songid INTEGER, LastPlayTime REAL);
            CREATE TABLE LyricAdjust(mixId TEXT, lyricID TEXT, LyricFileName TEXT, downloadDate TEXT);
            INSERT INTO Allmusic VALUES('101','歌手 - 航线','海',180,'\(audioHash)'),('102','歌手 - 航线 (Live)','海',180,NULL);
            INSERT INTO RecentPlay VALUES(1,1),(2,2);
            INSERT INTO LyricAdjust VALUES('101','901','别名.krc','2026-01-01'),('102','999','现场.krc','2026-01-02');
            """)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    func testNumericLinkOverridesBadTagsAndStaleCacheButNotManualSelection() async throws {
        try file("901.krc", "数字关联")
        try file("999.krc", "上一首")
        let c = client()
        let alternate = LyricResolution(KRCDecoder.parseLRCText("[00:00.00]另选"))
        try c.commit(alternate, for: track.recordingKey, manual: false)
        let result = try await c.resolveLyrics(for: track)
        XCTAssertEqual(result.mixID, "101")
        XCTAssertEqual(result.candidateID, "901")
        XCTAssertEqual(result.lyric?.title, track.title)
        XCTAssertEqual(result.lyric?.artist, track.artist)
        XCTAssertEqual(result.lyric?.lines.first?.text, "数字关联")
        try c.commit(alternate, for: track.recordingKey, manual: true)
        let manual = try await c.resolveLyrics(for: track)
        XCTAssertTrue(manual.cached)
        XCTAssertEqual(manual.lyric?.lines.first?.text, "另选")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("filemgr.sqlite").path))
    }

    func testAmbiguousOrStaleRecentPlayCannotSupplyPreviousID() throws {
        try sql("INSERT INTO Allmusic VALUES('103','歌手 - 航线','岛',180.3,NULL); INSERT INTO RecentPlay VALUES(3,3)")
        var song = track
        song.album = ""
        XCTAssertNil(reader.resolver.resolve(song))
        song.album = "岛"
        XCTAssertEqual(reader.resolver.resolve(song)?.mixID, "103")
        song.duration = 160
        XCTAssertNil(reader.resolver.resolve(song))
        song = track
        song.title = "新歌"
        XCTAssertNil(reader.resolver.resolve(song))
        song = track
        song.duration = 0
        XCTAssertNil(reader.resolver.resolve(song))
    }

    func testFileHashWinsThenNewestAndCorruptFilesFallBack() throws {
        try sql("""
            CREATE TABLE file(mixId INTEGER,filehash TEXT,filepath TEXT,lastmotifytime REAL);
            INSERT INTO file VALUES(101,'\(audioHash)','song.kgm',1);
            """, database: "filemgr.sqlite")
        try sql("""
            UPDATE LyricAdjust SET LyricFileName='对应_\(audioHash).krc' WHERE lyricID='901';
            INSERT INTO LyricAdjust VALUES('101','902','其他.krc','2026-02-01'),('101','903','旧.krc','2025-01-01');
            """)
        try file("901.krc", "对应音质")
        try file("902.krc", "最新")
        try file("903.krc", "更早")
        XCTAssertEqual(reader.findLocalLyric(for: track)?.lines.first?.text, "对应音质")
        try file("901.krc", "越界", start: 220000)
        XCTAssertEqual(reader.findLocalLyric(for: track)?.lines.first?.text, "最新")
        try Data("broken".utf8).write(to: lyrics.appendingPathComponent("902.krc"))
        try file("其他.krc", "按表内文件名")
        XCTAssertEqual(reader.findLocalLyric(for: track)?.lines.first?.text, "按表内文件名")
    }

    func testFileManagerHashWithoutLyricAdjustOrRecentRow() throws {
        try sql("DELETE FROM RecentPlay; DROP TABLE LyricAdjust")
        try sql("""
            CREATE TABLE file(mixId INTEGER,filehash TEXT,filepath TEXT,lastmotifytime REAL,musicname TEXT,duration INTEGER);
            INSERT INTO file VALUES(101,'\(audioHash)','song.kgm',1,'歌手 - 航线',180000);
            """, database: "filemgr.sqlite")
        try file("其他 - 旧标题_\(audioHash).krc", "文件关联")
        XCTAssertEqual(reader.findLocalLyric(for: track)?.lines.first?.text, "文件关联")
    }

    func testMissingSchemaAndUnsafeFilenamesUseNormalFallback() throws {
        XCTAssertTrue(client().canReadKugouCatalog)
        try file("../outside.krc", "目录外")
        try sql("UPDATE LyricAdjust SET LyricFileName='../outside.krc' WHERE lyricID='901'")
        XCTAssertNil(reader.findLocalLyric(for: track))
        try sql("DROP TABLE Allmusic")
        XCTAssertFalse(client().canReadKugouCatalog)
        try Data("[00:00.00]普通匹配".utf8).write(to: lyrics.appendingPathComponent("歌手 - 航线.lrc"))
        XCTAssertEqual(reader.findLocalLyric(for: track)?.lines.first?.text, "普通匹配")
    }

    func testOnlineLinkedIDAndOptOut() async throws {
        try file("901.krc", "不应读取")
        let c = client()
        let forced = try await c.resolveLyrics(for: track, forceRefresh: true)
        XCTAssertEqual(forced.mixID, "101")
        XCTAssertEqual(forced.lyric?.lines.first?.text, "901")
        let off = try await c.resolveLyrics(for: track, preferLocalKugouCache: false)
        XCTAssertEqual(off.candidateID, "902")
        var other = track
        other.bundleIdentifier = "another.player"
        let foreign = try await c.resolveLyrics(for: other)
        XCTAssertEqual(foreign.candidateID, "902")
    }

    func testUnlinkedHashResponseStillNeedsValidCredits() async throws {
        try sql("DELETE FROM LyricAdjust")
        let result = try await client().resolveLyrics(for: track, forceRefresh: true)
        XCTAssertNil(result.mixID)
        XCTAssertEqual(result.candidateID, "902")
    }

    func testVerifiedCacheRequiresSameRecordingAndLyricID() async throws {
        let c = client()
        let lyrics = KRCDecoder.parseLRCText("[00:00.00]缓存")
        try c.commit(LyricResolution(lyrics, candidateID: "901", mixID: "101"), for: track.recordingKey, manual: false)
        let cached = try await c.resolveLyrics(for: track)
        XCTAssertTrue(cached.cached)
        XCTAssertEqual(cached.mixID, "101")
        for (mix, lyric) in [("777", "901"), ("101", "777")] {
            try c.commit(LyricResolution(lyrics, candidateID: lyric, mixID: mix), for: track.recordingKey, manual: false)
            let loaded = try await c.resolveLyrics(for: track)
            XCTAssertFalse(loaded.cached)
            XCTAssertEqual(loaded.lyric?.lines.first?.text, "901")
        }
    }

    func testRetrySeesLateDatabaseCommit() async throws {
        try sql("DELETE FROM RecentPlay WHERE songid=1")
        try file("901.krc", "延迟写入")
        var playing = track
        playing.isPlaying = true
        let c = client()
        async let result = c.resolveLyrics(for: playing)
        try await Task.sleep(for: .milliseconds(70))
        try sql("INSERT INTO RecentPlay VALUES(1,4)")
        let loaded = try await result
        XCTAssertEqual(loaded.lyric?.lines.first?.text, "延迟写入")
        XCTAssertEqual(loaded.mixID, "101")
    }
}
