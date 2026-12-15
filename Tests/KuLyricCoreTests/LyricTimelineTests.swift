import XCTest
@testable import KuLyricCore

final class LyricTimelineTests: XCTestCase {
    func testBinarySearchAndWordProgressInterpolation() {
        let line0 = LyricLine(
            id: 0,
            startMs: 1000,
            durationMs: 2000,
            text: "春夏秋冬",
            words: [
                LyricWord(id: 0, text: "春", offsetMs: 0, durationMs: 500),
                LyricWord(id: 1, text: "夏", offsetMs: 500, durationMs: 500),
                LyricWord(id: 2, text: "秋", offsetMs: 1000, durationMs: 500),
                LyricWord(id: 3, text: "冬", offsetMs: 1500, durationMs: 500)
            ]
        )
        let line1 = LyricLine(id: 1, startMs: 4000, durationMs: 2000, text: "岁月如歌")
        let lyric = ParsedLyric(title: "四季", artist: "测试", lines: [line0, line1], hasWordTiming: true, source: .kugouOnlineKRC)

        // Before first line
        let sBefore = lyric.snapshot(atTimeMs: 500)
        XCTAssertTrue(sBefore.isBeforeFirstLine)
        XCTAssertNil(sBefore.currentLine)
        XCTAssertEqual(sBefore.nextLine?.text, "春夏秋冬")

        // Midpoint of word 1 ("夏") at 1750ms -> 1.5 / 4 = 0.375
        let sMid = lyric.snapshot(atTimeMs: 1750)
        XCTAssertEqual(sMid.currentIndex, 0)
        XCTAssertEqual(sMid.nextLine?.text, "岁月如歌")
        XCTAssertEqual(sMid.lineProgress, 0.375, accuracy: 0.001)
        XCTAssertEqual(line0.wordProgress(at: 0, timeMs: 1750), 1.0, accuracy: 0.001)
        XCTAssertEqual(line0.wordProgress(at: 1, timeMs: 1750), 0.5, accuracy: 0.001)
        XCTAssertEqual(line0.wordProgress(at: 2, timeMs: 1750), 0.0, accuracy: 0.001)

        // Extra positive offset (+2500ms) pushes 1750 -> 4250 (line 1)
        let sOffset = lyric.snapshot(atTimeMs: 1750, extraOffsetMs: 2500)
        XCTAssertEqual(sOffset.currentIndex, 1)
        XCTAssertEqual(sOffset.currentLine?.text, "岁月如歌")
    }

    func testConfigStoreRoundTripAndPresets() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = ConfigStore(baseDirectory: tmpDir)
        var config = store.loadConfig()
        XCTAssertEqual(config.orientation, .horizontal)
        XCTAssertTrue(config.onlyShowForKugou)

        let inkPreset = try XCTUnwrap(LyricThemePreset.builtIns.first(where: { $0.id == "ink-scroll" }))
        config.apply(preset: inkPreset)
        config.orientation = .vertical
        config.verticalDirection = .rightToLeft
        config.verticalFrame = WindowRect(x: 1200, y: 180, width: 140, height: 620)
        store.saveConfig(config)

        let reloaded = store.loadConfig()
        XCTAssertEqual(reloaded.activePresetId, "ink-scroll")
        XCTAssertEqual(reloaded.fontName, "Songti SC")
        XCTAssertEqual(reloaded.orientation, .vertical)
        XCTAssertEqual(reloaded.verticalFrame?.width, 140)
    }

    func testTrackInfoInterpolation() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let track = TrackInfo(
            title: "混沌",
            artist: "流月",
            duration: 245,
            elapsedTime: 10,
            playbackRate: 1.0,
            timestamp: t0.timeIntervalSince1970,
            isPlaying: true,
            bundleIdentifier: TrackInfo.kugouBundleIdentifier
        )
        XCTAssertTrue(track.isKugou)
        let t1 = t0.addingTimeInterval(5.5)
        XCTAssertEqual(track.interpolatedElapsedTime(at: t1), 15.5, accuracy: 0.01)
        // Clamped to duration
        let tFar = t0.addingTimeInterval(500)
        XCTAssertEqual(track.interpolatedElapsedTime(at: tFar), 245, accuracy: 0.01)
    }
}
