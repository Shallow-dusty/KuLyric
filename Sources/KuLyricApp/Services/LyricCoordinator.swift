import AppKit
import Combine
import Foundation
import Observation
import KuLyricCore

@MainActor @Observable
private final class RenderState {
    var snapshot = LyricSnapshot()
}

@MainActor
public final class LyricCoordinator: ObservableObject {
    @Published public var config: LyricAppearanceConfig {
        didSet {
            if oldValue.preferLocalKugouCache != config.preferLocalKugouCache {
                if config.preferLocalKugouCache { folderAccess.restore() } else { folderAccess.stop() }
                folderMessage = nil
            }
            scheduleConfigSave()
            onConfigChanged?(config)
            if oldValue.onlyShowForKugou != config.onlyShowForKugou || oldValue.allowOtherPlayerSearch != config.allowOtherPlayerSearch ||
                oldValue.preferLocalKugouCache != config.preferLocalKugouCache {
                handlePlaybackUpdate(lastSystemTrack, refresh: true)
                monitor.requestRefresh()
            }
            evaluateOverlayVisibility()
            updateRenderTimerState()
            if overlayShouldShow {
                tickRender()
            }
        }
    }

    @Published public private(set) var currentTrack: TrackInfo?
    @Published public private(set) var currentArtwork: NSImage?
    @Published public private(set) var currentLyric: ParsedLyric?
    @Published public private(set) var lyricCandidates: [KugouLyricCandidate] = []
    @Published public private(set) var isLoadingLyric: Bool = false
    private let render = RenderState()
    private let metrics = LineMetrics()
    public var snapshot: LyricSnapshot { render.snapshot }
    public var canControlPlayback: Bool { currentTrack?.isKugou == true && connectionError == nil }
    public var canSearch: Bool { currentTrack?.isKugou == true || (currentTrack != nil && !config.onlyShowForKugou && config.allowOtherPlayerSearch) }
    @Published var unavailableShortcuts: [String] = []
    @Published public private(set) var connectionError: String?
    @Published public private(set) var storageError: String?
    @Published public private(set) var overlayShouldShow: Bool = false
    @Published public private(set) var isPreviewDemoActive: Bool = false
    @Published public private(set) var statsRevision: Int = 0
    @Published public private(set) var trackOffsets: [String: Int]
    @Published public private(set) var statusMessage: String = "等待酷狗音乐播放…"

    public let configStore: ConfigStore
    public let lyricClient: KugouLyricClient
    public let statsStore: ListeningStatsStore

    public var onConfigChanged: ((LyricAppearanceConfig) -> Void)?
    public var onOrientationChanged: ((LyricOrientation) -> Void)?

    let folderAccess: KugouFolderAccess
    @Published private(set) var catalogReadable = false
    @Published private(set) var folderMessage: String?
    private let monitor = KugouPlaybackMonitor()
    private let recorder: ListeningRecorder
    private var renderTimer: Timer?
    private var statsTimer: Timer?
    private var saveConfigWorkItem: DispatchWorkItem?
    private var pausedSince: Date?
    private var recordingKey: String?
    private var lastSystemTrack: TrackInfo?
    private var requestGeneration = 0
    private var candidateKey: String?
    private var suspended = false
    private var wakeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?
    private var lastArtworkHash: Int?
    private var demoStartTime: Date = Date()
    private var lyricFetchTask: Task<Void, Never>?

    public init(
        configStore: ConfigStore = ConfigStore(),
        lyricClient: KugouLyricClient = KugouLyricClient(),
        statsStore: ListeningStatsStore = ListeningStatsStore()
    ) {
        self.configStore = configStore
        self.lyricClient = lyricClient
        self.folderAccess = KugouFolderAccess(directory: lyricClient.kugouDataDirectory)
        self.statsStore = statsStore
        self.recorder = ListeningRecorder(store: statsStore)
        self.config = configStore.loadConfig()
        self.trackOffsets = configStore.loadTrackOffsets()

        storageError = statsStore.lastError
        setupMonitor()
        evaluateOverlayVisibility()
    }

