import Foundation

public struct KugouLyricCandidate: Identifiable, Equatable, Sendable, Codable {
    public var id: String
    public var accesskey: String
    public var song: String
    public var singer: String
    public var durationMs: Int
    public var score: Int

    public init(id: String, accesskey: String, song: String, singer: String, durationMs: Int, score: Int) {
        self.id = id
        self.accesskey = accesskey
        self.song = song
        self.singer = singer
        self.durationMs = durationMs
        self.score = score
    }
}

public struct LyricResolution: Sendable {
    public let lyric: ParsedLyric?
    public let candidates: [KugouLyricCandidate]
    public let candidateID: String?
    public let cached: Bool
    /// Set only when an explicit KuGou ID or audio hash established the association.
    public let mixID: String?
    public init(_ lyric: ParsedLyric?, candidates: [KugouLyricCandidate] = [], candidateID: String? = nil,
                cached: Bool = false, mixID: String? = nil) {
        self.mixID = mixID
        self.lyric = lyric
        self.candidates = candidates
        self.candidateID = candidateID
        self.cached = cached
    }
}

public enum LyricFetchError: Error, Sendable {
    case http(Int), invalidData
}

public final class KugouLyricClient: @unchecked Sendable {
    private let session: URLSession
    private let cacheDirectory: URL
    private let localReader: KugouLocalCacheReader

    public init(
        cacheDirectory: URL? = nil,
        localReader: KugouLocalCacheReader = KugouLocalCacheReader(),
        session: URLSession? = nil
    ) {
        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.cacheDirectory = appSupport.appendingPathComponent("KuLyric/lyrics-cache", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
        self.localReader = localReader

        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 8
            cfg.timeoutIntervalForResource = 12
            self.session = URLSession(configuration: cfg)
        }
    }

    public var kugouDataDirectory: URL { localReader.resolver.directory }
    public var canReadKugouCatalog: Bool { localReader.resolver.canReadCatalog }

    public var hasKugouLocalAccess: Bool {
        localReader.hasContainerReadAccess
    }

    /// Resolution never writes: only the owner of the current request can commit a result.
    public func resolveLyrics(for track: TrackInfo, preferLocalKugouCache: Bool = true,
                              forceRefresh: Bool = false) async throws -> LyricResolution {
        guard track.isValidTrack else { return LyricResolution(nil) }
        try Task.checkCancellation()
        let cached = forceRefresh ? nil : loadCacheRecord(for: track.recordingKey)
        if let cached, cached.manuallySelected { return cached.resolution }

        let local = preferLocalKugouCache && track.isKugou
        var recording: KugouRecording?
        func readLinked() -> LyricResolution? {
            guard local else { return nil }
            recording = localReader.resolver.resolve(track)
            return recording.flatMap { localReader.linkedLyric(for: track, recording: $0) }
        }
        if forceRefresh {
            // Refresh bypasses local lyrics, but may still use the recording's identity.
            if local { recording = localReader.resolver.resolve(track) }
        } else {
            if let linked = readLinked() { return linked }
            // A playback notification can precede either database commit.
            if local, track.isPlaying, track.duration > 0, localReader.resolver.hasCatalog {
                try await Task.sleep(for: .milliseconds(250))
                if let linked = readLinked() { return linked }
            }
            if let cached, cached.applies(to: recording) { return cached.resolution }
            if local, let lyric = localReader.findByFilename(for: track) { return LyricResolution(lyric) }
        }
        try Task.checkCancellation()
        let online: LyricResolution
        do {
            online = try await resolveOnline(track, recording: recording)
        } catch {
            try Task.checkCancellation()
            guard !forceRefresh, track.isPlaying else { throw error }
            let retry = Self.isTransient(error)
            if retry { try await Task.sleep(for: .seconds(2)) }
            if let linked = readLinked() { return linked }
            if local, let lyric = localReader.findByFilename(for: track) { return LyricResolution(lyric) }
            guard retry else { throw error }
            online = try await resolveOnline(track, recording: recording)
        }
        if !forceRefresh, track.isPlaying, local, online.mixID == nil {
            if online.lyric == nil, hasKugouLocalAccess { try await Task.sleep(for: .seconds(1)) }
            if let linked = readLinked() { return linked }
            if online.lyric == nil, let lyric = localReader.findByFilename(for: track) {
                return LyricResolution(lyric, candidates: online.candidates)
            }
        }
        return online
    }

