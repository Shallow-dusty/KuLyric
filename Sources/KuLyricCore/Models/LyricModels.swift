import Foundation

public struct LyricWord: Equatable, Sendable, Codable, Identifiable {
    public var id: Int
    public var text: String
    /// Relative offset in ms from line start
    public var offsetMs: Int
    public var durationMs: Int

    public init(id: Int, text: String, offsetMs: Int, durationMs: Int) {
        self.id = id
        self.text = text
        self.offsetMs = max(0, offsetMs)
        self.durationMs = max(0, durationMs)
    }

    public var endOffsetMs: Int {
        offsetMs + durationMs
    }
}

public struct LyricLine: Equatable, Sendable, Codable, Identifiable {
    public var id: Int
    public var startMs: Int
    public var durationMs: Int
    public var text: String
    public var words: [LyricWord]
    public var translation: String?
    public var romanization: String?

    public init(
        id: Int,
        startMs: Int,
        durationMs: Int,
        text: String,
        words: [LyricWord] = [],
        translation: String? = nil,
        romanization: String? = nil
    ) {
        self.id = id
        self.startMs = max(0, startMs)
        self.durationMs = max(0, durationMs)
        self.text = text
        self.words = words
        self.translation = translation
        self.romanization = romanization
    }

    public var endMs: Int {
        startMs + durationMs
    }

    public var hasWordTiming: Bool {
        !words.isEmpty
    }

    /// Visual width weight for accurate karaoke sweep across CJK, Latin, and spaces.
    public static func visualWidthWeight(of text: String) -> Double {
        var total = 0.0
        for scalar in text.unicodeScalars {
            if scalar == " " || scalar == "\t" {
                total += 0.35
            } else if scalar.isASCII {
                let c = Character(scalar)
                if "ilI1.,!|;:'`".contains(c) {
                    total += 0.35
                } else {
                    total += 0.58
                }
            } else {
                total += 1.0
            }
        }
        return max(0.35, total)
    }

    /// Returns 0.0...1.0 overall visual progress across the line at the given song timestamp (ms).
    /// Uses visual glyph weights so CJK + English + space lines sweep accurately without drift.
    public func progress(atTimeMs timeMs: Int) -> Double {
        let elapsed = timeMs - startMs
        if elapsed <= 0 { return 0 }

        if !words.isEmpty {
            let totalWeight = max(0.35, words.reduce(0.0) { $0 + Self.visualWidthWeight(of: $1.text) })
            var completedWeight = 0.0
            for word in words {
                let weight = Self.visualWidthWeight(of: word.text)
                if elapsed >= word.endOffsetMs {
                    completedWeight += weight
                } else if elapsed > word.offsetMs {
                    let frac = word.durationMs > 0
                        ? Double(elapsed - word.offsetMs) / Double(word.durationMs)
                        : 1.0
                    completedWeight += weight * min(1.0, max(0.0, frac))
                    break
                } else {
                    break
                }
            }
            return min(1.0, max(0.0, completedWeight / totalWeight))
        }

        if durationMs <= 0 { return 1.0 }
        return min(1.0, max(0.0, Double(elapsed) / Double(durationMs)))
    }

    /// Returns 0.0...1.0 progress for a specific character/word at `wordIndex`.
    public func wordProgress(at wordIndex: Int, timeMs: Int) -> Double {
        let elapsed = timeMs - startMs
        guard elapsed > 0 else { return 0 }

        if wordIndex >= 0, wordIndex < words.count {
            let w = words[wordIndex]
            if elapsed <= w.offsetMs { return 0 }
            if elapsed >= w.endOffsetMs { return 1 }
            guard w.durationMs > 0 else { return 1 }
            return min(1.0, max(0.0, Double(elapsed - w.offsetMs) / Double(w.durationMs)))
        }

        return progress(atTimeMs: timeMs)
    }
}

public enum LyricSourceKind: String, Sendable, Codable {
    case kugouLocalLRC = "酷狗本地 LRC"
    case kugouLocalKRC = "酷狗本地 KRC"
    case kugouOnlineKRC = "酷狗逐字 KRC"
    case kugouOnlineLRC = "酷狗标准 LRC"
    case diskCache = "本地缓存"
    case none = "暂无歌词"
}

