import Foundation

public enum StatsTimeRange: String, CaseIterable, Identifiable, Sendable {
    case today = "今日"
    case last7Days = "近 7 天"
    case last30Days = "近 30 天"
    case thisYear = "今年"
    case allTime = "全部"

    public var id: String { rawValue }

    public func startDate(from now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .today:
            return calendar.startOfDay(for: now)
        case .last7Days:
            return calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now))
        case .last30Days:
            return calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now))
        case .thisYear:
            let comps = calendar.dateComponents([.year], from: now)
            return calendar.date(from: comps)
        case .allTime:
            return nil
        }
    }
}

public struct PlayEventRecord: Identifiable, Equatable, Codable, Sendable {
    public var id: Int64
    public var trackKey: String
    public var title: String
    public var artist: String
    public var album: String
    public var startedAt: Date
    public var endedAt: Date
    public var listenedSeconds: Double
    public var trackDurationSeconds: Double
    public var countedAsPlay: Bool

    public init(
        id: Int64 = 0,
        trackKey: String,
        title: String,
        artist: String,
        album: String,
        startedAt: Date,
        endedAt: Date,
        listenedSeconds: Double,
        trackDurationSeconds: Double,
        countedAsPlay: Bool
    ) {
        self.id = id
        self.trackKey = trackKey
        self.title = title
        self.artist = artist
        self.album = album
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.listenedSeconds = listenedSeconds
        self.trackDurationSeconds = trackDurationSeconds
        self.countedAsPlay = countedAsPlay
    }
}

public struct DailyHeatmapCell: Identifiable, Equatable, Sendable {
    public var id: String { dateKey }
    public var dateKey: String // yyyy-MM-dd
    public var date: Date
    public var totalSeconds: Double
    public var playCount: Int
    public var topTrackTitle: String?
    public var topArtist: String?
    /// 0 = none, 1...4 = quartile intensity
    public var level: Int

    public init(
        dateKey: String,
        date: Date,
        totalSeconds: Double = 0,
        playCount: Int = 0,
        topTrackTitle: String? = nil,
        topArtist: String? = nil,
        level: Int = 0
    ) {
        self.dateKey = dateKey
        self.date = date
        self.totalSeconds = totalSeconds
        self.playCount = playCount
        self.topTrackTitle = topTrackTitle
        self.topArtist = topArtist
        self.level = level
    }
}

public struct HourlyHeatmapCell: Identifiable, Equatable, Sendable {
    /// Monday = 1 ... Sunday = 7
    public var weekday: Int
    /// 0 ... 23
    public var hour: Int
    public var totalSeconds: Double
    public var playCount: Int
    public var level: Int

    public var id: String { "\(weekday)-\(hour)" }

    public init(weekday: Int, hour: Int, totalSeconds: Double = 0, playCount: Int = 0, level: Int = 0) {
        self.weekday = weekday
        self.hour = hour
        self.totalSeconds = totalSeconds
        self.playCount = playCount
        self.level = level
    }
}

public struct TrackRankingItem: Identifiable, Equatable, Sendable {
    public var id: String { trackKey }
    public var trackKey: String
    public var title: String
    public var artist: String
    public var album: String
    public var playCount: Int
    public var totalSeconds: Double
    public var lastPlayedAt: Date

    public init(
        trackKey: String,
        title: String,
        artist: String,
        album: String,
        playCount: Int,
        totalSeconds: Double,
        lastPlayedAt: Date
    ) {
        self.trackKey = trackKey
        self.title = title
        self.artist = artist
        self.album = album
        self.playCount = playCount
        self.totalSeconds = totalSeconds
        self.lastPlayedAt = lastPlayedAt
    }
}

public struct ArtistRankingItem: Identifiable, Equatable, Sendable {
    public var id: String { artist }
    public var artist: String
    public var playCount: Int
    public var uniqueTracks: Int
    public var totalSeconds: Double

    public init(artist: String, playCount: Int, uniqueTracks: Int, totalSeconds: Double) {
        self.artist = artist
        self.playCount = playCount
        self.uniqueTracks = uniqueTracks
        self.totalSeconds = totalSeconds
    }
}

public struct DailyTrendPoint: Identifiable, Equatable, Sendable {
    public var id: String { dateKey }
    public var dateKey: String
    public var date: Date
    public var totalMinutes: Double
    public var playCount: Int

    public init(dateKey: String, date: Date, totalMinutes: Double, playCount: Int) {
        self.dateKey = dateKey
        self.date = date
        self.totalMinutes = totalMinutes
        self.playCount = playCount
    }
}

public struct ListeningSummary: Equatable, Sendable {
    public var totalSeconds: Double
    public var totalPlays: Int
    public var uniqueTracks: Int
    public var uniqueArtists: Int
    public var todaySeconds: Double
    public var todayPlays: Int
    public var currentStreakDays: Int
    public var longestStreakDays: Int
    public var activeDays: Int

    public init(
        totalSeconds: Double = 0,
        totalPlays: Int = 0,
        uniqueTracks: Int = 0,
        uniqueArtists: Int = 0,
        todaySeconds: Double = 0,
        todayPlays: Int = 0,
        currentStreakDays: Int = 0,
        longestStreakDays: Int = 0,
        activeDays: Int = 0
    ) {
        self.totalSeconds = totalSeconds
        self.totalPlays = totalPlays
        self.uniqueTracks = uniqueTracks
        self.uniqueArtists = uniqueArtists
        self.todaySeconds = todaySeconds
        self.todayPlays = todayPlays
        self.currentStreakDays = currentStreakDays
        self.longestStreakDays = longestStreakDays
        self.activeDays = activeDays
    }
}

public enum DurationFormatter {
    public static func formatHuman(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        let hours = s / 3600
        let mins = (s % 3600) / 60
        let secs = s % 60
        if hours > 0 {
            return "\(hours)小时\(mins)分"
        } else if mins > 0 {
            return "\(mins)分\(secs)秒"
        } else {
            return "\(secs)秒"
        }
    }

    public static func formatShort(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        let hours = s / 3600
        let mins = (s % 3600) / 60
        if hours > 0 {
            return String(format: "%.1fh", seconds / 3600.0)
        } else if mins > 0 {
            return "\(mins)m"
        } else {
            return "\(s)s"
        }
    }

    public static func formatClock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
