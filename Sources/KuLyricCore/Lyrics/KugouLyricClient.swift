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
    public init(_ lyric: ParsedLyric?, candidates: [KugouLyricCandidate] = [], candidateID: String? = nil, cached: Bool = false) {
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

    public var hasKugouLocalAccess: Bool {
        localReader.hasContainerReadAccess
    }

    /// Resolution never writes: only the owner of the current request can commit a result.
    public func resolveLyrics(for track: TrackInfo, preferLocalKugouCache: Bool = true,
                              forceRefresh: Bool = false) async throws -> LyricResolution {
        guard track.isValidTrack else { return LyricResolution(nil) }
        if !forceRefresh {
            if let cached = loadCachedLyric(for: track.recordingKey) {
                return LyricResolution(cached, cached: true)
            }
            if preferLocalKugouCache, let local = localReader.findLocalLyric(for: track) {
                return LyricResolution(local)
            }
        }
        try Task.checkCancellation()
        let online: LyricResolution
        do {
            online = try await resolveOnline(track)
        } catch {
            try Task.checkCancellation()
            guard !forceRefresh, track.isPlaying, Self.isTransient(error) else { throw error }
            // A brief outage on a track change should not leave the title up for the entire song.
            try await Task.sleep(for: .seconds(2))
            if preferLocalKugouCache, let local = localReader.findLocalLyric(for: track) {
                return LyricResolution(local)
            }
            return try await resolveOnline(track)
        }
        // KuGou can finish writing its local KRC just after the first Now Playing notification.
        if online.lyric == nil, !forceRefresh, track.isPlaying, preferLocalKugouCache, hasKugouLocalAccess {
            try await Task.sleep(for: .seconds(1))
            if let local = localReader.findLocalLyric(for: track) {
                return LyricResolution(local, candidates: online.candidates)
            }
        }
        return online
    }

    private static func isTransient(_ error: Error) -> Bool {
        if case LyricFetchError.http(let code) = error { return (500...599).contains(code) }
        guard let network = error as? URLError else { return false }
        return [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost].contains(network.code)
    }

    private func resolveOnline(_ track: TrackInfo) async throws -> LyricResolution {
        try Task.checkCancellation()
        let ranked = rankCandidates(try await searchCandidates(for: track), for: track)
        let accepted = Array(ranked.filter { LyricMatcher.accepts($0, for: track) }.prefix(3))
        return try await downloadBest(accepted, for: track, choices: ranked, validateMetadata: true)
    }

    public func downloadBest(_ candidates: [KugouLyricCandidate], for track: TrackInfo,
                             choices: [KugouLyricCandidate], validateMetadata: Bool = false) async throws -> LyricResolution {
        var failure: Error?
        for format in ["krc", "lrc"] {
            for item in candidates {
                try Task.checkCancellation()
                do {
                    if let lyric = try await downloadCandidate(item, format: format, fallbackTrack: track), !lyric.isEmpty {
                        if validateMetadata && !LyricMatcher.matches(title: lyric.title, artist: lyric.artist, track: track) { continue }
                        return LyricResolution(lyric, candidates: choices, candidateID: item.id)
                    }
                } catch {
                    try Task.checkCancellation()
                    failure = error
                }
            }
        }
        if let failure { throw failure }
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
        let primaryKeyword: String
        if track.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            primaryKeyword = track.displayTitle
        } else {
            primaryKeyword = "\(track.displayArtist) - \(track.displayTitle)"
        }
        let durationMs = max(0, Int((track.duration * 1000.0).rounded()))

        let firstTry = try await queryKugouSearch(keyword: primaryKeyword, durationMs: durationMs)
        if !firstTry.isEmpty {
            return firstTry
        }

        // Fallback search with sanitized title when "artist - title" yields no hit (e.g. Live / feat. / multi-artist)
        let cleanedTitle = Self.sanitizeSearchTitle(track.displayTitle)
        if !cleanedTitle.isEmpty && cleanedTitle != primaryKeyword {
            let secondTry = try await queryKugouSearch(keyword: cleanedTitle, durationMs: durationMs)
            if !secondTry.isEmpty {
                return secondTry
            }
            return try await queryKugouSearch(keyword: cleanedTitle, durationMs: 0)
        }
        return []
    }

    public static func sanitizeSearchTitle(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: #"\s*[\(\[（【][^)\]）】]*(live|feat|remix|伴奏|纯音乐|版|ver)[^)\]）】]*[\)\]）】]"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : stripped
    }

    private func queryKugouSearch(keyword: String, durationMs: Int) async throws -> [KugouLyricCandidate] {
        var components = URLComponents(string: "https://lyrics.kugou.com/search")!
        components.queryItems = [
            URLQueryItem(name: "ver", value: "1"),
            URLQueryItem(name: "man", value: "yes"),
            URLQueryItem(name: "client", value: "pc"),
            URLQueryItem(name: "keyword", value: keyword),
            URLQueryItem(name: "duration", value: durationMs > 0 ? "\(durationMs)" : "")
        ]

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
        let targetTitle = track.displayTitle.lowercased()
        let targetArtist = track.displayArtist.lowercased()
        let targetDurMs = Int((track.duration * 1000.0).rounded())

        return candidates.sorted { lhs, rhs in
            candidateFitness(lhs, targetTitle: targetTitle, targetArtist: targetArtist, targetDurMs: targetDurMs)
                > candidateFitness(rhs, targetTitle: targetTitle, targetArtist: targetArtist, targetDurMs: targetDurMs)
        }
    }

    private func candidateFitness(
        _ c: KugouLyricCandidate,
        targetTitle: String,
        targetArtist: String,
        targetDurMs: Int
    ) -> Double {
        var fit = Double(c.score)
        let songLower = c.song.lowercased()
        let singerLower = c.singer.lowercased()

        if songLower == targetTitle { fit += 40 }
        else if songLower.contains(targetTitle) || targetTitle.contains(songLower) { fit += 20 }

        if !targetArtist.isEmpty && targetArtist != "未知歌手" {
            if singerLower == targetArtist { fit += 35 }
            else if singerLower.contains(targetArtist) || targetArtist.contains(singerLower) { fit += 18 }
        }

        if targetDurMs > 0 && c.durationMs > 0 {
            let diffSec = abs(Double(targetDurMs) - Double(c.durationMs)) / 1000.0
            if diffSec <= 2.0 { fit += 30 }
            else if diffSec <= 5.0 { fit += 15 }
            else if diffSec > 20.0 { fit -= 25 }
        }
        return fit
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
    }

    private func loadCachedLyric(for key: String) -> ParsedLyric? {
        let url = cacheURL(for: key)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 16 * 1024 * 1024,
              let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(CacheRecord.self, from: data),
              entry.version == 2, entry.recordingKey == key, entry.lyric.isValidTimeline,
              entry.manuallySelected || Date().timeIntervalSince(entry.savedAt) < 90 * 86400 else { return nil }
        return entry.lyric
    }

    public func commit(_ result: LyricResolution, for key: String, manual: Bool) throws {
        guard !result.cached, let lyric = result.lyric else { return }
        let entry = CacheRecord(version: 2, recordingKey: key, savedAt: Date(), candidateID: result.candidateID,
                                manuallySelected: manual, lyric: lyric)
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
