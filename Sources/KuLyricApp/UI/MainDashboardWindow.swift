import KuLyricCore
import SwiftUI

public enum DashboardSection: String, CaseIterable, Identifiable, Hashable {
    case overview
    case heatmap
    case rankings
    case appearance
    case layoutVertical
    case behavior

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: return "听歌概览"
        case .heatmap: return "热力图"
        case .rankings: return "排行与记录"
        case .appearance: return "外观与特效"
        case .layoutVertical: return "横竖屏与排版"
        case .behavior: return "酷狗与行为"
        }
    }

    public var icon: String {
        switch self {
        case .overview: return "chart.bar.xaxis"
        case .heatmap: return "square.grid.3x3.fill"
        case .rankings: return "list.number"
        case .appearance: return "paintpalette.fill"
        case .layoutVertical: return "rectangle.portrait.and.arrow.right"
        case .behavior: return "gearshape.fill"
        }
    }
}

public struct MainDashboardView: View {
    @ObservedObject public var coordinator: LyricCoordinator
    @Binding public var selection: DashboardSection
    public var onSnapPosition: (OverlaySnapPosition) -> Void

    public init(
        coordinator: LyricCoordinator,
        selection: Binding<DashboardSection>,
        onSnapPosition: @escaping (OverlaySnapPosition) -> Void
    ) {
        self.coordinator = coordinator
        self._selection = selection
        self.onSnapPosition = onSnapPosition
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("听歌统计") {
                    sidebarRow(.overview)
                    sidebarRow(.heatmap)
                    sidebarRow(.rankings)
                }

                Section("桌面歌词") {
                    sidebarRow(.appearance)
                    sidebarRow(.layoutVertical)
                    sidebarRow(.behavior)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 175, ideal: 195, max: 230)
            .safeAreaInset(edge: .bottom) {
                sidebarNowPlayingFooter
            }
        } detail: {
            Group {
                switch selection {
                case .overview:
                    StatsOverviewView(coordinator: coordinator) {
                        selection = .heatmap
                    }
                case .heatmap:
                    HeatmapView(coordinator: coordinator)
                case .rankings:
                    RankingsAndHistoryView(coordinator: coordinator)
                case .appearance:
                    LyricAppearanceSettingsView(coordinator: coordinator)
                case .layoutVertical:
                    LayoutAndVerticalSettingsView(coordinator: coordinator, onSnapPosition: onSnapPosition)
                case .behavior:
                    BehaviorAndHotkeysView(coordinator: coordinator)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 860, minHeight: 580)
    }

    private func sidebarRow(_ section: DashboardSection) -> some View {
        Label(section.title, systemImage: section.icon)
            .tag(section)
    }

    private var sidebarNowPlayingFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 8) {
                Circle()
                    .fill(coordinator.currentTrack?.isPlaying == true ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text(coordinator.currentTrack?.displayTitle ?? "酷狗未在播放")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    Text(coordinator.currentTrack?.displayArtist ?? "后台静默监听中")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
    }
}