    public func start() {
        if config.preferLocalKugouCache { folderAccess.restore() }
        startStatsHeartbeat()
        let events = NSWorkspace.shared.notificationCenter
        sleepObserver = events.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.suspended = true
                self?.handlePlaybackUpdate(nil)
                self?.monitor.stop()
            }
        }
        wakeObserver = events.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.suspended = false
                self?.updateRenderTimerState()
                self?.monitor.start()
            }
        }
        monitor.start()
    }

    public func shutdown() {
        suspended = true
        for observer in [sleepObserver, wakeObserver].compactMap({ $0 }) {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        saveConfigWorkItem?.cancel()
        renderTimer?.invalidate()
        statsTimer?.invalidate()
        lyricFetchTask?.cancel()
        recorder.finish()
        folderAccess.stop()
        configStore.saveConfig(config)
        configStore.saveTrackOffsets(trackOffsets)
        monitor.stop()
    }

    // MARK: - Playback Control

    public func togglePlayPause() { if canControlPlayback { monitor.togglePlayPause() } }
    public func nextTrack() { if canControlPlayback { monitor.nextTrack() } }
    public func previousTrack() { if canControlPlayback { monitor.previousTrack() } }
    public func refreshPlayback() { monitor.requestRefresh() }

    // MARK: - User Actions

    public func toggleVisibility() {
        config.isVisible.toggle()
    }

    public func toggleLock() {
        config.isLocked.toggle()
    }

    public func setOrientation(_ orientation: LyricOrientation) {
        guard config.orientation != orientation else { return }
        config.orientation = orientation
        onOrientationChanged?(orientation)
    }

    public func toggleOrientation() {
        setOrientation(config.orientation == .horizontal ? .vertical : .horizontal)
    }

    public func applyPreset(_ preset: LyricThemePreset) {
        config.apply(preset: preset)
    }

    public func adjustCurrentTrackOffset(by deltaMs: Int) {
        if let key = recordingKey {
            let next = min(60_000, max(-60_000, activeTrackOffsetMs + deltaMs))
            trackOffsets[key] = next
            configStore.saveTrackOffsets(trackOffsets)
        } else {
            config.globalOffsetMs = min(5000, max(-5000, config.globalOffsetMs + deltaMs))
        }
        tickRender()
    }

    public func resetCurrentTrackOffset() {
        if let key = recordingKey {
            trackOffsets[key] = 0
            configStore.saveTrackOffsets(trackOffsets)
        }
        tickRender()
    }

    public var activeTrackOffsetMs: Int {
        guard let key = recordingKey else { return 0 }
        return trackOffsets[key] ?? 0
    }

    public func togglePreviewDemo() {
        isPreviewDemoActive.toggle()
        if isPreviewDemoActive {
            demoStartTime = Date()
        }
        evaluateOverlayVisibility()
        updateRenderTimerState()
        tickRender()
    }

    func checkKugouFolder(retry: Bool = false) {
        catalogReadable = config.preferLocalKugouCache && lyricClient.canReadKugouCatalog
        if retry {
            folderMessage = nil
            if catalogReadable, currentTrack?.isKugou == true { requestLyrics(.automatic) }
        }
    }

    func chooseKugouFolder() {
        guard config.preferLocalKugouCache else { return }
        folderAccess.choose { [weak self] url in
            guard let self, self.config.preferLocalKugouCache else { return }
            guard self.folderAccess.accepts(url) else {
                self.folderMessage = "目录不符，请按下方路径选择酷狗的数据文件夹。"
                return
            }
            self.folderAccess.activate(url)
            self.checkKugouFolder(retry: true)
            guard self.catalogReadable else {
                self.folderAccess.stop()
                self.folderMessage = "仍无法读取曲库，请确认酷狗已运行并检查系统隐私设置，再点重试。"
                return
            }
            if !self.folderAccess.remember(url) {
                self.folderMessage = "本次可用，重启后可能需要重新选择目录。"
            } else {
                self.folderMessage = "已记住目录，自动匹配已启用。"
            }
        }
    }

    func forgetKugouFolder() {
        folderAccess.forget()
        config.preferLocalKugouCache = false
    }

    public func reloadCurrentLyric() { requestLyrics(.refresh) }
    public func searchOtherCandidates() { requestLyrics(.search) }

    public func selectLyricCandidate(_ candidate: KugouLyricCandidate) {
        guard candidateKey == recordingKey, lyricCandidates.contains(candidate) else { return }
        requestLyrics(.select(candidate))
    }

    public func clearLyricCache() {
        invalidateRequest()
        lyricClient.clearCache()
        if canSearch { reloadCurrentLyric() }
    }

    private func setupMonitor() {
        monitor.onEvent = { [weak self] event in
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.suspended else { return }
                switch event {
                case .track(let track):
                    if self.connectionError != nil { self.connectionError = nil }
                    self.handlePlaybackUpdate(track)
                case .unavailable(let message):
                    self.connectionError = message
                    self.handlePlaybackUpdate(nil)
                    self.statusMessage = message
                }
            }
        }
    }

    private func recordPlayback(_ track: TrackInfo?) {
        recorder.submit(track) { [weak self] changed, error in
            guard let self else { return }
            if changed { self.statsRevision += 1 }
            if self.storageError != error { self.storageError = error }
        }
    }

    private func invalidateRequest() {
        requestGeneration += 1
        lyricFetchTask?.cancel()
        lyricFetchTask = nil
        isLoadingLyric = false
    }

    func handlePlaybackUpdate(_ incoming: TrackInfo?, refresh: Bool = false) {
        lastSystemTrack = incoming
        let track = incoming.flatMap { $0.isValidTrack && (!config.onlyShowForKugou || $0.isKugou) ? $0 : nil }
        let key = track?.recordingKey
        let changed = refresh || recordingKey != key || currentTrack?.bundleIdentifier != track?.bundleIdentifier
        if changed || track == nil {
            invalidateRequest()
            currentLyric = nil
            lyricCandidates = []
            candidateKey = nil
            render.snapshot = LyricSnapshot()
            lastArtworkHash = nil
            currentArtwork = nil
            pausedSince = nil
            recordingKey = key
        }
        currentTrack = track
        recordPlayback(track)
        if let track {
            if track.isPlaying {
                pausedSince = nil
                if isPreviewDemoActive { isPreviewDemoActive = false }
            } else if pausedSince == nil { pausedSince = Date() }
            if let art = track.artworkBase64, art.hashValue != lastArtworkHash,
               let data = Data(base64Encoded: art), let image = NSImage(data: data) {
                currentArtwork = image
                lastArtworkHash = art.hashValue
            }
            if changed {
                if let key, trackOffsets[key] == nil, let legacy = trackOffsets[track.trackKey] {
                    trackOffsets[key] = legacy
                    trackOffsets.removeValue(forKey: track.trackKey)
                }
                if canSearch { requestLyrics(.automatic) }
                else { statusMessage = "其他播放器 · 未开启联网搜词" }
            }
        } else {
            statusMessage = "等待酷狗音乐播放…"
        }
        evaluateOverlayVisibility()
        updateRenderTimerState()
        tickRender()
    }

    private enum Request { case automatic, refresh, search, select(KugouLyricCandidate) }

    private func requestLyrics(_ request: Request) {
        guard canSearch, let track = currentTrack, let key = recordingKey else { return }
        invalidateRequest()
        let generation = requestGeneration
        let local = config.preferLocalKugouCache && track.isKugou
        let choices = lyricCandidates
        isLoadingLyric = true
        statusMessage = "正在匹配酷狗逐字歌词…"
        lyricFetchTask = Task { [weak self, lyricClient] in
            defer {
                if let self, self.requestGeneration == generation { self.isLoadingLyric = false }
            }
            do {
                let result: LyricResolution
                var manual = false
                switch request {
                case .search:
                    let raw = try await lyricClient.searchCandidates(for: track)
                    result = LyricResolution(nil, candidates: lyricClient.rankCandidates(raw, for: track))
                case .select(let candidate):
                    manual = true
                    result = try await lyricClient.downloadBest([candidate], for: track, choices: choices)
                case .automatic, .refresh:
                    let force: Bool
                    if case .refresh = request { force = true } else { force = false }
                    result = try await lyricClient.resolveLyrics(for: track, preferLocalKugouCache: local, forceRefresh: force)
                }
                try Task.checkCancellation()
                guard let self, self.requestGeneration == generation, self.recordingKey == key else { return }
                self.candidateKey = key
                self.lyricCandidates = result.candidates
                if case .search = request {
                    self.statusMessage = result.candidates.isEmpty ? "未找到其他版本" : "已找到 \(result.candidates.count) 个版本"
                    return
                }
                if let lyric = result.lyric {
                    self.currentLyric = lyric
                    let route = result.cached ? "本地缓存 · " : (result.mixID == nil ? "" : "ID 匹配 · ")
                    self.statusMessage = "\(route)\(lyric.source.rawValue) · \(lyric.lines.count) 行"
                    self.tickRender()
                    self.updateRenderTimerState()
                    do { try lyricClient.commit(result, for: key, manual: manual) }
                    catch { self.statusMessage = "歌词已加载，缓存写入失败" }
                } else if result.candidates.isEmpty {
                    self.statusMessage = "未找到匹配歌词"
                } else if !result.candidates.contains(where: { LyricMatcher.accepts($0, for: track) }) {
                    self.statusMessage = "候选曲名、歌手或时长不符 · 可手选版本"
                } else {
                    self.statusMessage = "歌词内容为空或版本不符 · 可手选版本"
                }
            } catch {
                guard let self, !Task.isCancelled, self.requestGeneration == generation else { return }
                switch error {
                case let LyricFetchError.http(code): self.statusMessage = "歌词服务异常 · HTTP \(code)"
                case is URLError: self.statusMessage = "网络异常，请重新加载歌词"
                default: self.statusMessage = "歌词解析失败，请更换版本"
                }
            }
        }
    }

    private func startStatsHeartbeat() {
        statsTimer?.invalidate()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard !self.suspended else { return }
                if self.currentTrack != nil || self.storageError != nil { self.recordPlayback(self.currentTrack) }
                self.evaluateOverlayVisibility()
                self.updateRenderTimerState()
            }
        }
        statsTimer?.tolerance = 0.15
    }

    private func updateRenderTimerState() {
        let needsHighFreq = !suspended && overlayShouldShow && (isPreviewDemoActive || (currentTrack?.isPlaying == true && currentLyric != nil))
        if needsHighFreq {
            guard renderTimer == nil else { return }
            // Only the overlay observes the frame clock.
            let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.tickRender()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            renderTimer = timer
        } else {
            renderTimer?.invalidate()
            renderTimer = nil
        }
    }

    private func tickRender() {
        if isPreviewDemoActive {
            let elapsed = Date().timeIntervalSince(demoStartTime).truncatingRemainder(dividingBy: 12.0)
            let demoMs = Int(elapsed * 1000.0)
            render.snapshot = measuredSnapshot(Self.demoLyric, time: demoMs, offset: 0)
            return
        }

        guard let track = currentTrack else {
            render.snapshot = LyricSnapshot()
            return
        }
        let now = Date()
        let ms = track.interpolatedElapsedMs(at: now)
        let totalOffset = config.globalOffsetMs + activeTrackOffsetMs
        if let lyric = currentLyric {
            render.snapshot = measuredSnapshot(lyric, time: ms, offset: totalOffset)
        } else {
            render.snapshot = LyricSnapshot()
        }
    }

    private func measuredSnapshot(_ lyric: ParsedLyric, time: Int, offset: Int) -> LyricSnapshot {
        var frame = lyric.snapshot(atTimeMs: time, extraOffsetMs: offset, calculateProgress: false)
        if config.orientation == .horizontal, config.karaokeEnabled, let line = frame.currentLine {
            frame.lineProgress = metrics.progress(for: line, at: frame.effectiveTimeMs, config: config)
        }
        return frame
    }

    private func evaluateOverlayVisibility() {
        guard config.isVisible else {
            if overlayShouldShow { overlayShouldShow = false }
            return
        }
        if isPreviewDemoActive {
            if !overlayShouldShow { overlayShouldShow = true }
            return
        }
        guard let track = currentTrack, track.isValidTrack else {
            if overlayShouldShow { overlayShouldShow = false }
            return
        }
        if track.isPlaying {
            if !overlayShouldShow { overlayShouldShow = true }
            return
        }
        if !config.autoHideWhenPaused {
            if !overlayShouldShow { overlayShouldShow = true }
            return
        }
        if let pausedSince {
            let elapsedPaused = Date().timeIntervalSince(pausedSince)
            let show = elapsedPaused < config.pauseHideDelaySeconds
            if overlayShouldShow != show { overlayShouldShow = show }
        } else {
            if !overlayShouldShow { overlayShouldShow = true }
        }
    }

    private func scheduleConfigSave() {
        saveConfigWorkItem?.cancel()
        let current = config
        let item = DispatchWorkItem { [configStore] in
            configStore.saveConfig(current)
        }
        saveConfigWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    public static let demoLyric: ParsedLyric = {
        let lines = [
            LyricLine(
                id: 0, startMs: 0, durationMs: 4000, text: "河岸灯光次第明 小船穿桥过",
                words: [
                    LyricWord(id: 0, text: "河", offsetMs: 0, durationMs: 320),
                    LyricWord(id: 1, text: "岸", offsetMs: 320, durationMs: 300),
                    LyricWord(id: 2, text: "灯", offsetMs: 620, durationMs: 300),
                    LyricWord(id: 3, text: "光", offsetMs: 920, durationMs: 380),
                    LyricWord(id: 4, text: "次", offsetMs: 1300, durationMs: 300),
                    LyricWord(id: 5, text: "第", offsetMs: 1600, durationMs: 300),
                    LyricWord(id: 6, text: "明", offsetMs: 1900, durationMs: 420),
                    LyricWord(id: 7, text: " ", offsetMs: 2320, durationMs: 100),
                    LyricWord(id: 8, text: "小", offsetMs: 2420, durationMs: 300),
                    LyricWord(id: 9, text: "船", offsetMs: 2720, durationMs: 300),
                    LyricWord(id: 10, text: "穿", offsetMs: 3020, durationMs: 300),
                    LyricWord(id: 11, text: "桥", offsetMs: 3320, durationMs: 320),
                    LyricWord(id: 12, text: "过", offsetMs: 3640, durationMs: 360)
                ],
                translation: "Lights line the river as a boat slips beneath the bridge",
                romanization: "hé àn dēng guāng cì dì míng"
            ),
            LyricLine(
                id: 1, startMs: 4000, durationMs: 4000, text: "清风拂过云烟外 独赏满城花开",
                words: [
                    LyricWord(id: 0, text: "清", offsetMs: 0, durationMs: 300),
                    LyricWord(id: 1, text: "风", offsetMs: 300, durationMs: 300),
                    LyricWord(id: 2, text: "拂", offsetMs: 600, durationMs: 280),
                    LyricWord(id: 3, text: "过", offsetMs: 880, durationMs: 280),
                    LyricWord(id: 4, text: "云", offsetMs: 1160, durationMs: 320),
                    LyricWord(id: 5, text: "烟", offsetMs: 1480, durationMs: 320),
                    LyricWord(id: 6, text: "外", offsetMs: 1800, durationMs: 380),
                    LyricWord(id: 7, text: " ", offsetMs: 2180, durationMs: 100),
                    LyricWord(id: 8, text: "独", offsetMs: 2280, durationMs: 280),
                    LyricWord(id: 9, text: "赏", offsetMs: 2560, durationMs: 280),
                    LyricWord(id: 10, text: "满", offsetMs: 2840, durationMs: 280),
                    LyricWord(id: 11, text: "城", offsetMs: 3120, durationMs: 280),
                    LyricWord(id: 12, text: "花", offsetMs: 3400, durationMs: 280),
                    LyricWord(id: 13, text: "开", offsetMs: 3680, durationMs: 320)
                ],
                translation: "A gentle breeze sweeps past the mist as blossoms fill the city",
                romanization: "qīng fēng fú guò yún yān wài"
            ),
            LyricLine(
                id: 2, startMs: 8000, durationMs: 4000, text: "岁月如歌未曾改 唯留此心自在",
                words: [
                    LyricWord(id: 0, text: "岁", offsetMs: 0, durationMs: 300),
                    LyricWord(id: 1, text: "月", offsetMs: 300, durationMs: 300),
                    LyricWord(id: 2, text: "如", offsetMs: 600, durationMs: 300),
                    LyricWord(id: 3, text: "歌", offsetMs: 900, durationMs: 350),
                    LyricWord(id: 4, text: "未", offsetMs: 1250, durationMs: 300),
                    LyricWord(id: 5, text: "曾", offsetMs: 1550, durationMs: 300),
                    LyricWord(id: 6, text: "改", offsetMs: 1850, durationMs: 400),
                    LyricWord(id: 7, text: " ", offsetMs: 2250, durationMs: 100),
                    LyricWord(id: 8, text: "唯", offsetMs: 2350, durationMs: 280),
                    LyricWord(id: 9, text: "留", offsetMs: 2630, durationMs: 280),
                    LyricWord(id: 10, text: "此", offsetMs: 2910, durationMs: 280),
                    LyricWord(id: 11, text: "心", offsetMs: 3190, durationMs: 280),
                    LyricWord(id: 12, text: "自", offsetMs: 3470, durationMs: 260),
                    LyricWord(id: 13, text: "在", offsetMs: 3730, durationMs: 270)
                ],
                translation: "Time flows like a song unchanged, leaving only a tranquil heart",
                romanization: "suì yuè rú gē wèi céng gǎi"
            )
        ]
        return ParsedLyric(title: "效果预览", artist: "KuLyric", lines: lines, hasWordTiming: true, source: .kugouOnlineKRC)
    }()
}
