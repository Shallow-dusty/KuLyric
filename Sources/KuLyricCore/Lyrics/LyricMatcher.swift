import Foundation

public enum LyricMatcher {
    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: .whitespacesAndNewlines).joined()
    }

    private static let brackets: [Character: Character] = [")": "(", "）": "（", "]": "[", "】": "【"]

    private static func splitSuffix(_ value: String) -> (base: String, suffix: String)? {
        guard let end = value.last, let open = brackets[end],
              let start = value.lastIndex(of: open) else { return nil }
        let base = value[..<start].trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = value[value.index(after: start)..<value.index(before: value.endIndex)]
        guard !base.isEmpty, !suffix.isEmpty, !suffix.contains(end) else { return nil }
        return (base, String(suffix))
    }

    private static func isVersion(_ suffix: String) -> Bool {
        let markers = ["live", "remix", "mix", "cover", "feat", "acoustic", "instrumental", "demo", "edit",
                       "remaster", "version", "ver.", "dj", "karaoke", "伴奏", "翻唱", "现场", "重制", "混音",
                       "纯音乐", "版", "合唱", "独唱", "翻录", "清唱", "串烧", "加速", "降调", "升调", "慢速"]
        return suffix == "ver" || markers.contains { suffix.contains($0) }
    }

    // Soundtrack credits can be contributed by the KRC even when absent from Now Playing.
    static func titleKey(_ value: String) -> String {
        let title = normalized(value)
        guard let (base, credit) = splitSuffix(title), !isVersion(credit) else { return title }
        let suffixes = ["主题曲", "片头曲", "片尾曲", "插曲", "推广曲", "宣传曲", "主题歌"]
        return suffixes.contains(where: { credit.hasSuffix($0) }) ? base : title
    }

    // A display-only subtitle may be missing from the search index and local filename.
    // Keep the original spelling and spaces for the actual network query.
    static func searchBase(_ title: String) -> String {
        guard let (base, suffix) = splitSuffix(title), !isVersion(normalized(suffix)) else { return title }
        return base
    }

    private static func artistMatches(_ artist: String, _ target: String) -> Bool {
        if artist == target { return true }
        let separators = CharacterSet(charactersIn: "、/,&;＆")
        func credits(_ name: String) -> [String] {
            name.components(separatedBy: separators).filter { !$0.isEmpty }
        }
        func aliases(_ name: String) -> [String] {
            guard let (base, alias) = splitSuffix(name) else { return [] }
            return [base, alias]
        }
        var remaining = credits(artist)
        let expected = credits(target)
        guard remaining.count == expected.count, !expected.isEmpty else { return false }
        // Consume exact credits first. Never accept a solo credit for a collaboration.
        var unmatched: [String] = []
        for name in expected {
            if let index = remaining.firstIndex(of: name) { remaining.remove(at: index) }
            else { unmatched.append(name) }
        }
        for name in unmatched {
            guard let i = remaining.firstIndex(where: { aliases(name).contains($0) || aliases($0).contains(name) }) else { return false }
            remaining.remove(at: i)
        }
        return true
    }

    static func matches(title: String, artist: String, track: TrackInfo) -> Bool {
        let title = titleKey(title), expected = titleKey(track.title)
        guard !title.isEmpty, !expected.isEmpty else { return false }
        let target = normalized(track.artist)
        // Only the player may supply an extra free-form subtitle. Do not collapse
        // two different subtitles, or discard an unknown edition in a downloaded file.
        guard title == expected || (!target.isEmpty && title == searchBase(expected)) else { return false }
        return target.isEmpty || artistMatches(normalized(artist), target)
    }

    public static func accepts(_ candidate: KugouLyricCandidate, for track: TrackInfo) -> Bool {
        guard matches(title: candidate.song, artist: candidate.singer, track: track) else { return false }
        let subtitle = titleKey(candidate.song) != titleKey(track.title)
        guard track.duration > 0, candidate.durationMs > 0 else { return !subtitle }
        return abs(Double(candidate.durationMs) / 1000 - track.duration) <= (subtitle ? 2 : 8)
    }
}
