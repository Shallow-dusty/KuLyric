import KuLyricCore
import SwiftUI

public struct LayoutAndVerticalSettingsView: View {
    @ObservedObject public var coordinator: LyricCoordinator
    public var onSnapPosition: (OverlaySnapPosition) -> Void

    public init(coordinator: LyricCoordinator, onSnapPosition: @escaping (OverlaySnapPosition) -> Void) {
        self.coordinator = coordinator
        self.onSnapPosition = onSnapPosition
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("横竖屏与排版")
                        .font(.system(size: 24, weight: .bold))
                    Text("横屏与竖屏歌词分别记忆位置，尺寸随内容自适应，一键无缝切换")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                // Orientation Big Cards
                HStack(spacing: 14) {
                    orientationCard(
                        mode: .horizontal,
                        icon: "rectangle.split.1x2",
                        title: "横屏桌面歌词",
                        detail: "经典底部/顶部悬浮，支持单行、双行及卡拉OK交替"
                    )
                    orientationCard(
                        mode: .vertical,
                        icon: "rectangle.split.2x1",
                        title: "竖屏桌面歌词",
                        detail: "古典卷轴/日系侧边竖排，标点自适应 + 纵向逐字染色"
                    )
                }

                // Horizontal Options
                groupCard(title: "横屏排版参数", icon: "text.aligncenter") {
                    Picker("横屏显示模式", selection: $coordinator.config.horizontalLayout) {
                        ForEach(HorizontalLayoutMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }

                    Picker("文字对齐方式", selection: $coordinator.config.horizontalAlignment) {
                        ForEach(LyricTextAlignment.allCases) { align in
                            Text(align.label).tag(align)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle("显示中文翻译行（如歌词包含译文）", isOn: $coordinator.config.showTranslation)
                    Toggle("显示罗马音 / 音译行（如歌词包含音译）", isOn: $coordinator.config.showRomanization)
                }

                // Vertical Options
                groupCard(title: "竖屏歌词专属参数", icon: "character.textbox") {
                    Picker("列排布方向", selection: $coordinator.config.verticalDirection) {
                        ForEach(VerticalDirection.allCases) { dir in
                            Text(dir.label).tag(dir)
                        }
                    }

                    Toggle("竖屏显示下一句伴随列", isOn: $coordinator.config.verticalShowNextLine)

                    HStack {
                        Text("单列最大字数（超长自动换列）")
                        Spacer()
                        Stepper(
                            "\(coordinator.config.verticalMaxCharsPerColumn) 字",
                            value: $coordinator.config.verticalMaxCharsPerColumn,
                            in: 8...32
                        )
                    }

                    HStack(spacing: 12) {
                        Text("竖排字间距")
                            .frame(width: 110, alignment: .leading)
                        Slider(value: $coordinator.config.verticalCharSpacing, in: 0...14, step: 0.5)
                        Text(String(format: "%.1fpt", coordinator.config.verticalCharSpacing))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }

                    HStack(spacing: 12) {
                        Text("竖排列间距")
                            .frame(width: 110, alignment: .leading)
                        Slider(value: $coordinator.config.verticalColumnSpacing, in: 6...40, step: 1)
                        Text(String(format: "%.0fpt", coordinator.config.verticalColumnSpacing))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }

                    HStack {
                        Spacer()
                        Button("一键切换竖屏 + 宣纸水墨主题并靠右对齐") {
                            if let ink = LyricThemePreset.builtIns.first(where: { $0.id == "ink-scroll" }) {
                                coordinator.applyPreset(ink)
                            }
                            coordinator.setOrientation(.vertical)
                            onSnapPosition(.rightCenter)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                // Quick Position Snap
                groupCard(title: "窗口快捷吸附定位", icon: "scope") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(OverlaySnapPosition.allCases) { pos in
                            Button {
                                onSnapPosition(pos)
                            } label: {
                                Text(pos.rawValue)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    Text("提示：窗口自动紧贴歌词卡片（无多余隐形边界），按住歌词任意位置即可自由拖到屏幕任何角落；按住 ⌘ + 滚轮 或悬停栏 A-/A+ 可随时缩放字号；锁定后按住 ⌥ Option 仍可临时拖动。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Kugou Candidate Switcher
                if coordinator.canSearch {
                    groupCard(title: "当前歌曲酷狗候选歌词", icon: "list.bullet.rectangle") {
                        if coordinator.lyricCandidates.isEmpty {
                            HStack {
                                Text("\(coordinator.statusMessage) · 可手动搜索其他版本。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button(coordinator.isLoadingLyric ? "搜索中…" : "搜索其他版本") {
                                    coordinator.searchOtherCandidates()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(coordinator.isLoadingLyric)
                            }
                        } else {
                            ForEach(coordinator.lyricCandidates.prefix(8)) { cand in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(cand.song.isEmpty ? "未知曲名" : cand.song)
                                            .font(.subheadline.weight(.medium))
                                        Text("\(cand.singer) · 时长 \(DurationFormatter.formatClock(Double(cand.durationMs) / 1000.0)) · 评分 \(cand.score)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("使用此版本") {
                                        coordinator.selectLyricCandidate(cand)
                                    }
                                    .disabled(coordinator.isLoadingLyric)
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
    }

    private func orientationCard(mode: LyricOrientation, icon: String, title: String, detail: String) -> some View {
        let active = coordinator.config.orientation == mode
        return Button {
            coordinator.setOrientation(mode)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon)
                        .font(.title2)
                        .foregroundStyle(active ? Color.accentColor : .secondary)
                    Spacer()
                    if active {
                        Text("当前模式")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: active ? 1.8 : 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    private func groupCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
    }
}