    private static func isTransient(_ error: Error) -> Bool {
        if case LyricFetchError.http(let code) = error { return (500...599).contains(code) }
        guard let network = error as? URLError else { return false }
        return [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost].contains(network.code)
    }

    private func resolveOnline(_ track: TrackInfo, recording: KugouRecording?) async throws -> LyricResolution {
        try Task.checkCancellation()
        var choices: [KugouLyricCandidate] = []
        if let recording, let hash = recording.audioHash {
            do {
                choices = try await queryKugouSearch(keyword: track.displayArtist + " - " + track.displayTitle,
                    durationMs: Int((track.duration * 1000).rounded()), hash: hash, mixID: recording.mixID)
            } catch LyricFetchError.http(400) {
                // Older endpoints may not accept the additional fields.
            }
        }
        if !choices.contains(where: { recording?.contains(lyricID: $0.id) == true }) {
            var seen = Set(choices.map(\.id))
            let fallback = try await searchCandidates(for: track)
            choices.append(contentsOf: fallback.filter { seen.insert($0.id).inserted })
        }
        let ranked = rankCandidates(choices, for: track)
        // An optional hash parameter can be ignored by the server. Only a known
        // lyric ID can bypass the normal title, artist and version checks.
        var byID = Dictionary(ranked.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let linked = recording?.links.compactMap { byID.removeValue(forKey: $0.lyricID) } ?? []
        let accepted = ranked.filter { byID[$0.id] != nil && LyricMatcher.accepts($0, for: track) }
        return try await download(linked + accepted, for: track, choices: ranked, validateMetadata: true, recording: recording)
    }

    private typealias Download = (Int, Result<ParsedLyric?, Error>)

    private func downloadBatch(_ candidates: ArraySlice<KugouLyricCandidate>, format: String, track: TrackInfo) async -> [Download] {
        await withTaskGroup(of: Download.self) { group in
            for i in candidates.indices {
                group.addTask {
                    do {
                        try Task.checkCancellation()
                        let lyric = try await self.downloadCandidate(candidates[i], format: format, fallbackTrack: track)
                        return (i, .success(lyric))
                    } catch { return (i, .failure(error)) }
                }
            }
            var responses: [Download] = []
            for await response in group { responses.append(response) }
            return responses.sorted { $0.0 < $1.0 }
        }
    }

    public func downloadBest(_ candidates: [KugouLyricCandidate], for track: TrackInfo,
                             choices: [KugouLyricCandidate], validateMetadata: Bool = false) async throws -> LyricResolution {
        try await download(candidates, for: track, choices: choices, validateMetadata: validateMetadata, recording: nil)
    }

    private func download(_ candidates: [KugouLyricCandidate], for track: TrackInfo,
                          choices: [KugouLyricCandidate], validateMetadata: Bool,
                          recording: KugouRecording?) async throws -> LyricResolution {
        var failure: Error?
        var receivedLyrics = false
        for format in ["krc", "lrc"] {
            // The first match normally succeeds. Only fan out on a miss, and keep
            // the original ranking even when responses finish in a different order.
            var start = 0
            while start < candidates.count {
                try Task.checkCancellation()
                let end = min(candidates.count, start + (start == 0 ? 1 : 3))
                let batch = await downloadBatch(candidates[start..<end], format: format, track: track)
                var interruption: Error?
                try Task.checkCancellation()
                for (index, response) in batch {
                    switch response {
                    case .success(let lyric):
                        guard var lyric, !lyric.isEmpty else { continue }
                        receivedLyrics = true
                        let id = candidates[index].id
                        if let recording, recording.contains(lyricID: id) {
                            guard lyric.fitsRecording(track) else { continue }
                            lyric.title = track.displayTitle
                            lyric.artist = track.displayArtist
                            return LyricResolution(lyric, candidates: choices, candidateID: id, mixID: recording.mixID)
                        }
                        if validateMetadata && !LyricMatcher.matches(title: lyric.title, artist: lyric.artist, track: track) { continue }
                        return LyricResolution(lyric, candidates: choices, candidateID: id)
                    case .failure(let error):
                        // Do not hammer the same endpoint for every ID during an outage.
                        if Self.isTransient(error) { interruption = error }
                        if case LyricFetchError.http(429) = error { interruption = error }
                        failure = error
                    }
                }
                if let interruption { throw interruption }
                start = end
            }
        }
        if let failure, !receivedLyrics { throw failure }
        return LyricResolution(nil, candidates: choices)
    }

    private func response(_ request: URLRequest) async throws -> Data {
        var request = request
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw LyricFetchError.http(http.statusCode)
        }
        guard data.count <= 4 * 1024 * 1024 else { throw LyricFetchError.invalidData }
        return data
    }