public struct ParsedLyric: Equatable, Sendable, Codable {
    public var title: String
    public var artist: String
    public var lines: [LyricLine]
    public var hasWordTiming: Bool
    public var source: LyricSourceKind
    public var offsetMs: Int

    public init(
        title: String = "",
        artist: String = "",
        lines: [LyricLine] = [],
        hasWordTiming: Bool = false,
        source: LyricSourceKind = .none,
        offsetMs: Int = 0
    ) {
        self.title = title
        self.artist = artist
        self.lines = lines
        self.hasWordTiming = hasWordTiming
        self.source = source
        self.offsetMs = offsetMs
    }

    public var isEmpty: Bool {
        lines.isEmpty
    }

    /// Decoding a disk cache bypasses validation in the lyric parsers.
    var isValidTimeline: Bool {
        let valid = 0...604_800_000
        guard !lines.isEmpty else { return false }
        var previous = 0
        for line in lines {
            guard line.startMs >= previous, valid.contains(line.startMs), valid.contains(line.durationMs),
                  line.text.count <= 2048, line.translation?.count ?? 0 <= 2048,
                  line.words.allSatisfy({ valid.contains($0.offsetMs) && valid.contains($0.durationMs) }),
                  line.words.isEmpty || line.words.map(\.text).joined() == line.text else { return false }
            previous = line.startMs
        }
        return true
    }

    func fitsRecording(_ track: TrackInfo) -> Bool {
        guard isValidTimeline, let last = lines.last else { return false }
        // Some providers stretch the final word through the outro; compare its start.
        return track.duration <= 0 || Double(last.startMs) <= (track.duration + 5) * 1000
    }

    /// Binary search for active line & next line at the given song time (ms) with additional offset.
    public func snapshot(atTimeMs rawTimeMs: Int, extraOffsetMs: Int = 0, calculateProgress: Bool = true) -> LyricSnapshot {
        guard !lines.isEmpty else {
            return LyricSnapshot(
                effectiveTimeMs: rawTimeMs,
                currentIndex: nil,
                currentLine: nil,
                nextLine: nil,
                lineProgress: 0,
                isBeforeFirstLine: false
            )
        }

        let effectiveMs = rawTimeMs + max(-86_400_000, min(86_400_000, offsetMs)) + max(-86_400_000, min(86_400_000, extraOffsetMs))

        if effectiveMs < lines[0].startMs {
            return LyricSnapshot(
                effectiveTimeMs: effectiveMs,
                currentIndex: nil,
                currentLine: nil,
                nextLine: lines[0],
                lineProgress: 0,
                isBeforeFirstLine: true
            )
        }

        var low = 0
        var high = lines.count - 1
        var matched = 0

        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].startMs <= effectiveMs {
                matched = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        let active = lines[matched]
        let next = (matched + 1 < lines.count) ? lines[matched + 1] : nil
        if effectiveMs >= active.endMs + 1500, (next?.startMs ?? Int.max) - active.endMs > 4000 {
            return LyricSnapshot(effectiveTimeMs: effectiveMs, nextLine: next)
        }
        let progress = calculateProgress ? active.progress(atTimeMs: effectiveMs) : 0

        return LyricSnapshot(
            effectiveTimeMs: effectiveMs,
            currentIndex: matched,
            currentLine: active,
            nextLine: next,
            lineProgress: progress,
            isBeforeFirstLine: false
        )
    }
}

public struct LyricSnapshot: Equatable, Sendable {
    public var effectiveTimeMs: Int
    public var currentIndex: Int?
    public var currentLine: LyricLine?
    public var nextLine: LyricLine?
    public var lineProgress: Double
    public var isBeforeFirstLine: Bool

    public init(
        effectiveTimeMs: Int = 0,
        currentIndex: Int? = nil,
        currentLine: LyricLine? = nil,
        nextLine: LyricLine? = nil,
        lineProgress: Double = 0,
        isBeforeFirstLine: Bool = false
    ) {
        self.effectiveTimeMs = effectiveTimeMs
        self.currentIndex = currentIndex
        self.currentLine = currentLine
        self.nextLine = nextLine
        self.lineProgress = lineProgress
        self.isBeforeFirstLine = isBeforeFirstLine
    }
}
