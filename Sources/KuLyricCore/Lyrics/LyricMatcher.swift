import Foundation

public enum LyricMatcher {
    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: .whitespacesAndNewlines).joined()
    }

    // KRC [ti:] may append a soundtrack credit omitted by Now Playing and search.
    // Do not remove arbitrary parentheses: Live, remix, covers and backing tracks are distinct.
    static func titleKey(_ value: String) -> String {
        let title = normalized(value)
        guard title.hasSuffix(")"), let start = title.lastIndex(of: "("), start != title.startIndex else { return title }
        let credit = title[title.index(after: start)..<title.index(before: title.endIndex)]
        let suffixes = ["主题曲", "片头曲", "片尾曲", "插曲", "推广曲", "宣传曲", "主题歌"]
        let versions = ["live", "remix", "cover", "伴奏", "翻唱", "现场", "重制", "混音", "纯音乐", "版"]
        guard suffixes.contains(where: { credit.hasSuffix($0) }),
              !versions.contains(where: { credit.contains($0) }) else { return title }
        return String(title[..<start])
    }

    static func matches(title: String, artist: String, track: TrackInfo) -> Bool {
        let title = titleKey(title), artist = normalized(artist)
        guard !title.isEmpty, title == titleKey(track.title) else { return false }
        let target = normalized(track.artist)
        return target.isEmpty || (!artist.isEmpty && target == artist)
    }

    public static func accepts(_ candidate: KugouLyricCandidate, for track: TrackInfo) -> Bool {
        guard matches(title: candidate.song, artist: candidate.singer, track: track) else { return false }
        return track.duration <= 0 || candidate.durationMs <= 0 || abs(Double(candidate.durationMs) / 1000 - track.duration) <= 8
    }
}
