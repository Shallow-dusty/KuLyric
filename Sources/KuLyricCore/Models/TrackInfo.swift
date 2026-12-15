import Foundation

public struct TrackInfo: Equatable, Sendable, Codable {
    public static let kugouBundleIdentifier = "com.kugou.mac.Music"

    public var title: String
    public var artist: String
    public var album: String
    public var duration: Double
    public var elapsedTime: Double
    public var playbackRate: Double
    public var timestamp: Double
    public var isPlaying: Bool
    public var bundleIdentifier: String
    public var artworkBase64: String?

    public init(
        title: String = "",
        artist: String = "",
        album: String = "",
        duration: Double = 0,
        elapsedTime: Double = 0,
        playbackRate: Double = 0,
        timestamp: Double = Date().timeIntervalSince1970,
        isPlaying: Bool = false,
        bundleIdentifier: String = "",
        artworkBase64: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.elapsedTime = elapsedTime
        self.playbackRate = playbackRate
        self.timestamp = timestamp
        self.isPlaying = isPlaying
        self.bundleIdentifier = bundleIdentifier
        self.artworkBase64 = artworkBase64
    }

    public var isKugou: Bool {
        bundleIdentifier.caseInsensitiveCompare(Self.kugouBundleIdentifier) == .orderedSame

    }

    public var isValidTrack: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Stable normalized identifier for caching lyrics & aggregating listening statistics.
    public var trackKey: String {
        let normTitle = Self.normalizeKeyComponent(title)
        let normArtist = Self.normalizeKeyComponent(artist)
        return "\(normArtist)|\(normTitle)"
    }

    /// Keep the song aggregation key stable across recordings, but isolate timelines.
    public var recordingKey: String {
        let fields = [artist, title, album].map(Self.normalizeKeyComponent)
        let seconds = duration.isFinite && duration > 0 && duration <= 604800 ? Int(duration.rounded()) : 0
        return fields.map { "\($0.utf8.count):\($0)" }.joined() + "@\(seconds)"
    }

    public var displayTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var displayArtist: String {
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? "未知歌手" : a
    }

    /// Computes live playback position in seconds using timestamp & playbackRate.
    public func interpolatedElapsedTime(at now: Date = Date()) -> Double {
        let base = min(604_800, max(0, elapsedTime))
        guard isPlaying, playbackRate > 0 else {
            return duration > 0 ? min(base, duration) : base
        }
        let delta = max(0, now.timeIntervalSince1970 - timestamp)
        let current = min(604_800, base + delta * playbackRate)
        if duration > 0 {
            return min(current, duration)
        }
        return current
    }

    public func interpolatedElapsedMs(at now: Date = Date()) -> Int {
        Int((interpolatedElapsedTime(at: now) * 1000.0).rounded())
    }

    public static func normalizeKeyComponent(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }
}