    public func searchCandidates(for track: TrackInfo) async throws -> [KugouLyricCandidate] {
        let durationMs = max(0, Int((track.duration * 1000.0).rounded()))
        let base = LyricMatcher.searchBase(track.displayTitle)
        let prefix = track.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : track.displayArtist + " - "
        // For common song names, dropping the artist together with the subtitle
        // can return a completely unrelated artist even with the correct duration.
        // Keep the legacy broad search for manual selection. Automatic acceptance
        // always uses the original track, including any Live/Remix edition.
        let broad = Self.sanitizeSearchTitle(base)
        let queries = [(prefix + track.displayTitle, durationMs), (prefix + base, durationMs),
                       (base, durationMs), (broad, durationMs), (broad, 0)]
        var results: [KugouLyricCandidate] = []
        var seen = Set<String>()
        var attempted = Set<String>()
        for (keyword, duration) in queries {
            guard attempted.insert("\(duration):\(keyword)").inserted else { continue }
            try Task.checkCancellation()
            let items = try await queryKugouSearch(keyword: keyword, durationMs: duration)
            results.append(contentsOf: items.filter { seen.insert($0.id).inserted })
            if results.contains(where: { LyricMatcher.accepts($0, for: track) }) { break }
        }
        return results
    }

    public static func sanitizeSearchTitle(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: #"\s*[\(\[（【][^)\]）】]*(live|feat|remix|伴奏|纯音乐|版|ver)[^)\]）】]*[\)\]）】]"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : stripped
    }

