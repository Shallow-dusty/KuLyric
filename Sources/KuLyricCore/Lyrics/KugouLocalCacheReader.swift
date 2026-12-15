import Foundation

public final class KugouLocalCacheReader: @unchecked Sendable {
    public let containerRoot: URL
    private let lock = NSLock()
    private var index: [String: [URL]] = [:]
    private var refreshed = Date.distantPast
    private var indexedDirectoryDate: Date?
    private var lyricDirectory: URL {
        containerRoot.appendingPathComponent("Library/Application Support/com.kugou.mac.Music/Caches/kgLyric", isDirectory: true)
    }

    public init(containerRoot: URL? = nil) {
        self.containerRoot = containerRoot ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.kugou.mac.Music/Data", isDirectory: true)
    }

    public var hasContainerReadAccess: Bool {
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

    private func filenames(for track: TrackInfo) -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        let modified = try? lyricDirectory.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if modified != indexedDirectoryDate || Date().timeIntervalSince(refreshed) > 120 {
            var next: [String: [URL]] = [:]
            let roots = modified != nil ? [lyricDirectory] : ["Documents", "Library/Caches", "Library/Application Support"].map {
                containerRoot.appendingPathComponent($0)
            }
            for root in roots {
                guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let url as URL in files {
                    guard !Task.isCancelled else { return [] }
                    guard ["krc", "lrc"].contains(url.pathExtension.lowercased()),
                          (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                    let stem = LyricMatcher.titleKey(Self.stem(url))
                    next[stem, default: []].append(url)
                }
            }
            index = next
            indexedDirectoryDate = modified
            refreshed = Date()
        }
        let title = LyricMatcher.titleKey(track.title), artist = LyricMatcher.normalized(track.artist)
        return [artist + "-" + title, title + "-" + artist, artist + "_" + title, title]
            .flatMap { index[$0] ?? [] }.sorted { $0.pathExtension.lowercased() < $1.pathExtension.lowercased() }
    }

    public func findLocalLyric(for track: TrackInfo) -> ParsedLyric? {
        guard track.isValidTrack, hasContainerReadAccess else { return nil }
        var best: (lyric: ParsedLyric, distance: Double)?
        for url in filenames(for: track) {
            guard !Task.isCancelled else { return nil }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= KRCDecoder.maxFileBytes,
                  let data = try? Data(contentsOf: url) else { continue }
            var parsed: ParsedLyric
            if url.pathExtension.lowercased() == "krc" {
                guard let plain = try? KRCDecoder.decryptKRC(data) else { continue }
                parsed = KRCDecoder.parseKRCText(plain, source: .kugouLocalKRC)
            } else {
                guard let plain = String(data: data, encoding: .utf8) else { continue }
                parsed = KRCDecoder.parseLRCText(plain, source: .kugouLocalLRC)
            }
            let bareTitle = LyricMatcher.titleKey(Self.stem(url)) == LyricMatcher.titleKey(track.title)
            if parsed.title.isEmpty { parsed.title = track.displayTitle }
            if parsed.artist.isEmpty && !bareTitle { parsed.artist = track.displayArtist }
            guard let last = parsed.lines.last, LyricMatcher.matches(title: parsed.title, artist: parsed.artist, track: track),
                  track.duration <= 0 || Double(last.startMs) <= (track.duration + 5) * 1000 else { continue }
            let distance = track.duration > 0 ? abs(Double(last.endMs) / 1000 - track.duration) : 0
            if let best {
                if best.lyric.hasWordTiming && !parsed.hasWordTiming { continue }
                if best.lyric.hasWordTiming == parsed.hasWordTiming && distance >= best.distance { continue }
            }
            best = (parsed, distance)
        }
        return best?.lyric
    }
}
