import Foundation
import KuLyricCore

public final class KugouPlaybackMonitor: @unchecked Sendable {
    enum Event: Sendable {
        case track(TrackInfo?)
        case unavailable(String)
    }
    var onEvent: (@Sendable (Event) -> Void)?
    private var generation = 0
    private var retryDelay = 1.5
    private var lastResponse = 0.0
    private var connectedSince: TimeInterval?
    private var watchdog: DispatchSourceTimer?
    private var errorPipe: Pipe?
    private var lastError = ""

    private let queue = DispatchQueue(label: "com.asgard.kulyric.monitor", qos: .userInitiated)
    private var process: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var isStopped = false
    private var readBuffer = Data()
    private var lastArtworkBase64: String?
    private var lastTrackSig: String = ""

    private let processFactory: (@Sendable () -> Process)?
    private let timeout: TimeInterval

    public convenience init() { self.init(timeout: 10, processFactory: nil) }

    init(timeout: TimeInterval, processFactory: (@Sendable () -> Process)?) {
        self.timeout = timeout
        self.processFactory = processFactory
    }

    public func start() {
        queue.async { [weak self] in
            self?.isStopped = false
            self?.spawnBridgeLocked()
        }
    }

    public func stop() {
        queue.sync {
            isStopped = true
            generation += 1
            terminateProcessLocked()
        }
    }

    public func togglePlayPause() {
        sendBridgeCommand("cmd:2")
    }

    public func nextTrack() {
        sendBridgeCommand("cmd:4")
    }

    public func previousTrack() {
        sendBridgeCommand("cmd:5")
    }

    public func requestRefresh() {
        sendBridgeCommand("refresh")
    }

    private func sendBridgeCommand(_ line: String) {
        queue.async { [weak self] in
            guard self?.process?.isRunning == true, let pipe = self?.stdinPipe else { return }
            if let data = (line + "\n").data(using: .utf8) {
                try? pipe.fileHandleForWriting.write(contentsOf: data)
            }
        }
    }

    private func resolveBridgeLibraryPath() -> String? {
        let fm = FileManager.default
        if let resourceURL = Bundle.main.resourceURL {
            let bundled = resourceURL.appendingPathComponent("libKuLyricMRBridge.dylib").path
            if fm.fileExists(atPath: bundled) {
                return bundled
            }
        }
        #if DEBUG
        // Fallback for `swift run` development launches
        let cwd = fm.currentDirectoryPath
        let devPaths = [
            "\(cwd)/.build/bridge/libKuLyricMRBridge.dylib",
            "\(cwd)/dist/KuLyric.app/Contents/Resources/libKuLyricMRBridge.dylib"
        ]
        for path in devPaths where fm.fileExists(atPath: path) {
            return path
        }
        #endif
        return nil
    }

