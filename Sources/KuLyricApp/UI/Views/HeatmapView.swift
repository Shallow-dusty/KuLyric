import KuLyricCore
import SwiftUI

public struct HeatmapPalette {
    public static func color(for level: Int, scheme: HeatmapColorScheme) -> Color {
        if level <= 0 {
            return Color.primary.opacity(0.065)
        }
        switch scheme {
        case .kugouBlue:
            switch level {
            case 1: return Color(hex: "#BAE6FD").opacity(0.55)
            case 2: return Color(hex: "#38BDF8").opacity(0.72)
            case 3: return Color(hex: "#0284C7")
            default: return Color(hex: "#1D4ED8")
            }
        case .emerald:
            switch level {
            case 1: return Color(hex: "#A7F3D0").opacity(0.55)
            case 2: return Color(hex: "#34D399").opacity(0.75)
            case 3: return Color(hex: "#059669")
            default: return Color(hex: "#065F46")
            }
        case .amberSunset:
            switch level {
            case 1: return Color(hex: "#FDE68A").opacity(0.60)
            case 2: return Color(hex: "#FBBF24").opacity(0.80)
            case 3: return Color(hex: "#EA580C")
            default: return Color(hex: "#B91C1C")
            }
        case .amethyst:
            switch level {
            case 1: return Color(hex: "#DDD6FE").opacity(0.60)
            case 2: return Color(hex: "#A78BFA").opacity(0.80)
            case 3: return Color(hex: "#7C3AED")
            default: return Color(hex: "#5B21B6")
            }
        }
    }
}

public struct HeatmapView: View {
    @ObservedObject public var coordinator: LyricCoordinator

    @State private var selectedYear: Int? = nil // nil = rolling last 365 days
    @State private var availableYears: [Int] = []
    @State private var dailyCells: [DailyHeatmapCell] = []
    @State private var hourlyCells: [HourlyHeatmapCell] = []
    @State private var hoveredDay: DailyHeatmapCell?
    @State private var selectedDay: DailyHeatmapCell?
    @State private var selectedDayEvents: [PlayEventRecord] = []
    @State private var hoveredHour: HourlyHeatmapCell?
    @State private var hourlyRange: StatsTimeRange = .allTime

