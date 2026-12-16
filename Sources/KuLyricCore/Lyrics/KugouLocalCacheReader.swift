import Foundation

public final class KugouLocalCacheReader: @unchecked Sendable {
    public let containerRoot: URL
    private let lock = NSLock()
    private enum IndexKey: Hashable {
        case filename(String)
        case title(String)
        case hash(String)
    }
    private var index: [IndexKey: [URL]] = [:]
    private var refreshed = Date.distantPast
    private var indexedDirectoryDate: Date?
    var resolver: KugouTrackResolver {
        KugouTrackResolver(directory: containerRoot.appendingPathComponent("Library/Application Support/com.kugou.mac.Music"))
    }
    private var lyricDirectory: URL { resolver.directory.appendingPathComponent("Caches/kgLyric", isDirectory: true) }

    public init(containerRoot: URL? = nil) {
        self.containerRoot = containerRoot ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.kugou.mac.Music/Data", isDirectory: true)
    }

    public var hasContainerReadAccess: Bool {
        FileManager.default.isReadableFile(atPath: lyricDirectory.path) ||
            (try? FileManager.default.contentsOfDirectory(atPath: containerRoot.path)) != nil
    }

    // KuGou stores each recording as "artist - title_<32 hex digits>.krc".
    private static func stem(_ url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        if let separator = name.lastIndex(of: "_") {
            let suffix = name[name.index(after: separator)...]
            if suffix.count == 32, suffix.allSatisfy({ $0.isASCII && $0.isHexDigit }) {
                return String(name[..<separator])
            }
        }
        return name
    }

    private func filenames(for track: TrackInfo, hash: String? = nil) -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        let modified = try? lyricDirectory.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if modified != indexedDirectoryDate || Date().timeIntervalSince(refreshed) > 120 {
            var next: [IndexKey: [URL]] = [:]
            let roots = modified != nil ? [lyricDirectory] : ["Documents", "Library/Caches", "Library/Application Support"].map {
                containerRoot.appendingPathComponent($0)
            }
            for root in roots {
                guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let url as URL in files {
                    guard !Task.isCancelled else { return [] }
                    guard ["krc", "lrc"].contains(url.pathExtension.lowercased()),
                          (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                    let stem = Self.stem(url)
                    let name = url.deletingPathExtension().lastPathComponent
                    if stem != name {
                        next[.hash(String(name.suffix(32)).lowercased()), default: []].append(url)
                    }
                    next[.filename(LyricMatcher.titleKey(stem)), default: []].append(url)
                    // Index the title separately so artist aliases and credit separators
                    // can be checked without scanning the entire directory on each song.
                    if let separator = stem.range(of: " - ") {
                        let title = String(stem[separator.upperBound...])
                        next[.title(LyricMatcher.titleKey(title)), default: []].append(url)
                    }
                }
            }
            index = next
            indexedDirectoryDate = modified
            refreshed = Date()
        }
        if let hash { return index[.hash(hash)] ?? [] }
        let title = LyricMatcher.titleKey(track.title), artist = LyricMatcher.normalized(track.artist)
        let titles = artist.isEmpty ? [title] : [title, LyricMatcher.searchBase(title)]
        var found = Set<URL>()
        for key in Set(titles) {
            for stem in [key, artist + "-" + key, key + "-" + artist, artist + "_" + key] {
                found.formUnion(index[.filename(stem)] ?? [])
            }
            guard !artist.isEmpty else { continue }
            for url in index[.title(key)] ?? [] {
                let stem = Self.stem(url)
                if let separator = stem.range(of: " - "),
                   LyricMatcher.matches(title: String(stem[separator.upperBound...]),
                                        artist: String(stem[..<separator.lowerBound]), track: track) {
                    found.insert(url)
                }
            }
        }
        return found.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func decode(_ url: URL) -> ParsedLyric? {
        guard !Task.isCancelled, let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size <= KRCDecoder.maxFileBytes, let data = try? Data(contentsOf: url) else { return nil }
        switch url.pathExtension.lowercased() {
        case "krc":
            guard let plain = try? KRCDecoder.decryptKRC(data) else { return nil }
            return KRCDecoder.parseKRCText(plain, source: .kugouLocalKRC)
        case "lrc":
            guard let plain = String(data: data, encoding: .utf8) else { return nil }
            return KRCDecoder.parseLRCText(plain, source: .kugouLocalLRC)
        default: return nil
        }
    }

    // A producer's embedded [ti:] / [ar:] may be a placeholder or an old stage name.
    // Validate timing and the explicit association, not a second copy of the credits.
    func linkedLyric(for track: TrackInfo, recording: KugouRecording) -> LyricResolution? {
        var seen = Set<String>()
        func load(_ url: URL, id: String?) -> LyricResolution? {
            guard seen.insert(url.lastPathComponent).inserted, var lyric = decode(url),
                  lyric.fitsRecording(track) else { return nil }
            lyric.title = track.displayTitle
            lyric.artist = track.displayArtist
            return LyricResolution(lyric, candidateID: id, mixID: recording.mixID)
        }
        for link in recording.links {
            guard !Task.isCancelled else { return nil }
            for ext in ["krc", "lrc"] {
                let file = lyricDirectory.appendingPathComponent(link.lyricID + "." + ext)
                if let result = load(file, id: link.lyricID) { return result }
            }
            let name = link.filename
            if !name.isEmpty, !name.contains("/"), ["krc", "lrc"].contains((name as NSString).pathExtension.lowercased()),
               let result = load(lyricDirectory.appendingPathComponent(name), id: link.lyricID) { return result }
        }
        if let hash = recording.audioHash {
            let files = filenames(for: track, hash: hash).sorted { $0.pathExtension < $1.pathExtension }
            for file in files where file.deletingLastPathComponent().standardizedFileURL == lyricDirectory.standardizedFileURL {
                if let result = load(file, id: nil) { return result }
            }
        }
        return nil
    }

    public func findLocalLyric(for track: TrackInfo) -> ParsedLyric? {
        if let recording = resolver.resolve(track), let linked = linkedLyric(for: track, recording: recording) {
            return linked.lyric
        }
        return findByFilename(for: track)
    }

    func findByFilename(for track: TrackInfo) -> ParsedLyric? {
        guard track.isValidTrack, hasContainerReadAccess else { return nil }
        let title = LyricMatcher.titleKey(track.title)
        let base = LyricMatcher.searchBase(title)
        var best: (lyric: ParsedLyric, score: (Int, Int, Double))?
        for url in filenames(for: track) {
            guard !Task.isCancelled else { return nil }
            guard var parsed = decode(url) else { continue }
            let stem = LyricMatcher.titleKey(Self.stem(url))
            let bareTitle = stem == title || stem == base
            let exact = title == base || LyricMatcher.titleKey(parsed.title) == title || stem == title || stem.hasSuffix("-" + title)
            if parsed.title.isEmpty { parsed.title = track.displayTitle }
            if parsed.artist.isEmpty && !bareTitle { parsed.artist = track.displayArtist }
            guard let last = parsed.lines.last, LyricMatcher.matches(title: parsed.title, artist: parsed.artist, track: track),
                  track.duration <= 0 || Double(last.startMs) <= (track.duration + 5) * 1000 else { continue }
            let distance = track.duration > 0 ? abs(Double(last.endMs) / 1000 - track.duration) : 0
            // Prefer explicit subtitle evidence, then word timing, then nearest ending.
            let score = (exact ? 1 : 0, parsed.hasWordTiming ? 1 : 0, -distance)
            if let best, best.score >= score { continue }
            best = (parsed, score)
        }
        return best?.lyric
    }
}
