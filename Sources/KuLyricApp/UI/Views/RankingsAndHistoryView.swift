import AppKit
import KuLyricCore
import SwiftUI
import UniformTypeIdentifiers

public struct RankingsAndHistoryView: View {
    @ObservedObject public var coordinator: LyricCoordinator

    private enum SubTab: String, CaseIterable, Identifiable {
        case tracks = "单曲排行"
        case artists = "歌手排行"
        case history = "播放流水"
        var id: String { rawValue }
    }

    @State private var tab: SubTab = .tracks
    @State private var range: StatsTimeRange = .allTime
    @State private var searchText: String = ""
    @State private var tracks: [TrackRankingItem] = []
    @State private var artists: [ArtistRankingItem] = []
    @State private var eventLimit = 150
    @State private var hasMore = false
    @State private var exportMessage = ""
    @State private var events: [PlayEventRecord] = []

    public init(coordinator: LyricCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("排行与听歌记录")
                        .font(.system(size: 24, weight: .bold))
                    Text("按累计收听时长与有效播放次数排序")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()

                Menu {
                    Button("导出为 CSV 表格…") { exportFile(asCSV: true) }
                    Button("导出为 JSON 备份…") { exportFile(asCSV: false) }
                } label: {
                    Label("导出数据", systemImage: "square.and.arrow.up")
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 14)

            HStack {
                Picker("", selection: $tab) {
                    ForEach(SubTab.allCases) { t in
                        Text(t.rawValue).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)

                Spacer()

                if tab == .history {
                    TextField("搜索歌名、歌手、专辑…", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                } else {
                    Picker("周期", selection: $range) {
                        ForEach(StatsTimeRange.allCases) { r in
                            Text(r.rawValue).tag(r)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 110)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                LazyVStack(spacing: 8) {
                    switch tab {
                    case .tracks:
                        trackRankingList
                    case .artists:
                        artistRankingList
                    case .history:
                        historyList
                    }
                }
                .padding(24)
            }
        }
        .task(id: "\(range.rawValue):\(coordinator.statsRevision)") {
            let period = range
            let data = await queryStats(coordinator.statsStore) {
                ($0.topTracks(range: period, limit: 50), $0.topArtists(range: period, limit: 30))
            }
            if !Task.isCancelled { (tracks, artists) = data }
        }
        .onChange(of: searchText) { _, _ in eventLimit = 150 }
        .task(id: "\(coordinator.statsRevision):\(eventLimit):\(searchText)") {
            let query = searchText, limit = eventLimit
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            let rows = await queryStats(coordinator.statsStore) { $0.recentEvents(search: query, limit: limit + 1) }
            guard !Task.isCancelled else { return }
            events = Array(rows.prefix(limit))
            hasMore = rows.count > limit
        }
        .alert("导出数据", isPresented: Binding(get: { !exportMessage.isEmpty }, set: { if !$0 { exportMessage = "" } })) {
            Button("好") { exportMessage = "" }
        } message: { Text(exportMessage) }
    }

    @ViewBuilder
    private var trackRankingList: some View {
        let maxSec = max(1, tracks.first?.totalSeconds ?? 1)
        if tracks.isEmpty {
            emptyState("暂无单曲排行数据，去酷狗听首歌吧。")
        } else {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, item in
                let ratio = item.totalSeconds / maxSec
                ZStack(alignment: .leading) {
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.accentColor.opacity(0.09))
                            .frame(width: max(6, geo.size.width * ratio))
                    }
                    HStack(spacing: 12) {
                        Text("\(idx + 1)")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(idx < 3 ? Color.accentColor : .secondary)
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            Text(item.album.isEmpty ? item.artist : "\(item.artist) · \(item.album)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(DurationFormatter.formatHuman(item.totalSeconds))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                            Text("\(item.playCount) 次有效播放")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var artistRankingList: some View {
        let maxSec = max(1, artists.first?.totalSeconds ?? 1)
        if artists.isEmpty {
            emptyState("暂无歌手排行数据。")
        } else {
            ForEach(Array(artists.enumerated()), id: \.element.id) { idx, item in
                let ratio = item.totalSeconds / maxSec
                ZStack(alignment: .leading) {
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.indigo.opacity(0.10))
                            .frame(width: max(6, geo.size.width * ratio))
                    }
                    HStack(spacing: 12) {
                        Text("\(idx + 1)")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(idx < 3 ? Color.indigo : .secondary)
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.artist)
                                .font(.body.weight(.medium))
                            Text("\(item.uniqueTracks) 首不同曲目")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(DurationFormatter.formatHuman(item.totalSeconds))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                            Text("\(item.playCount) 次播放")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var historyList: some View {
        if events.isEmpty {
            emptyState(searchText.isEmpty ? "暂无播放流水记录。" : "未找到包含“\(searchText)”的记录。")
        } else {
            ForEach(events) { ev in
                HStack(spacing: 12) {
                    Image(systemName: ev.countedAsPlay ? "checkmark.circle.fill" : "clock")
                        .foregroundStyle(ev.countedAsPlay ? Color.green : .secondary)
                        .font(.system(size: 13))
                        .help(ev.countedAsPlay ? "已计入有效播放" : "仅累计收听时长（未达完整播放阈值）")

                    VStack(alignment: .leading, spacing: 2) {
                        Text(ev.title)
                            .font(.subheadline.weight(.medium))
                        Text(ev.artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(DurationFormatter.formatHuman(ev.listenedSeconds))
                            .font(.caption.monospacedDigit())
                        Text(formatDateTime(ev.startedAt))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if hasMore { Button("加载更多") { eventLimit += 150 } }
        }
    }

    private func emptyState(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private func formatDateTime(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        return fmt.string(from: date)
    }

    private func exportFile(asCSV: Bool) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = asCSV ? "kulyric-listening-stats.csv" : "kulyric-listening-stats.json"
        panel.allowedContentTypes = [asCSV ? .commaSeparatedText : .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let store = coordinator.statsStore
        Task {
            do {
                let count = try await Task.detached(priority: .utility) {
                    try store.export(to: url, asCSV: asCSV)
                }.value
                exportMessage = "已导出 \(count) 条记录至 \(url.path)"
            } catch { exportMessage = "导出失败：\(error.localizedDescription)" }
        }
    }
}