    private func lostConnection(_ message: String, run: Int) {
        guard run == generation, !isStopped else { return }
        generation += 1
        let token = generation
        terminateProcessLocked()
        onEvent?(.unavailable(message))
        let delay = retryDelay
        retryDelay = min(60, retryDelay * 2)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.generation == token, !self.isStopped else { return }
            self.spawnBridgeLocked()
        }
    }

    private func spawnBridgeLocked() {
        guard !isStopped else { return }
        generation += 1
        let run = generation
        terminateProcessLocked()
        lastError = ""
        connectedSince = nil
        lastTrackSig = ""
        lastArtworkBase64 = nil

        guard let proc = processFactory?() ?? makeBridgeProcess() else {
            onEvent?(.unavailable("未找到播放桥接库，请重新构建应用"))
            return
        }

        launchLocked(proc, run: run)
    }

    private func makeBridgeProcess() -> Process? {
        guard let dylibPath = resolveBridgeLibraryPath() else { return nil }
        let perlScript = """
        use strict;
        use warnings;
        use DynaLoader;
        $| = 1;
        my $lib = shift @ARGV;
        my $h = DynaLoader::dl_load_file($lib, 0) or die "dl_load_file failed: $lib";
        my $sym = DynaLoader::dl_find_symbol($h, "mr_stream") or die "dl_find_symbol failed";
        DynaLoader::dl_install_xsub("main::mr_stream", $sym);
        mr_stream();
        """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        proc.arguments = ["-e", perlScript, dylibPath]

        return proc
    }

    private func launchLocked(_ proc: Process, run: Int) {
        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        self.errorPipe = errPipe
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            let message = String(decoding: data.prefix(240), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            self?.queue.async { [weak self] in
                guard let self, self.generation == run else { return }
                self.lastError = message
            }
        }
        self.stdinPipe = inPipe
        self.stdoutPipe = outPipe
        self.process = proc
        self.readBuffer.removeAll(keepingCapacity: true)

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self else { return }
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self.queue.async {
                guard self.generation == run else { return }
                self.consumeOutputLocked(chunk)
            }
        }

        proc.terminationHandler = { [weak self] _ in
            self?.queue.async { [weak self] in
                guard let self else { return }
                self.lostConnection(self.lastError.isEmpty ? "播放桥接已退出，正在重连" : self.lastError, run: run)
            }
        }
        do {
            try proc.run()
            _ = fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            lastResponse = ProcessInfo.processInfo.systemUptime
            let timer = DispatchSource.makeTimerSource(queue: queue)
            let interval = min(2, timeout / 2)
            timer.schedule(deadline: .now() + interval, repeating: interval)
            timer.setEventHandler { [weak self] in
                guard let self, self.generation == run else { return }
                if ProcessInfo.processInfo.systemUptime - self.lastResponse > self.timeout {
                    self.lostConnection("播放桥接超时，正在重连", run: run)
                }
            }
            watchdog = timer
            timer.resume()
        } catch {
            lostConnection(error.localizedDescription, run: run)
        }
    }

    private func terminateProcessLocked() {
        watchdog?.cancel()
        watchdog = nil
        errorPipe?.fileHandleForReading.readabilityHandler = nil
        errorPipe = nil
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        if let pipe = stdinPipe {
            try? pipe.fileHandleForWriting.close()
        }
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        stdinPipe = nil
        stdoutPipe = nil
    }

    private func consumeOutputLocked(_ data: Data) {
        readBuffer.append(data)
        guard readBuffer.count < 4 * 1024 * 1024 else {
            lostConnection("桥接数据过长，正在重连", run: generation)
            return
        }
        while let newlineRange = readBuffer.firstRange(of: Data([0x0A])) {
            let lineData = readBuffer.subdata(in: 0..<newlineRange.lowerBound)
            readBuffer.removeSubrange(0..<newlineRange.upperBound)
            guard !lineData.isEmpty else { continue }
            parseJSONLineLocked(lineData)
        }
    }

    private func parseJSONLineLocked(_ data: Data) {
        guard let payload = try? JSONDecoder().decode(BridgePayload.self, from: data) else {
            return
        }

        guard payload.heartbeat == true || (payload.bundleIdentifier != nil && payload.isPlaying != nil) else { return }
        if payload.isPlaying == true && (payload.title ?? "").isEmpty { return }
        let now = ProcessInfo.processInfo.systemUptime
        if connectedSince == nil { connectedSince = now }
        if now - (connectedSince ?? now) >= 15 { retryDelay = 1.5 }
        lastResponse = now
        if payload.heartbeat == true { return }
        let sig = "\(payload.bundleIdentifier ?? "")|\(payload.title ?? "")|\(payload.artist ?? "")|\(payload.album ?? "")"
        if let art = payload.artworkBase64, !art.isEmpty {
            lastArtworkBase64 = art
            lastTrackSig = sig
        } else if sig != lastTrackSig {
            lastArtworkBase64 = nil
            lastTrackSig = sig
        }

        let title = payload.title ?? ""
        if title.isEmpty {
            onEvent?(.track(nil))
            return
        }

        let playing = payload.isPlaying ?? false
        let rawRate = payload.playbackRate ?? (playing ? 1.0 : 0.0)
        // Reconcile occasional transient mismatch between isPlaying and playbackRate during seek/track transitions
        let effectiveRate: Double = playing ? (rawRate > 0 ? rawRate : 1.0) : 0.0

        let track = TrackInfo(
            title: title,
            artist: payload.artist ?? "",
            album: payload.album ?? "",
            duration: min(604800, max(0, payload.duration ?? 0)),
            elapsedTime: min(604800, max(0, payload.elapsedTime ?? 0)),
            playbackRate: min(effectiveRate, 16),
            timestamp: payload.timestamp ?? payload.emittedAt ?? Date().timeIntervalSince1970,
            isPlaying: playing,
            bundleIdentifier: payload.bundleIdentifier ?? "",
            artworkBase64: lastArtworkBase64
        )
        onEvent?(.track(track))
    }

    private struct BridgePayload: Decodable {
        let heartbeat: Bool?
        let bundleIdentifier: String?
        let isPlaying: Bool?
        let title: String?
        let artist: String?
        let album: String?
        let duration: Double?
        let elapsedTime: Double?
        let playbackRate: Double?
        let timestamp: Double?
        let emittedAt: Double?
        let artworkBase64: String?
    }
}