    private func queryKugouSearch(keyword: String, durationMs: Int, hash: String? = nil,
                                  mixID: String? = nil) async throws -> [KugouLyricCandidate] {
        var components = URLComponents(string: "https://lyrics.kugou.com/search")!
        components.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "man", value: "yes"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "duration", value: durationMs > 0 ? "\(durationMs)" : "")
        ]

        if let hash, let mixID {
            components.queryItems?.append(URLQueryItem(name: "hash", value: hash))
            components.queryItems?.append(URLQueryItem(name: "album_audio_id", value: mixID))
        }
        guard let url = components.url else { return [] }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let decoded = try JSONDecoder().decode(SearchResponse.self, from: await response(req))
        return (decoded.candidates ?? []).map {
            KugouLyricCandidate(
                id: $0.id,
                accesskey: $0.accesskey,
                song: $0.song ?? "",
                singer: $0.singer ?? "",
                durationMs: $0.duration ?? 0,
                score: $0.score ?? 0
            )
        }
    }

    public func downloadCandidate(
        _ candidate: KugouLyricCandidate,
        format: String,
        fallbackTrack: TrackInfo
    ) async throws -> ParsedLyric? {
        var components = URLComponents(string: "https://lyrics.kugou.com/download")!
        components.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "id", value: candidate.id),
            URLQueryItem(name: "accesskey", value: candidate.accesskey),
            URLQueryItem(name: "fmt", value: format),
            URLQueryItem(name: "charset", value: "utf8")
        ]
        guard let url = components.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let decoded = try JSONDecoder().decode(DownloadResponse.self, from: await response(req))
        guard let b64 = decoded.content, !b64.isEmpty, let raw = Data(base64Encoded: b64), raw.count <= KRCDecoder.maxFileBytes else {
            throw LyricFetchError.invalidData
        }

        if format.lowercased() == "krc" {
            let plain = try KRCDecoder.decryptKRC(raw)
            return KRCDecoder.parseKRCText(
                plain,
                fallbackTitle: fallbackTrack.displayTitle,
                fallbackArtist: fallbackTrack.displayArtist,
                source: .kugouOnlineKRC
            )
        } else {
            guard let text = String(data: raw, encoding: .utf8) else { return nil }
            return KRCDecoder.parseLRCText(
                text,
                fallbackTitle: fallbackTrack.displayTitle,
                fallbackArtist: fallbackTrack.displayArtist,
                source: .kugouOnlineLRC
            )
        }
    }

    public func rankCandidates(_ candidates: [KugouLyricCandidate], for track: TrackInfo) -> [KugouLyricCandidate] {
        let title = LyricMatcher.titleKey(track.title)
        let artist = LyricMatcher.normalized(track.artist)
        func fitness(_ item: KugouLyricCandidate) -> Double {
            var score = Double(item.score)
            if LyricMatcher.accepts(item, for: track) { score += 100 }
            if LyricMatcher.titleKey(item.song) == title { score += 40 }
            if LyricMatcher.normalized(item.singer) == artist { score += 35 }
            if track.duration > 0, item.durationMs > 0 {
                let difference = abs(Double(item.durationMs) / 1000 - track.duration)
                score += max(-25, 30 - difference * 5)
            }
            return score
        }
        return candidates.map { ($0, fitness($0)) }.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    // MARK: - Local Disk Cache

    public func clearCache() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files where file.pathExtension == "json" && file.deletingPathExtension().lastPathComponent.count == 16 && file.deletingPathExtension().lastPathComponent.allSatisfy(\.isHexDigit) {
            if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    public func cachedFileCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil).count) ?? 0
    }

    private func cacheURL(for trackKey: String) -> URL {
        // Stable FNV-1a 64-bit hex filename
        var hash: UInt64 = 14695981039346656037
        for byte in trackKey.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return cacheDirectory.appendingPathComponent(String(format: "%016llx.json", hash))
    }

    private struct CacheRecord: Codable {
        let version: Int
        let recordingKey: String
        let savedAt: Date
        let candidateID: String?
        let manuallySelected: Bool
        let lyric: ParsedLyric
        let mixID: String? // Absent in legacy version 2 caches.

        var resolution: LyricResolution {
            LyricResolution(lyric, candidateID: candidateID, cached: true, mixID: mixID)
        }

        func applies(to recording: KugouRecording?) -> Bool {
            guard let recording else { return true }
            if let mixID, mixID != recording.mixID { return false }
            return recording.links.isEmpty || recording.contains(lyricID: candidateID)
        }
    }

    private func loadCacheRecord(for key: String) -> CacheRecord? {
        let url = cacheURL(for: key)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 16 * 1024 * 1024,
              let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(CacheRecord.self, from: data),
              entry.version == 2, entry.recordingKey == key, entry.lyric.isValidTimeline,
              entry.manuallySelected || Date().timeIntervalSince(entry.savedAt) < 90 * 86400 else { return nil }
        return entry
    }

    public func commit(_ result: LyricResolution, for key: String, manual: Bool) throws {
        guard !result.cached, let lyric = result.lyric else { return }
        let entry = CacheRecord(version: 2, recordingKey: key, savedAt: Date(), candidateID: result.candidateID,
                                manuallySelected: manual, lyric: lyric, mixID: result.mixID)
        let data = try JSONEncoder().encode(entry)
        try Task.checkCancellation()
        try data.write(to: cacheURL(for: key), options: .atomic)
    }

    private struct SearchResponse: Decodable {
        struct Item: Decodable {
            let id: String
            let accesskey: String
            let song: String?
            let singer: String?
            let duration: Int?
            let score: Int?
        }
        let candidates: [Item]?
    }

    private struct DownloadResponse: Decodable {
        let content: String?
        let fmt: String?
    }
}
