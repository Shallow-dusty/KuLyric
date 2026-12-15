import AppKit
import KuLyricCore
import SwiftUI

public struct MenuBarPopoverView: View {
    @ObservedObject public var coordinator: LyricCoordinator
    public var onOpenDashboard: (DashboardSection) -> Void
    public var onQuit: () -> Void

    @State private var todaySummary: ListeningSummary = ListeningSummary()

    public init(
        coordinator: LyricCoordinator,
        onOpenDashboard: @escaping (DashboardSection) -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.onOpenDashboard = onOpenDashboard
        self.onQuit = onQuit
    }

    public var body: some View {
        VStack(spacing: 12) {
            nowPlayingCard

            // Quick 2x2 Control Center Grid
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                quickPill(
                    title: coordinator.config.isVisible ? "歌词已开启" : "歌词已隐藏",
                    icon: coordinator.config.isVisible ? "captions.bubble.fill" : "captions.bubble",
                    active: coordinator.config.isVisible
                ) {
                    coordinator.toggleVisibility()
                }

                quickPill(
                    title: coordinator.config.orientation == .horizontal ? "横屏歌词" : "竖屏歌词",
                    icon: coordinator.config.orientation == .horizontal ? "rectangle.split.1x2" : "rectangle.split.2x1",
                    active: coordinator.config.orientation == .vertical
                ) {
                    coordinator.toggleOrientation()
                }

                quickPill(
                    title: coordinator.config.isLocked ? "已锁定穿透" : "可拖动位置",
                    icon: coordinator.config.isLocked ? "lock.fill" : "lock.open",
                    active: coordinator.config.isLocked
                ) {
                    coordinator.toggleLock()
                }

                quickPill(
                    title: coordinator.isPreviewDemoActive ? "停止预览" : "效果预览",
                    icon: "sparkles",
                    active: coordinator.isPreviewDemoActive
                ) {
                    coordinator.togglePreviewDemo()
                }
            }

            // Lyric status & offset control
            HStack(spacing: 8) {
                Text(coordinator.storageError.map { "统计写入异常：" + $0 } ?? coordinator.statusMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()

                HStack(spacing: 4) {
                    Button { coordinator.adjustCurrentTrackOffset(by: GlobalHotKeyAction.offsetEarlier.deltaMs) } label: {
                        Image(systemName: "arrow.backward.circle")
                    }
                    .buttonStyle(.plain)
                    .help("提前 0.1s")

                    Text(offsetLabel)
                        .font(.caption2.monospacedDigit())
                        .frame(minWidth: 42)
                        .onTapGesture { coordinator.resetCurrentTrackOffset() }
                        .help("点击归零单曲偏移")

                    Button { coordinator.adjustCurrentTrackOffset(by: GlobalHotKeyAction.offsetLater.deltaMs) } label: {
                        Image(systemName: "arrow.forward.circle")
                    }
                    .buttonStyle(.plain)
                    .help("延后 0.1s")

                    Button { coordinator.reloadCurrentLyric() } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .disabled(!coordinator.canSearch)
                    .help("跳过本地缓存，重新匹配酷狗歌词")
                    .padding(.leading, 4)
                }
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            // Mini Today Stats Strip
            Button {
                onOpenDashboard(.heatmap)
            } label: {
                HStack {
                    Label("今日酷狗", systemImage: "flame.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                    Spacer()
                    Text("\(DurationFormatter.formatHuman(todaySummary.todaySeconds)) · \(todaySummary.todayPlays) 首 · 连续 \(todaySummary.currentStreakDays) 天")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)

            Divider()

            // Footer Navigation
            HStack(spacing: 8) {
                Button {
                    onOpenDashboard(.overview)
                } label: {
                    Label("统计与热力图", systemImage: "chart.bar.xaxis")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    onOpenDashboard(.appearance)
                } label: {
                    Label("样式与设置", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(role: .destructive, action: onQuit) {
                    Image(systemName: "power")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("退出 KuLyric")
            }
        }
        .padding(14)
        .frame(width: 316)
        .task(id: coordinator.statsRevision) {
            let summary = await queryStats(coordinator.statsStore) { $0.summary(range: .today) }
            if !Task.isCancelled { todaySummary = summary }
        }
    }

    private var nowPlayingCard: some View {
        HStack(spacing: 11) {
            ZStack {
                if let img = coordinator.currentArtwork {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    LinearGradient(
                        colors: [Color(hex: "#0EA5E9"), Color(hex: "#6366F1")],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "music.note")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(coordinator.currentTrack?.displayTitle ?? "酷狗音乐未播放")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(coordinator.currentTrack?.displayArtist ?? "打开酷狗播放歌曲即自动显示歌词")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if let track = coordinator.currentTrack, track.duration > 0 {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        ProgressView(value: track.interpolatedElapsedTime(at: context.date), total: track.duration)
                    }
                        .progressViewStyle(.linear)
                        .tint(.accentColor)
                        .padding(.top, 2)
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Button { coordinator.previousTrack() } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)

                Button { coordinator.togglePlayPause() } label: {
                    Image(systemName: coordinator.currentTrack?.isPlaying == true ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)

                Button { coordinator.nextTrack() } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
            }
            .disabled(!coordinator.canControlPlayback)
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func quickPill(title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .foregroundStyle(active ? Color.accentColor : .primary)
        }
        .buttonStyle(.plain)
    }

    private var offsetLabel: String {
        let total = coordinator.activeTrackOffsetMs + coordinator.config.globalOffsetMs
        if total == 0 { return "0.0s" }
        return String(format: "%+.1fs", Double(total) / 1000.0)
    }

}
