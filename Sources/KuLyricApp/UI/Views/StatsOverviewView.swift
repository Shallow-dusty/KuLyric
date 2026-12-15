import Charts
import KuLyricCore
import SwiftUI

public struct StatsOverviewView: View {
    @ObservedObject public var coordinator: LyricCoordinator
    public var onNavigateToHeatmap: () -> Void

    @State private var range: StatsTimeRange = .last30Days
    @State private var summary: ListeningSummary = ListeningSummary()
    @State private var trendPoints: [DailyTrendPoint] = []
    @State private var topTracks: [TrackRankingItem] = []
    @State private var recentCells: [DailyHeatmapCell] = []

    public init(coordinator: LyricCoordinator, onNavigateToHeatmap: @escaping () -> Void) {
        self.coordinator = coordinator
        self.onNavigateToHeatmap = onNavigateToHeatmap
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("酷狗听歌概览")
                            .font(.system(size: 24, weight: .bold))
                        Text("自动静默统计，本地 SQLite 存储，零云端依赖")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("统计周期", selection: $range) {
                        ForEach(StatsTimeRange.allCases) { r in
                            Text(r.rawValue).tag(r)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 310)
                }

                // KPI Cards
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                    KPICard(
                        title: "累计听歌时长",
                        value: DurationFormatter.formatHuman(summary.totalSeconds),
                        subtitle: "今日 \(DurationFormatter.formatHuman(summary.todaySeconds))",
                        icon: "clock.fill",
                        tint: .blue
                    )
                    KPICard(
                        title: "有效播放次数",
                        value: "\(summary.totalPlays)",
                        subtitle: "今日 \(summary.todayPlays) 首",
                        icon: "play.circle.fill",
                        tint: .cyan
                    )
                    KPICard(
                        title: "曲库覆盖",
                        value: "\(summary.uniqueTracks) 首",
                        subtitle: "\(summary.uniqueArtists) 位歌手",
                        icon: "music.note.house.fill",
                        tint: .indigo
                    )
                    KPICard(
                        title: "连续听歌",
                        value: "\(summary.currentStreakDays) 天",
                        subtitle: "最长记录 \(summary.longestStreakDays) 天",
                        icon: "flame.fill",
                        tint: .orange
                    )
                }

                // Daily Trend Chart (Swift Charts)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("近 14 天听歌趋势（分钟）")
                            .font(.headline)
                        Spacer()
                        Text("所选周期活跃：\(summary.activeDays) 天")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Chart(trendPoints) { pt in
                        BarMark(
                            x: .value("日期", pt.date, unit: .day),
                            y: .value("分钟", pt.totalMinutes)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color(hex: "#38BDF8"), Color(hex: "#6366F1")],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .cornerRadius(4)
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day, count: 2)) { val in
                            AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading)
                    }
                    .frame(height: 185)
                }
                .padding(18)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                )

                // Bottom Split: Mini Heatmap + Top 5 Tracks
                HStack(alignment: .top, spacing: 14) {
                    miniHeatmapCard
                    top5TracksCard
                }
            }
            .padding(24)
        }
        .task(id: "\(range.rawValue):\(coordinator.statsRevision)") {
            let period = range
            let result = await queryStats(coordinator.statsStore) { store in
                (store.summary(range: period), store.dailyTrend(days: 14),
                 store.topTracks(range: period, limit: 5), store.dailyHeatmap(year: nil))
            }
            guard !Task.isCancelled else { return }
            (summary, trendPoints, topTracks, recentCells) = result
        }
    }

    private var miniHeatmapCard: some View {
        let last98 = Array(recentCells.suffix(98))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("近 14 周热度")
                    .font(.headline)
                Spacer()
                Button("完整热力图") { onNavigateToHeatmap() }
                    .buttonStyle(.link)
                    .font(.caption)
            }

            LazyHGrid(rows: Array(repeating: GridItem(.fixed(13), spacing: 4), count: 7), spacing: 4) {
                ForEach(last98) { cell in
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(HeatmapPalette.color(for: cell.level, scheme: coordinator.config.heatmapScheme))
                        .frame(width: 13, height: 13)
                        .help("\(cell.dateKey): \(DurationFormatter.formatHuman(cell.totalSeconds)) (\(cell.playCount) 首)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
    }

    private var top5TracksCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最常听单曲 Top 5")
                .font(.headline)

            if topTracks.isEmpty {
                Text("打开酷狗音乐播放几首歌后，这里会自动呈现你的听歌偏好。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 12)
            } else {
                ForEach(Array(topTracks.prefix(5).enumerated()), id: \.element.id) { idx, item in
                    HStack(spacing: 10) {
                        Text("\(idx + 1)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(idx < 3 ? Color.accentColor : .secondary)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Text(item.artist)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text("\(item.playCount)次 · \(DurationFormatter.formatShort(item.totalSeconds))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
    }

}

private struct KPICard: View {
    let title: String
    let value: String
    let subtitle: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(tint)
            }
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
    }
}