    public init(coordinator: LyricCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerBar

                annualHeatmapCard

                if let selectedDay {
                    dayDetailCard(day: selectedDay)
                }

                circadianHeatmapCard
            }
            .padding(24)
        }
        .task(id: "\(selectedYear ?? 0):\(coordinator.statsRevision)") {
            let year = selectedYear
            let data = await queryStats(coordinator.statsStore) { ($0.availableYears(), $0.dailyHeatmap(year: year)) }
            guard !Task.isCancelled else { return }
            (availableYears, dailyCells) = data
            selectedDay = dailyCells.first { $0.dateKey == selectedDay?.dateKey }
            hoveredDay = nil
        }
        .task(id: "\(hourlyRange.rawValue):\(coordinator.statsRevision)") {
            let period = hourlyRange
            let cells = await queryStats(coordinator.statsStore) { $0.hourlyHeatmap(range: period) }
            if !Task.isCancelled { hourlyCells = cells }
        }
        .task(id: "\(selectedDay?.dateKey ?? ""):\(coordinator.statsRevision)") {
            guard let key = selectedDay?.dateKey else { selectedDayEvents = []; return }
            let events = await queryStats(coordinator.statsStore) { $0.events(onDateKey: key) }
            if !Task.isCancelled { selectedDayEvents = events }
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("听歌热力图")
                    .font(.system(size: 24, weight: .bold))
                Text("记录你在酷狗音乐的每一天旋律足迹与作息节律")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()

            Picker("配色", selection: $coordinator.config.heatmapScheme) {
                ForEach(HeatmapColorScheme.allCases) { scheme in
                    Text(scheme.label).tag(scheme)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 118)
        }
    }

    // MARK: - Annual GitHub-style Contribution Heatmap

    private var annualHeatmapCard: some View {
        let weeks = groupCellsIntoWeeks(dailyCells)
        let activeDays = dailyCells.filter { $0.totalSeconds > 0 }.count
        let totalSecs = dailyCells.reduce(0.0) { $0 + $1.totalSeconds }
        let totalPlays = dailyCells.reduce(0) { $0 + $1.playCount }

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedYear == nil ? "近一年每日听歌热力图" : "\(selectedYear!) 年听歌热力图")
                        .font(.headline)
                    Text("活跃 \(activeDays) 天 · 共 \(totalPlays) 首有效播放 · 累计 \(DurationFormatter.formatHuman(totalSecs))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Picker("年份", selection: $selectedYear) {
                    Text("近 365 天").tag(Int?.none)
                    ForEach(availableYears, id: \.self) { yr in
                        Text("\(yr) 年").tag(Int?.some(yr))
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 112)
            }

            // Hover / Selected status strip
            HStack(spacing: 12) {
                if let focus = hoveredDay ?? selectedDay {
                    Label(focus.dateKey, systemImage: "calendar")
                        .font(.caption.weight(.semibold))
                    Text(focus.totalSeconds > 0
                         ? "\(DurationFormatter.formatHuman(focus.totalSeconds)) · \(focus.playCount) 次播放"
                         : "当日暂无听歌记录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let top = focus.topTrackTitle {
                        Text("当日最爱：\(top)\(focus.topArtist.map { " - \($0)" } ?? "")")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(1)
                    }
                } else {
                    Text("将鼠标悬停在任意日期格子查看详情，点击可展开当日完整歌单")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

            // Scrollable 53-week grid
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 6) {
                    // Weekday axis labels (Mon, Wed, Fri, Sun)
                    VStack(spacing: 3) {
                        Text("").font(.system(size: 9)).frame(height: 14)
                        ForEach(0..<7, id: \.self) { row in
                            let label: String = switch row {
                            case 0: "一"
                            case 2: "三"
                            case 4: "五"
                            case 6: "日"
                            default: ""
                            }
                            Text(label)
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .frame(width: 14, height: 12)
                        }
                    }

                    HStack(alignment: .top, spacing: 3) {
                        ForEach(Array(weeks.enumerated()), id: \.offset) { wIdx, week in
                            VStack(spacing: 3) {
                                Text(monthHeader(for: week, previous: wIdx > 0 ? weeks[wIdx - 1] : nil))
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .frame(width: 12, height: 14, alignment: .leading)

                                ForEach(0..<7, id: \.self) { dayIdx in
                                    if let cell = week[dayIdx] {
                                        let isSelected = (selectedDay?.dateKey == cell.dateKey)
                                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                            .fill(HeatmapPalette.color(for: cell.level, scheme: coordinator.config.heatmapScheme))
                                            .frame(width: 12, height: 12)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                                    .strokeBorder(isSelected ? Color.primary : Color.clear, lineWidth: 1.2)
                                            )
                                            .onHover { inside in
                                                hoveredDay = inside ? cell : (hoveredDay?.dateKey == cell.dateKey ? nil : hoveredDay)
                                            }
                                            .onTapGesture {
                                                if selectedDay?.dateKey != cell.dateKey {
                                                    selectedDayEvents = []
                                                    selectedDay = cell
                                                }
                                            }
                                    } else {
                                        Color.clear.frame(width: 12, height: 12)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            // Legend
            HStack(spacing: 6) {
                Spacer()
                Text("少").font(.caption2).foregroundStyle(.secondary)
                ForEach(0...4, id: \.self) { lvl in
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(HeatmapPalette.color(for: lvl, scheme: coordinator.config.heatmapScheme))
                        .frame(width: 11, height: 11)
                }
                Text("多").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
    }

    // MARK: - Day Drill-Down Card

    private func dayDetailCard(day: DailyHeatmapCell) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("\(day.dateKey) 听歌明细", systemImage: "music.note.list")
                    .font(.headline)
                Spacer()
                Text("\(selectedDayEvents.count) 条记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    selectedDay = nil
                    selectedDayEvents = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if selectedDayEvents.isEmpty {
                Text("这一天没有酷狗听歌记录。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                Divider()
                ForEach(selectedDayEvents) { ev in
                    HStack {
                        Text(formatTimeOfDay(ev.startedAt))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(ev.title)
                                .font(.subheadline.weight(.medium))
                            Text(ev.artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(DurationFormatter.formatHuman(ev.listenedSeconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
    }

    // MARK: - 7x24 Circadian Rhythm Heatmap

    private var circadianHeatmapCard: some View {
        let weekdayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        let cellMap = Dictionary(uniqueKeysWithValues: hourlyCells.map { ($0.id, $0) })

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("24 小时 × 星期听歌节律热力图")
                        .font(.headline)
                    if let h = hoveredHour {
                        Text("\(weekdayNames[max(0, min(6, h.weekday - 1))]) \(String(format: "%02d:00–%02d:59", h.hour, h.hour)) · \(DurationFormatter.formatHuman(h.totalSeconds)) · \(h.playCount) 首")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Text("发现你在一天当中最常打开酷狗音乐的黄金时段")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Picker("范围", selection: $hourlyRange) {
                    ForEach([StatsTimeRange.last7Days, .last30Days, .thisYear, .allTime]) { r in
                        Text(r.rawValue).tag(r)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 240)
            }

            VStack(spacing: 4) {
                // Hour header row
                HStack(spacing: 4) {
                    Text("").frame(width: 34)
                    ForEach(0..<24, id: \.self) { hr in
                        Text(hr % 3 == 0 ? String(format: "%02d", hr) : "")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }

                ForEach(1...7, id: \.self) { wd in
                    HStack(spacing: 4) {
                        Text(weekdayNames[wd - 1])
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)

                        ForEach(0..<24, id: \.self) { hr in
                            let cell = cellMap["\(wd)-\(hr)"] ?? HourlyHeatmapCell(weekday: wd, hour: hr)
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(HeatmapPalette.color(for: cell.level, scheme: coordinator.config.heatmapScheme))
                                .frame(height: 18)
                                .onHover { inside in
                                    hoveredHour = inside ? cell : (hoveredHour?.id == cell.id ? nil : hoveredHour)
                                }
                        }
                    }
                }
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
    }

    // MARK: - Helpers

    private func groupCellsIntoWeeks(_ cells: [DailyHeatmapCell]) -> [[DailyHeatmapCell?]] {
        guard !cells.isEmpty else { return [] }
        let cal = Calendar.current
        var weeks: [[DailyHeatmapCell?]] = []
        var currentWeek = Array<DailyHeatmapCell?>(repeating: nil, count: 7)

        for cell in cells {
            let rawWd = cal.component(.weekday, from: cell.date)
            let isoIdx = rawWd == 1 ? 6 : rawWd - 2 // Mon=0..Sun=6
            if isoIdx == 0 && currentWeek.contains(where: { $0 != nil }) {
                weeks.append(currentWeek)
                currentWeek = Array<DailyHeatmapCell?>(repeating: nil, count: 7)
            }
            currentWeek[isoIdx] = cell
        }
        if currentWeek.contains(where: { $0 != nil }) {
            weeks.append(currentWeek)
        }
        return weeks
    }

    private func monthHeader(for week: [DailyHeatmapCell?], previous: [DailyHeatmapCell?]?) -> String {
        guard let first = week.compactMap({ $0 }).first else { return "" }
        let cal = Calendar.current
        let month = cal.component(.month, from: first.date)
        if let prev = previous?.compactMap({ $0 }).first {
            let prevMonth = cal.component(.month, from: prev.date)
            if month == prevMonth { return "" }
        }
        return "\(month)月"
    }

    private func formatTimeOfDay(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt.string(from: date)
    }
}
