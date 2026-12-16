import XCTest
import KuLyricCore
@testable import KuLyricApp

private final class MockLyrics: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
        let keyword = value("keyword")
        let name = keyword.components(separatedBy: " - ").last ?? ""
        let status = name == "Offline" ? 503 : 200
        let body: [String: Any]
        if url.path == "/search" {
            let item: [String: Any] = ["id": name, "accesskey": "test", "singer": "Artist", "song": name, "duration": 180000]
            switch name {
            case "Duet":
                body = ["candidates": (1...10).map { i -> [String: Any] in
                    ["id": "duet-\(i)", "accesskey": "test", "singer": "Artist、Guest", "song": name, "duration": 180000]
                }]
            case "Short (隐藏副标题)", "Short":
                body = ["candidates": keyword == "Artist - Short" ? [item] : []]
            case "Mismatch":
                body = ["candidates": [["id": "wrong", "accesskey": "test", "singer": "Other", "song": name, "duration": 180000]]]
            default:
                body = ["candidates": name == "Empty" ? [] : [item]]
            }
        } else {
            let credit: String
            switch value("id") {
            case "Soundtrack": credit = "[ti:Soundtrack (游戏主题曲)]\n[ar:Artist]\n"
            case "Short": credit = "[ti:Short (隐藏副标题)]\n[ar:Artist]\n"
            case "duet-10": credit = "[ti:Duet]\n[ar:Artist/Guest]\n"
            case "duet-2": credit = "[ti:Duet]\n[ar:Artist]\n"
            case let id where id.hasPrefix("duet-"): credit = "[ti:Duet (Remix)]\n[ar:Artist/Guest]\n"
            default: credit = ""
            }
            let text = credit + "[0,5000]<0,5000,0>\(value("id"))\n[5000,5000]<0,5000,0>Second"
            body = ["content": KRCDecoder.encryptKRC(text)!.base64EncodedString()]
        }
        let reply = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class PlaybackTests: XCTestCase {
    @MainActor private func makeCoordinator(_ dir: URL) -> LyricCoordinator {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockLyrics.self]
        let client = KugouLyricClient(cacheDirectory: dir.appendingPathComponent("lyrics"),
            localReader: .init(containerRoot: dir.appendingPathComponent("empty")), session: URLSession(configuration: config))
        return LyricCoordinator(configStore: ConfigStore(baseDirectory: dir), lyricClient: client,
            statsStore: ListeningStatsStore(databaseURL: dir.appendingPathComponent("stats.sqlite")))
    }

    private func track(_ name: String) -> TrackInfo {
        TrackInfo(title: name, artist: "Artist", duration: 180, playbackRate: 1, isPlaying: true,
                  bundleIdentifier: TrackInfo.kugouBundleIdentifier)
    }

    @MainActor private func waitForResult(_ coordinator: LyricCoordinator) async throws {
        for _ in 0..<450 where coordinator.isLoadingLyric { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(coordinator.isLoadingLyric)
    }

    @MainActor func testFolderAccessOnlyRemembersExpectedDirectory() throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: dir)
        }
        let access = KugouFolderAccess(directory: dir, defaults: defaults)
        XCTAssertFalse(access.accepts(dir.deletingLastPathComponent()))
        XCTAssertFalse(access.remember(dir.appendingPathComponent("unrelated")))
        XCTAssertFalse(access.hasBookmark)
        XCTAssertTrue(access.remember(dir))
        XCTAssertTrue(access.hasBookmark)
        access.restore()
        access.forget()
        XCTAssertFalse(access.hasBookmark)
    }

    @MainActor func testSelectionCannotCrossRecordingsOrSurviveDisconnect() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let c = makeCoordinator(dir)
        defer { c.shutdown(); try? FileManager.default.removeItem(at: dir) }
        c.handlePlaybackUpdate(track("A"))
        try await waitForResult(c)
        let candidate = try XCTUnwrap(c.lyricCandidates.first)
        XCTAssertEqual(c.currentLyric?.lines.first?.text, "A")
        c.selectLyricCandidate(candidate)
        c.handlePlaybackUpdate(track("B"))
        XCTAssertNil(c.currentLyric)
        XCTAssertTrue(c.lyricCandidates.isEmpty)
        XCTAssertNil(c.snapshot.currentLine)
        c.selectLyricCandidate(candidate)
        try await waitForResult(c)
        XCTAssertEqual(c.currentLyric?.lines.first?.text, "B")
        let cached = try await c.lyricClient.resolveLyrics(for: track("B"))
        XCTAssertTrue(cached.cached)
        XCTAssertEqual(cached.lyric?.lines.first?.text, "B")
        c.selectLyricCandidate(try XCTUnwrap(c.lyricCandidates.first))
        c.handlePlaybackUpdate(nil)
        await Task.yield()
        XCTAssertFalse(c.isLoadingLyric)
        XCTAssertNil(c.currentLyric)
        XCTAssertFalse(c.canControlPlayback)
    }

    @MainActor func testSoundtrackAfterSwitchUsesCurrentPlaybackPosition() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let c = makeCoordinator(dir)
        defer { c.shutdown(); try? FileManager.default.removeItem(at: dir) }
        c.handlePlaybackUpdate(track("A"))
        try await waitForResult(c)
        var next = track("Soundtrack")
        next.elapsedTime = 6
        c.handlePlaybackUpdate(next)
        try await waitForResult(c)
        XCTAssertEqual(c.currentLyric?.source, .kugouOnlineKRC)
        XCTAssertEqual(c.snapshot.currentLine?.text, "Second")
        XCTAssertEqual(c.currentTrack?.title, "Soundtrack")
        next.elapsedTime = 1
        c.handlePlaybackUpdate(next)
        XCTAssertEqual(c.snapshot.currentLine?.text, "Soundtrack")
    }

    @MainActor func testSourceFilteringAndNetworkConsent() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let c = makeCoordinator(dir)
        defer { c.shutdown(); try? FileManager.default.removeItem(at: dir) }
        var other = track("Browser")
        other.bundleIdentifier = "test.kugou.player"
        c.handlePlaybackUpdate(other)
        XCTAssertNil(c.currentTrack)
        c.config.onlyShowForKugou = false
        XCTAssertNotNil(c.currentTrack)
        XCTAssertFalse(c.canControlPlayback)
        XCTAssertFalse(c.canSearch)
        c.config.allowOtherPlayerSearch = true
        try await waitForResult(c)
        XCTAssertEqual(c.currentLyric?.lines.first?.text, "Browser")
        c.config.onlyShowForKugou = true
        XCTAssertNil(c.currentTrack)
        XCTAssertNil(c.currentLyric)
    }

    @MainActor func testSubtitleFallbackKeepsArtistAndOriginalCacheKey() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let c = makeCoordinator(dir)
        defer { c.shutdown(); try? FileManager.default.removeItem(at: dir) }
        let song = track("Short (隐藏副标题)")
        c.handlePlaybackUpdate(song)
        try await waitForResult(c)
        XCTAssertEqual(c.currentLyric?.title, song.title)
        XCTAssertEqual(c.currentLyric?.source, .kugouOnlineKRC)
        let result = try await c.lyricClient.resolveLyrics(for: song)
        XCTAssertTrue(result.cached)
        XCTAssertEqual(result.lyric?.title, song.title)
    }

    @MainActor func testTenthKRCBeatsRemixesAndPartialCredits() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let c = makeCoordinator(dir)
        defer { c.shutdown(); try? FileManager.default.removeItem(at: dir) }
        var song = track("Duet")
        song.artist = "Artist、Guest"
        c.handlePlaybackUpdate(song)
        try await waitForResult(c)
        XCTAssertEqual(c.lyricCandidates.count, 10)
        XCTAssertEqual(c.currentLyric?.lines.first?.text, "duet-10")
        XCTAssertEqual(c.currentLyric?.source, .kugouOnlineKRC)
    }

    @MainActor func testLateLocalKRCRecoversWithoutAnotherPlaybackNotification() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let c = makeCoordinator(dir)
        defer { c.shutdown(); try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("empty/Library/Application Support/com.kugou.mac.Music/Caches/kgLyric")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        c.handlePlaybackUpdate(track("Empty"))
        try await Task.sleep(for: .milliseconds(200))
        let data = try XCTUnwrap(KRCDecoder.encryptKRC("[0,5000]<0,5000,0>Delayed"))
        try data.write(to: folder.appendingPathComponent("Artist - Empty_1234567890abcdef1234567890abcdef.krc"))
        try await waitForResult(c)
        XCTAssertEqual(c.currentLyric?.source, .kugouLocalKRC)
        XCTAssertEqual(c.snapshot.currentLine?.text, "Delayed")
    }

    @MainActor func testHTTPErrorAndNoMatchesHaveDifferentStates() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let c = makeCoordinator(dir)
        defer { c.shutdown(); try? FileManager.default.removeItem(at: dir) }
        c.handlePlaybackUpdate(track("Offline"))
        try await waitForResult(c)
        XCTAssertTrue(c.statusMessage.contains("503"))
        c.handlePlaybackUpdate(track("Empty"))
        try await waitForResult(c)
        XCTAssertEqual(c.statusMessage, "未找到匹配歌词")
        c.handlePlaybackUpdate(track("Mismatch"))
        try await waitForResult(c)
        XCTAssertTrue(c.statusMessage.contains("歌手或时长不符"))
        XCTAssertEqual(c.lyricCandidates.count, 1)
        XCTAssertNil(c.currentLyric)
    }

    func testBridgeExitDeliversDisconnect() {
        let monitor = KugouPlaybackMonitor(timeout: 3) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/false")
            return process
        }
        let disconnected = expectation(description: "process exited")
        monitor.onEvent = { event in
            if case .unavailable = event { disconnected.fulfill() }
        }
        monitor.start()
        defer { monitor.stop() }
        wait(for: [disconnected], timeout: 2)
    }

    func testBridgeIgnoresIncompleteFramesAndDetectsStall() {
        let monitor = KugouPlaybackMonitor(timeout: 0.8) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", #"echo '{"isPlaying":true}'; echo '{"isPlaying":true,"bundleIdentifier":"com.kugou.mac.Music","title":"Sample"}'; echo '{"heartbeat":true}'; read line"#]
            return process
        }
        let played = expectation(description: "one valid snapshot")
        let disconnected = expectation(description: "watchdog")
        monitor.onEvent = { event in
            switch event {
            case .track(let track):
                XCTAssertEqual(track?.title, "Sample")
                played.fulfill()
            case .unavailable(let reason):
                XCTAssertTrue(reason.contains("超时"))
                disconnected.fulfill()
            }
        }
        monitor.start()
        defer { monitor.stop() }
        wait(for: [played, disconnected], timeout: 3, enforceOrder: true)
    }

    @MainActor func testCorruptCacheAndBypassLocalOnRefresh() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let c = makeCoordinator(dir)
        defer { c.shutdown(); try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("empty/Documents")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("[00:00.00]Local".utf8).write(to: root.appendingPathComponent("Artist - A.lrc"))
        c.handlePlaybackUpdate(track("A"))
        try await waitForResult(c)
        XCTAssertEqual(c.currentLyric?.lines.first?.text, "Local")
        c.reloadCurrentLyric()
        try await waitForResult(c)
        XCTAssertEqual(c.currentLyric?.lines.first?.text, "A")
        let files = try FileManager.default.contentsOfDirectory(at: dir.appendingPathComponent("lyrics"), includingPropertiesForKeys: nil)
        try Data("damaged".utf8).write(to: XCTUnwrap(files.first))
        let result = try await c.lyricClient.resolveLyrics(for: track("A"), preferLocalKugouCache: false)
        XCTAssertFalse(result.cached)
        XCTAssertEqual(result.lyric?.lines.first?.text, "A")
    }

    func testHoverReentryAndTimingDirection() {
        var bar = ControlBarFrame(rect: CGRect(x: 30, y: 10, width: 200, height: 20), visible: true)
        let point = CGPoint(x: 50, y: 80)
        XCTAssertTrue(bar.hitRect(height: 100).contains(point))
        bar.visible = false
        XCTAssertFalse(bar.hitRect(height: 100).contains(point))
        bar.visible = true
        XCTAssertTrue(bar.hitRect(height: 100).contains(point))
        let lyric = KRCDecoder.parseLRCText("[00:10.00]Test")
        XCTAssertNotNil(lyric.snapshot(atTimeMs: 9900, extraOffsetMs: GlobalHotKeyAction.offsetEarlier.deltaMs).currentLine)
        XCTAssertNil(lyric.snapshot(atTimeMs: 10000, extraOffsetMs: GlobalHotKeyAction.offsetLater.deltaMs).currentLine)
    }
}
